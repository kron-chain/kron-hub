# Integration Guide

## Artifacts

- Mainnet addresses: [`deployments/89600.json`](../deployments/89600.json) (verify the connected wallet is on chain ID `89600` before using `wkron`, `factory`, `router02`, and `multicall3`). `feeToSetter` and `feeTo` in the JSON record initial deployment values; query `factory.feeToSetter()` and `factory.feeTo()` on-chain for current state.
- ABIs: `deployments/abis/WKRON.json`, `KronSwapFactory.json`, `KronSwapPair.json`, and `KronSwapRouter02.json` (include events and Solidity `0.8.24` custom errors).

## Protocol Constants

| Parameter | Value |
| --- | --- |
| `INIT_CODE_PAIR_HASH` | `0xe5be04e1a22b268be1643723b6b9b93fd6ab5fe94278099abf1ea1b80952ae29` (also readable via `factory.INIT_CODE_PAIR_HASH()`) |
| Swap fee | `0.30%` (`997 / 1000` quote factor) |
| `MINIMUM_LIQUIDITY` | `1000` (permanently locked at `address(0)` on initial mint) |
| LP token metadata | `name = "KRON Swap LP"`, `symbol = "KRON-LP"`, `decimals = 18` |
| EIP-2612 `permit` domain | `name = "KRON Swap LP"`, `version = "1"`, `chainId = 89600` or `89601`, `verifyingContract = pair` |

## Router and SDK Compatibility

`KronSwapRouter02` preserves canonical Uniswap V2 Router02 function signatures and selectors so `viem`, `wagmi`, wallets, and Blockscout decode calls directly.

- Pair addresses: prefer `factory.getPair(tokenA, tokenB)` (returns `address(0)` if the pool does not exist). When deriving `CREATE2` addresses off-chain, pass the KRON factory address and the `INIT_CODE_PAIR_HASH` above. Do not rely on `@uniswap/v2-sdk`'s `Pair.getAddress` or `computePairAddress`, which hardcode Ethereum Uniswap V2's init-code hash.
- Permit signatures: sign EIP-2612 `permit` against the domain above with `spender` set to `router02`.
- Wrapped native token: `router.WETH()` returns the `WKRON` contract address.
- Sending native `KRON`: only `addLiquidityETH`, `swapExactETHForTokens`, `swapETHForExactTokens`, and `swapExactETHForTokensSupportingFeeOnTransferTokens` accept non-zero `msg.value`. For exact-output buys, pass the maximum `KRON` you are willing to spend; unspent native `KRON` is refunded.
- Receiving native `KRON`: selling tokens for `KRON` or removing liquidity for `KRON` (including permit and fee-on-transfer variants) must send `value = 0`; non-zero `msg.value` reverts.
- Wrapping and unwrapping: call `WKRON.deposit()` (with `msg.value`) and `WKRON.withdraw(wad)` directly with zero swap fee.
- Fee-on-transfer tokens: use the `*SupportingFeeOnTransferTokens` entrypoints. When removing liquidity from a taxed token pool, `amountTokenMin` checks the amount transferred out by the pair before any transfer tax is deducted on receipt.

## Batch Reads with `Multicall3`

KRON mainnet and devnet predeploy `Multicall3` at `0xcA11bde05977b3631167028862bE2a173976CA11`. Frontends can batch state reads in a single RPC call:

1. Resolve pair addresses via `factory.getPair(tokenA, tokenB)` (or off-chain `CREATE2` with `INIT_CODE_PAIR_HASH`).
2. Fetch `getReserves()` and `totalSupply()` across active pools to quote 1-3 hop routes locally using the `997 / 1000` invariant.
3. Fetch user token `balanceOf` and `allowance` for `router02`.

## Events and Error Decoding

All core events match Uniswap V2 `topic0` hashes:

- `KronSwapFactory`: `PairCreated(address indexed token0, address indexed token1, address pair, uint256)`
- `KronSwapPair`:
  - `Mint(address indexed sender, uint256 amount0, uint256 amount1)`
  - `Burn(address indexed sender, uint256 amount0, uint256 amount1, address indexed to)`
  - `Swap(address indexed sender, uint256 amount0In, uint256 amount1In, uint256 amount0Out, uint256 amount1Out, address indexed to)`
  - `Sync(uint112 reserve0, uint112 reserve1)`
- `WKRON`: `Deposit(address indexed dst, uint256 wad)`, `Withdrawal(address indexed src, uint256 wad)`, plus standard ERC-20 `Transfer` events.

