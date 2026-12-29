import { serve } from '@hono/node-server';
import { createApiApp } from './api/server.ts';
import { createBridgeClients } from './chain/clients.ts';
import { createBridgeSigner } from './chain/signer.ts';
import { parseEnv } from './config/env.ts';
import { BridgeRepository } from './db/repository.ts';
import { openBridgeDatabase } from './db/sqlite.ts';
import { BridgeEngine } from './relayer/engine.ts';

const config = parseEnv(process.env);
const db = openBridgeDatabase(config.sqlitePath);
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

const server = serve({
  fetch: app.fetch,
  hostname: config.host,
  port: config.port,
});

engine.start();
console.log(
  `[bridge] started host=${config.host} port=${config.port} bsc=${config.bsc.chainId} kron=${config.kron.chainId} relayer=${clients.relayerAddress}`,
);

function shutdown(signal: string): void {
  console.log(`[bridge] shutting down (${signal})`);
  engine.stop();
  server.close(() => {
    db.close();
    process.exit(0);
  });
}

process.on('SIGINT', () => shutdown('SIGINT'));
process.on('SIGTERM', () => shutdown('SIGTERM'));
