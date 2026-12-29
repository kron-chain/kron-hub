import { z } from 'zod';
import { getAddress, isAddress, type Address, type Hex } from 'viem';

const evmAddressSchema = z
  .string()
  .refine((value) => isAddress(value), 'Invalid EVM address')
  .transform((value) => getAddress(value) as Address);

const privateKeySchema = z
  .string()
  .regex(/^0x[0-9a-fA-F]{64}$/, 'Invalid 32-byte hex private key')
  .transform((value) => value as Hex);

const booleanStringSchema = z
  .string()
  .optional()
  .transform((value) => {
    if (value === undefined || value === '') return undefined;
    const normalized = value.trim().toLowerCase();
    if (normalized === 'true' || normalized === '1') return true;
    if (normalized === 'false' || normalized === '0') return false;
    throw new Error(`Invalid boolean value: ${value}`);
  });

const rawEnvSchema = z.object({
  PORT: z.coerce.number().int().min(1).max(65535).default(8787),
  HOST: z.string().trim().min(1).default('127.0.0.1'),
  SQLITE_PATH: z.string().trim().min(1).default('./data/bridge.db'),

  BSC_CHAIN_ID: z.coerce.number().int().positive().default(56),
  BSC_RPC_URLS: z.string().trim().min(1),
  BSC_USDT_ADDRESS: evmAddressSchema,
  BSC_VAULT_ADDRESS: evmAddressSchema,
  BSC_START_BLOCK: z.coerce.bigint().min(0n).default(0n),
  BSC_CONFIRMATIONS: z.coerce.bigint().min(0n).default(15n),

  KRON_CHAIN_ID: z.coerce.number().int().positive().default(89600),
  KRON_RPC_URLS: z.string().trim().min(1),
  KRON_USDT_ADDRESS: evmAddressSchema,
  KRON_BRIDGE_ADDRESS: evmAddressSchema,
  KRON_START_BLOCK: z.coerce.bigint().min(0n).default(0n),
  KRON_CONFIRMATIONS: z.coerce.bigint().min(0n).default(15n),

  SIGNER_PRIVATE_KEY: privateKeySchema,
  EXTRA_SIGNER_PRIVATE_KEYS: z.string().optional().default(''),
  RELAYER_PRIVATE_KEY: z.string().optional().default(''),
  PAUSER_PRIVATE_KEY: z.string().optional().default(''),

  POLL_INTERVAL_MS: z.coerce.number().int().min(200).default(3000),
  SCAN_BATCH_SIZE: z.coerce.bigint().min(1n).max(10000n).default(1000n),
  RATE_LIMIT_RETRY_MS: z.coerce.number().int().min(1000).default(60000),
  USE_FINALIZED_TAG: booleanStringSchema,
  REQUIRE_MULTI_RPC: booleanStringSchema,
  MIN_BSC_GAS_BALANCE_WEI: z.coerce.bigint().min(0n).default(50_000_000_000_000_000n),
  MIN_KRON_GAS_BALANCE_WEI: z.coerce.bigint().min(0n).default(100_000_000_000_000_000n),
});

export interface BridgeEnvConfig {
  port: number;
  host: string;
  sqlitePath: string;
  bsc: {
    chainId: number;
    rpcUrls: string[];
    usdtAddress: Address;
    vaultAddress: Address;
    startBlock: bigint;
    confirmations: bigint;
  };
  kron: {
    chainId: number;
    rpcUrls: string[];
    usdtAddress: Address;
    bridgeAddress: Address;
    startBlock: bigint;
    confirmations: bigint;
  };
  signerPrivateKeys: Hex[];
  relayerPrivateKey: Hex;
  pauserPrivateKey?: Hex;
  pollIntervalMs: number;
  scanBatchSize: bigint;
  rateLimitRetryMs: number;
  useFinalizedTag: boolean;
  requireMultiRpc: boolean;
  minBscGasBalanceWei: bigint;
  minKronGasBalanceWei: bigint;
}

