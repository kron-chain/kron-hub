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
