# Security Policy

## Scope

This policy covers the smart contracts in `contracts/src/` and the bridge backend in `backend/`:

- `WKRON` (`contracts/src/tokens/WKRON.sol`)
- `KronUSDT` (`contracts/src/tokens/KronUSDT.sol`)
- `KronSwapFactory` (`contracts/src/swap/core/KronSwapFactory.sol`)
- `KronSwapPair` (`contracts/src/swap/core/KronSwapPair.sol`)
- `KronSwapERC20` (`contracts/src/swap/core/KronSwapERC20.sol`)
- `KronSwapRouter02` / `KronSwapLiquidity` (`contracts/src/swap/periphery/`)
- `KronBridgeVault` (`contracts/src/bridge/KronBridgeVault.sol`)
- `KronBridge` / `KronBridgeSecurity` (`contracts/src/bridge/`)

## Trust and Admin Model

- All deployed contracts are immutable and non-upgradeable (no proxy pattern).
- `WKRON` has no owner or privileged functions.
- `KronSwapFactory.feeToSetter` can only call `setFeeTo(address)` and `setFeeToSetter(address)` (the latter rejects the zero address). Enabling `feeTo` directs 1/6 of subsequent LP fee growth (0.05% out of the fixed 0.30% swap fee) as newly minted LP shares when pools process `mint` or `burn` calls. `feeToSetter` cannot pause swaps, change the 0.30% fee rate, or withdraw pool reserves.
- `KronBridgeVault` (BSC) holds no admin withdrawal function for locked user principal (`lockedPrincipal`); `admin` may only collect accumulated withdrawal fees (`collectedFees`), update signer set/threshold, limits, fee/min-deposit config, and pause/unpause. Because `admin` can replace bridge signers, treat `admin` as a release authority (cold wallet or multisig).
- `KronUSDT` (KRON) tracks each minter's `active`, `canBurnFrom`, `cap`, and `minted` ledger separately so `KronBridge` burns are capped at `minterMinted(KronBridge)` and local collateral minters (`canBurnFrom = false`) cannot burn third-party wallets or Swap pools without allowance.
- Both `KronBridgeVault` and `KronBridge` support manual on-chain `pause()` by `admin` or `pauser` and `unpause()` by `admin` only.

## Reporting a Vulnerability

Do not open a public GitHub issue for security vulnerabilities.

Submit reports privately through [GitHub Security Advisories](https://github.com/kron-chain/kron-hub/security/advisories/new) with affected contract paths, impact details, and a reproduction or Foundry test case.
