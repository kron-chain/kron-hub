import { parseEventLogs, type Address, type PublicClient } from 'viem';
import { erc20BalanceAbi, kronBridgeVaultAbi, kronUsdtAbi, multicall3Abi } from '../config/abis.ts';
import { MULTICALL3_ADDRESS } from '../config/chains.ts';
import type { BridgeTransferRecord } from '../db/repository.ts';

export interface AccountingSnapshot {
  bscUsdtBalanceWei: string;
  vaultLockedPrincipalWei: string;
  vaultCollectedFeesWei: string;
  kronBridgedSupplyWei: string;
  kronUsdtTotalSupplyWei: string;
  pendingMintAmountWei: string;
  bscBlockNumber?: string;
  kronBlockNumber?: string;
  checkedAt: number;
}

export interface AccountingCheckResult {
  ok: boolean;
  staleRpc?: boolean;
  reason?: string;
  snapshot: AccountingSnapshot;
}

export type DepositVerifyResult = { ok: true } | { ok: false; reason: string };

export async function getSafeBlockNumber(
  client: PublicClient,
  confirmations: bigint,
  useFinalizedTag: boolean,
): Promise<bigint> {
  const latest = await client.getBlockNumber({ cacheTime: 0 });
  const confirmedByCount = latest > confirmations ? latest - confirmations : 0n;
  if (!useFinalizedTag) return confirmedByCount;

  const finalized = await client.getBlock({ blockTag: 'finalized' });
  return finalized.number < confirmedByCount ? finalized.number : confirmedByCount;
}

export async function verifyDepositAcrossRpcs(params: {
  rpcClients: readonly PublicClient[];
  vaultAddress: Address;
  transfer: BridgeTransferRecord;
  confirmations: bigint;
  useFinalizedTag: boolean;
  requireMultiRpc: boolean;
}): Promise<DepositVerifyResult> {
  const { transfer, confirmations, useFinalizedTag, vaultAddress, rpcClients } = params;
  const required = params.requireMultiRpc ? 2 : 1;
  if (rpcClients.length < required) return { ok: false, reason: 'Insufficient BSC RPCs' };

  // The scanner can fail over to any provider. Its result never counts as an independent vote.
  const results = await Promise.allSettled(rpcClients.map(async (client) => {
    const [safeBlock, receipt] = await Promise.all([
      getSafeBlockNumber(client, confirmations, useFinalizedTag),
      client.getTransactionReceipt({ hash: transfer.sourceTxHash }),
    ]);
    if (receipt.blockNumber > safeBlock) return undefined;
    const events = parseEventLogs({
      abi: kronBridgeVaultAbi,
      eventName: 'Deposited',
      logs: receipt.logs.filter((log) => !log.removed && log.address.toLowerCase() === vaultAddress.toLowerCase()),
    });
    const matches = receipt.status === 'success' &&
      receipt.transactionHash.toLowerCase() === transfer.sourceTxHash &&
      receipt.blockNumber === transfer.sourceBlockNumber &&
      events.some(({ args }) =>
        args.nonce === transfer.sourceNonce &&
        args.sender.toLowerCase() === transfer.sender &&
        args.recipient.toLowerCase() === transfer.recipient &&
        args.amount === BigInt(transfer.amountWei),
      );
    return matches ? receipt.blockHash : null;
  }));

  let confirmationsFound = 0;
  let blockHash: string | undefined;
  for (const result of results) {
    if (result.status === 'rejected' || result.value === undefined) continue;
    if (!result.value || (blockHash && blockHash !== result.value)) {
      return { ok: false, reason: 'BSC deposit receipt mismatch' };
    }
    blockHash = result.value;
    confirmationsFound++;
  }
  return confirmationsFound >= required
    ? { ok: true }
    : { ok: false, reason: 'Waiting for BSC receipt confirmations' };
}

