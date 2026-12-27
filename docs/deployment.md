# Swap 合约部署与治理手册

本文档面向部署运维与安全复核人员，覆盖 KRON 本地/测试网（`89601`）与主网（`89600`）的部署流程、Blockscout 源码验证、上线后链上核验以及协议费管理。

**主网已部署并完成 Full Match。** 使用[现有地址](../deployments/89600.json)或[核对部署交易](../deployments/README.md)时无需广播。下方部署步骤仅用于新建合约。单独补验已有合约请直接跳到[源码验证](#单独验证已有合约)。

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
| `WKRON_ADDRESS` | 可选 | 留空或零地址会新建 WKRON。复用时先核对本链官方地址，脚本还要求该地址的运行代码与本仓库编译的 WKRON 完全一致，否则报 `InvalidWkron`。其他编译版本和代理不自动兼容 |
| `FEE_TO_SETTER` | **主网必填** | 协议费管理员地址。主网（`89600`）需要显式指定非零地址，可用普通钱包或 Safe 多签。缺失或为零时脚本会回滚 `MainnetRequiresFeeToSetter()`；测试网留空默认指向部署者 |
| `FEE_TO` | 可选 | 协议费接收地址。留空或零地址表示不开启协议费。只有部署账户也是管理员时才能填写非零地址，否则脚本报 `FeeToRequiresDeployerAsSetter`。管理员可在部署后单独调用 `setFeeTo` |

非空的地址配置必须能解析为地址。使用 Keystore 时确保 `DEPLOYER_PRIVATE_KEY` 为空，避免脚本选用其他账户。

主网导入加密 Keystore 示例：

```bash
cast wallet import kron-deployer --interactive
```

## 3. 标准部署流程

### 步骤 1：本地模拟演练（不发链上交易）

```bash
# 只测试新建合约时，使用空配置，避免加载主网收款地址。
DEPLOYER_PRIVATE_KEY= WKRON_ADDRESS= FEE_TO_SETTER= FEE_TO= make dry-run
```

演练只在终端显示模拟结果，不创建或覆盖任何地址表。离线演练没有链上已有的合约，`WKRON_ADDRESS` 应留空。复用已有合约时，可指定对应的 `--rpc-url` 演练，省略 `--broadcast`。

### 步骤 2：本地 / 测试网（`89601`）部署

```bash
set -a && source contracts/.env && set +a
make deploy-local
```

### 步骤 3：KRON 主网（`89600`）部署与 Blockscout 开源验证

先检查部署钱包、管理员和节点报价。从仓库根目录进入 `contracts/` 后执行，让源码路径保持为 `src/...`。显式传入部署钱包地址可避免演练使用 Foundry 默认地址。如果配置了非零 `FEE_TO`，该钱包必须与管理员一致。

```bash
(
  set -e
  cd contracts
  set -a
  source ./.env
  set +a
  test -z "$DEPLOYER_PRIVATE_KEY"
  DEPLOYER=$(cast wallet address --account kron-deployer)
  forge script script/DeploySwap.s.sol:DeploySwap --root . \
    --rpc-url kron_mainnet --account kron-deployer --sender "$DEPLOYER" \
    --legacy --with-gas-price 1gwei --slow \
    --broadcast --verify --verifier blockscout \
    --verifier-url https://scan.kron.homes/api/
)
```

上面的命令会发送真实交易。首次主网部署使用了 `1 Gwei`，后续以节点要求为准。演练时去掉 `--broadcast` 和验证参数。

### 单独验证已有合约

自动验证失败或只显示部分匹配时，不要重新部署。以下命令针对本次主网部署，从仓库根目录运行。使用创建时的构造参数。若核验新部署，将 `TABLE` 换为本次交易对应的待核验文件，先比对回执。

```bash
(
  set -e
  cd contracts
  TABLE=../deployments/89600.json
  WKRON=$(jq -er .wkron "$TABLE")
  FACTORY=$(jq -er .factory "$TABLE")
  ROUTER=$(jq -er .router02 "$TABLE")
  ADMIN=$(jq -er .feeToSetter "$TABLE")

  verify_kron_source() {
    forge verify-contract --root . --chain 89600 --verifier blockscout \
      --verifier-url https://scan.kron.homes/api/ \
      --skip-is-verified-check --watch "$@"
  }

  verify_kron_source "$WKRON" src/tokens/WKRON.sol:WKRON
  verify_kron_source "$FACTORY" src/swap/core/KronSwapFactory.sol:KronSwapFactory \
    --constructor-args "$(cast abi-encode 'constructor(address)' "$ADMIN")"
  verify_kron_source "$ROUTER" src/swap/periphery/KronSwapRouter02.sol:KronSwapRouter02 \
    --constructor-args "$(cast abi-encode 'constructor(address,address)' "$FACTORY" "$WKRON")"
)
```

从仓库根目录直接验证可能把 `contracts/src/...` 写入编译元数据，导致源码一致但只得到部分匹配。使用上面的工作目录和 `--root .` 可保留原始路径。仅有 `Pass - Verified` 还要再核对完整验证标志。

## 4. 上线后链上核验清单

广播模式会先生成 `deployments/<chainId>.pending.json`。即使广播失败，该文件也可能存在。正式地址表保持不变。请先确认本次广播的交易回执全部成功，逐个比对新建合约的地址，再检查链上状态。如果只发生了部分交易，先核实已创建的合约，避免重复部署。

以下以主网为例。测试网使用 `89601` 和对应 RPC，跳过主网浏览器验证。

```bash
RPC=https://rpc.kron.homes
TABLE=deployments/89600.pending.json  # 复核已发布的部署时改为 deployments/89600.json
ROUTER=$(jq -er .router02 "$TABLE")
FACTORY=$(jq -er .factory "$TABLE")

cast call "$ROUTER" "factory()(address)" --rpc-url "$RPC"
cast call "$ROUTER" "WETH()(address)" --rpc-url "$RPC"
cast call "$FACTORY" "feeToSetter()(address)" --rpc-url "$RPC"
cast call "$FACTORY" "feeTo()(address)" --rpc-url "$RPC"
cast call "$FACTORY" "INIT_CODE_PAIR_HASH()(bytes32)" --rpc-url "$RPC"
```

验收标准：
1. `router.factory()` 等于 `deployments/89600.pending.json` 中的 `factory`；
2. `router.WETH()` 等于本次新建或独立核实的 WKRON 地址，并与 `wkron` 一致；
3. `factory.feeToSetter()` 等于事先确认的管理员，`factory.feeTo()` 等于预期接收地址，未开启时应为零地址；
4. `factory.INIT_CODE_PAIR_HASH()` 等于 `0xe5be04e1a22b268be1643723b6b9b93fd6ab5fe94278099abf1ea1b80952ae29`；
5. 逐个读取 `https://scan.kron.homes/api/v2/smart-contracts/<合约地址>`，确认 `is_fully_verified=true`、`is_partially_verified=false` 且 `is_changed_bytecode=false`；
6. 核对待发布文件的链 ID 和所有字段。确认后再更新正式表，检查差异后将正式表和 ABI 同步给前后端。不要提交待核验文件。

```bash
# 测试网将 89600 换成 89601。已有正式表时先检查是否应替换。
mv -i deployments/89600.pending.json deployments/89600.json
```

## 5. 协议费管理

- **默认状态（`feeTo == address(0)`）**：每笔 Swap 收取 0.30% 手续费，全部留在池中归 LP。
- **开启协议费**：由当前管理员调用 `KronSwapFactory.setFeeTo(recipient)`。开启后手续费仍为 0.30%，其中 0.25% 归 LP，0.05%（即 $\sqrt{k}$ 增量的 1/6）在池子发生 `mint`/`burn` 时铸造为 LP 份额发给 `feeTo`。
- **移交管理权**：由当前管理员调用 `KronSwapFactory.setFeeToSetter(newAdmin)`（不允许设为零地址）。
