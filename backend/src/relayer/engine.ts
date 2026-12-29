import {
  erc20BalanceAbi,
  kronBridgeAbi,
  kronBridgeVaultAbi,
  kronUsdtAbi,
  multicall3Abi,
} from '../config/abis.ts';
import { MULTICALL3_ADDRESS } from '../config/chains.ts';
import type { BridgeEnvConfig } from '../config/env.ts';
import type { BridgeClients } from '../chain/clients.ts';
import type { BridgeSigner } from '../chain/signer.ts';
import { evaluateAccountingSnapshot, type AccountingSnapshot } from '../chain/verify.ts';
import type { BridgeRepository } from '../db/repository.ts';
import { executePendingTransfers } from './executor.ts';
import { scanBothChains } from './scanner.ts';

export interface EngineHealthSnapshot {
  ok: boolean;
  cursors: {
    bsc: string | null;
    kron: string | null;
  };
  paused: {
    bsc: boolean;
    kron: boolean;
  };
  accounting: {
    ok: boolean;
    reason?: string;
    snapshot: AccountingSnapshot;
  };
  relayerBalances: {
    address: string;
    bscWei: string;
    bscLowGas: boolean;
    kronWei: string;
    kronLowGas: boolean;
  };
  lastTickAt: number | null;
}

export class BridgeEngine {
  readonly config: BridgeEnvConfig;
  readonly clients: BridgeClients;
  readonly signer: BridgeSigner;
  readonly repo: BridgeRepository;

  private readonly recoveryBlocks = new Map<string, bigint>();
  private timer: NodeJS.Timeout | null = null;
  private isTickRunning = false;
  private lastTickOk = false;
  private lastTickAt: number | null = null;

  constructor(
    config: BridgeEnvConfig,
    clients: BridgeClients,
    signer: BridgeSigner,
    repo: BridgeRepository,
  ) {
    this.config = config;
    this.clients = clients;
    this.signer = signer;
    this.repo = repo;
  }

  start(): void {
    if (this.timer) return;
    void this.runOnce();
    this.timer = setInterval(() => {
      void this.runOnce();
    }, this.config.pollIntervalMs);
  }

  stop(): void {
    if (this.timer) {
      clearInterval(this.timer);
      this.timer = null;
    }
  }

  async runOnce(): Promise<void> {
    if (this.isTickRunning) return;
    this.isTickRunning = true;
    try {
      const scanned = await scanBothChains(this.config, this.clients, this.repo);
      const executed = await executePendingTransfers({
        config: this.config,
        clients: this.clients,
        signer: this.signer,
        repo: this.repo,
        recoveryBlocks: this.recoveryBlocks,
      });
      this.lastTickOk = scanned && executed;
      if (this.lastTickOk) this.lastTickAt = Date.now();
    } catch {
      this.lastTickOk = false;
      console.error('[relayer] tick failed');
    } finally {
      this.isTickRunning = false;
    }
  }

  async getHealthSnapshot(): Promise<EngineHealthSnapshot> {
    // Collapse all health, accounting, and relayer gas balance reads into 1 Multicall3 per chain.
    const [
      [bscPaused, bscUsdtBalance, lockedPrincipal, collectedFees, bscBalance],
      [kronPaused, kronBridgedSupply, kronTotalSupply, kronBalance],
    ] = await Promise.all([
      this.clients.bscPublic.multicall({
        allowFailure: false,
        contracts: [
          {
            address: this.config.bsc.vaultAddress,
            abi: kronBridgeVaultAbi,
            functionName: 'paused',
          },
          {
            address: this.config.bsc.usdtAddress,
            abi: erc20BalanceAbi,
            functionName: 'balanceOf',
            args: [this.config.bsc.vaultAddress],
          },
          {
            address: this.config.bsc.vaultAddress,
            abi: kronBridgeVaultAbi,
            functionName: 'lockedPrincipal',
          },
          {
            address: this.config.bsc.vaultAddress,
            abi: kronBridgeVaultAbi,
            functionName: 'collectedFees',
          },
          {
            address: MULTICALL3_ADDRESS,
            abi: multicall3Abi,
            functionName: 'getEthBalance',
            args: [this.clients.relayerAddress],
          },
        ],
      }),
      this.clients.kronPublic.multicall({
        allowFailure: false,
        contracts: [
          {
            address: this.config.kron.bridgeAddress,
            abi: kronBridgeAbi,
            functionName: 'paused',
          },
          {
            address: this.config.kron.usdtAddress,
            abi: kronUsdtAbi,
            functionName: 'minterMinted',
            args: [this.config.kron.bridgeAddress],
          },
          {
            address: this.config.kron.usdtAddress,
            abi: kronUsdtAbi,
            functionName: 'totalSupply',
          },
          {
            address: MULTICALL3_ADDRESS,
            abi: multicall3Abi,
            functionName: 'getEthBalance',
            args: [this.clients.relayerAddress],
          },
        ],
      }),
    ]);

    const accounting = evaluateAccountingSnapshot({
      bscUsdtBalance,
      lockedPrincipal,
      collectedFees,
      kronBridgedSupply,
      kronTotalSupply,
    });
    const bscCursor = this.repo.getCursor('bsc');
    const kronCursor = this.repo.getCursor('kron');

    const maxAgeMs = Math.max(60_000, 3 * this.config.pollIntervalMs);
    const recent = this.lastTickAt !== null && Date.now() - this.lastTickAt < maxAgeMs;
    return {
      ok: this.lastTickOk && recent && accounting.ok,
      cursors: {
        bsc: bscCursor !== null ? bscCursor.toString() : null,
        kron: kronCursor !== null ? kronCursor.toString() : null,
      },
      paused: {
        bsc: bscPaused,
        kron: kronPaused,
      },
      accounting,
      relayerBalances: {
        address: this.clients.relayerAddress,
        bscWei: bscBalance.toString(),
        bscLowGas: bscBalance < this.config.minBscGasBalanceWei,
        kronWei: kronBalance.toString(),
        kronLowGas: kronBalance < this.config.minKronGasBalanceWei,
      },
      lastTickAt: this.lastTickAt,
    };
  }
}
