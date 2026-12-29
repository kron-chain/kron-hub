# Deployment and Governance

KRON Mainnet (`89600`) contracts are already deployed and verified (Full Match). Use [`deployments/89600.json`](../deployments/89600.json) for existing integrations; the broadcast steps below are only needed when standing up a new deployment on devnet/testnet or a fresh instance. For standalone source verification of existing contracts, see [Standalone Verification](#standalone-verification).

## Network Parameters

| Item | KRON Mainnet (`kron`) | Local / Testnet (`tkron`) |
| --- | --- | --- |
| Chain ID | `89600` | `89601` |
| RPC | `https://rpc.kron.homes` | `http://127.0.0.1:8545` |
| Explorer / Verification API | `https://scan.kron.homes` / `https://scan.kron.homes/api/` | - |
| Genesis `Multicall3` | `0xcA11bde05977b3631167028862bE2a173976CA11` | `0xcA11bde05977b3631167028862bE2a173976CA11` |
| Genesis `CREATE2` Factory | `0x4e59b44847b379578588920cA78FbF26c0B4956C` | `0x4e59b44847b379578588920cA78FbF26c0B4956C` |
| Genesis Safe Singleton Factory | `0x914d7Fec6aaC8cd542e72Bca78B30650d45643d7` | `0x914d7Fec6aaC8cd542e72Bca78B30650d45643d7` |

## Environment Variables

See [`contracts/.env.example`](../contracts/.env.example):

| Variable | Requirement | Behavior |
| --- | --- | --- |
| `DEPLOYER_PRIVATE_KEY` | Optional | `0x`-prefixed hex key for local use. Leave empty on mainnet and sign with a Foundry encrypted keystore (`--account`) so `DeploySwap.s.sol` does not pick up a plaintext key. |
| `WKRON_ADDRESS` | Optional | Empty or zero deploys a new `WKRON`. Non-zero reuses an existing deployment only if its runtime `codehash` matches this repo's `WKRON` build; otherwise the script reverts with `InvalidWkron`. |
| `FEE_TO_SETTER` | Required on mainnet (`89600`) | Protocol fee admin (ordinary wallet or Safe multisig). Missing or zero reverts with `MainnetRequiresFeeToSetter()` on `89600`; defaults to deployer on `89601` / `31337`. |
| `FEE_TO` | Optional | Protocol fee recipient. Empty or zero leaves protocol fees disabled. Non-zero requires the deployer account to equal `FEE_TO_SETTER`, otherwise the script reverts with `FeeToRequiresDeployerAsSetter()`; a separate admin can call `setFeeTo` after deployment. |

Import an encrypted Foundry keystore for mainnet:

```bash
cast wallet import kron-deployer --interactive
```

## Deployment Steps

### 1. Offline Dry Run

Simulate without broadcasting or writing any deployment manifest:

```bash
DEPLOYER_PRIVATE_KEY= WKRON_ADDRESS= FEE_TO_SETTER= FEE_TO= make dry-run
```

To simulate reusing an existing `WKRON_ADDRESS`, run `forge script` with `--rpc-url` and omit `--broadcast`.

### 2. Local / Testnet (`89601`)

```bash
set -a && source contracts/.env && set +a
make deploy-local
```

### 3. Mainnet (`89600`) Broadcast and Verification

Run from inside `contracts/` with `--root .` so compiler metadata preserves `src/...` paths required for Blockscout Full Match. Pass `--sender` explicitly so simulation matches the keystore signer.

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

Adjust `--with-gas-price` to match current network fees. Omit `--broadcast` and verification flags to run an online simulation first.

## Standalone Verification

If automatic verification fails or produces a partial match, do not redeploy. Re-verify existing contracts from inside `contracts/` with `--root .` (running from the repository root embeds `contracts/src/...` in compiler metadata and causes partial matches):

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

For a newly broadcast deployment, point `TABLE` to `../deployments/89600.pending.json` after confirming all broadcast transaction receipts.

## Post-Deploy On-Chain Checks

Broadcast writes `deployments/<chainId>.pending.json` (which may also exist after a partial failure; verify all receipts before promoting it).

```bash
RPC=https://rpc.kron.homes
TABLE=deployments/89600.pending.json  # use deployments/89600.json when auditing an existing release
ROUTER=$(jq -er .router02 "$TABLE")
FACTORY=$(jq -er .factory "$TABLE")

cast call "$ROUTER" "factory()(address)" --rpc-url "$RPC"
cast call "$ROUTER" "WETH()(address)" --rpc-url "$RPC"
cast call "$FACTORY" "feeToSetter()(address)" --rpc-url "$RPC"
cast call "$FACTORY" "feeTo()(address)" --rpc-url "$RPC"
cast call "$FACTORY" "INIT_CODE_PAIR_HASH()(bytes32)" --rpc-url "$RPC"
```

Confirm before promoting the staging file:

1. `router.factory()` matches `factory` in the manifest.
2. `router.WETH()` matches `wkron`.
3. `factory.feeToSetter()` and `factory.feeTo()` match the intended addresses.
4. `factory.INIT_CODE_PAIR_HASH()` equals `0xe5be04e1a22b268be1643723b6b9b93fd6ab5fe94278099abf1ea1b80952ae29`.
5. `https://scan.kron.homes/api/v2/smart-contracts/<address>` returns `is_fully_verified=true`, `is_partially_verified=false`, and `is_changed_bytecode=false` for each contract.

Promote the verified manifest (never commit `*.pending.json`):

```bash
mv -i deployments/89600.pending.json deployments/89600.json
```

## Protocol Fee Administration

- Disabled (`feeTo == address(0)`): all `0.30%` swap fees accrue to LPs.
- Enabled (`feeTo != address(0)`): `feeToSetter` calls `KronSwapFactory.setFeeTo(recipient)`. Total swap fee stays `0.30%`, with `0.25%` accruing to LPs and `0.05%` (1/6 of $\sqrt{k}$ growth) minted as LP shares to `feeTo` on subsequent `mint`/`burn` calls.
- Admin transfer: `feeToSetter` calls `KronSwapFactory.setFeeToSetter(newAdmin)` (zero address reverts).

## Bridge Deployment and Backend Operations (`BSC <-> KRON USDT`)

### Contract Deployment (`56` and `89600`)

Mainnet deployments require explicit non-zero `BRIDGE_ADMIN` and `BRIDGE_SIGNER` (optional `BRIDGE_PAUSER` defaults to `BRIDGE_ADMIN`; see [`contracts/.env.example`](../contracts/.env.example)).

1. **BSC Lock Vault (`KronBridgeVault`)**: On `chainId = 56`, `BSC_USDT_ADDRESS` defaults to canonical Binance-Peg USDT (`0x55d398326f99059fF775485246999027B3197955`). The vault has no direct admin withdrawal of principal. The admin can collect accumulated fees, replace signers, change the signature threshold and limits, and unpause the vault. Protect this role as a release authority.
   ```bash
   cd contracts
   forge script script/DeployBridgeBSC.s.sol:DeployBridgeBSC --root . \
     --rpc-url <BSC_RPC_URL> --account <bsc-deployer> --broadcast
   ```
2. **KRON Token and Bridge (`KronUSDT` + `KronBridge`)**: When deploying a new token, the script deploys the token and bridge, grants `KronUSDT.setMinter(bridge, true, true, BRIDGE_MINTER_CAP)`, then transfers token admin if needed. Each step is a separate transaction. For an existing `KRON_USDT_ADDRESS`, the token admin stays unchanged. If the deployer lacks token admin rights, the script returns `bridgeWired=false` and the existing admin must grant the minter role separately.
   ```bash
   cd contracts
   forge script script/DeployBridgeKRON.s.sol:DeployBridgeKRON --root . \
     --rpc-url kron_mainnet --account kron-deployer --sender "$DEPLOYER" --legacy --with-gas-price 1gwei --slow \
     --broadcast --verify --verifier blockscout --verifier-url https://scan.kron.homes/api/
   ```
3. **Optional Local Collateral Minters**: `KronUSDT` admin can later authorize collateral vaults or multisig treasuries via `setMinter(minter, true, false, cap)` (`canBurnFrom = false` ensures collateral minters can only burn their own balance or explicitly approved balances, never third-party wallets or Swap pairs). Setting `setMinter(minter, true, false, 0)` freezes new minting while keeping repayment burns enabled.
4. **Verify and promote manifests**: Check receipts and explorer source matches for every transaction. Verify both chain IDs, the token addresses and decimals, admins, pausers, signer thresholds and limits. Check `KronUSDT.minters(bridge)` on-chain for active status, burn permission and the intended cap. The pending manifest omits `bridgeWired`. Only then promote `deployments/bridge/56.pending.json` and `89600.pending.json` to `56.json` and `89600.json` and enable the service.
5. **Fund the gas drop reserve**: Send native `KRON` directly to `KronBridge` (e.g. `50 KRON` covers 2,500 empty-wallet users at `0.02 KRON` each).

### Bridge Backend (`Node.js 26 + pnpm + Multicall3`)

Copy [`backend/.env.example`](../backend/.env.example) to `backend/.env` and replace the placeholder URLs. Use the verified manifests to set the contract addresses. Set `BSC_START_BLOCK` and `KRON_START_BLOCK` to the vault and bridge deployment blocks respectively. Scans resume from the saved SQLite cursors on restart. Historical event recovery also uses these start blocks.

- Use two independent BSC providers. Check chain ID, finalized blocks, transaction receipts and `eth_getLogs` for the configured scan range on each provider. Check the same calls on KRON.
- BSC mainnet always requires two matching safe receipts. The scanner can fail over, but each receipt is queried directly. Multiple paths or API keys on the same hostname are rejected. Operators must verify that different hosts belong to independent providers.
- An unavailable provider or one still waiting for confirmations contributes no vote. Two matching providers suffice when others are unavailable. A conflicting confirmed receipt blocks minting. For a single-node test chain set `REQUIRE_MULTI_RPC=false`.
- Use a single relayer process per database and signing wallet. Before changing fees or limits, stop new requests and reconcile outstanding transfers. BSC applies the fee in effect at release.

Run from the repository root with Foundry (including Anvil) and Node.js 26 installed.

```bash
make build
cd backend
pnpm install --frozen-lockfile
pnpm run typecheck
pnpm test
node --env-file=.env src/index.ts
```

For container deployment on `kron-archive-1`, run these commands from the repository root instead of running the host process. Attach to the archive node's Docker network for `http://kron-archive-rpc:8545`. The container uses a persistent volume for SQLite and its WAL files. The published port is restricted to host loopback.

```bash
docker build -t kron-hub-bridge:local backend
docker run -d --name kron-hub-bridge --network kron_service_net \
  --env-file backend/.env -e HOST=0.0.0.0 -e SQLITE_PATH=/app/data/bridge.db \
  -p 127.0.0.1:8787:8787 -v kron-bridge-data:/app/data kron-hub-bridge:local
```

### Relayer operations and recovery

1. Monitor `GET /healthz`, `lastTickAt`, both cursors, pause flags, `accounting.ok`, `bscLowGas` and `kronLowGas`. A failed scan leaves that chain's cursor at its last committed batch. Other queued transfers still run their own checks. A failed transfer is retried independently. Verify the affected provider before restarting.
2. A reserve violation detected before signing halts both directions. With `PAUSER_PRIVATE_KEY` configured, the service attempts to pause both contracts. Confirm `paused()` on each chain and manually pause if necessary. Keep the process stopped during investigation. The in-memory halt is cleared on restart.
3. Back up the stopped SQLite database, including any WAL files. For each `FAILED_ALERT` row compare its source event and safe block against the original contract. Reconcile principal, fees, bridge issuance and in-flight transfers. Check the target processed flag and the corresponding `Minted` or `Released` event. Investigate any conflict before resuming.
4. After resolving the discrepancy, an operator may return one reviewed row to the queue using the following parameterized statement. Bind `:id` to the exact reviewed transfer ID and verify one affected row. Preserve the saved transaction hash and scan cursors.

   ```sql
   UPDATE bridge_transfers
   SET status = 'DETECTED', next_retry_at = 0, error_message = NULL
   WHERE id = :id AND status = 'FAILED_ALERT';
   ```

5. Have the admin unpause the contracts when safe. Start one relayer and verify the recovered transfer's event, actual transaction hash, fee and net amount. A processed nonce triggers reconciliation without a second payout. Previously completed records are not automatically rescanned.
