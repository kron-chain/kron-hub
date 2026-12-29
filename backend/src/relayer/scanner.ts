import type { PublicClient } from 'viem';
import { kronBridgeAbi, kronBridgeVaultAbi } from '../config/abis.ts';
import type { BridgeEnvConfig } from '../config/env.ts';
import type { BridgeClients } from '../chain/clients.ts';
import { getSafeBlockNumber } from '../chain/verify.ts';
import {
  BridgeRepository,
  TransferDirection,
  type ChainKey,
  type NewTransferInput,
} from '../db/repository.ts';

export async function scanBothChains(
  config: BridgeEnvConfig,
  clients: BridgeClients,
  repo: BridgeRepository,
): Promise<boolean> {
  const scans = await Promise.allSettled([
    scanChainRange({
      chainKey: 'bsc',
      client: clients.bscPublic,
      startBlock: config.bsc.startBlock,
      confirmations: config.bsc.confirmations,
      batchSize: config.scanBatchSize,
      useFinalizedTag: config.useFinalizedTag,
      repo,
      fetchBatch: async (fromBlock, toBlock) => {
        const logs = await clients.bscPublic.getContractEvents({
          address: config.bsc.vaultAddress,
          abi: kronBridgeVaultAbi,
          eventName: 'Deposited',
          fromBlock,
          toBlock,
        });
        return logs
          .filter((log) => log.transactionHash !== null && log.blockNumber !== null)
          .map((log) => ({
            direction: TransferDirection.BSC_TO_KRON,
            sourceChainId: config.bsc.chainId,
            targetChainId: config.kron.chainId,
            sourceNonce: log.args.nonce!,
            sourceTxHash: log.transactionHash!,
            sourceBlockNumber: log.blockNumber!,
            sender: log.args.sender!,
            recipient: log.args.recipient!,
            amountWei: log.args.amount!,
          }));
      },
    }),
    scanChainRange({
      chainKey: 'kron',
      client: clients.kronPublic,
      startBlock: config.kron.startBlock,
      confirmations: config.kron.confirmations,
      batchSize: config.scanBatchSize,
      useFinalizedTag: config.useFinalizedTag,
      repo,
      fetchBatch: async (fromBlock, toBlock) => {
        const logs = await clients.kronPublic.getContractEvents({
          address: config.kron.bridgeAddress,
          abi: kronBridgeAbi,
          eventName: 'Burned',
          fromBlock,
          toBlock,
        });
        return logs
          .filter((log) => log.transactionHash !== null && log.blockNumber !== null)
          .map((log) => ({
            direction: TransferDirection.KRON_TO_BSC,
            sourceChainId: config.kron.chainId,
            targetChainId: config.bsc.chainId,
            sourceNonce: log.args.nonce!,
            sourceTxHash: log.transactionHash!,
            sourceBlockNumber: log.blockNumber!,
            sender: log.args.sender!,
            recipient: log.args.bscRecipient!,
            amountWei: log.args.amount!,
          }));
      },
    }),
  ]);

  for (const [index, scan] of scans.entries()) {
    if (scan.status === 'rejected') console.error(`[relayer] ${index === 0 ? 'BSC' : 'KRON'} scan failed`);
  }
  return scans.every((scan) => scan.status === 'fulfilled');
}

async function scanChainRange(params: {
  chainKey: ChainKey;
  client: PublicClient;
  startBlock: bigint;
  confirmations: bigint;
  batchSize: bigint;
  useFinalizedTag: boolean;
  repo: BridgeRepository;
  fetchBatch: (fromBlock: bigint, toBlock: bigint) => Promise<NewTransferInput[]>;
}): Promise<void> {
  const safeBlock = await getSafeBlockNumber(params.client, params.confirmations, params.useFinalizedTag);
  const existingCursor = params.repo.getCursor(params.chainKey);
  let nextBlock = existingCursor !== null ? existingCursor + 1n : params.startBlock;

  while (nextBlock <= safeBlock) {
    const toBlock =
      nextBlock + params.batchSize - 1n < safeBlock ? nextBlock + params.batchSize - 1n : safeBlock;
    const transfers = await params.fetchBatch(nextBlock, toBlock);
    params.repo.recordScannedBatch(params.chainKey, toBlock, transfers);
    nextBlock = toBlock + 1n;
  }
}
