import type { SqliteDb } from './sqlite.ts';

export const TransferDirection = {
  BSC_TO_KRON: 'bsc_to_kron',
  KRON_TO_BSC: 'kron_to_bsc',
} as const;

export type TransferDirection = (typeof TransferDirection)[keyof typeof TransferDirection];

export const TransferStatus = {
  DETECTED: 'DETECTED',
  VERIFIED: 'VERIFIED',
  SUBMITTED: 'SUBMITTED',
  COMPLETED: 'COMPLETED',
  RATE_LIMITED: 'RATE_LIMITED',
  FAILED_ALERT: 'FAILED_ALERT',
} as const;

export type TransferStatus = (typeof TransferStatus)[keyof typeof TransferStatus];

export type ChainKey = 'bsc' | 'kron';

export interface BridgeTransferRecord {
  id: string;
  direction: TransferDirection;
  sourceChainId: number;
  targetChainId: number;
  sourceNonce: bigint;
  sourceTxHash: `0x${string}`;
  sourceBlockNumber: bigint;
  sender: `0x${string}`;
  recipient: `0x${string}`;
  amountWei: string;
  feeWei: string;
  netAmountWei: string;
  gasDroppedWei: string;
  status: TransferStatus;
  targetTxHash: `0x${string}` | null;
  errorMessage: string | null;
  nextRetryAt: number;
  createdAt: number;
  updatedAt: number;
}

export interface NewTransferInput {
  direction: TransferDirection;
  sourceChainId: number;
  targetChainId: number;
  sourceNonce: bigint;
  sourceTxHash: `0x${string}`;
  sourceBlockNumber: bigint;
  sender: `0x${string}`;
  recipient: `0x${string}`;
  amountWei: bigint;
}

interface RawTransferRow {
  id: string;
  direction: TransferDirection;
  source_chain_id: number;
  target_chain_id: number;
  source_nonce: number;
  source_tx_hash: `0x${string}`;
  source_block_number: number;
  sender: `0x${string}`;
  recipient: `0x${string}`;
  amount_wei: string;
  fee_wei: string;
  net_amount_wei: string;
  gas_dropped_wei: string;
  status: TransferStatus;
  target_tx_hash: `0x${string}` | null;
  error_message: string | null;
  next_retry_at: number;
  created_at: number;
  updated_at: number;
}

function mapRow(row: RawTransferRow): BridgeTransferRecord {
  return {
    id: row.id,
    direction: row.direction,
    sourceChainId: row.source_chain_id,
    targetChainId: row.target_chain_id,
    sourceNonce: BigInt(row.source_nonce),
    sourceTxHash: row.source_tx_hash,
    sourceBlockNumber: BigInt(row.source_block_number),
    sender: row.sender,
    recipient: row.recipient,
    amountWei: row.amount_wei,
    feeWei: row.fee_wei,
    netAmountWei: row.net_amount_wei,
    gasDroppedWei: row.gas_dropped_wei,
    status: row.status,
    targetTxHash: row.target_tx_hash,
    errorMessage: row.error_message,
    nextRetryAt: row.next_retry_at,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
  };
}

export class BridgeRepository {
  readonly db: SqliteDb;

  constructor(db: SqliteDb) {
    this.db = db;
  }

  getCursor(chainKey: ChainKey): bigint | null {
    const row = this.db
      .prepare('SELECT last_scanned_block FROM chain_cursors WHERE chain_key = ?')
      .get(chainKey) as { last_scanned_block: number } | undefined;
    return row ? BigInt(row.last_scanned_block) : null;
  }

  recordScannedBatch(chainKey: ChainKey, lastScannedBlock: bigint, transfers: NewTransferInput[]): number {
    const now = Date.now();
    let inserted = 0;

    this.db.exec('BEGIN IMMEDIATE');
    try {
      const insertTransfer = this.db.prepare(`
        INSERT OR IGNORE INTO bridge_transfers (
          id, direction, source_chain_id, target_chain_id, source_nonce,
          source_tx_hash, source_block_number, sender, recipient,
          amount_wei, fee_wei, net_amount_wei, gas_dropped_wei,
          status, next_retry_at, created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, '0', ?, '0', ?, 0, ?, ?)
      `);

      for (const item of transfers) {
        const id = `${item.direction}:${item.sourceNonce.toString()}`;
        const result = insertTransfer.run(
          id,
          item.direction,
          item.sourceChainId,
          item.targetChainId,
          Number(item.sourceNonce),
          item.sourceTxHash.toLowerCase(),
          Number(item.sourceBlockNumber),
          item.sender.toLowerCase(),
          item.recipient.toLowerCase(),
          item.amountWei.toString(),
          item.amountWei.toString(),
          TransferStatus.DETECTED,
          now,
          now,
        );
        inserted += Number(result.changes);
      }

      this.db
        .prepare(`
          INSERT INTO chain_cursors (chain_key, last_scanned_block, updated_at)
          VALUES (?, ?, ?)
          ON CONFLICT(chain_key) DO UPDATE SET
            last_scanned_block = excluded.last_scanned_block,
            updated_at = excluded.updated_at
        `)
        .run(chainKey, Number(lastScannedBlock), now);

      this.db.exec('COMMIT');
      return inserted;
    } catch (error) {
      this.db.exec('ROLLBACK');
      throw error;
    }
  }

