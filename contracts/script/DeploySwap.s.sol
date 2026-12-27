// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

import {KronSwapFactory} from "../src/swap/core/KronSwapFactory.sol";
import {KronSwapRouter02} from "../src/swap/periphery/KronSwapRouter02.sol";
import {WKRON} from "../src/tokens/WKRON.sol";
import {ScriptBase} from "./utils/ScriptBase.sol";

/// @title KRON Swap Deployment Script
/// @notice Deploys WKRON (or reuses existing), KronSwapFactory, and KronSwapRouter02,
///         then writes chain deployment metadata to ../deployments/<chainId>.json.
contract DeploySwap is ScriptBase {
    uint256 internal constant KRON_MAINNET_CHAIN_ID = 89600;
    // Genesis predeploy on KRON mainnet (89600) and testnet/devnet (89601).
    address internal constant KRON_MULTICALL3 = 0xcA11bde05977b3631167028862bE2a173976CA11;

    error MainnetRequiresFeeToSetter();

    struct DeploymentResult {
        address wkron;
        address factory;
        address router02;
        address feeToSetter;
        address feeTo;
        bytes32 initCodePairHash;
    }

    function run() external returns (DeploymentResult memory result) {
        uint256 deployerKey = vm.envOr("DEPLOYER_PRIVATE_KEY", uint256(0));
        address deployer = deployerKey != 0 ? vm.addr(deployerKey) : msg.sender;

        address existingWkron = vm.envOr("WKRON_ADDRESS", address(0));
        address feeToSetter = vm.envOr("FEE_TO_SETTER", address(0));
        address feeTo = vm.envOr("FEE_TO", address(0));

        if (block.chainid == KRON_MAINNET_CHAIN_ID && feeToSetter == address(0)) {
            revert MainnetRequiresFeeToSetter();
        }
        if (feeToSetter == address(0)) {
            feeToSetter = deployer;
        }

        if (deployerKey != 0) {
            vm.startBroadcast(deployerKey);
        } else {
            vm.startBroadcast();
        }

        address wkronAddr = existingWkron != address(0) ? existingWkron : address(new WKRON());
        KronSwapFactory factory = new KronSwapFactory(feeToSetter);
        KronSwapRouter02 router02 = new KronSwapRouter02(address(factory), wkronAddr);

        if (feeTo != address(0) && feeToSetter == deployer) {
            factory.setFeeTo(feeTo);
        }

        vm.stopBroadcast();

        result = DeploymentResult({
            wkron: wkronAddr,
            factory: address(factory),
            router02: address(router02),
            feeToSetter: feeToSetter,
            feeTo: factory.feeTo(),
            initCodePairHash: factory.INIT_CODE_PAIR_HASH()
        });

        _writeDeploymentJson(result);
    }

    function _writeDeploymentJson(DeploymentResult memory r) private {
        string memory json = string.concat(
            "{\n",
            '  "chainId": ',
            vm.toString(block.chainid),
            ",\n",
            '  "multicall3": "',
            vm.toString(KRON_MULTICALL3),
            '",\n',
            '  "wkron": "',
            vm.toString(r.wkron),
            '",\n',
            '  "factory": "',
            vm.toString(r.factory),
            '",\n',
            '  "router02": "',
            vm.toString(r.router02),
            '",\n',
            '  "feeToSetter": "',
            vm.toString(r.feeToSetter),
            '",\n',
            '  "feeTo": "',
            vm.toString(r.feeTo),
            '",\n',
            '  "initCodePairHash": "',
            vm.toString(r.initCodePairHash),
            '"\n',
            "}\n"
        );

        string memory outPath = string.concat("../deployments/", vm.toString(block.chainid), ".json");
        vm.writeFile(outPath, json);
    }
}
