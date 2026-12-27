# KRON Hub (`kron-hub`)

KRON 公链（主网 `chainId = 89600` / 测试网 `chainId = 89601`）官方基础设施合约与后端仓库。

一期交付 **Swap 合约套件**（保留 Uniswap V2 标准方法与事件签名，池地址计算和签名授权需使用 KRON 参数）及包装原生币 **`WKRON`**；前端由独立仓库维护，后续新增其他基础设施模块（如水龙头、质押、跨链辅助合约）在 `contracts/src/` 下平级扩展，行情/统计/聚合后端服务在根目录 `backend/` 下扩展。

## KRON 主网（89600）

2026-12-27，WKRON、KronSwapFactory、KronSwapRouter02 已部署，三个合约的源码均在 Blockscout 通过完整验证（Full Match）。协议费已开启。核验时（区块 `600174`）还没有交易池。

- 前后端接入请使用[正式地址表](deployments/89600.json)和[合约 ABI](deployments/abis/)。
- [主网部署记录](deployments/README.md)列出合约地址、源码及交易回执。使用已有部署无需再次运行部署命令。

## 文档导航

- 部署运维与协议费管理：[`docs/deployment.md`](docs/deployment.md)
- 前端与后端对接规范（ABI、Multicall3、事件与错误解码）：[`docs/integration.md`](docs/integration.md)
- 部署产物与 ABI 说明：[`deployments/README.md`](deployments/README.md)
- Agent 协作与工程约束：[`AGENTS.md`](AGENTS.md)

## 一期合约清单

| 合约 | 路径 | 运行时体积 | 职责 |
| :--- | :--- | :--- | :--- |
| `WKRON` | `contracts/src/tokens/WKRON.sol` | `2,607 B` | 原生 `KRON` 1:1 ERC-20 包装（仅 `receive()`、支持合约钱包提现、发完整 `Transfer` 事件） |
| `KronSwapERC20` | `contracts/src/swap/core/KronSwapERC20.sol` | `2,786 B` | `KRON-LP` 份额代币与 EIP-2612 `permit` 签名授权 |
| `KronSwapPair` | `contracts/src/swap/core/KronSwapPair.sol` | `10,044 B` | 恒定乘积 `x*y=k` 池子、0.30% 费率、1/6 可选协议费、TWAP 价格累加与闪电兑换 |
| `KronSwapFactory` | `contracts/src/swap/core/KronSwapFactory.sol` | `12,337 B` | `CREATE2` 交易对注册工厂与协议费管理员控制 |
| `KronSwapRouter02` | `contracts/src/swap/periphery/KronSwapRouter02.sol` | `16,178 B` | 流动性加减、单/多跳兑换、原生 `KRON` 路由与扣税代币支持 |

## 常用命令

```bash
# 编译合约并检查 EIP-170 字节码体积（零警告门禁）
make build

# 运行全量 Foundry 单元测试与集成测试
make test

# 导出 ABI 到 deployments/abis/
make export-abi

# 在模拟链（89601）上执行部署脚本演练
DEPLOYER_PRIVATE_KEY= WKRON_ADDRESS= FEE_TO_SETTER= FEE_TO= make dry-run

# 仅在本地开发网（89601）新建一套合约时使用
make deploy-local
```
