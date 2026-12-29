import assert from 'node:assert/strict';
import test, { type TestContext } from 'node:test';
import type { PublicClient } from 'viem';
import type { BridgeClients } from '../src/chain/clients.ts';
import type { BridgeSigner } from '../src/chain/signer.ts';
import { parseEnv } from '../src/config/env.ts';
import { BridgeRepository, TransferDirection } from '../src/db/repository.ts';
import { openBridgeDatabase } from '../src/db/sqlite.ts';
import { BridgeEngine } from '../src/relayer/engine.ts';

const address = `0x${'11'.repeat(20)}` as const;
const deposit = `0x${'aa'.repeat(32)}` as const;
const burn = `0x${'bb'.repeat(32)}` as const;
const target = `0x${'cc'.repeat(32)}` as const;
const config = parseEnv({
  BSC_RPC_URLS: 'https://a.example,https://b.example', KRON_RPC_URLS: 'https://kron.example',
  BSC_USDT_ADDRESS: address, BSC_VAULT_ADDRESS: address,
  KRON_USDT_ADDRESS: address, KRON_BRIDGE_ADDRESS: address,
  SIGNER_PRIVATE_KEY: `0x${'33'.repeat(32)}`, USE_FINALIZED_TAG: 'false',
});

function setup(t: TestContext) {
  const db = openBridgeDatabase(':memory:');
  t.after(() => db.close());
  const repo = new BridgeRepository(db);
  const item = { sender: address, recipient: address, sourceBlockNumber: 80n, sourceNonce: 1n, amountWei: 20n };
  const queueBurn = () => repo.recordScannedBatch('kron', 80n, [{
    ...item, sourceChainId: 89600, targetChainId: 56, sourceTxHash: burn, direction: TransferDirection.KRON_TO_BSC,
  }]);
  const queueDeposit = () => repo.recordScannedBatch('bsc', 80n, [{
    ...item, sourceChainId: 56, targetChainId: 89600, sourceTxHash: deposit, direction: TransferDirection.BSC_TO_KRON,
  }]);
  const offline = async () => { throw new Error('PRIVATE_MARKER'); };
  const scan = { getBlockNumber: async () => 100n, getContractEvents: async () => [] };
  const bscPublic = {
    ...scan,
    multicall: async ({ contracts }: { contracts: unknown[] }) => {
      if (contracts.length === 1) return [{ status: 'success', result: false }];
      return contracts.length === 5 ? [false, 100n, 100n, 0n, 0n] : [100n, 100n, 100n, 0n];
    },
    simulateContract: async () => ({ request: {} }),
    waitForTransactionReceipt: async () => ({ status: 'success', transactionHash: deposit, logs: [] }),
  };
  const kronPublic = {
    ...scan,
    multicall: async ({ contracts }: { contracts: unknown[] }) => {
      if (contracts.length === 1) return [{ status: 'success', result: false }];
      return contracts.length === 4 ? [false, 60n, 60n, 0n] : [100n, 60n, 60n];
    },
  };
  let writes = 0;
  const clients = {
    bscPublic, kronPublic, relayerAddress: address,
    bscRpcClients: [scan, scan].map(() => ({ ...scan, getTransactionReceipt: offline })),
    bscWallet: { account: address, writeContract: async () => { writes++; return target; } },
  } as unknown as BridgeClients;
  const signer: BridgeSigner = { addresses: [], signMint: offline, signRelease: async () => [] };
  const engine = new BridgeEngine(config, clients, signer, repo);
  return { repo, engine, clients, queueBurn, queueDeposit, writes: () => writes, offline };
}

test('a deposit RPC error cannot starve a burn or expose provider diagnostics', async (t) => {
  const { repo, engine, queueBurn, queueDeposit, writes } = setup(t);
  queueDeposit();
  queueBurn();
  await engine.runOnce();
  assert.equal(writes(), 1);
  assert.equal(repo.findByTxHash(deposit)?.status, 'RATE_LIMITED');
  assert.doesNotMatch(repo.findByTxHash(deposit)!.errorMessage!, /PRIVATE_MARKER/);
  assert.equal((await engine.getHealthSnapshot()).ok, false);
});

test('a successful replacement without Released cannot complete a withdrawal', async (t) => {
  const { repo, engine, queueBurn, writes } = setup(t);
  queueBurn();
  await engine.runOnce();
  assert.equal(writes(), 1);
  assert.equal(repo.findByTxHash(burn)?.status, 'RATE_LIMITED');
});

