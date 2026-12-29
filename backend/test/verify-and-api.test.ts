import assert from 'node:assert/strict';
import test from 'node:test';
import { encodeEventTopics, encodeAbiParameters, type Address, type PublicClient } from 'viem';
import { createApiApp } from '../src/api/server.ts';
import type { BridgeClients } from '../src/chain/clients.ts';
import { checkAccountingInvariant, verifyDepositAcrossRpcs } from '../src/chain/verify.ts';
import { kronBridgeVaultAbi } from '../src/config/abis.ts';
import { parseEnv } from '../src/config/env.ts';
import { BridgeRepository, TransferDirection, type BridgeTransferRecord } from '../src/db/repository.ts';
import { openBridgeDatabase } from '../src/db/sqlite.ts';

const VAULT = '0x0000000000000000000000000000000000007777' as Address;
const BSC_USDT = '0x0000000000000000000000000000000000005555' as Address;
const KRON_USDT = '0x0000000000000000000000000000000000006666' as Address;
const KRON_BRIDGE = '0x0000000000000000000000000000000000008888' as Address;
const SENDER = '0x000000000000000000000000000000000000a11c' as Address;
const RECIPIENT = '0x000000000000000000000000000000000000b0b0' as Address;
const TX_HASH = `0x${'ab'.repeat(32)}` as const;

function makeTransfer(amountWei: bigint): BridgeTransferRecord {
  return {
    id: 'bsc_to_kron:1',
    direction: TransferDirection.BSC_TO_KRON,
    sourceChainId: 56,
    targetChainId: 89600,
    sourceNonce: 1n,
    sourceTxHash: TX_HASH,
    sourceBlockNumber: 100n,
    sender: SENDER.toLowerCase() as Address,
    recipient: RECIPIENT.toLowerCase() as Address,
    amountWei: amountWei.toString(),
    feeWei: '0',
    netAmountWei: amountWei.toString(),
    gasDroppedWei: '0',
    status: 'DETECTED',
    targetTxHash: null,
    errorMessage: null,
    nextRetryAt: 0,
    createdAt: 1,
    updatedAt: 1,
  };
}

function makeDepositedLog(amount: bigint) {
  const topics = encodeEventTopics({
    abi: kronBridgeVaultAbi,
    eventName: 'Deposited',
    args: { nonce: 1n, sender: SENDER, recipient: RECIPIENT },
  });
  const data = encodeAbiParameters([{ type: 'uint256' }], [amount]);
  return {
    address: VAULT,
    topics,
    data,
    blockHash: `0x${'01'.repeat(32)}` as const,
    blockNumber: 100n,
    logIndex: 0,
    removed: false,
    transactionHash: TX_HASH,
    transactionIndex: 0,
  };
}

test('BSC receipt verification requires independent matching results even after scan failover', async () => {
  const transfer = makeTransfer(50n * 10n ** 18n);
  const rpc = (amount: bigint, blockHash = '0x01', removed = false) => ({
    getBlockNumber: async () => 130n,
    getTransactionReceipt: async () => ({
      status: 'success',
      transactionHash: TX_HASH,
      blockHash,
      blockNumber: 100n,
      logs: [{ ...makeDepositedLog(amount), removed }],
    }),
  }) as unknown as PublicClient;
  const verify = (...rpcClients: PublicClient[]) => verifyDepositAcrossRpcs({
    rpcClients, vaultAddress: VAULT, transfer, confirmations: 15n, useFinalizedTag: false, requireMultiRpc: true,
  });
  const offline = { getBlockNumber: async () => 130n, getTransactionReceipt: async () => { throw new Error('offline'); } } as unknown as PublicClient;
  const first = rpc(BigInt(transfer.amountWei));
  const second = rpc(BigInt(transfer.amountWei));
  assert.equal((await verify(first)).ok, false);
  assert.equal((await verify(offline, second)).ok, false);
  assert.equal((await verify(first, offline)).ok, false);
  assert.equal((await verify(first, rpc(49n))).ok, false);
  assert.equal((await verify(rpc(49n), second)).ok, false);
  assert.equal((await verify(first, rpc(BigInt(transfer.amountWei), '0x02'))).ok, false);
  assert.equal((await verify(first, rpc(BigInt(transfer.amountWei), '0x01', true))).ok, false);
  assert.equal((await verify(first, second)).ok, true);
  assert.equal((await verify(offline, first, second)).ok, true);
});

