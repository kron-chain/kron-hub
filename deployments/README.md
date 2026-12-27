# Deployments & ABI Artifacts

- `abis/`: 通过 `make export-abi` 导出的标准 ABI JSON，供前端与后端直接引入：
  - `WKRON.json`
  - `KronSwapFactory.json`
  - `KronSwapPair.json`
  - `KronSwapRouter02.json`
- `<chainId>.json`（由部署脚本 `contracts/script/DeploySwap.s.sol` 自动生成，例如 `89600.json`、`89601.json`）：
  - 包含 `chainId`、`multicall3`、`wkron`、`factory`、`router02`、`feeToSetter`、`feeTo`、`initCodePairHash`。
