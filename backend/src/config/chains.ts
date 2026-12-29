import { defineChain, type Chain } from 'viem';
import { KRON_GENESIS_PREDEPLOYS } from './precompiles.ts';

export const MULTICALL3_ADDRESS = KRON_GENESIS_PREDEPLOYS.multicall3;

export function buildBscChain(chainId: number, rpcUrl: string): Chain {
  const isMainnet = chainId === 56;
  return defineChain({
    id: chainId,
    name: isMainnet ? 'BNB Smart Chain' : `BSC (${chainId})`,
    nativeCurrency: { name: 'BNB', symbol: 'BNB', decimals: 18 },
    rpcUrls: {
      default: { http: [rpcUrl] },
    },
    contracts: {
      multicall3: {
        address: MULTICALL3_ADDRESS,
      },
    },
    blockExplorers: isMainnet
      ? { default: { name: 'BscScan', url: 'https://bscscan.com' } }
      : chainId === 97
        ? { default: { name: 'BscScan Testnet', url: 'https://testnet.bscscan.com' } }
        : undefined,
  });
}

export function buildKronChain(chainId: number, rpcUrl: string): Chain {
  const isMainnet = chainId === 89600;
  return defineChain({
    id: chainId,
    name: isMainnet ? 'KRON Mainnet' : `KRON (${chainId})`,
    nativeCurrency: { name: 'KRON', symbol: 'KRON', decimals: 18 },
    rpcUrls: {
      default: { http: [rpcUrl] },
    },
    contracts: {
      multicall3: {
        address: MULTICALL3_ADDRESS,
      },
    },
    blockExplorers: isMainnet
      ? { default: { name: 'KRON Scan', url: 'https://scan.kron.homes' } }
      : undefined,
  });
}
