import {
  createPublicClient,
  createWalletClient,
  fallback,
  http,
  type Account,
  type Address,
  type Chain,
  type PublicClient,
  type Transport,
  type WalletClient,
} from 'viem';
import { privateKeyToAccount } from 'viem/accounts';
import { buildBscChain, buildKronChain } from '../config/chains.ts';
import type { BridgeEnvConfig } from '../config/env.ts';

export type SignedWalletClient = WalletClient<Transport, Chain, Account>;

export interface BridgeClients {
  bscChain: Chain;
  kronChain: Chain;
  bscPublic: PublicClient;
  bscRpcClients: PublicClient[];
  kronPublic: PublicClient;
  bscWallet: SignedWalletClient;
  kronWallet: SignedWalletClient;
  relayerAddress: Address;
  bscPauserWallet?: SignedWalletClient;
  kronPauserWallet?: SignedWalletClient;
}

export function createBridgeClients(config: BridgeEnvConfig): BridgeClients {
  const bscPrimaryUrl = config.bsc.rpcUrls[0]!;
  const kronPrimaryUrl = config.kron.rpcUrls[0]!;
  const bscChain = buildBscChain(config.bsc.chainId, bscPrimaryUrl);
  const kronChain = buildKronChain(config.kron.chainId, kronPrimaryUrl);

  const bscTransport =
    config.bsc.rpcUrls.length > 1
      ? fallback(config.bsc.rpcUrls.map((url) => http(url, { timeout: 10_000 })))
      : http(bscPrimaryUrl, { timeout: 10_000 });

  const kronTransport =
    config.kron.rpcUrls.length > 1
      ? fallback(config.kron.rpcUrls.map((url) => http(url, { timeout: 10_000 })))
      : http(kronPrimaryUrl, { timeout: 10_000 });

  const bscPublic = createPublicClient({
    chain: bscChain,
    transport: bscTransport,
    cacheTime: 0,
    batch: { multicall: true },
  });
  const bscRpcClients = config.bsc.rpcUrls.map((url) =>
    createPublicClient({
      chain: bscChain,
      transport: http(url, { timeout: 10_000 }),
      cacheTime: 0,
      batch: { multicall: true },
    }),
  );
  const kronPublic = createPublicClient({
    chain: kronChain,
    transport: kronTransport,
    cacheTime: 0,
    batch: { multicall: true },
  });

  const relayerAccount = privateKeyToAccount(config.relayerPrivateKey);
  const bscWallet = createWalletClient({
    account: relayerAccount,
    chain: bscChain,
    transport: bscTransport,
  });
  const kronWallet = createWalletClient({
    account: relayerAccount,
    chain: kronChain,
    transport: kronTransport,
  });

  const pauserAccount = config.pauserPrivateKey ? privateKeyToAccount(config.pauserPrivateKey) : undefined;
  const bscPauserWallet = pauserAccount
    ? createWalletClient({ account: pauserAccount, chain: bscChain, transport: bscTransport })
    : undefined;
  const kronPauserWallet = pauserAccount
    ? createWalletClient({ account: pauserAccount, chain: kronChain, transport: kronTransport })
    : undefined;

  return {
    bscChain,
    kronChain,
    bscPublic,
    bscRpcClients,
    kronPublic,
    bscWallet,
    kronWallet,
    relayerAddress: relayerAccount.address,
    bscPauserWallet,
    kronPauserWallet,
  };
}
