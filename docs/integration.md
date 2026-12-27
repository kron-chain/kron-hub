# 前端与后端对接规范

本文档面向独立维护的前端团队以及后续在 `kron-hub/backend/` 中构建索引/行情/聚合服务的后端开发者。

## 1. 集成产物

- **合约地址表**：`deployments/<chainId>.json`（部署后生成，如 `deployments/89600.json`）：
  ```json
  {
    "chainId": 89600,
    "multicall3": "0xcA11bde05977b3631167028862bE2a173976CA11",
    "wkron": "0x...",
    "factory": "0x...",
    "router02": "0x...",
    "feeToSetter": "0x...",
    "feeTo": "0x0000000000000000000000000000000000000000",
    "initCodePairHash": "0xe5be04e1a22b268be1643723b6b9b93fd6ab5fe94278099abf1ea1b80952ae29"
  }
  ```
- **标准 ABI 文件**：`deployments/abis/` 目录下直接提供 `WKRON.json`、`KronSwapFactory.json`、`KronSwapPair.json`、`KronSwapRouter02.json`（均包含事件与 Solidity `0.8.24` Custom Errors 定义）。

## 2. 核心参数与兼容约定

| 参数 | 值 / 规则 |
| :--- | :--- |
| `INIT_CODE_PAIR_HASH` | `0xe5be04e1a22b268be1643723b6b9b93fd6ab5fe94278099abf1ea1b80952ae29`（亦可链上调用 `factory.INIT_CODE_PAIR_HASH()` 读取） |
| 交易手续费 | 固定 `0.30%`（报价系数 `997 / 1000`） |
| 初始最小锁定流动性 | `MINIMUM_LIQUIDITY = 1000`（首次建池永久锁入 `address(0)`） |
| LP 代币元信息 | `name = "KRON Swap LP"`，`symbol = "KRON-LP"`，`decimals = 18` |
| EIP-2612 `permit` 域 | `name = "KRON Swap LP"`，`version = "1"`，`chainId = 89600/89601`，`verifyingContract = pair` |

### 方法签名兼容说明

为直接兼容 `@uniswap/v2-sdk`、`viem`、`wagmi` 以及 Blockscout 方法名解码，`KronSwapRouter02` 完整保留标准 Uniswap V2 Router02 命名：
- `router.WETH()` 返回链上 **`WKRON`** 合约地址。
- 原生 `KRON` 参与流动性或交易时，调用对应 `*ETH*` 方法（如 `addLiquidityETH`、`removeLiquidityETH`、`swapExactETHForTokens`、`swapETHForExactTokens`、`swapExactTokensForETH`、`swapTokensForExactETH`），交易 `value` 字段传原生 `KRON` 数量。
- `KRON <-> WKRON` 1:1 包装/解包直接调用 `WKRON.deposit()`（附带 `value`）和 `WKRON.withdraw(wad)`，不经 Router、零手续费。
- 涉及转账扣税代币时，前端应切换调用 `*SupportingFeeOnTransferTokens` 系列接口。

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

本仓库 Swap 核心与路由合约使用 Solidity `0.8.24` **Custom Errors**（而非老式 `"UniswapV2: ..."` 字符串回滚）。常见错误如下，均已包含在 `deployments/abis/*.json` 中，前端/后端使用 `viem` `decodeErrorResult` 或 `ethers` v6 `Interface.parseError` 即可直接解析：
- 路由层：`DeadlineExpired()`、`InsufficientOutputAmount()`、`ExcessiveInputAmount()`、`InsufficientAAmount()`、`InsufficientBAmount()`、`InvalidPath()`
- 池子层：`InsufficientLiquidity()`、`KInvariantFailed()`、`PermitExpired()`、`InvalidPermitSignature()`、`ReserveOverflow()`
- 工厂/部署校验：`PairAlreadyExists()`、`IdenticalAddresses()`、`InitCodeHashMismatch()`
