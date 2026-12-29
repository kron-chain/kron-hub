import { Hono } from 'hono';
import { cors } from 'hono/cors';
import { kronBridgeAbi, kronBridgeVaultAbi, kronUsdtAbi } from '../config/abis.ts';
import type { BridgeEnvConfig } from '../config/env.ts';
import type { BridgeClients } from '../chain/clients.ts';
import type { BridgeRepository, BridgeTransferRecord } from '../db/repository.ts';
import type { EngineHealthSnapshot } from '../relayer/engine.ts';
import { historyQuerySchema, statusQuerySchema } from './schemas.ts';

export interface BridgeInfoResponse {
  bsc: {
    chainId: number;
    usdtAddress: string;
    vaultAddress: string;
    minDepositWei: string;
    withdrawFeeWei: string;
    maxSingleReleaseWei: string;
    dailyReleaseLimitWei: string;
    remainingDailyReleaseWei: string;
    paused: boolean;
  };
  kron: {
    chainId: number;
    usdtAddress: string;
    bridgeAddress: string;
    minBurnWei: string;
    gasDropWei: string;
    minGasDropDepositWei: string;
    maxSingleMintWei: string;
    dailyMintLimitWei: string;
    remainingDailyMintWei: string;
    bridgedSupplyWei: string;
    totalSupplyWei: string;
    paused: boolean;
  };
  cachedAt: number;
}

export interface ApiDependencies {
  config: BridgeEnvConfig;
  clients: BridgeClients;
  repo: BridgeRepository;
  getHealth: () => Promise<EngineHealthSnapshot>;
  infoCacheTtlMs?: number;
}

function serializeTransfer(row: BridgeTransferRecord) {
  return {
    id: row.id,
    direction: row.direction,
    sourceChainId: row.sourceChainId,
    targetChainId: row.targetChainId,
    sourceNonce: row.sourceNonce.toString(),
    sourceTxHash: row.sourceTxHash,
    sourceBlockNumber: row.sourceBlockNumber.toString(),
    sender: row.sender,
    recipient: row.recipient,
    amountWei: row.amountWei,
    feeWei: row.feeWei,
    netAmountWei: row.netAmountWei,
    gasDroppedWei: row.gasDroppedWei,
    status: row.status,
    targetTxHash: row.targetTxHash,
    // Older databases can contain full provider errors, including authenticated RPC URLs.
    errorMessage: row.errorMessage === null ? null : row.status === 'FAILED_ALERT'
      ? 'Transfer requires manual review'
      : 'Transfer pending retry',
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
  };
}