function parseUrlList(raw: string, fieldName: string): string[] {
  const urls = raw
    .split(',')
    .map((item) => item.trim())
    .filter((item) => item.length > 0);
  if (urls.length === 0) {
    throw new Error(`${fieldName} must contain at least one RPC URL`);
  }
  for (const url of urls) {
    const parsed = URL.parse(url);
    if (!parsed || (parsed.protocol !== 'http:' && parsed.protocol !== 'https:')) {
      throw new Error(`${fieldName} URL must use http or https`);
    }
  }
  return urls;
}

export function parseEnv(input: Record<string, string | undefined> = process.env): BridgeEnvConfig {
  const parsed = rawEnvSchema.parse(input);
  const bscRpcUrls = parseUrlList(parsed.BSC_RPC_URLS, 'BSC_RPC_URLS');
  const kronRpcUrls = parseUrlList(parsed.KRON_RPC_URLS, 'KRON_RPC_URLS');

  const requireMultiRpc = parsed.BSC_CHAIN_ID === 56 || parsed.REQUIRE_MULTI_RPC === true;
  const hosts = new Set(bscRpcUrls.map((url) => new URL(url).hostname.replace(/\.$/, '')));
  if (requireMultiRpc && (hosts.size < 2 || hosts.size !== bscRpcUrls.length)) {
    throw new Error('BSC_RPC_URLS must provide at least 2 independent endpoints with distinct hosts for multi-RPC verification');
  }

  const extraKeys = parsed.EXTRA_SIGNER_PRIVATE_KEYS.split(',')
    .map((item) => item.trim())
    .filter((item) => item.length > 0)
    .map((item) => privateKeySchema.parse(item));

  const signerPrivateKeys = Array.from(new Set<Hex>([parsed.SIGNER_PRIVATE_KEY, ...extraKeys]));
  const relayerPrivateKey =
    parsed.RELAYER_PRIVATE_KEY.trim().length > 0
      ? privateKeySchema.parse(parsed.RELAYER_PRIVATE_KEY.trim())
      : parsed.SIGNER_PRIVATE_KEY;
  const pauserPrivateKey =
    parsed.PAUSER_PRIVATE_KEY.trim().length > 0
      ? privateKeySchema.parse(parsed.PAUSER_PRIVATE_KEY.trim())
      : undefined;

  return {
    port: parsed.PORT,
    host: parsed.HOST,
    sqlitePath: parsed.SQLITE_PATH,
    bsc: {
      chainId: parsed.BSC_CHAIN_ID,
      rpcUrls: bscRpcUrls,
      usdtAddress: parsed.BSC_USDT_ADDRESS,
      vaultAddress: parsed.BSC_VAULT_ADDRESS,
      startBlock: parsed.BSC_START_BLOCK,
      confirmations: parsed.BSC_CONFIRMATIONS,
    },
    kron: {
      chainId: parsed.KRON_CHAIN_ID,
      rpcUrls: kronRpcUrls,
      usdtAddress: parsed.KRON_USDT_ADDRESS,
      bridgeAddress: parsed.KRON_BRIDGE_ADDRESS,
      startBlock: parsed.KRON_START_BLOCK,
      confirmations: parsed.KRON_CONFIRMATIONS,
    },
    signerPrivateKeys,
    relayerPrivateKey,
    pauserPrivateKey,
    pollIntervalMs: parsed.POLL_INTERVAL_MS,
    scanBatchSize: parsed.SCAN_BATCH_SIZE,
    rateLimitRetryMs: parsed.RATE_LIMIT_RETRY_MS,
    useFinalizedTag: parsed.USE_FINALIZED_TAG ?? true,
    requireMultiRpc,
    minBscGasBalanceWei: parsed.MIN_BSC_GAS_BALANCE_WEI,
    minKronGasBalanceWei: parsed.MIN_KRON_GAS_BALANCE_WEI,
  };
}
