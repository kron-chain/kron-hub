import { type Address, type Hex } from 'viem';
import { privateKeyToAccount, type PrivateKeyAccount } from 'viem/accounts';

export interface MintSignPayload {
  chainId: number;
  verifyingContract: Address;
  sourceChainId: bigint;
  depositTxHash: Hex;
  depositNonce: bigint;
  recipient: Address;
  amount: bigint;
}

export interface ReleaseSignPayload {
  chainId: number;
  verifyingContract: Address;
  sourceChainId: bigint;
  burnTxHash: Hex;
  burnNonce: bigint;
  recipient: Address;
  grossAmount: bigint;
}

export interface BridgeSigner {
  readonly addresses: readonly Address[];
  signMint(payload: MintSignPayload): Promise<Hex[]>;
  signRelease(payload: ReleaseSignPayload): Promise<Hex[]>;
}

const MINT_TYPES = {
  Mint: [
    { name: 'sourceChainId', type: 'uint256' },
    { name: 'depositTxHash', type: 'bytes32' },
    { name: 'depositNonce', type: 'uint256' },
    { name: 'recipient', type: 'address' },
    { name: 'amount', type: 'uint256' },
  ],
} as const;

const RELEASE_TYPES = {
  Release: [
    { name: 'sourceChainId', type: 'uint256' },
    { name: 'burnTxHash', type: 'bytes32' },
    { name: 'burnNonce', type: 'uint256' },
    { name: 'recipient', type: 'address' },
    { name: 'grossAmount', type: 'uint256' },
  ],
} as const;

export function createBridgeSigner(privateKeys: readonly Hex[]): BridgeSigner {
  if (privateKeys.length === 0) {
    throw new Error('At least one signer private key is required');
  }

  // Sort strictly ascending by address to satisfy KronBridgeSecurity._verifySignatures.
  const accounts: PrivateKeyAccount[] = privateKeys
    .map((key) => privateKeyToAccount(key))
    .sort((a, b) => (BigInt(a.address) < BigInt(b.address) ? -1 : BigInt(a.address) > BigInt(b.address) ? 1 : 0));

  return {
    addresses: accounts.map((acc) => acc.address),

    async signMint(payload: MintSignPayload): Promise<Hex[]> {
      return Promise.all(
        accounts.map((account) =>
          account.signTypedData({
            domain: {
              name: 'KronBridge',
              version: '1',
              chainId: payload.chainId,
              verifyingContract: payload.verifyingContract,
            },
            types: MINT_TYPES,
            primaryType: 'Mint',
            message: {
              sourceChainId: payload.sourceChainId,
              depositTxHash: payload.depositTxHash,
              depositNonce: payload.depositNonce,
              recipient: payload.recipient,
              amount: payload.amount,
            },
          }),
        ),
      );
    },

    async signRelease(payload: ReleaseSignPayload): Promise<Hex[]> {
      return Promise.all(
        accounts.map((account) =>
          account.signTypedData({
            domain: {
              name: 'KronBridgeVault',
              version: '1',
              chainId: payload.chainId,
              verifyingContract: payload.verifyingContract,
            },
            types: RELEASE_TYPES,
            primaryType: 'Release',
            message: {
              sourceChainId: payload.sourceChainId,
              burnTxHash: payload.burnTxHash,
              burnNonce: payload.burnNonce,
              recipient: payload.recipient,
              grossAmount: payload.grossAmount,
            },
          }),
        ),
      );
    },
  };
}