Swap core and router contracts revert with Solidity `0.8.24` custom errors included in `deployments/abis/*.json` (decode with `viem`'s `decodeErrorResult` or `ethers` v6 `Interface.parseError`). `WKRON` and `TransferHelper` still revert with string messages, so callers should handle both custom errors and revert strings.

- Router: `DeadlineExpired()`, `InsufficientOutputAmount()`, `ExcessiveInputAmount()`, `InsufficientAAmount()`, `InsufficientBAmount()`, `InvalidPath()`
- Pair: `InsufficientLiquidity()`, `KInvariantFailed()`, `PermitExpired()`, `InvalidPermitSignature()`, `ReserveOverflow()`
- Factory / constructor: `PairAlreadyExists()`, `IdenticalAddresses()`, `InitCodeHashMismatch()`

## Genesis Predeploys and Precompiles

See [`docs/precompiles.md`](precompiles.md) and [`deployments/precompiles.json`](../deployments/precompiles.json) for KRON's canonical genesis predeploys (`Multicall3`, `CREATE2`, `SafeSingletonFactory`) and active Cancun + Parlia EVM precompiles. Both frontend and `backend/` should consume these canonical addresses instead of hardcoding magic literals.

## Cross-Chain Bridge (`BSC <-> KRON USDT`)

### On-Chain Flows and Multicall3 Batching

- **Addresses & ABIs**: Read `deployments/bridge/56.json` (`usdt`, `vault`) and `deployments/bridge/89600.json` (`usdt`, `bridge`) along with `deployments/abis/KronUSDT.json`, `KronBridgeVault.json`, and `KronBridge.json`.
- **BSC -> KRON (deposit)**: Approve BSC USDT to `KronBridgeVault`, then call `deposit(amount, kronRecipient)`. Defaults: `0` deposit fee, `5 USDT` minimum; empty KRON wallets depositing `>= 10 USDT` qualify for a non-blocking `0.02 KRON` gas drop when the reserve is funded. Eligibility uses the current native balance.
- **KRON -> BSC (withdraw)**: Call `KronBridge.burn(amount, bscRecipient)` directly—**no prior `KronUSDT.approve` is needed**. Defaults: `10 USDT` minimum burn, `1 USDT` fixed fee deducted on BSC release. Burns are capped on-chain by `KronUSDT.minterMinted(bridge)` (`bridgedSupplyWei`) and both issuance channels share that exit capacity. Local issuance does not increase the BSC reserve.
- **Multicall3**: `backend/` batches multi-view reads across both BSC and KRON via `Multicall3` (`0xcA11bde05977b3631167028862bE2a173976CA11`), collapsing accounting checks (BSC 4-in-1 + KRON 3-in-1, including block heights), `/healthz` (BSC 5-in-1 + KRON 4-in-1), `/api/v1/bridge/info` (BSC 6-in-1 + KRON 9-in-1), and pending-queue deduplication into single-block calls.

### Backend Read-Only HTTP API

| Endpoint | Description |
| --- | --- |
| `GET /healthz` | Service health, scan cursors, contract pause states, reserve accounting snapshot (`accounting.ok` comparing BSC `lockedPrincipal` vs `kronBridgedSupplyWei`, plus `kronUsdtTotalSupplyWei`), and relayer gas balances |
| `GET /api/v1/bridge/info` | Chain IDs, contract addresses, minimum amounts, withdrawal fee, gas-drop config, single/UTC-day limits, `kron.bridgedSupplyWei` (available BSC exit reserve), and `kron.totalSupplyWei` (5s cache; 1 `Multicall3` per chain) |
| `GET /api/v1/bridge/status?txHash=0x...` | Transfer status (`DETECTED` / `VERIFIED` / `SUBMITTED` / `COMPLETED` / `RATE_LIMITED` / `FAILED_ALERT`), fee, net amount, gas dropped, and target tx hash |
| `GET /api/v1/bridge/history?address=0x...&limit=20&offset=0` | Paginated bidirectional transfer history for a sender or recipient address |

### Interpreting bridge responses

- Expect HTTP 503 before the first successful poll, after a failed poll or halt, on a failed accounting or health read, or when the last successful poll is at least the greater of 60 seconds and three poll intervals old. `lastTickAt` is the last successful poll time in Unix milliseconds. If health data cannot be read, only `ok: false` and a public error message are returned. Check pause and low-gas flags separately.
- Only `COMPLETED` contains confirmed settlement amounts. A matching target event must come from the configured bridge or vault and match the source nonce, transaction hash, recipient and gross amount. Use `targetTxHash` for the actual settlement transaction, which may differ from the first submission. Amounts are decimal strings in the token's smallest units.
- `RATE_LIMITED` also covers temporary RPC failures and orders waiting for settlement evidence. A processed nonce alone never completes an order. The relayer checks the saved receipt first and can search indexed target events one block range per poll if the actual hash is missing. `FAILED_ALERT` needs [operator review](deployment.md#relayer-operations-and-recovery). Treat `errorMessage` as display text and use `status` for control flow.

### Bridge Custom Errors

Exported in `deployments/abis/KronUSDT.json`, `KronBridgeVault.json`, and `KronBridge.json`:
`MinterCapExceeded(address,uint256,uint256)`, `ExceedsMinterMinted(address,uint256,uint256)`, `BridgePaused()`, `AlreadyProcessed(uint256)`, `AmountBelowMinimum(uint256,uint256)`, `SingleLimitExceeded(uint256,uint256)`, `DailyLimitExceeded(uint256,uint256)`, `InvalidSignatureCount()`, `InvalidSignature()`, `UnsortedOrDuplicateSigner()`, `InsufficientCollectedFees(uint256,uint256)`, `PrincipalInvariantViolation()`.
