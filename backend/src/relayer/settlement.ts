import { parseEventLogs, TransactionReceiptNotFoundError, type Address, type Hex, type PublicClient, type TransactionReceipt } from 'viem';
import { kronBridgeAbi, kronBridgeVaultAbi } from '../config/abis.ts';
import { TransferDirection, type BridgeTransferRecord } from '../db/repository.ts';
import type { ExecutionContext } from './executor.ts';

const RECEIPT_TIMEOUT_MS = 30_000;
const PENDING_TX_GRACE_MS = 60_000;

function settlementAmounts(transfer: BridgeTransferRecord, address: Address, receipt: TransactionReceipt) {
  if (receipt.status !== 'success') return;
  const amount = BigInt(transfer.amountWei);
  const logs = receipt.logs.filter((log) => !log.removed && log.address.toLowerCase() === address.toLowerCase());
  if (transfer.direction === TransferDirection.BSC_TO_KRON) {
    const event = parseEventLogs({ abi: kronBridgeAbi, eventName: 'Minted', logs }).find(({ args }) =>
      args.depositNonce === transfer.sourceNonce &&
      args.depositTxHash.toLowerCase() === transfer.sourceTxHash &&
      args.recipient.toLowerCase() === transfer.recipient &&
      args.amount === amount,
    );
    if (event) return { feeWei: 0n, netAmountWei: amount, gasDroppedWei: event.args.gasDropped };
  } else {
    const event = parseEventLogs({ abi: kronBridgeVaultAbi, eventName: 'Released', logs }).find(({ args }) =>
      args.burnNonce === transfer.sourceNonce &&
      args.burnTxHash.toLowerCase() === transfer.sourceTxHash &&
      args.recipient.toLowerCase() === transfer.recipient &&
      args.netAmount + args.fee === amount,
    );
    if (event) return { feeWei: event.args.fee, netAmountWei: event.args.netAmount, gasDroppedWei: 0n };
  }
}

function complete(ctx: ExecutionContext, transfer: BridgeTransferRecord, receipt: TransactionReceipt): boolean {
  const address = transfer.direction === TransferDirection.BSC_TO_KRON
    ? ctx.config.kron.bridgeAddress : ctx.config.bsc.vaultAddress;
  const amounts = settlementAmounts(transfer, address, receipt);
  if (!amounts) return false;
  ctx.repo.markCompleted(transfer.id, { ...amounts, targetTxHash: receipt.transactionHash });
  ctx.recoveryBlocks.delete(transfer.id);
  return true;
}

export async function waitForSettlement(
  ctx: ExecutionContext, transfer: BridgeTransferRecord, client: PublicClient, hash: Hex,
): Promise<void> {
  ctx.repo.markSubmitted(transfer.id, hash);
  const receipt = await client.waitForTransactionReceipt({ hash, timeout: RECEIPT_TIMEOUT_MS });
  if (!complete(ctx, transfer, receipt)) throw new Error('Unconfirmed bridge settlement');
}

// If a crash or replacement lost the actual hash, search one indexed block range per poll.
// A processed nonce prevents rebroadcast, but cannot supply the fee or the gas drop.
async function recoverProcessed(ctx: ExecutionContext, transfer: BridgeTransferRecord, client: PublicClient) {
  const mint = transfer.direction === TransferDirection.BSC_TO_KRON;
  const start = mint ? ctx.config.kron.startBlock : ctx.config.bsc.startBlock;
  const toBlock = ctx.recoveryBlocks.get(transfer.id) ?? await client.getBlockNumber({ cacheTime: 0 });
  const first = toBlock - ctx.config.scanBatchSize + 1n;
  const fromBlock = first > start ? first : start;
  const range = { fromBlock, toBlock, strict: true } as const;
  const logs = mint
    ? await client.getContractEvents({
        ...range, address: ctx.config.kron.bridgeAddress, abi: kronBridgeAbi, eventName: 'Minted',
        args: { depositNonce: transfer.sourceNonce, depositTxHash: transfer.sourceTxHash },
      })
    : await client.getContractEvents({
        ...range, address: ctx.config.bsc.vaultAddress, abi: kronBridgeVaultAbi, eventName: 'Released',
        args: { burnNonce: transfer.sourceNonce, burnTxHash: transfer.sourceTxHash },
      });
  const hash = logs[0]?.transactionHash;
  if (hash) {
    const receipt = await client.getTransactionReceipt({ hash });
    if (complete(ctx, transfer, receipt)) return;
  } else if (fromBlock > start) {
    ctx.recoveryBlocks.set(transfer.id, fromBlock - 1n);
  } else {
    ctx.recoveryBlocks.delete(transfer.id);
  }
  throw new Error('Waiting for matching bridge event');
}

export async function resolveSettlement(
  ctx: ExecutionContext, transfer: BridgeTransferRecord, client: PublicClient, processed: boolean,
): Promise<boolean> {
  if (transfer.targetTxHash) {
    const receipt = await client.getTransactionReceipt({ hash: transfer.targetTxHash }).catch((error: unknown) => {
      if (!processed && !(error instanceof TransactionReceiptNotFoundError)) throw error;
      return null;
    });
    if (receipt && complete(ctx, transfer, receipt)) return true;
    if (!processed && !receipt && Date.now() - transfer.updatedAt < PENDING_TX_GRACE_MS) return true;
  }
  if (!processed) return false;
  await recoverProcessed(ctx, transfer, client);
  return true;
}
