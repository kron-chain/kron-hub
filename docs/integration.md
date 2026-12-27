# 前端与后端对接规范

本文档面向独立维护的前端团队以及后续在 `kron-hub/backend/` 中构建索引/行情/聚合服务的后端开发者。

## 1. 集成产物

- **主网正式地址表**见 [`deployments/89600.json`](../deployments/89600.json)。确认钱包连接的是 `89600` 后，再使用 `wkron`、`factory`、`router02` 和 `multicall3`。各合约的源码与交易回执见[部署记录](../deployments/README.md)。
- `feeToSetter` 和 `feeTo` 记录部署时的值。展示当前协议费配置时请读取工厂的同名方法。
- **标准 ABI 文件**：`deployments/abis/` 目录下直接提供 `WKRON.json`、`KronSwapFactory.json`、`KronSwapPair.json`、`KronSwapRouter02.json`（包含事件及各合约声明的自定义错误）。

## 2. 核心参数与兼容约定

| 参数 | 值 / 规则 |
| :--- | :--- |
| `INIT_CODE_PAIR_HASH` | `0xe5be04e1a22b268be1643723b6b9b93fd6ab5fe94278099abf1ea1b80952ae29`（亦可链上调用 `factory.INIT_CODE_PAIR_HASH()` 读取） |
| 交易手续费 | 固定 `0.30%`（报价系数 `997 / 1000`） |
| 初始最小锁定流动性 | `MINIMUM_LIQUIDITY = 1000`（首次建池永久锁入 `address(0)`） |
| LP 代币元信息 | `name = "KRON Swap LP"`，`symbol = "KRON-LP"`，`decimals = 18` |
| EIP-2612 `permit` 域 | `name = "KRON Swap LP"`，`version = "1"`，`chainId = 89600/89601`，`verifyingContract = pair` |

### 方法签名兼容说明

`KronSwapRouter02` 保留标准 Uniswap V2 Router02 方法签名。使用 `viem` 或 `wagmi` 时加载本仓库的 ABI 和当前链的正式地址表。

- **池子地址**优先读取 `factory.getPair(tokenA, tokenB)`。返回零地址表示尚未建池。离线推算时使用 KRON 工厂地址和上表的创建码哈希。`@uniswap/v2-sdk` 的 `Pair.getAddress` 和 `computePairAddress` 使用 Uniswap 的固定哈希，即使传入 KRON 工厂也会算错。
- **流动性份额签名授权**（`permit`）使用上表中的 `KRON Swap LP`、版本 `1`、当前链 ID 和实际池子地址。授权给路由时，`spender` 填本链 `router02`。
- `router.WETH()` 返回链上 **`WKRON`** 合约地址。
- **支付 KRON** 时，仅 `addLiquidityETH`、`swapExactETHForTokens`、`swapETHForExactTokens` 和 `swapExactETHForTokensSupportingFeeOnTransferTokens` 可以附带非零 `value`。指定买入数量时传入最多愿意支付的 KRON，多余部分会退回。
- **收取 KRON** 时，卖币换 KRON 或撤池（含签名授权和扣税币版本）必须省略 `value` 或填 `0`，附带非零金额会回滚。
- `KRON <-> WKRON` 1:1 包装/解包直接调用 `WKRON.deposit()`（附带 `value`）和 `WKRON.withdraw(wad)`，不经 Router、零手续费。
- 涉及转账扣税代币时，前端应切换调用 `*SupportingFeeOnTransferTokens` 系列接口。扣税币撤池时，`amountTokenMin` 检查的是池子转出的数量，用户扣税后实收可能更少。

## 3. 零后端批量查询（Multicall3）

KRON 主网与测试网创世块均预置 `Multicall3`（`0xcA11bde05977b3631167028862bE2a173976CA11`）。前端冷启动阶段无需后端即可在单次 RPC 请求中聚合查询：
1. 读取 `factory.getPair(tokenA, tokenB)` 或本地用 `CREATE2` + `INIT_CODE_PAIR_HASH` 离线算出池子地址；
2. 批量调用各池子 `getReserves()` 与 `totalSupply()`，结合 `997 / 1000` 公式在客户端实时计算 1~3 跳报价与价格影响；
3. 批量调用用户各代币 `balanceOf` 与对 `router02` 的 `allowance`。

## 4. 后端事件索引与自定义错误解码

### 链上索引事件（100% 兼容标准 V2 Topic0）

- `KronSwapFactory`：`PairCreated(address indexed token0, address indexed token1, address pair, uint256)`
- `KronSwapPair`：
  - `Mint(address indexed sender, uint256 amount0, uint256 amount1)`
  - `Burn(address indexed sender, uint256 amount0, uint256 amount1, address indexed to)`
  - `Swap(address indexed sender, uint256 amount0In, uint256 amount1In, uint256 amount0Out, uint256 amount1Out, address indexed to)`
  - `Sync(uint112 reserve0, uint112 reserve1)`
- `WKRON`：`Deposit(address indexed dst, uint256 wad)`、`Withdrawal(address indexed src, uint256 wad)`，并同步触发标准 ERC-20 `Transfer` 事件。

### 错误解码注意事项

本仓库 Swap 核心与路由合约使用 Solidity `0.8.24` **Custom Errors**（而非老式 `"UniswapV2: ..."` 字符串回滚）。常见错误如下，均已包含在 `deployments/abis/*.json` 中，前端/后端使用 `viem` `decodeErrorResult` 或 `ethers` v6 `Interface.parseError` 即可解析。WKRON 和转账辅助库仍会返回字符串错误，前端也要处理这类失败。
- 路由层：`DeadlineExpired()`、`InsufficientOutputAmount()`、`ExcessiveInputAmount()`、`InsufficientAAmount()`、`InsufficientBAmount()`、`InvalidPath()`
- 池子层：`InsufficientLiquidity()`、`KInvariantFailed()`、`PermitExpired()`、`InvalidPermitSignature()`、`ReserveOverflow()`
- 工厂/部署校验：`PairAlreadyExists()`、`IdenticalAddresses()`、`InitCodeHashMismatch()`
