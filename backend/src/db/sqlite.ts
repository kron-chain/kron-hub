import { mkdirSync } from 'node:fs';
import { dirname } from 'node:path';
import * as sqlite from 'node:sqlite';

export type SqliteDb = sqlite.DatabaseSync;

type SqliteConstructor = new (location: string) => SqliteDb;

// Node 26.11+ aliases DatabaseSync to Database; resolve whichever constructor is exposed.
const SqliteDatabaseCtor = (
  'Database' in sqlite
    ? (sqlite as unknown as { Database: SqliteConstructor }).Database
    : sqlite.DatabaseSync
) as SqliteConstructor;

export function openBridgeDatabase(dbPath: string): SqliteDb {
  if (dbPath !== ':memory:') {
    mkdirSync(dirname(dbPath), { recursive: true });
  }

  const db = new SqliteDatabaseCtor(dbPath);
  db.exec('PRAGMA journal_mode = WAL;');
  db.exec('PRAGMA busy_timeout = 5000;');
  db.exec('PRAGMA foreign_keys = ON;');

  // All uint256 token amounts are stored as decimal TEXT strings to avoid 64-bit SQLite integer overflow.
  db.exec(`
    CREATE TABLE IF NOT EXISTS bridge_transfers (
      id TEXT PRIMARY KEY,
      direction TEXT NOT NULL,
      source_chain_id INTEGER NOT NULL,
      target_chain_id INTEGER NOT NULL,
      source_nonce INTEGER NOT NULL,
      source_tx_hash TEXT NOT NULL,
      source_block_number INTEGER NOT NULL,
      sender TEXT NOT NULL,
      recipient TEXT NOT NULL,
      amount_wei TEXT NOT NULL,
      fee_wei TEXT NOT NULL DEFAULT '0',
      net_amount_wei TEXT NOT NULL DEFAULT '0',
      gas_dropped_wei TEXT NOT NULL DEFAULT '0',
      status TEXT NOT NULL,
      target_tx_hash TEXT,
      error_message TEXT,
      next_retry_at INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      UNIQUE(direction, source_nonce)
    );

    CREATE INDEX IF NOT EXISTS idx_bridge_transfers_source_tx
      ON bridge_transfers(source_tx_hash);
    CREATE INDEX IF NOT EXISTS idx_bridge_transfers_target_tx
      ON bridge_transfers(target_tx_hash);
    CREATE INDEX IF NOT EXISTS idx_bridge_transfers_sender
      ON bridge_transfers(sender, created_at DESC);
    CREATE INDEX IF NOT EXISTS idx_bridge_transfers_recipient
      ON bridge_transfers(recipient, created_at DESC);
    CREATE INDEX IF NOT EXISTS idx_bridge_transfers_status
      ON bridge_transfers(status, source_nonce ASC);

    CREATE TABLE IF NOT EXISTS chain_cursors (
      chain_key TEXT PRIMARY KEY,
      last_scanned_block INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    );
  `);

  return db;
}
