import assert from 'node:assert/strict';
import { spawn, type ChildProcess } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { createServer } from 'node:net';
import { resolve } from 'node:path';
import test from 'node:test';
import {
  createPublicClient,
  createWalletClient,
  http,
  parseEther,
  type Address,
  type Hex,
} from 'viem';
import { privateKeyToAccount } from 'viem/accounts';
import { createApiApp } from '../src/api/server.ts';
import { createBridgeClients } from '../src/chain/clients.ts';
import { createBridgeSigner } from '../src/chain/signer.ts';
import { kronBridgeAbi, kronBridgeVaultAbi, kronUsdtAbi } from '../src/config/abis.ts';
import { buildBscChain, buildKronChain } from '../src/config/chains.ts';
import { parseEnv } from '../src/config/env.ts';
import { BridgeRepository } from '../src/db/repository.ts';
import { openBridgeDatabase } from '../src/db/sqlite.ts';
import { BridgeEngine } from '../src/relayer/engine.ts';
import { MULTICALL3_ADDRESS, MULTICALL3_RUNTIME_BYTECODE } from './fixtures/multicall3.ts';

const ANVIL_BIN = process.env.ANVIL_BIN || `${process.env.HOME}/.foundry/bin/anvil`;
const OUT_DIR = resolve(import.meta.dirname, '../../contracts/out');

// Anvil deterministic test accounts (never use on real networks).
const ADMIN_PK = '0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80' as Hex;
const SIGNER_PK = '0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d' as Hex;
const USER_PK = '0x5de4111afa1a4b94908f83103eb1f1706367c2e68ca870fc3fb9a804cdab365a' as Hex;
const ZERO_GAS_USER_PK = '0x7c852118294e51e653712a81e05800f419141751be58f605c371e15141b007a6' as Hex;

interface FoundryArtifact {
  abi: readonly unknown[];
  bytecode: { object: Hex };
}

function loadArtifact(relativePath: string): FoundryArtifact {
  return JSON.parse(readFileSync(resolve(OUT_DIR, relativePath), 'utf8')) as FoundryArtifact;
}

async function getFreePort(): Promise<number> {
  return new Promise((resolvePort, reject) => {
    const server = createServer();
    server.listen(0, '127.0.0.1', () => {
      const addr = server.address();
      if (!addr || typeof addr === 'string') {
        server.close();
        reject(new Error('Unable to allocate port'));
        return;
      }
      const { port } = addr;
      server.close(() => resolvePort(port));
    });
    server.on('error', reject);
  });
}

async function waitForRpc(url: string): Promise<void> {
  for (let i = 0; i < 40; i += 1) {
    try {
      const res = await fetch(url, {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'eth_chainId', params: [] }),
      });
      if (res.ok) return;
    } catch {
      // retry until anvil binds
    }
    await new Promise((r) => setTimeout(r, 100));
  }
  throw new Error(`Timed out waiting for anvil at ${url}`);
}

async function startAnvil(chainId: number): Promise<{ proc: ChildProcess; url: string }> {
  const port = await getFreePort();
  const proc = spawn(
    ANVIL_BIN,
    ['--host', '127.0.0.1', '--port', String(port), '--chain-id', String(chainId), '--silent'],
    { stdio: 'ignore' },
  );
  const url = `http://127.0.0.1:${port}`;
  await waitForRpc(url);
  return { proc, url };
}