test('failed scans keep their cursor, allow pending work and report unhealthy until recovery', async (t) => {
  const { repo, engine, clients, queueBurn, writes, offline } = setup(t);
  const original = clients.bscPublic;
  clients.bscPublic = { ...original, getContractEvents: offline } as PublicClient;
  await engine.runOnce();
  assert.equal((await engine.getHealthSnapshot()).ok, false);
  assert.equal(repo.getCursor('bsc'), null);
  queueBurn();
  await engine.runOnce();
  assert.equal(writes(), 1);
  assert.equal(repo.getCursor('bsc'), null);
  assert.equal(repo.getCursor('kron'), 85n);
  assert.equal((await engine.getHealthSnapshot()).ok, false);
  clients.bscPublic = original;
  await engine.runOnce();
  assert.equal(repo.getCursor('bsc'), 85n);
  assert.equal((await engine.getHealthSnapshot()).ok, true);
});

test('health requires a recent successful poll', async (t) => {
  const { engine } = setup(t);
  assert.equal((await engine.getHealthSnapshot()).ok, false);
  await engine.runOnce();
  const healthy = await engine.getHealthSnapshot();
  assert.equal(healthy.ok, true);
  t.mock.method(Date, 'now', () => healthy.lastTickAt! + 61_000);
  assert.equal((await engine.getHealthSnapshot()).ok, false);
});

test('accounting failure marks transfer FAILED_ALERT without halting engine', async (t) => {
  const { engine, clients, queueBurn, repo, writes } = setup(t);
  queueBurn();
  const originalMulticall = clients.bscPublic.multicall;
  clients.bscPublic.multicall = (async ({ contracts }: { contracts: unknown[] }) => {
    if (contracts.length === 1) return [{ status: 'success', result: false }];
    return contracts.length === 5 ? [false, 0n, 100n, 0n, 0n] : [100n, 0n, 100n, 0n];
  }) as PublicClient['multicall'];
  await engine.runOnce();
  assert.equal(repo.findByTxHash(burn)?.status, 'FAILED_ALERT');
  assert.equal(writes(), 0);
  assert.equal((await engine.getHealthSnapshot()).ok, false);

  // Restoring reserves lets subsequent transfers process without restarting the process.
  clients.bscPublic.multicall = originalMulticall;
  repo.recordScannedBatch('kron', 81n, [{
    sender: address,
    recipient: address,
    sourceBlockNumber: 81n,
    sourceNonce: 2n,
    amountWei: 20n,
    sourceChainId: 89600,
    targetChainId: 56,
    sourceTxHash: deposit,
    direction: TransferDirection.KRON_TO_BSC,
  }]);
  await engine.runOnce();
  assert.equal(writes(), 1);
  assert.equal(repo.findByTxHash(deposit)?.targetTxHash, target);
});

test('one failed processed lookup skips only that transfer, never treating it as unpaid', async (t) => {
  const { repo, engine, clients, queueBurn, writes } = setup(t);
  queueBurn();
  const first = repo.findByTxHash(burn)!;
  repo.recordScannedBatch('kron', 81n, [{
    ...first, sourceNonce: 2n, sourceBlockNumber: 81n, sourceTxHash: deposit, amountWei: 20n,
  }]);
  clients.bscPublic.multicall = (async ({ contracts }: { contracts: unknown[] }) =>
    contracts.length === 2
      ? [{ status: 'failure', error: new Error('PRIVATE_MARKER') }, { status: 'success', result: false }]
      : [100n, 100n, 100n, 0n]) as PublicClient['multicall'];
  await engine.runOnce();
  assert.equal(writes(), 1);
  assert.equal(repo.findByTxHash(burn)?.targetTxHash, null);
  assert.equal(repo.findByTxHash(burn)?.status, 'RATE_LIMITED');
  assert.equal(repo.findByTxHash(deposit)?.targetTxHash, target);
});

test('provider errors during execution never reach the database or logs', async (t) => {
  const { repo, engine, clients, queueBurn, offline } = setup(t);
  const messages: string[] = [];
  t.mock.method(console, 'error', (...args: unknown[]) => messages.push(args.join(' ')));
  clients.bscPublic.simulateContract = offline;
  queueBurn();
  await engine.runOnce();
  assert.equal(repo.findByTxHash(burn)?.status, 'RATE_LIMITED');
  assert.doesNotMatch(repo.findByTxHash(burn)!.errorMessage!, /PRIVATE_MARKER/);
  assert.doesNotMatch(messages.join(' '), /PRIVATE_MARKER/);
});
