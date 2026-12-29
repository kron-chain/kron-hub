# KRON Genesis Predeploys and Active EVM Precompiles

Canonical reference for contracts built into KRON Mainnet (`89600`) and Testnet / Devnet (`89601`) from genesis (`cancunTime = 0`, `parlia.purePoA = true`, matching `PrecompiledContractsCancunForBSC` in `kron-chain`):

- Machine-readable manifest: [`deployments/precompiles.json`](../deployments/precompiles.json)
- Solidity constants library: [`contracts/src/common/KronPrecompiles.sol`](../contracts/src/common/KronPrecompiles.sol)
- Backend TypeScript constants: [`backend/src/config/precompiles.ts`](../backend/src/config/precompiles.ts)

## Genesis Predeployed Utility Contracts

Injected into genesis `alloc` with identical addresses on `89600` and `89601`:

| Contract | Address | Role |
| --- | --- | --- |
| `Multicall3` | `0xcA11bde05977b3631167028862bE2a173976CA11` | Batch read-only `eth_call`, block metadata, and native `KRON` balances (`aggregate3`, `getEthBalance`) |
| `DeterministicDeploymentProxy` | `0x4e59b44847b379578588920cA78FbF26c0B4956C` | Nick's `CREATE2` factory (Foundry default deterministic deployer) |
| `SafeSingletonFactory` | `0x914d7Fec6aaC8cd542e72Bca78B30650d45643d7` | Deterministic deployer for canonical Safe multisig singletons |

## Active EVM Precompiled Contracts

Executed natively by `kron-geth` with no on-chain bytecode:

### Standard Ethereum Cancun Precompiles (`0x01`..`0x0A`)

| Address | Name | Standard | Purpose |
| --- | --- | --- | --- |
| `0x0000000000000000000000000000000000000001` | `ecRecover` | Ethereum Frontier | Recover signer address from secp256k1 ECDSA signature |
| `0x0000000000000000000000000000000000000002` | `sha256` | Ethereum Frontier | SHA-256 digest |
| `0x0000000000000000000000000000000000000003` | `ripemd160` | Ethereum Frontier | RIPEMD-160 digest |
| `0x0000000000000000000000000000000000000004` | `identity` | Ethereum Frontier | Memory byte copy (`datacopy`) |
| `0x0000000000000000000000000000000000000005` | `modexp` | EIP-198 / EIP-2565 | Arbitrary-precision modular exponentiation |
| `0x0000000000000000000000000000000000000006` | `bn256Add` | EIP-196 / EIP-1108 | `alt_bn128` elliptic curve point addition |
| `0x0000000000000000000000000000000000000007` | `bn256ScalarMul` | EIP-196 / EIP-1108 | `alt_bn128` scalar multiplication |
| `0x0000000000000000000000000000000000000008` | `bn256Pairing` | EIP-197 / EIP-1108 | `alt_bn128` bilinear pairing check (ZK-SNARK verification) |
| `0x0000000000000000000000000000000000000009` | `blake2f` | EIP-152 | BLAKE2b `F` compression function |
| `0x000000000000000000000000000000000000000A` | `kzgPointEvaluation` | EIP-4844 | KZG polynomial commitment point evaluation |

### Parlia / BSC Extension Precompiles (`0x64`..`0x69`)

| Address | Name | Fork Origin | Purpose |
| --- | --- | --- | --- |
| `0x0000000000000000000000000000000000000064` | `tmHeaderValidate` | BSC Parlia | Tendermint block header validation |
| `0x0000000000000000000000000000000000000065` | `iavlMerkleProofValidate` | BSC Parlia (Plato) | IAVL Merkle proof verification |
| `0x0000000000000000000000000000000000000066` | `blsSignatureVerify` | BSC Parlia (Luban / BEP-126) | BLS12-381 aggregate signature verification |
| `0x0000000000000000000000000000000000000067` | `cometBFTLightBlockValidate` | BSC Parlia (Hertz) | CometBFT light-client block validation |
| `0x0000000000000000000000000000000000000068` | `verifyDoubleSignEvidence` | BSC Parlia (Feynman) | Double-sign evidence verification |
| `0x0000000000000000000000000000000000000069` | `secp256k1SignatureRecover` | BSC Parlia (Feynman) | Extended `secp256k1` signature recovery |

## Inactive Items (Important Notes)

- **No BSC PoSA system contracts**: Under `purePoA = true`, BSC staking/governance system contracts (`0x1000` `BSCValidatorSet`, `0x1001` `SlashIndicator`, `0x2002` `StakeHub`, etc.) are intentionally omitted.
- **Post-Cancun precompiles inactive**: `0x0100` (`p256Verify` / RIP-7212 / EIP-7951) and `0x0B`..`0x11` (Prague EIP-2537 BLS12-381 curve operations) are not enabled under the current Cancun genesis schedule.
