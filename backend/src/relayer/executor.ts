import {
  BaseError,
  ContractFunctionRevertedError,
  getAddress,
} from 'viem';
import { kronBridgeAbi, kronBridgeVaultAbi } from '../config/abis.ts';
import type { BridgeEnvConfig } from '../config/env.ts';
import type { BridgeClients } from '../chain/clients.ts';
import type { BridgeSigner } from '../chain/signer.ts';
import {
  checkAccountingInvariant,
  verifyDepositAcrossRpcs,
  type AccountingSnapshot,
} from '../chain/verify.ts';
import {
  type BridgeRepository,
  TransferDirection,
  type BridgeTransferRecord,
} from '../db/repository.ts';
import { resolveSettlement, waitForSettlement } from './settlement.ts';

export interface ExecutionContext {
  config: BridgeEnvConfig;
  clients: BridgeClients;
  signer: BridgeSigner;
  repo: BridgeRepository;
  recoveryBlocks: Map<string, bigint>;
  onAccountingViolation: (reason: string, snapshot: AccountingSnapshot) => Promise<void>;
}

function getRevertedCustomErrorName(error: unknown): string | null {
  if (error instanceof BaseError) {
    const revertErr = error.walk((cause) => cause instanceof ContractFunctionRevertedError);
    if (revertErr instanceof ContractFunctionRevertedError) {
      return revertErr.data?.errorName ?? null;
    }
  }
  return null;
}

export async function executePendingTransfers(ctx: ExecutionContext): Promise<boolean> {
  let healthy = true;
  for (const direction of [TransferDirection.BSC_TO_KRON, TransferDirection.KRON_TO_BSC]) {
    const pending = ctx.repo.listPendingForDirection(direction);
    if (pending.length === 0) continue;
    const mint = direction === TransferDirection.BSC_TO_KRON;
    const client = mint ? ctx.clients.kronPublic : ctx.clients.bscPublic;
    const contracts = pending.map(({ sourceNonce }) => ({
      ...(mint
        ? { address: ctx.config.kron.bridgeAddress, abi: kronBridgeAbi, functionName: 'processedDeposits' as const }
        : { address: ctx.config.bsc.vaultAddress, abi: kronBridgeVaultAbi, functionName: 'processedBurns' as const }),
      args: [sourceNonce] as const,
    }));
    const flags = await client.multicall({ allowFailure: true, contracts }).catch(() => []);

    for (const [index, transfer] of pending.entries()) {
      let violation: { reason: string; snapshot: AccountingSnapshot } | undefined;
      try {
        const flag = flags[index];
        if (flag?.status !== 'success') {
          ctx.repo.markRateLimited(transfer.id, 'Processed status unavailable', ctx.config.pollIntervalMs);
          healthy = false;
          continue;
        }
        if (await resolveSettlement(ctx, transfer, client, flag.result)) continue;
        if (mint) {
          const verified = await verifyDepositAcrossRpcs({
            rpcClients: ctx.clients.bscRpcClients,
            vaultAddress: ctx.config.bsc.vaultAddress,
            transfer,
            confirmations: ctx.config.bsc.confirmations,
            useFinalizedTag: ctx.config.useFinalizedTag,
            requireMultiRpc: ctx.config.requireMultiRpc,
          });
          if (!verified.ok) {
            ctx.repo.markRateLimited(transfer.id, verified.reason, ctx.config.pollIntervalMs);
            healthy = false;
            continue;
          }
          ctx.repo.markVerified(transfer.id);
        }

        const accounting = await checkAccountingInvariant({
          bscPublic: ctx.clients.bscPublic,
          kronPublic: ctx.clients.kronPublic,
          bscUsdtAddress: ctx.config.bsc.usdtAddress,
          bscVaultAddress: ctx.config.bsc.vaultAddress,
          kronUsdtAddress: ctx.config.kron.usdtAddress,
          kronBridgeAddress: ctx.config.kron.bridgeAddress,
          ...(mint
            ? { pendingMintAmount: BigInt(transfer.amountWei), minBscBlockNumber: transfer.sourceBlockNumber }
            : { minKronBlockNumber: transfer.sourceBlockNumber }),
        });
        if (!accounting.ok) {
          const reason = accounting.reason ?? 'Accounting invariant violated';
          if (accounting.staleRpc) {
            ctx.repo.markRateLimited(transfer.id, reason, ctx.config.pollIntervalMs);
            healthy = false;
            continue;
          }
          violation = { reason, snapshot: accounting.snapshot };
        } else if (mint) {
          await executeBscToKron(ctx, transfer);
        } else {
          await executeKronToBsc(ctx, transfer);
        }
      } catch (error) {
        if (!handleExecutionError(ctx, transfer, error)) healthy = false;
      }
      // Never turn a reserve violation or a failure to persist it into a per-order retry.
      if (violation) {
        await ctx.onAccountingViolation(violation.reason, violation.snapshot);
        ctx.repo.markFailedAlert(transfer.id, violation.reason);
        return false;
      }
    }
  }
  return healthy;
}

