// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

import {IKronBridgeSecurity} from "../src/bridge/interfaces/IKronBridge.sol";
import {KronBridge} from "../src/bridge/KronBridge.sol";
import {KronUSDT} from "../src/tokens/KronUSDT.sol";
import {ScriptBase, ScriptVm} from "./utils/ScriptBase.sol";

/// @title KRON Bridge & KronUSDT Deployment Script
/// @notice Deploys KronUSDT (or reuses existing) and KronBridge on KRON mainnet (89600) or testnet/localnet.
contract DeployBridgeKRON is ScriptBase {
    uint256 internal constant KRON_MAINNET_CHAIN_ID = 89600;
    uint256 internal constant BSC_MAINNET_CHAIN_ID = 56;
    uint256 internal constant BSC_TESTNET_CHAIN_ID = 97;

    uint256 internal constant DEFAULT_MIN_BURN = 10e18;
    uint256 internal constant DEFAULT_GAS_DROP = 0.02 ether;
    uint256 internal constant DEFAULT_MIN_GAS_DROP_DEPOSIT = 10e18;
    uint256 internal constant DEFAULT_MAX_SINGLE = 5_000e18;
    uint256 internal constant DEFAULT_DAILY_LIMIT = 20_000e18;

    error MainnetRequiresExplicitAdmin();
    error MainnetRequiresExplicitSigner();
    error InvalidKronUsdt(address candidate);

    struct DeploymentConfig {
        address existingUsdt;
        uint256 remoteChainId;
        address admin;
        address pauser;
        address signer;
        uint256 maxSingleAmount;
        uint256 dailyLimit;
        uint256 minBurnAmount;
        uint256 gasDropAmount;
        uint256 minGasDropDeposit;
        uint256 bridgeMinterCap;
    }

    struct DeploymentResult {
        address usdt;
        address bridge;
        uint256 remoteChainId;
        address admin;
        address pauser;
        address signer;
        bool bridgeWired;
    }

    function run() external returns (DeploymentResult memory result) {
        uint256 deployerKey = vm.envOr("DEPLOYER_PRIVATE_KEY", uint256(0));
        DeploymentConfig memory cfg = DeploymentConfig({
            existingUsdt: _optionalAddress("KRON_USDT_ADDRESS"),
            remoteChainId: vm.envOr(
                "BRIDGE_REMOTE_CHAIN_ID",
                block.chainid == KRON_MAINNET_CHAIN_ID ? BSC_MAINNET_CHAIN_ID : BSC_TESTNET_CHAIN_ID
            ),
            admin: _optionalAddress("BRIDGE_ADMIN"),
            pauser: _optionalAddress("BRIDGE_PAUSER"),
            signer: _optionalAddress("BRIDGE_SIGNER"),
            maxSingleAmount: vm.envOr("BRIDGE_MAX_SINGLE_AMOUNT", DEFAULT_MAX_SINGLE),
            dailyLimit: vm.envOr("BRIDGE_DAILY_LIMIT", DEFAULT_DAILY_LIMIT),
            minBurnAmount: vm.envOr("BRIDGE_MIN_BURN_AMOUNT", DEFAULT_MIN_BURN),
            gasDropAmount: vm.envOr("BRIDGE_GAS_DROP_AMOUNT", DEFAULT_GAS_DROP),
            minGasDropDeposit: vm.envOr("BRIDGE_MIN_GAS_DROP_DEPOSIT", DEFAULT_MIN_GAS_DROP_DEPOSIT),
            bridgeMinterCap: vm.envOr("BRIDGE_MINTER_CAP", type(uint256).max)
        });

        if (deployerKey != 0) {
            vm.startBroadcast(deployerKey);
        } else {
            vm.startBroadcast();
        }
        (, address deployer,) = vm.readCallers();
        result = _deploy(deployer, cfg);
        vm.stopBroadcast();

        if (vm.isContext(ScriptVm.ForgeContext.ScriptBroadcast)) {
            _writeDeploymentJson(result);
        }
    }

    function _deploy(address deployer, DeploymentConfig memory cfg)
        internal
        returns (DeploymentResult memory result)
    {
        if (block.chainid == KRON_MAINNET_CHAIN_ID) {
            if (cfg.admin == address(0)) revert MainnetRequiresExplicitAdmin();
            if (cfg.signer == address(0)) revert MainnetRequiresExplicitSigner();
        }

        address adminAddr = cfg.admin == address(0) ? deployer : cfg.admin;
        address pauserAddr = cfg.pauser == address(0) ? adminAddr : cfg.pauser;
        address signerAddr = cfg.signer == address(0) ? deployer : cfg.signer;

        KronUSDT usdt;
        bool deployedNewUsdt = cfg.existingUsdt == address(0);
        if (deployedNewUsdt) {
            // Set deployer temporarily if admin differs so the script can configure the bridge minter and transfer admin atomically.
            usdt = new KronUSDT(deployer);
        } else {
            if (cfg.existingUsdt.code.length == 0) revert InvalidKronUsdt(cfg.existingUsdt);
            usdt = KronUSDT(cfg.existingUsdt);
        }

        address bridgeAddr = _deployBridge(address(usdt), adminAddr, pauserAddr, signerAddr, cfg);

        bool wired = false;
        if (deployedNewUsdt) {
            usdt.setMinter(bridgeAddr, true, true, cfg.bridgeMinterCap);
            if (adminAddr != deployer) {
                usdt.setAdmin(adminAddr);
            }
            wired = true;
        } else if (usdt.admin() == deployer) {
            usdt.setMinter(bridgeAddr, true, true, cfg.bridgeMinterCap);
            wired = true;
        }

        result = DeploymentResult({
            usdt: address(usdt),
            bridge: bridgeAddr,
            remoteChainId: cfg.remoteChainId,
            admin: adminAddr,
            pauser: pauserAddr,
            signer: signerAddr,
            bridgeWired: wired
        });
    }

    function _deployBridge(
        address usdtAddr,
        address adminAddr,
        address pauserAddr,
        address signerAddr,
        DeploymentConfig memory cfg
    ) private returns (address) {
        address[] memory signers = new address[](1);
        signers[0] = signerAddr;
        IKronBridgeSecurity.SecurityConfig memory security = IKronBridgeSecurity.SecurityConfig({
            admin: adminAddr,
            pauser: pauserAddr,
            signers: signers,
            threshold: 1,
            maxSingleAmount: cfg.maxSingleAmount,
            dailyLimit: cfg.dailyLimit
        });
        return address(
            new KronBridge(
                usdtAddr,
                cfg.remoteChainId,
                security,
                cfg.minBurnAmount,
                cfg.gasDropAmount,
                cfg.minGasDropDeposit
            )
        );
    }

    function _optionalAddress(string memory name) private view returns (address) {
        if (bytes(vm.envOr(name, string(""))).length == 0) return address(0);
        return vm.envAddress(name);
    }

    function _writeDeploymentJson(DeploymentResult memory r) private {
        string memory json = string.concat(
            "{\n",
            '  "chainId": ',
            vm.toString(block.chainid),
            ",\n",
            '  "remoteChainId": ',
            vm.toString(r.remoteChainId),
            ",\n",
            '  "usdt": "',
            vm.toString(r.usdt),
            '",\n',
            '  "bridge": "',
            vm.toString(r.bridge),
            '",\n',
            '  "admin": "',
            vm.toString(r.admin),
            '",\n',
            '  "pauser": "',
            vm.toString(r.pauser),
            '",\n',
            '  "initialSigner": "',
            vm.toString(r.signer),
            '"\n',
            "}\n"
        );
        string memory outPath = string.concat("../deployments/bridge/", vm.toString(block.chainid), ".pending.json");
        vm.writeFile(outPath, json);
    }
}