  listPendingForDirection(direction: TransferDirection, nowMs: number = Date.now()): BridgeTransferRecord[] {
    const rows = this.db
      .prepare(`
        SELECT * FROM bridge_transfers
        WHERE direction = ?
          AND (
            status IN ('DETECTED', 'VERIFIED', 'SUBMITTED')
            OR (status = 'RATE_LIMITED' AND next_retry_at <= ?)
          )
        ORDER BY source_nonce ASC
      `)
      .all(direction, nowMs) as unknown as RawTransferRow[];
    return rows.map(mapRow);
  }

  markVerified(id: string): void {
    this.db
      .prepare(`
        UPDATE bridge_transfers
        SET status = ?, error_message = NULL, updated_at = ?
        WHERE id = ?
      `)
      .run(TransferStatus.VERIFIED, Date.now(), id);
  }

  markSubmitted(id: string, targetTxHash: `0x${string}`): void {
    this.db
      .prepare(`
        UPDATE bridge_transfers
        SET status = ?, target_tx_hash = ?, error_message = NULL, updated_at = ?
        WHERE id = ?
      `)
      .run(TransferStatus.SUBMITTED, targetTxHash.toLowerCase(), Date.now(), id);
  }

  markCompleted(
    id: string,
    params: {
      targetTxHash: `0x${string}`;
      feeWei: bigint;
      netAmountWei: bigint;
      gasDroppedWei: bigint;
    },
  ): void {
    this.db
      .prepare(`
        UPDATE bridge_transfers
        SET status = ?, target_tx_hash = ?, fee_wei = ?, net_amount_wei = ?, gas_dropped_wei = ?,
            error_message = NULL, next_retry_at = 0, updated_at = ?
        WHERE id = ?
      `)
      .run(
        TransferStatus.COMPLETED,
        params.targetTxHash.toLowerCase(),
        params.feeWei.toString(),
        params.netAmountWei.toString(),
        params.gasDroppedWei.toString(),
        Date.now(),
        id,
      );
  }

  markRateLimited(id: string, errorMessage: string, retryAfterMs: number): void {
    const now = Date.now();
    this.db
      .prepare(`
        UPDATE bridge_transfers
        SET status = ?, error_message = ?, next_retry_at = ?, updated_at = ?
        WHERE id = ?
      `)
      .run(TransferStatus.RATE_LIMITED, errorMessage, now + retryAfterMs, now, id);
  }

  markFailedAlert(id: string, errorMessage: string): void {
    this.db
      .prepare(`
        UPDATE bridge_transfers
        SET status = ?, error_message = ?, updated_at = ?
        WHERE id = ?
      `)
      .run(TransferStatus.FAILED_ALERT, errorMessage, Date.now(), id);
  }

  findByTxHash(txHash: string): BridgeTransferRecord | null {
    const normalized = txHash.toLowerCase();
    const row = this.db
      .prepare(`
        SELECT * FROM bridge_transfers
        WHERE source_tx_hash = ? OR target_tx_hash = ?
        LIMIT 1
      `)
      .get(normalized, normalized) as unknown as RawTransferRow | undefined;
    return row ? mapRow(row) : null;
  }

  listByAddress(address: string, limit: number, offset: number): BridgeTransferRecord[] {
    const normalized = address.toLowerCase();
    const rows = this.db
      .prepare(`
        SELECT * FROM bridge_transfers
        WHERE sender = ? OR recipient = ?
        ORDER BY created_at DESC, source_nonce DESC
        LIMIT ? OFFSET ?
      `)
      .all(normalized, normalized, limit, offset) as unknown as RawTransferRow[];
    return rows.map(mapRow);
  }
}
