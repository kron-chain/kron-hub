# Bridge Deployment Registry

Verified BSC <-> KRON USDT bridge deployment manifests (`<chainId>.json`), stored separately from Swap manifests so deployment scripts never overwrite each other:

- [`56.json`](56.json): BSC Mainnet lock vault (`KronBridgeVault` at `0x687a914A8251Dc779D594D5ABb8cE10F3328aA1b`, deployed at block `142197012`) and canonical Binance-Peg USDT (`0x55d398326f99059fF775485246999027B3197955`).
- [`89600.json`](89600.json): KRON Mainnet `KronUSDT` (`0x31465cF65E669098E863FB4AedDa18941f63B5D0`, block `775812`) and `KronBridge` controller (`0x9a0A04160a0fA26AD99176c4F709770AabbA4B40`, block `775814`), both verified Full Match on Blockscout.
- `97.json` / `89601.json`: optional BSC Testnet and KRON Testnet staging manifests.

Broadcast runs stage `<chainId>.pending.json` (gitignored). Promote a pending file to `<chainId>.json` only after verifying transaction receipts, contract state, and explorer source verification per [`docs/deployment.md`](../../docs/deployment.md).
