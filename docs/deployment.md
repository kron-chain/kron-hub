# Swap 合约部署与治理手册

本文档面向部署运维与安全复核人员，覆盖 KRON 本地/测试网（`89601`）与主网（`89600`）的部署流程、Blockscout 源码验证、上线后链上核验以及 Safe 多签协议费治理。

## 1. 网络参数与创世预置

| 项目 | KRON 主网 (`kron`) | 本地 / 测试网 (`tkron`) |
| :--- | :--- | :--- |
| Chain ID | `89600` | `89601` |
| RPC | `https://rpc.kron.homes` | `http://127.0.0.1:8545` |
| 浏览器与验证接口 | `https://scan.kron.homes` / `https://scan.kron.homes/api/` | — |
| 创世 `Multicall3` | `0xcA11bde05977b3631167028862bE2a173976CA11` | `0xcA11bde05977b3631167028862bE2a173976CA11` |
| 创世 Create2 Factory | `0x4e59b44847b379578588920cA78FbF26c0B4956C` | `0x4e59b44847b379578588920cA78FbF26c0B4956C` |
| 创世 Safe Singleton Factory | `0x914d7Fec6aaC8cd542e72Bca78B30650d45643d7` | `0x914d7Fec6aaC8cd542e72Bca78B30650d45643d7` |

## 2. 部署前环境变量与密钥建议

参考 [`contracts/.env.example`](../contracts/.env.example)：

| 变量 | 是否必填 | 说明 |
| :--- | :--- | :--- |
| `DEPLOYER_PRIVATE_KEY` | 本地可选，主网建议改用 Keystore | 部署账户私钥（`0x` 前缀）。主网强烈建议改用 Foundry 加密 Keystore（`--account`），避免明文私钥落盘 |
| `WKRON_ADDRESS` | 可选 | 若链上阶段 3 已提前部署 `WKRON`，填入该地址直接复用；留空则由脚本新部署一份 `WKRON` |
| `FEE_TO_SETTER` | **主网必填** | 协议费管理员地址。主网（`89600`）必须设为 KRON 国库 Safe 多签地址，未设置时脚本会自动回滚 `MainnetRequiresFeeToSetter()`；测试网留空默认指向部署者 |
| `FEE_TO` | 可选 | 协议费接收地址。留空默认为 `0x0`，冷启动阶段 0.30% 交易手续费 100% 归流动性提供者（LP） |

主网导入加密 Keystore 示例：

```bash
cast wallet import kron-deployer --interactive
```

## 3. 标准部署流程

### 步骤 1：本地模拟演练（不发链上交易）

```bash
make dry-run
```

检查终端输出的模拟结果与生成的 `deployments/89601.json` 字段无误后，清理临时演练文件：

```bash
rm -f deployments/89601.json
```

### 步骤 2：本地 / 测试网（`89601`）部署

```bash
set -a && source contracts/.env && set +a
make deploy-local
```

### 步骤 3：KRON 主网（`89600`）部署与 Blockscout 开源验证

确认 `FEE_TO_SETTER` 已设置为国库 Safe 多签地址且部署账户有足够 `KRON` 支付 Gas：

```bash
# 方式 A：使用 Foundry 加密 Keystore（主网推荐）
FEE_TO_SETTER=0x<KRON_TREASURY_SAFE> \
WKRON_ADDRESS=0x<OPTIONAL_EXISTING_WKRON> \
forge script contracts/script/DeploySwap.s.sol:DeploySwap \
  --rpc-url kron_mainnet \
  --account kron-deployer \
  --broadcast \
  --verify \
  --verifier blockscout \
  --verifier-url https://scan.kron.homes/api/ \
  --root contracts

# 方式 B：通过 contracts/.env 变量执行
set -a && source contracts/.env && set +a
make deploy-mainnet
```

若广播成功但自动开源验证因网络抖动失败，可按合约逐个补验：

```bash
# 1. 验证 WKRON（若由本脚本新部署）
forge verify-contract --chain-id 89600 \
  --verifier blockscout --verifier-url https://scan.kron.homes/api/ \
  <WKRON_ADDR> src/tokens/WKRON.sol:WKRON --root contracts

# 2. 验证 KronSwapFactory
forge verify-contract --chain-id 89600 \
  --verifier blockscout --verifier-url https://scan.kron.homes/api/ \
  <FACTORY_ADDR> src/swap/core/KronSwapFactory.sol:KronSwapFactory \
  --constructor-args $(cast abi-encode "constructor(address)" <FEE_TO_SETTER>) \
  --root contracts

# 3. 验证 KronSwapRouter02
forge verify-contract --chain-id 89600 \
  --verifier blockscout --verifier-url https://scan.kron.homes/api/ \
  <ROUTER_ADDR> src/swap/periphery/KronSwapRouter02.sol:KronSwapRouter02 \
  --constructor-args $(cast abi-encode "constructor(address,address)" <FACTORY_ADDR> <WKRON_ADDR>) \
  --root contracts
```

## 4. 上线后链上核验清单

部署脚本会自动写出 `deployments/89600.json`。使用 `cast call` 逐项核对链上真实状态：

```bash
RPC=https://rpc.kron.homes

cast call <ROUTER_ADDR> "factory()(address)" --rpc-url "$RPC"
cast call <ROUTER_ADDR> "WETH()(address)" --rpc-url "$RPC"
cast call <FACTORY_ADDR> "feeToSetter()(address)" --rpc-url "$RPC"
cast call <FACTORY_ADDR> "feeTo()(address)" --rpc-url "$RPC"
cast call <FACTORY_ADDR> "INIT_CODE_PAIR_HASH()(bytes32)" --rpc-url "$RPC"
```

验收标准：
1. `router.factory()` 等于 `deployments/89600.json` 中的 `factory`；
2. `router.WETH()` 等于 `wkron`；
3. `factory.feeToSetter()` 等于国库 Safe 多签地址；
4. `factory.INIT_CODE_PAIR_HASH()` 等于 `0xe5be04e1a22b268be1643723b6b9b93fd6ab5fe94278099abf1ea1b80952ae29`；
5. Blockscout（`https://scan.kron.homes`）上三个合约均显示 Verified；
6. 将 `deployments/89600.json` 与 `deployments/abis/` 提交入库并同步给前端与后端团队。

## 5. 协议费治理（Safe 多签）

- **默认状态（`feeTo == address(0)`）**：每笔 Swap 收取 0.30% 手续费，全部留在池中归 LP。
- **开启协议费**：由国库 Safe 多签调用 `KronSwapFactory.setFeeTo(treasurySafe)`。开启后手续费仍为 0.30%，其中 0.25% 归 LP，0.05%（即 $\sqrt{k}$ 增量的 1/6）在池子发生 `mint`/`burn` 时铸造为 LP 份额发给 `feeTo`。
- **移交管理权**：由当前多签调用 `KronSwapFactory.setFeeToSetter(newSafe)`（不允许设为零地址）。