export function evaluateAccountingSnapshot(params: {
  bscUsdtBalance: bigint;
  lockedPrincipal: bigint;
  collectedFees: bigint;
  kronBridgedSupply: bigint;
  kronTotalSupply: bigint;
  pendingMintAmount?: bigint;
  bscBlockNumber?: bigint;
  kronBlockNumber?: bigint;
}): AccountingCheckResult {
  const pendingMintAmount = params.pendingMintAmount ?? 0n;
  const snapshot: AccountingSnapshot = {
    bscUsdtBalanceWei: params.bscUsdtBalance.toString(),
    vaultLockedPrincipalWei: params.lockedPrincipal.toString(),
    vaultCollectedFeesWei: params.collectedFees.toString(),
    kronBridgedSupplyWei: params.kronBridgedSupply.toString(),
    kronUsdtTotalSupplyWei: params.kronTotalSupply.toString(),
    pendingMintAmountWei: pendingMintAmount.toString(),
    bscBlockNumber: params.bscBlockNumber?.toString(),
    kronBlockNumber: params.kronBlockNumber?.toString(),
    checkedAt: Date.now(),
  };

  if (params.bscUsdtBalance < params.lockedPrincipal + params.collectedFees) {
    return {
      ok: false,
      reason: `BSC vault balance (${params.bscUsdtBalance}) < lockedPrincipal (${params.lockedPrincipal}) + collectedFees (${params.collectedFees})`,
      snapshot,
    };
  }

  // Compare BSC locked principal against KronBridge's own minted ledger so collateral minters do not trigger false halts.
  if (params.lockedPrincipal < params.kronBridgedSupply + pendingMintAmount) {
    return {
      ok: false,
      reason: `BSC lockedPrincipal (${params.lockedPrincipal}) < KRON bridgedSupply (${params.kronBridgedSupply}) + pendingMint (${pendingMintAmount})`,
      snapshot,
    };
  }

  if (params.kronTotalSupply < params.kronBridgedSupply) {
    return {
      ok: false,
      reason: `KRON totalSupply (${params.kronTotalSupply}) < KRON bridgedSupply (${params.kronBridgedSupply})`,
      snapshot,
    };
  }

  return { ok: true, snapshot };
}

export async function checkAccountingInvariant(params: {
  bscPublic: PublicClient;
  kronPublic: PublicClient;
  bscUsdtAddress: Address;
  bscVaultAddress: Address;
  kronUsdtAddress: Address;
  kronBridgeAddress: Address;
  pendingMintAmount?: bigint;
  minBscBlockNumber?: bigint;
  minKronBlockNumber?: bigint;
}): Promise<AccountingCheckResult> {
  // Single Multicall3 per chain guarantees same-block consistency and returns exact block height to detect lagging RPC nodes.
  const [[bscBlockNumber, bscUsdtBalance, lockedPrincipal, collectedFees], [kronBlockNumber, kronBridgedSupply, kronTotalSupply]] =
    await Promise.all([
      params.bscPublic.multicall({
        allowFailure: false,
        contracts: [
          {
            address: MULTICALL3_ADDRESS,
            abi: multicall3Abi,
            functionName: 'getBlockNumber',
          },
          {
            address: params.bscUsdtAddress,
            abi: erc20BalanceAbi,
            functionName: 'balanceOf',
            args: [params.bscVaultAddress],
          },
          {
            address: params.bscVaultAddress,
            abi: kronBridgeVaultAbi,
            functionName: 'lockedPrincipal',
          },
          {
            address: params.bscVaultAddress,
            abi: kronBridgeVaultAbi,
            functionName: 'collectedFees',
          },
        ],
      }),
      params.kronPublic.multicall({
        allowFailure: false,
        contracts: [
          {
            address: MULTICALL3_ADDRESS,
            abi: multicall3Abi,
            functionName: 'getBlockNumber',
          },
          {
            address: params.kronUsdtAddress,
            abi: kronUsdtAbi,
            functionName: 'minterMinted',
            args: [params.kronBridgeAddress],
          },
          {
            address: params.kronUsdtAddress,
            abi: kronUsdtAbi,
            functionName: 'totalSupply',
          },
        ],
      }),
    ]);

  const snapshot: AccountingSnapshot = {
    bscUsdtBalanceWei: bscUsdtBalance.toString(),
    vaultLockedPrincipalWei: lockedPrincipal.toString(),
    vaultCollectedFeesWei: collectedFees.toString(),
    kronBridgedSupplyWei: kronBridgedSupply.toString(),
    kronUsdtTotalSupplyWei: kronTotalSupply.toString(),
    pendingMintAmountWei: (params.pendingMintAmount ?? 0n).toString(),
    bscBlockNumber: bscBlockNumber.toString(),
    kronBlockNumber: kronBlockNumber.toString(),
    checkedAt: Date.now(),
  };

  if (params.minBscBlockNumber !== undefined && bscBlockNumber < params.minBscBlockNumber) {
    return {
      ok: false,
      staleRpc: true,
      reason: `BSC RPC block ${bscBlockNumber} behind required block ${params.minBscBlockNumber}`,
      snapshot,
    };
  }

  if (params.minKronBlockNumber !== undefined && kronBlockNumber < params.minKronBlockNumber) {
    return {
      ok: false,
      staleRpc: true,
      reason: `KRON RPC block ${kronBlockNumber} behind required block ${params.minKronBlockNumber}`,
      snapshot,
    };
  }

  return evaluateAccountingSnapshot({
    bscUsdtBalance,
    lockedPrincipal,
    collectedFees,
    kronBridgedSupply,
    kronTotalSupply,
    pendingMintAmount: params.pendingMintAmount,
    bscBlockNumber,
    kronBlockNumber,
  });
}