test('BSC mainnet rejects repeated hosts and single-provider overrides', () => {
  const env = {
    BSC_USDT_ADDRESS: BSC_USDT, BSC_VAULT_ADDRESS: VAULT,
    KRON_RPC_URLS: 'https://kron.example', KRON_USDT_ADDRESS: KRON_USDT,
    KRON_BRIDGE_ADDRESS: KRON_BRIDGE, SIGNER_PRIVATE_KEY: `0x${'33'.repeat(32)}`,
  };
  assert.throws(() => parseEnv({ ...env, BSC_RPC_URLS: 'https://A.example/a,https://a.example/b' }), /BSC_RPC_URLS/);
  assert.throws(() => parseEnv({ ...env, BSC_RPC_URLS: 'https://a.example', REQUIRE_MULTI_RPC: 'false' }), /BSC_RPC_URLS/);
});

test('checkAccountingInvariant uses BSC+KRON multicalls, isolates collateral mints, and flags stale RPCs', async () => {
  const makeMockBsc = (blockNumber: bigint, balance: bigint, locked: bigint, fees: bigint) => {
    let multicallCount = 0;
    const client = {
      multicall: async ({ contracts }: { contracts: Array<{ functionName: string }> }) => {
        multicallCount += 1;
        assert.equal(contracts.length, 4);
        return [blockNumber, balance, locked, fees];
      },
    } as unknown as PublicClient;
    return { client, getMulticallCount: () => multicallCount };
  };

  const makeMockKron = (blockNumber: bigint, bridgedSupply: bigint, totalSupply: bigint) => {
    let multicallCount = 0;
    const client = {
      multicall: async ({ contracts }: { contracts: Array<{ functionName: string }> }) => {
        multicallCount += 1;
        assert.equal(contracts.length, 3);
        return [blockNumber, bridgedSupply, totalSupply];
      },
    } as unknown as PublicClient;
    return { client, getMulticallCount: () => multicallCount };
  };

  // Even with 5,000 locally collateral-minted USDT (totalSupply=5,080), invariant holds because bridgedSupply+pendingMint <= lockedPrincipal.
  const bscOk = makeMockBsc(1000n, 101n, 100n, 1n);
  const kronOk = makeMockKron(500n, 80n, 5_080n);
  const okRes = await checkAccountingInvariant({
    bscPublic: bscOk.client,
    kronPublic: kronOk.client,
    bscUsdtAddress: BSC_USDT,
    bscVaultAddress: VAULT,
    kronUsdtAddress: KRON_USDT,
    kronBridgeAddress: KRON_BRIDGE,
    pendingMintAmount: 20n,
    minBscBlockNumber: 1000n,
  });
  assert.equal(okRes.ok, true);
  assert.equal(bscOk.getMulticallCount(), 1);
  assert.equal(kronOk.getMulticallCount(), 1);
  assert.equal(okRes.snapshot.kronBridgedSupplyWei, '80');
  assert.equal(okRes.snapshot.kronUsdtTotalSupplyWei, '5080');

  // Lagging load-balanced BSC RPC behind deposit block returns staleRpc=true instead of triggering an accounting halt.
  const staleRes = await checkAccountingInvariant({
    bscPublic: makeMockBsc(998n, 0n, 0n, 0n).client,
    kronPublic: makeMockKron(500n, 0n, 0n).client,
    bscUsdtAddress: BSC_USDT,
    bscVaultAddress: VAULT,
    kronUsdtAddress: KRON_USDT,
    kronBridgeAddress: KRON_BRIDGE,
    pendingMintAmount: 20n,
    minBscBlockNumber: 1000n,
  });
  assert.equal(staleRes.ok, false);
  assert.equal(staleRes.staleRpc, true);

  const overMint = await checkAccountingInvariant({
    bscPublic: makeMockBsc(1000n, 101n, 100n, 1n).client,
    kronPublic: makeMockKron(500n, 81n, 5_081n).client,
    bscUsdtAddress: BSC_USDT,
    bscVaultAddress: VAULT,
    kronUsdtAddress: KRON_USDT,
    kronBridgeAddress: KRON_BRIDGE,
    pendingMintAmount: 20n,
  });
  assert.equal(overMint.ok, false);
  assert.equal(overMint.staleRpc, undefined);

  const vaultShortfall = await checkAccountingInvariant({
    bscPublic: makeMockBsc(1000n, 99n, 100n, 1n).client,
    kronPublic: makeMockKron(500n, 50n, 50n).client,
    bscUsdtAddress: BSC_USDT,
    bscVaultAddress: VAULT,
    kronUsdtAddress: KRON_USDT,
    kronBridgeAddress: KRON_BRIDGE,
  });
  assert.equal(vaultShortfall.ok, false);
  assert.equal(vaultShortfall.staleRpc, undefined);
});

