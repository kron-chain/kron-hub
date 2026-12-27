# KRON Hub (`kron-hub`)

Wrapped native token (`WKRON`) and Uniswap V2-compatible AMM contracts (`KronSwap`) for KRON (`chainId = 89600`).

## Mainnet Contracts (`89600`)

All three contracts are deployed on KRON Mainnet and verified (Full Match) on Blockscout. See [`deployments/89600.json`](deployments/89600.json) for machine-readable addresses, [`deployments/abis/`](deployments/abis/) for ABIs, and [`deployments/README.md`](deployments/README.md) for deployment transactions.

| Contract | Address |
| --- | --- |
| `WKRON` | [`0x039e2241A48Df1daf399B09F8a257E9755e93645`](https://scan.kron.homes/address/0x039e2241A48Df1daf399B09F8a257E9755e93645?tab=contract) |
| `KronSwapFactory` | [`0xf739a95aD119CcD6D3FF50604151dDa02982A32d`](https://scan.kron.homes/address/0xf739a95aD119CcD6D3FF50604151dDa02982A32d?tab=contract) |
| `KronSwapRouter02` | [`0x947BdC3B035e266f5A2225DE36F4Fd5d1AeBA0d0`](https://scan.kron.homes/address/0x947BdC3B035e266f5A2225DE36F4Fd5d1AeBA0d0?tab=contract) |
| `Multicall3` (genesis) | [`0xcA11bde05977b3631167028862bE2a173976CA11`](https://scan.kron.homes/address/0xcA11bde05977b3631167028862bE2a173976CA11) |

- `INIT_CODE_PAIR_HASH`: `0xe5be04e1a22b268be1643723b6b9b93fd6ab5fe94278099abf1ea1b80952ae29`

## Source Layout

| Contract | Path | Runtime Size | Role |
| --- | --- | --- | --- |
| `WKRON` | `contracts/src/tokens/WKRON.sol` | `2,607 B` | 1:1 ERC-20 wrapper for native `KRON` (`receive()` deposit, low-level `call` withdraw, ERC-20 `Transfer` on mint/burn) |
| `KronSwapERC20` | `contracts/src/swap/core/KronSwapERC20.sol` | `2,786 B` | `KRON-LP` pool share token with EIP-2612 `permit` |
| `KronSwapPair` | `contracts/src/swap/core/KronSwapPair.sol` | `10,044 B` | Constant-product pool (`0.30%` fee, optional 1/6 protocol share, TWAP cumulative prices, flash swaps) |
| `KronSwapFactory` | `contracts/src/swap/core/KronSwapFactory.sol` | `12,337 B` | `CREATE2` pair registry and protocol fee configuration |
| `KronSwapRouter02` | `contracts/src/swap/periphery/KronSwapRouter02.sol` | `16,178 B` | Liquidity management, multi-hop swaps, native `KRON` routing, and fee-on-transfer token support |

## Build and Test

Requires [Foundry](https://book.getfoundry.sh/) (`forge`, `cast`) and `jq`.

```bash
# Compile contracts and print EIP-170 runtime sizes
make build

# Run unit and integration tests
make test

# Export ABIs to deployments/abis/
make export-abi

# Simulate deployment against chain ID 89601 without writing files
DEPLOYER_PRIVATE_KEY= WKRON_ADDRESS= FEE_TO_SETTER= FEE_TO= make dry-run

# Deploy to local devnet (chain ID 89601)
make deploy-local
```

## Documentation

- Integration guide (ABIs, `CREATE2` pair derivation, `Multicall3`, events, custom errors): [`docs/integration.md`](docs/integration.md)
- Deployment, verification, and fee administration: [`docs/deployment.md`](docs/deployment.md)
- Deployment registry and artifact layout: [`deployments/README.md`](deployments/README.md)
- Security model and vulnerability disclosure: [`SECURITY.md`](SECURITY.md)
- License: GPL-3.0-or-later ([`LICENSE`](LICENSE))
