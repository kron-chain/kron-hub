# Bridge Deployment Registry

Verified BSC <-> KRON USDT bridge deployment manifests (`<chainId>.json`), stored separately from Swap manifests so deployment scripts never overwrite each other:

- `56.json`: BSC Mainnet lock vault (`KronBridgeVault`) and canonical Binance-Peg USDT (`0x55d398326f99059fF775485246999027B3197955`).
- `89600.json`: KRON Mainnet bridged `KronUSDT` and `KronBridge` controller.
- `97.json` / `89601.json`: BSC Testnet and KRON Testnet staging manifests.

Broadcast runs stage `<chainId>.pending.json` (gitignored). Promote a pending file to `<chainId>.json` only after verifying transaction receipts, contract state, and explorer source verification per [`docs/deployment.md`](../../docs/deployment.md).