test('Hono API validates query inputs and batches /info reads via multicall', async () => {
  const config = parseEnv({
    BSC_CHAIN_ID: '97',
    BSC_RPC_URLS: 'http://127.0.0.1:8545,http://127.0.0.1:8546',
    BSC_USDT_ADDRESS: BSC_USDT,
    BSC_VAULT_ADDRESS: VAULT,
    KRON_CHAIN_ID: '89601',
    KRON_RPC_URLS: 'http://127.0.0.1:9545',
    KRON_USDT_ADDRESS: KRON_USDT,
    KRON_BRIDGE_ADDRESS: KRON_BRIDGE,
    SIGNER_PRIVATE_KEY: `0x${'33'.repeat(32)}`,
  });

  const db = openBridgeDatabase(':memory:');
  try {
    const repo = new BridgeRepository(db);
    repo.recordScannedBatch('bsc', 100n, [
      {
        direction: TransferDirection.BSC_TO_KRON,
        sourceChainId: 97,
        targetChainId: 89601,
        sourceNonce: 1n,
        sourceTxHash: TX_HASH,
        sourceBlockNumber: 99n,
        sender: SENDER,
        recipient: RECIPIENT,
        amountWei: 25n * 10n ** 18n,
      },
    ]);

    let bscMulticalls = 0;
    let kronMulticalls = 0;
    const mockClients = {
      bscPublic: {
        multicall: async ({ contracts }: { contracts: Array<{ functionName: string }> }) => {
          bscMulticalls += 1;
          assert.equal(contracts.length, 6);
          return [5n * 10n ** 18n, 1n * 10n ** 18n, 5_000n * 10n ** 18n, 20_000n * 10n ** 18n, 20_000n * 10n ** 18n, false];
        },
      } as unknown as PublicClient,
      kronPublic: {
        multicall: async ({ contracts }: { contracts: Array<{ functionName: string }> }) => {
          kronMulticalls += 1;
          assert.equal(contracts.length, 9);
          return [
            10n * 10n ** 18n,
            20_000_000_000_000_000n,
            10n * 10n ** 18n,
            5_000n * 10n ** 18n,
            20_000n * 10n ** 18n,
            20_000n * 10n ** 18n,
            25n * 10n ** 18n,
            125n * 10n ** 18n,
            false,
          ];
        },
      } as unknown as PublicClient,
    } as BridgeClients;

    const app = createApiApp({
      config,
      clients: mockClients,
      repo,
      getHealth: async () => ({
        ok: true,
        halted: false,
        haltReason: null,
        cursors: { bsc: '100', kron: '10' },
        paused: { bsc: false, kron: false },
        accounting: {
          ok: true,
          snapshot: {
            bscUsdtBalanceWei: '25',
            vaultLockedPrincipalWei: '25',
            vaultCollectedFeesWei: '0',
            kronBridgedSupplyWei: '0',
            kronUsdtTotalSupplyWei: '100',
            pendingMintAmountWei: '0',
            checkedAt: 1,
          },
        },
        relayerBalances: {
          address: SENDER,
          bscWei: '100',
          bscLowGas: false,
          kronWei: '100',
          kronLowGas: false,
        },
        lastTickAt: 1,
      }),
    });

    const badStatus = await app.request('/api/v1/bridge/status?txHash=not-a-hash');
    assert.equal(badStatus.status, 400);

    const notFound = await app.request(`/api/v1/bridge/status?txHash=0x${'ff'.repeat(32)}`);
    assert.equal(notFound.status, 404);

    const okStatus = await app.request(`/api/v1/bridge/status?txHash=${TX_HASH}`);
    assert.equal(okStatus.status, 200);
    const statusBody = (await okStatus.json()) as { status: string; amountWei: string };
    assert.equal(statusBody.status, 'DETECTED');
    assert.equal(statusBody.amountWei, (25n * 10n ** 18n).toString());

    const badHistory = await app.request('/api/v1/bridge/history?address=invalid');
    assert.equal(badHistory.status, 400);

    const okHistory = await app.request(`/api/v1/bridge/history?address=${RECIPIENT}`);
    assert.equal(okHistory.status, 200);
    const historyBody = (await okHistory.json()) as { items: unknown[] };
    assert.equal(historyBody.items.length, 1);

    // Old database rows may contain unfiltered provider errors.
    repo.markRateLimited('bsc_to_kron:1', 'https://example.invalid/PRIVATE_MARKER', 1000);
    for (const query of [`status?txHash=${TX_HASH}`, `history?address=${RECIPIENT}`]) {
      const response = await app.request(`/api/v1/bridge/${query}`);
      assert.equal(response.status, 200);
      assert.doesNotMatch(await response.text(), /PRIVATE_MARKER/);
    }

    const infoRes = await app.request('/api/v1/bridge/info');
    assert.equal(infoRes.status, 200);
    assert.equal(bscMulticalls, 1);
    assert.equal(kronMulticalls, 1);

    const healthRes = await app.request('/healthz');
    assert.equal(healthRes.status, 200);
  } finally {
    db.close();
  }
});
