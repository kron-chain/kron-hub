# AGENTS

Repository guide for `kron-hub` (KRON on-chain infrastructure contracts and future off-chain `backend/`). The web UI lives in a separate repository and consumes `deployments/` as its external contract.

## Architecture Boundaries

- Place each on-chain domain in its own folder under `contracts/src/<domain>/` (`tokens/`, `swap/`, and future modules such as `faucet/` or `staking/`). Place future off-chain indexing or API services under `backend/`.
- Keep `contracts/` self-contained with an empty `lib/` directory; extend `contracts/test/utils/TestBase.sol` or `contracts/script/utils/ScriptBase.sol` when new Foundry `Vm` cheatcodes are needed.
- Keep Solidity files small and single-responsibility (prefer splitting large contracts via inheritance, as `KronSwapLiquidity` + `KronSwapRouter02` do).

## Lockstep Invariants

1. **Pair Bytecode <-> Init-Code Hash**: Any edit to `KronSwapPair.sol`, `KronSwapERC20.sol`, or compiler settings in `contracts/foundry.toml` alters `KronSwapPair` creation code. Update `KronSwapLibrary.INIT_CODE_PAIR_HASH` in _lockstep_ with `KronSwapFactory.INIT_CODE_PAIR_HASH()` so both `KronSwapLiquidity` constructor enforcement and `test_InitCodePairHashMatchesAndPairForMatches` stay green.
2. **External Selectors <-> Exported ABIs**: Preserve canonical Uniswap V2 public signatures (`WETH()` returning `WKRON`, `*ETH*` router entrypoints, `uniswapV2Call`, and `PairCreated`/`Mint`/`Burn`/`Swap`/`Sync` events) for SDK, wallet, and Blockscout decoding compatibility. Run `make export-abi` in _lockstep_ after any public interface or custom error change so `deployments/abis/*.json` stays exact.
3. **Explicit Mainnet Admin**: KRON mainnet (`chainId = 89600`) requires a nonzero `FEE_TO_SETTER`. An ordinary wallet or a Safe multisig may administer protocol fees.

## Zero-Warning Gate

Before finishing any contract, script, or build-config change, verify every item passes:

1. `make build` exits `0` with zero compiler and `forge-lint` warnings, and every deployable contract holds positive EIP-170 runtime margin (`< 24,576 B`).
2. `make test` passes every suite (`0` failed, `0` skipped).
3. `make export-abi` leaves `deployments/abis/*.json` synchronized with `contracts/out/`.
4. Dry-run checks (`make dry-run`) leave no simulated `deployments/<chainId>.json` in the working tree; promote `<chainId>.pending.json` to `<chainId>.json` only after verifying the broadcast on-chain.

## Commits

Write English Conventional Commits (`<type>(<scope>): <imperative summary>`, lowercase, no trailing period, max 72 chars; omit scope for repo-wide changes). Stop at the local commit unless push or PR creation is requested.

## Disclosed References

- **Deployment & chain governance (`89600` / `89601`)**: Read [`docs/deployment.md`](docs/deployment.md) when broadcasting contracts, verifying source on Blockscout (`scan.kron.homes`), configuring keystore/env inputs, or managing protocol fees (`setFeeTo` / `setFeeToSetter`).
- **Frontend & `backend/` integration**: Read [`docs/integration.md`](docs/integration.md) when building `backend/` indexers/APIs, batching RPC queries through genesis `Multicall3`, decoding custom errors and pool events, or wiring frontend SDKs.
