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
