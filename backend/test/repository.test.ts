import assert from 'node:assert/strict';
import test from 'node:test';
import { BridgeRepository, TransferDirection, TransferStatus } from '../src/db/repository.ts';
import { openBridgeDatabase } from '../src/db/sqlite.ts';

test('BridgeRepository persists uint256 amounts accurately and transitions statuses idempotently', () => {
  const db = openBridgeDatabase(':memory:');
  try {
    const repo = new BridgeRepository(db);
    assert.equal(repo.getCursor('bsc'), null);

    // 50,000 USDT in 18 decimals exceeds 64-bit signed SQLite INTEGER (~9.22e18).
    const hugeAmount = 50_000n * 10n ** 18n;
    const txHash = `0x${'11'.repeat(32)}` as const;
    const sender = '0x000000000000000000000000000000000000a11c' as const;
    const recipient = '0x000000000000000000000000000000000000b0b0' as const;

    const insertedFirst = repo.recordScannedBatch('bsc', 120n, [
      {
        direction: TransferDirection.BSC_TO_KRON,
        sourceChainId: 56,
        targetChainId: 89600,
        sourceNonce: 1n,
        sourceTxHash: txHash,
        sourceBlockNumber: 118n,
        sender,
        recipient,
        amountWei: hugeAmount,
      },
    ]);
    assert.equal(insertedFirst, 1);
    assert.equal(repo.getCursor('bsc'), 120n);

    // Duplicate scan of same nonce is ignored while cursor still advances.
    const insertedDup = repo.recordScannedBatch('bsc', 125n, [
      {
        direction: TransferDirection.BSC_TO_KRON,
        sourceChainId: 56,
        targetChainId: 89600,
        sourceNonce: 1n,
        sourceTxHash: txHash,
        sourceBlockNumber: 118n,
        sender,
        recipient,
        amountWei: hugeAmount,
      },
    ]);
    assert.equal(insertedDup, 0);
    assert.equal(repo.getCursor('bsc'), 125n);

    const pending = repo.listPendingForDirection(TransferDirection.BSC_TO_KRON);
    assert.equal(pending.length, 1);
    const record = pending[0]!;
    assert.equal(record.amountWei, hugeAmount.toString());
    assert.equal(record.status, TransferStatus.DETECTED);

    repo.markVerified(record.id);
    const targetTxHash = `0x${'22'.repeat(32)}` as const;
    repo.markSubmitted(record.id, targetTxHash);
    repo.markCompleted(record.id, {
      targetTxHash,
      feeWei: 0n,
      netAmountWei: hugeAmount,
      gasDroppedWei: 20_000_000_000_000_000n,
    });

    assert.equal(repo.listPendingForDirection(TransferDirection.BSC_TO_KRON).length, 0);

    const bySource = repo.findByTxHash(txHash);
    assert.ok(bySource);
    assert.equal(bySource.status, TransferStatus.COMPLETED);
    assert.equal(bySource.amountWei, hugeAmount.toString());
    assert.equal(bySource.gasDroppedWei, '20000000000000000');

    const byTarget = repo.findByTxHash(targetTxHash);
    assert.ok(byTarget);
    assert.equal(byTarget.id, record.id);

    const history = repo.listByAddress(recipient, 10, 0);
    assert.equal(history.length, 1);
    assert.equal(history[0]!.id, record.id);
  } finally {
    db.close();
  }
});