test('end-to-end BSC <-> KRON USDT bridge with first-time KRON gas drop and withdrawal fee', async (t) => {
  const bscAnvil = await startAnvil(97);
  const kronAnvil = await startAnvil(89601);
  const db = openBridgeDatabase(':memory:');

  t.after(() => {
    db.close();
    bscAnvil.proc.kill('SIGTERM');
    kronAnvil.proc.kill('SIGTERM');
  });

  const adminAccount = privateKeyToAccount(ADMIN_PK);
  const signerAccount = privateKeyToAccount(SIGNER_PK);
  const bscUserAccount = privateKeyToAccount(USER_PK);
  const zeroGasUser = privateKeyToAccount(ZERO_GAS_USER_PK);

  const bscChain = buildBscChain(97, bscAnvil.url);
  const kronChain = buildKronChain(89601, kronAnvil.url);

  const bscPublic = createPublicClient({ chain: bscChain, transport: http(bscAnvil.url) });
  const kronPublic = createPublicClient({ chain: kronChain, transport: http(kronAnvil.url) });
  const bscAdmin = createWalletClient({ account: adminAccount, chain: bscChain, transport: http(bscAnvil.url) });
  const kronAdmin = createWalletClient({ account: adminAccount, chain: kronChain, transport: http(kronAnvil.url) });

  // Predeploy canonical Multicall3 on both Anvil instances (matches KRON genesis and BSC).
  await Promise.all([
    fetch(bscAnvil.url, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({
        jsonrpc: '2.0',
        id: 1,
        method: 'anvil_setCode',
        params: [MULTICALL3_ADDRESS, MULTICALL3_RUNTIME_BYTECODE],
      }),
    }),
    fetch(kronAnvil.url, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({
        jsonrpc: '2.0',
        id: 1,
        method: 'anvil_setCode',
        params: [MULTICALL3_ADDRESS, MULTICALL3_RUNTIME_BYTECODE],
      }),
    }),
  ]);

  // Drain zeroGasUser on KRON so we prove first-time gas drop enables burning back to BSC.
  await fetch(kronAnvil.url, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({
      jsonrpc: '2.0',
      id: 1,
      method: 'anvil_setBalance',
      params: [zeroGasUser.address, '0x0'],
    }),
  });
  assert.equal(await kronPublic.getBalance({ address: zeroGasUser.address }), 0n);

  const mockUsdtArtifact = loadArtifact('MockTokens.sol/MockERC20.json');
  const vaultArtifact = loadArtifact('KronBridgeVault.sol/KronBridgeVault.json');
  const kronUsdtArtifact = loadArtifact('KronUSDT.sol/KronUSDT.json');
  const kronBridgeArtifact = loadArtifact('KronBridge.sol/KronBridge.json');

  const deployContract = async (
    wallet: typeof bscAdmin,
    pub: typeof bscPublic,
    artifact: FoundryArtifact,
    args: readonly unknown[],
  ): Promise<Address> => {
    const hash = await wallet.deployContract({
      abi: artifact.abi,
      bytecode: artifact.bytecode.object,
      args,
    });
    const receipt = await pub.waitForTransactionReceipt({ hash });
    assert.ok(receipt.contractAddress);
    return receipt.contractAddress;
  };

  const securityConfig = {
    admin: adminAccount.address,
    pauser: adminAccount.address,
    signers: [signerAccount.address],
    threshold: 1n,
    maxSingleAmount: parseEther('5000'),
    dailyLimit: parseEther('20000'),
  };

  const bscUsdtAddress = await deployContract(bscAdmin, bscPublic, mockUsdtArtifact, ['Tether USD', 'USDT']);
  const bscVaultAddress = await deployContract(bscAdmin, bscPublic, vaultArtifact, [
    bscUsdtAddress,
    89601n,
    securityConfig,
    parseEther('5'),
    parseEther('1'),
  ]);

  const kronUsdtAddress = await deployContract(kronAdmin, kronPublic, kronUsdtArtifact, [adminAccount.address]);
  const kronBridgeAddress = await deployContract(kronAdmin, kronPublic, kronBridgeArtifact, [
    kronUsdtAddress,
    97n,
    securityConfig,
    parseEther('10'),
    parseEther('0.02'),
    parseEther('10'),
  ]);

  // Configure KronBridge as active minter (canBurnFrom=true, uncapped) and fund KronBridge with 1 KRON for gas drops.
  const setMinterHash = await kronAdmin.writeContract({
    address: kronUsdtAddress,
    abi: kronUsdtAbi,
    functionName: 'setMinter',
    args: [kronBridgeAddress, true, true, (1n << 256n) - 1n],
  });
  await kronPublic.waitForTransactionReceipt({ hash: setMinterHash });

  const fundGasHash = await kronAdmin.sendTransaction({
    to: kronBridgeAddress,
    value: parseEther('1'),
  });
  await kronPublic.waitForTransactionReceipt({ hash: fundGasHash });

  // Mint 100 mock BSC USDT to bscUserAccount and approve vault.
  const mintBscUsdtHash = await bscAdmin.writeContract({
    address: bscUsdtAddress,
    abi: mockUsdtArtifact.abi,
    functionName: 'mint',
    args: [bscUserAccount.address, parseEther('100')],
  });
  await bscPublic.waitForTransactionReceipt({ hash: mintBscUsdtHash });

  const bscUserWallet = createWalletClient({
    account: bscUserAccount,
    chain: bscChain,
    transport: http(bscAnvil.url),
  });
  const approveHash = await bscUserWallet.writeContract({
    address: bscUsdtAddress,
    abi: mockUsdtArtifact.abi,
    functionName: 'approve',
    args: [bscVaultAddress, parseEther('100')],
  });
  await bscPublic.waitForTransactionReceipt({ hash: approveHash });

  // Both host aliases point at one local chain. Independent failures are covered by the verifier tests.
  const config = parseEnv({
    BSC_CHAIN_ID: '97',
    BSC_RPC_URLS: `${bscAnvil.url},${bscAnvil.url.replace('127.0.0.1', 'localhost')}`,
    BSC_USDT_ADDRESS: bscUsdtAddress,
    BSC_VAULT_ADDRESS: bscVaultAddress,
    BSC_START_BLOCK: '0',
    BSC_CONFIRMATIONS: '0',
    KRON_CHAIN_ID: '89601',
    KRON_RPC_URLS: kronAnvil.url,
    KRON_USDT_ADDRESS: kronUsdtAddress,
    KRON_BRIDGE_ADDRESS: kronBridgeAddress,
    KRON_START_BLOCK: '0',
    KRON_CONFIRMATIONS: '0',
    SIGNER_PRIVATE_KEY: SIGNER_PK,
    USE_FINALIZED_TAG: 'false',
    REQUIRE_MULTI_RPC: 'true',
  });

  const repo = new BridgeRepository(db);
  const clients = createBridgeClients(config);
  const signer = createBridgeSigner(config.signerPrivateKeys);
  const engine = new BridgeEngine(config, clients, signer, repo);
  const app = createApiApp({
    config,
    clients,
    repo,
    getHealth: () => engine.getHealthSnapshot(),
  });

  assert.equal((await app.request('/healthz')).status, 503);

  // 1) Deposit 50 USDT on BSC targeting zeroGasUser (who has 0 KRON on KRON chain).
  const depositHash = await bscUserWallet.writeContract({
    address: bscVaultAddress,
    abi: kronBridgeVaultAbi,
    functionName: 'deposit',
    args: [parseEther('50'), zeroGasUser.address],
  });
  await bscPublic.waitForTransactionReceipt({ hash: depositHash });

  await engine.runOnce();

  assert.equal(
    await kronPublic.readContract({
      address: kronUsdtAddress,
      abi: kronUsdtAbi,
      functionName: 'balanceOf',
      args: [zeroGasUser.address],
    }),
    parseEther('50'),
  );
  assert.equal(await kronPublic.getBalance({ address: zeroGasUser.address }), parseEther('0.02'));

  const depositStatusRes = await app.request(`/api/v1/bridge/status?txHash=${depositHash}`);
  assert.equal(depositStatusRes.status, 200);
  const depositStatus = (await depositStatusRes.json()) as {
    status: string;
    targetTxHash: string | null;
    gasDroppedWei: string;
  };
  assert.equal(depositStatus.status, 'COMPLETED');
  assert.ok(depositStatus.targetTxHash);
  assert.equal(depositStatus.gasDroppedWei, parseEther('0.02').toString());

  // 2) zeroGasUser uses the dropped KRON gas to burn 20 KronUSDT directly (no approve needed).
  const kronZeroGasWallet = createWalletClient({
    account: zeroGasUser,
    chain: kronChain,
    transport: http(kronAnvil.url),
  });
  const burnHash = await kronZeroGasWallet.writeContract({
    address: kronBridgeAddress,
    abi: kronBridgeAbi,
    functionName: 'burn',
    args: [parseEther('20'), zeroGasUser.address],
  });
  await kronPublic.waitForTransactionReceipt({ hash: burnHash });

  await engine.runOnce();

  const burnStatusRes = await app.request(`/api/v1/bridge/status?txHash=${burnHash}`);
  assert.equal(burnStatusRes.status, 200);
  const burnStatus = (await burnStatusRes.json()) as {
    status: string;
    targetTxHash: string | null;
    feeWei: string;
    netAmountWei: string;
    errorMessage: string | null;
  };
  assert.equal(burnStatus.status, 'COMPLETED', `burn transfer not completed: ${JSON.stringify(burnStatus)}`);
  assert.ok(burnStatus.targetTxHash);
  assert.equal(burnStatus.feeWei, parseEther('1').toString());
  assert.equal(burnStatus.netAmountWei, parseEther('19').toString());

  // Verify 19 USDT released (1 USDT fee retained in collectedFees) and accounting invariant holds.
  assert.equal(
    await bscPublic.readContract({
      address: bscUsdtAddress,
      abi: mockUsdtArtifact.abi,
      functionName: 'balanceOf',
      args: [zeroGasUser.address],
    }),
    parseEther('19'),
  );
  assert.equal(
    await bscPublic.readContract({
      address: bscVaultAddress,
      abi: kronBridgeVaultAbi,
      functionName: 'lockedPrincipal',
    }),
    parseEther('30'),
  );
  assert.equal(
    await bscPublic.readContract({
      address: bscVaultAddress,
      abi: kronBridgeVaultAbi,
      functionName: 'collectedFees',
    }),
    parseEther('1'),
  );
  assert.equal(
    await kronPublic.readContract({
      address: kronUsdtAddress,
      abi: kronUsdtAbi,
      functionName: 'totalSupply',
    }),
    parseEther('30'),
  );

  // Simulate a restart after the target transaction mined but before the final SQLite update.
  const recovery = new BridgeRepository(openBridgeDatabase(':memory:'));
  t.after(() => recovery.db.close());
  for (const [chain, tx] of [['bsc', depositHash], ['kron', burnHash]] as const) {
    const row = repo.findByTxHash(tx)!;
    recovery.recordScannedBatch(chain, row.sourceBlockNumber, [{ ...row, amountWei: BigInt(row.amountWei) }]);
    // Also cover interruption before the mint transaction hash was saved.
    if (chain === 'kron') recovery.markSubmitted(row.id, row.targetTxHash!);
  }
  await new BridgeEngine(config, clients, signer, recovery).runOnce();
  for (const tx of [depositHash, burnHash]) {
    const expected = repo.findByTxHash(tx)!;
    const actual = recovery.findByTxHash(tx)!;
    assert.equal(actual.status, 'COMPLETED');
    assert.equal(actual.targetTxHash, expected.targetTxHash);
    assert.equal(actual.feeWei, expected.feeWei);
    assert.equal(actual.netAmountWei, expected.netAmountWei);
    assert.equal(actual.gasDroppedWei, expected.gasDroppedWei);
  }

  // A saved hash from another successful transaction cannot stand in for the actual release.
  const savedBurn = recovery.findByTxHash(burnHash)!;
  recovery.markSubmitted(savedBurn.id, approveHash);
  await new BridgeEngine(config, clients, signer, recovery).runOnce();
  const reconciled = recovery.findByTxHash(burnHash)!;
  assert.equal(reconciled.status, 'COMPLETED');
  assert.equal(reconciled.targetTxHash, burnStatus.targetTxHash);
  assert.equal(reconciled.netAmountWei, parseEther('19').toString());

  const historyRes = await app.request(`/api/v1/bridge/history?address=${zeroGasUser.address}`);
  assert.equal(historyRes.status, 200);
  const history = (await historyRes.json()) as { items: Array<{ direction: string; status: string }> };
  assert.equal(history.items.length, 2);
  assert.ok(history.items.every((item) => item.status === 'COMPLETED'));

  const infoRes = await app.request('/api/v1/bridge/info');
  assert.equal(infoRes.status, 200);
  const info = (await infoRes.json()) as {
    bsc: { withdrawFeeWei: string; paused: boolean };
    kron: { gasDropWei: string; bridgedSupplyWei: string; totalSupplyWei: string; paused: boolean };
  };
  assert.equal(info.bsc.withdrawFeeWei, parseEther('1').toString());
  assert.equal(info.bsc.paused, false);
  assert.equal(info.kron.gasDropWei, parseEther('0.02').toString());
  assert.equal(info.kron.bridgedSupplyWei, parseEther('30').toString());
  assert.equal(info.kron.totalSupplyWei, parseEther('30').toString());
  assert.equal(info.kron.paused, false);

  // 3) Authorize a local collateral minter on KRON and mint 200 USDT locally; bridge invariant must stay healthy.
  const enableCollateralHash = await kronAdmin.writeContract({
    address: kronUsdtAddress,
    abi: kronUsdtAbi,
    functionName: 'setMinter',
    args: [adminAccount.address, true, false, parseEther('1000')],
  });
  await kronPublic.waitForTransactionReceipt({ hash: enableCollateralHash });

  const localMintHash = await kronAdmin.writeContract({
    address: kronUsdtAddress,
    abi: kronUsdtAbi,
    functionName: 'mint',
    args: [zeroGasUser.address, parseEther('200')],
  });
  await kronPublic.waitForTransactionReceipt({ hash: localMintHash });

  const healthRes = await app.request('/healthz');
  assert.equal(healthRes.status, 200);
  const health = (await healthRes.json()) as {
    ok: boolean;
    accounting: {
      ok: boolean;
      snapshot: {
        vaultLockedPrincipalWei: string;
        kronBridgedSupplyWei: string;
        kronUsdtTotalSupplyWei: string;
      };
    };
  };
  assert.equal(health.ok, true);
  assert.equal(health.accounting.ok, true);
  assert.equal(health.accounting.snapshot.vaultLockedPrincipalWei, parseEther('30').toString());
  assert.equal(health.accounting.snapshot.kronBridgedSupplyWei, parseEther('30').toString());
  assert.equal(health.accounting.snapshot.kronUsdtTotalSupplyWei, parseEther('230').toString());

  // 4) Subsequent BSC deposit of 10 USDT still processes smoothly alongside local collateral-minted supply.
  const secondDepositHash = await bscUserWallet.writeContract({
    address: bscVaultAddress,
    abi: kronBridgeVaultAbi,
    functionName: 'deposit',
    args: [parseEther('10'), zeroGasUser.address],
  });
  await bscPublic.waitForTransactionReceipt({ hash: secondDepositHash });

  await engine.runOnce();
  assert.equal(
    await kronPublic.readContract({
      address: kronUsdtAddress,
      abi: kronUsdtAbi,
      functionName: 'minterMinted',
      args: [kronBridgeAddress],
    }),
    parseEther('40'),
  );
  assert.equal(
    await kronPublic.readContract({
      address: kronUsdtAddress,
      abi: kronUsdtAbi,
      functionName: 'totalSupply',
    }),
    parseEther('240'),
  );
});
