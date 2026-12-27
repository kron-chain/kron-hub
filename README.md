# KRON Hub (`kron-hub`)

KRON 公链（主网 `chainId = 89600` / 测试网 `chainId = 89601`）官方基础设施合约与后端仓库。

一期交付 **Swap 合约套件**（100% 兼容 Uniswap V2 ABI 与事件）及包装原生币 **`WKRON`**；前端由独立仓库维护，后续新增其他基础设施模块（如水龙头、质押、跨链辅助合约）在 `contracts/src/` 下平级扩展，行情/统计/聚合后端服务在根目录 `backend/` 下扩展。

## 文档导航

- 部署运维与 Safe 多签治理：[`docs/deployment.md`](docs/deployment.md)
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
make dry-run

# 部署到本地开发网（89601）或 KRON 主网（89600，自动在 Blockscout 验证源码）
make deploy-local
make deploy-mainnet
```