async function executeBscToKron(ctx: ExecutionContext, transfer: BridgeTransferRecord): Promise<void> {
  const amount = BigInt(transfer.amountWei);
  const recipient = getAddress(transfer.recipient);
  const signatures = await ctx.signer.signMint({
    chainId: ctx.config.kron.chainId,
    verifyingContract: ctx.config.kron.bridgeAddress,
    sourceChainId: BigInt(ctx.config.bsc.chainId),
    depositTxHash: transfer.sourceTxHash,
    depositNonce: transfer.sourceNonce,
    recipient,
    amount,
  });

  const { request } = await ctx.clients.kronPublic.simulateContract({
    address: ctx.config.kron.bridgeAddress,
    abi: kronBridgeAbi,
    functionName: 'mint',
    args: [transfer.sourceTxHash, transfer.sourceNonce, recipient, amount, signatures],
    account: ctx.clients.kronWallet.account,
  });
  const hash = await ctx.clients.kronWallet.writeContract(request);
  await waitForSettlement(ctx, transfer, ctx.clients.kronPublic, hash);
}

async function executeKronToBsc(ctx: ExecutionContext, transfer: BridgeTransferRecord): Promise<void> {
  const grossAmount = BigInt(transfer.amountWei);
  const recipient = getAddress(transfer.recipient);
  const signatures = await ctx.signer.signRelease({
    chainId: ctx.config.bsc.chainId,
    verifyingContract: ctx.config.bsc.vaultAddress,
    sourceChainId: BigInt(ctx.config.kron.chainId),
    burnTxHash: transfer.sourceTxHash,
    burnNonce: transfer.sourceNonce,
    recipient,
    grossAmount,
  });

  const { request } = await ctx.clients.bscPublic.simulateContract({
    address: ctx.config.bsc.vaultAddress,
    abi: kronBridgeVaultAbi,
    functionName: 'release',
    args: [transfer.sourceTxHash, transfer.sourceNonce, recipient, grossAmount, signatures],
    account: ctx.clients.bscWallet.account,
  });
  const hash = await ctx.clients.bscWallet.writeContract(request);
  await waitForSettlement(ctx, transfer, ctx.clients.bscPublic, hash);
}

function handleExecutionError(ctx: ExecutionContext, transfer: BridgeTransferRecord, error: unknown): boolean {
  const errName = getRevertedCustomErrorName(error);
  if (errName === 'SingleLimitExceeded' || errName === 'DailyLimitExceeded') {
    ctx.repo.markRateLimited(transfer.id, errName, ctx.config.rateLimitRetryMs);
    return true;
  }
  if (errName === 'BridgePaused' || errName === 'AlreadyProcessed') {
    // A concurrent settlement is reconciled by the next processed lookup.
    ctx.repo.markRateLimited(transfer.id, errName, ctx.config.pollIntervalMs);
    return true;
  }
  ctx.repo.markRateLimited(transfer.id, 'Transfer execution pending retry', ctx.config.pollIntervalMs);
  console.error(`[relayer] transfer ${transfer.id} pending retry`);
  return false;
}