export function createApiApp(deps: ApiDependencies): Hono {
  const app = new Hono();
  const infoTtlMs = deps.infoCacheTtlMs ?? 5_000;
  let cachedInfo: BridgeInfoResponse | null = null;

  app.use('*', cors());

  app.onError((_error, c) => {
    console.error('[api] unhandled error');
    return c.json({ error: 'Internal server error' }, 500);
  });

  app.get('/healthz', async (c) => {
    try {
      const health = await deps.getHealth();
      return c.json(health, health.ok ? 200 : 503);
    } catch {
      return c.json({ ok: false, error: 'Health data unavailable' }, 503);
    }
  });

  app.get('/api/v1/bridge/info', async (c) => {
    const now = Date.now();
    if (cachedInfo && now - cachedInfo.cachedAt < infoTtlMs) {
      return c.json(cachedInfo);
    }

    // Batch 6 BSC views and 9 KRON views into 1 Multicall3 request per chain.
    const [
      [minDeposit, withdrawFee, bscMaxSingle, bscDailyLimit, bscRemainingDaily, bscPaused],
      [
        minBurn,
        gasDrop,
        minGasDropDeposit,
        kronMaxSingle,
        kronDailyLimit,
        kronRemainingDaily,
        kronBridgedSupply,
        kronTotalSupply,
        kronPaused,
      ],
    ] = await Promise.all([
      deps.clients.bscPublic.multicall({
        allowFailure: false,
        contracts: [
          {
            address: deps.config.bsc.vaultAddress,
            abi: kronBridgeVaultAbi,
            functionName: 'minDepositAmount',
          },
          {
            address: deps.config.bsc.vaultAddress,
            abi: kronBridgeVaultAbi,
            functionName: 'withdrawFee',
          },
          {
            address: deps.config.bsc.vaultAddress,
            abi: kronBridgeVaultAbi,
            functionName: 'maxSingleAmount',
          },
          {
            address: deps.config.bsc.vaultAddress,
            abi: kronBridgeVaultAbi,
            functionName: 'dailyLimit',
          },
          {
            address: deps.config.bsc.vaultAddress,
            abi: kronBridgeVaultAbi,
            functionName: 'remainingDailyLimit',
          },
          {
            address: deps.config.bsc.vaultAddress,
            abi: kronBridgeVaultAbi,
            functionName: 'paused',
          },
        ],
      }),
      deps.clients.kronPublic.multicall({
        allowFailure: false,
        contracts: [
          {
            address: deps.config.kron.bridgeAddress,
            abi: kronBridgeAbi,
            functionName: 'minBurnAmount',
          },
          {
            address: deps.config.kron.bridgeAddress,
            abi: kronBridgeAbi,
            functionName: 'gasDropAmount',
          },
          {
            address: deps.config.kron.bridgeAddress,
            abi: kronBridgeAbi,
            functionName: 'minGasDropDeposit',
          },
          {
            address: deps.config.kron.bridgeAddress,
            abi: kronBridgeAbi,
            functionName: 'maxSingleAmount',
          },
          {
            address: deps.config.kron.bridgeAddress,
            abi: kronBridgeAbi,
            functionName: 'dailyLimit',
          },
          {
            address: deps.config.kron.bridgeAddress,
            abi: kronBridgeAbi,
            functionName: 'remainingDailyLimit',
          },
          {
            address: deps.config.kron.usdtAddress,
            abi: kronUsdtAbi,
            functionName: 'minterMinted',
            args: [deps.config.kron.bridgeAddress],
          },
          {
            address: deps.config.kron.usdtAddress,
            abi: kronUsdtAbi,
            functionName: 'totalSupply',
          },
          {
            address: deps.config.kron.bridgeAddress,
            abi: kronBridgeAbi,
            functionName: 'paused',
          },
        ],
      }),
    ]);

    cachedInfo = {
      bsc: {
        chainId: deps.config.bsc.chainId,
        usdtAddress: deps.config.bsc.usdtAddress,
        vaultAddress: deps.config.bsc.vaultAddress,
        minDepositWei: minDeposit.toString(),
        withdrawFeeWei: withdrawFee.toString(),
        maxSingleReleaseWei: bscMaxSingle.toString(),
        dailyReleaseLimitWei: bscDailyLimit.toString(),
        remainingDailyReleaseWei: bscRemainingDaily.toString(),
        paused: bscPaused,
      },
      kron: {
        chainId: deps.config.kron.chainId,
        usdtAddress: deps.config.kron.usdtAddress,
        bridgeAddress: deps.config.kron.bridgeAddress,
        minBurnWei: minBurn.toString(),
        gasDropWei: gasDrop.toString(),
        minGasDropDepositWei: minGasDropDeposit.toString(),
        maxSingleMintWei: kronMaxSingle.toString(),
        dailyMintLimitWei: kronDailyLimit.toString(),
        remainingDailyMintWei: kronRemainingDaily.toString(),
        bridgedSupplyWei: kronBridgedSupply.toString(),
        totalSupplyWei: kronTotalSupply.toString(),
        paused: kronPaused,
      },
      cachedAt: now,
    };

    return c.json(cachedInfo);
  });

  app.get('/api/v1/bridge/status', (c) => {
    const parsed = statusQuerySchema.safeParse({ txHash: c.req.query('txHash') });
    if (!parsed.success) {
      return c.json({ error: parsed.error.issues[0]?.message ?? 'Invalid query parameters' }, 400);
    }

    const row = deps.repo.findByTxHash(parsed.data.txHash);
    if (!row) {
      return c.json({ error: 'Bridge transfer not found' }, 404);
    }
    return c.json(serializeTransfer(row));
  });

  app.get('/api/v1/bridge/history', (c) => {
    const parsed = historyQuerySchema.safeParse({
      address: c.req.query('address'),
      limit: c.req.query('limit'),
      offset: c.req.query('offset'),
    });
    if (!parsed.success) {
      return c.json({ error: parsed.error.issues[0]?.message ?? 'Invalid query parameters' }, 400);
    }

    const items = deps.repo.listByAddress(parsed.data.address, parsed.data.limit, parsed.data.offset);
    return c.json({
      address: parsed.data.address.toLowerCase(),
      limit: parsed.data.limit,
      offset: parsed.data.offset,
      items: items.map(serializeTransfer),
    });
  });

  return app;
}
