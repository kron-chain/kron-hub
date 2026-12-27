# 部署记录与合约接口

## KRON 主网（89600）

2026-12-27 部署。三个合约均已通过 Blockscout 完整验证（Full Match）。点击地址查看源码，点击区块号查看部署交易。

| 合约 | 地址与源码 | 部署区块 |
| --- | --- | ---: |
| WKRON | [`0x039e2241A48Df1daf399B09F8a257E9755e93645`](https://scan.kron.homes/address/0x039e2241A48Df1daf399B09F8a257E9755e93645?tab=contract) | [599788](https://scan.kron.homes/tx/0xffffb68d3ec99dab6e22c8ef9bf34c5a89767e1afb0d4dc4ab0043afd7bf8795) |
| KronSwapFactory | [`0xf739a95aD119CcD6D3FF50604151dDa02982A32d`](https://scan.kron.homes/address/0xf739a95aD119CcD6D3FF50604151dDa02982A32d?tab=contract) | [599790](https://scan.kron.homes/tx/0x0ed3e877732cba626d9870d4356a925125813f1bb86404fabe247cbf46b87aad) |
| KronSwapRouter02 | [`0x947BdC3B035e266f5A2225DE36F4Fd5d1AeBA0d0`](https://scan.kron.homes/address/0x947BdC3B035e266f5A2225DE36F4Fd5d1AeBA0d0?tab=contract) | [599793](https://scan.kron.homes/tx/0xe551824ea2c224e14dfb26dbdfeaac44873e04a2f696bad9b9c51284f1afc60f) |

部署时，协议费管理员和接收地址均为 [`0xF7b6889F904c3ebB6A2344FdaC8CFfafcc6C668c`](https://scan.kron.homes/address/0xF7b6889F904c3ebB6A2344FdaC8CFfafcc6C668c)。工厂在[区块 599795](https://scan.kron.homes/tx/0xdbe0a02d14b28a0aa0055d372b9f86e8a4dbce6684504f24e8b389c42c68ee74)开启了协议费。当前配置以工厂的 `feeToSetter()` 和 `feeTo()` 为准。

区块 `600174` 核验时，`allPairsLength()` 为 `0`。每个交易池都有独立地址，建池后可通过 `factory.getPair(tokenA, tokenB)` 查询。

## 集成文件

[主网正式地址表](89600.json)同时提供创世预置的 Multicall3 地址和交易对创建码哈希。

- `abis/`: 通过 `make export-abi` 导出的标准 ABI JSON，供前端与后端直接引入：
  - `WKRON.json`
  - `KronSwapFactory.json`
  - `KronSwapPair.json`
  - `KronSwapRouter02.json`
- `<chainId>.json` 是核验后的正式地址表，例如 `89600.json`、`89601.json`。
  - 包含 `chainId`、`multicall3`、`wkron`、`factory`、`router02`、`feeToSetter`、`feeTo`、`initCodePairHash`。
- 演练不写文件。广播模式生成的 `<chainId>.pending.json` 只是候选地址，按[部署手册](../docs/deployment.md)核验链上结果后再改名。前后端只读取正式地址表。
