// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

import {IKronBridgeSecurity} from "../src/bridge/interfaces/IKronBridge.sol";
import {KronBridgeVault} from "../src/bridge/KronBridgeVault.sol";
import {MockERC20} from "../test/mocks/MockTokens.sol";
import {ScriptBase, ScriptVm} from "./utils/ScriptBase.sol";

/// @title BSC Bridge Vault Deployment Script
/// @notice Deploys KronBridgeVault on BSC mainnet (56) or testnet/localnet, staging metadata when broadcasting.
contract DeployBridgeBSC is ScriptBase {
    uint256 internal constant BSC_MAINNET_CHAIN_ID = 56;
    uint256 internal constant KRON_MAINNET_CHAIN_ID = 89600;
    uint256 internal constant KRON_TESTNET_CHAIN_ID = 89601;
    address internal constant BSC_MAINNET_USDT = 0x55d398326f99059fF775485246999027B3197955;

    uint256 internal constant DEFAULT_MIN_DEPOSIT = 5e18;
    uint256 internal constant DEFAULT_WITHDRAW_FEE = 1e18;
    uint256 internal constant DEFAULT_MAX_SINGLE = 5_000e18;
    uint256 internal constant DEFAULT_DAILY_LIMIT = 20_000e18;

    error MainnetRequiresExplicitAdmin();
    error MainnetRequiresExplicitSigner();
    error MainnetForbidsMockUsdt();
    error MissingUsdtAddress();

    struct DeploymentConfig {
        address usdt;
        bool deployMockUsdt;
        uint256 remoteChainId;
        address admin;
        address pauser;
        address signer;
        uint256 maxSingleAmount;
        uint256 dailyLimit;
        uint256 minDepositAmount;
        uint256 withdrawFee;
    }

    struct DeploymentResult {
        address usdt;
        address vault;
        uint256 remoteChainId;
        address admin;
        address pauser;
        address signer;
    }

    function run() external returns (DeploymentResult memory result) {
        uint256 deployerKey = vm.envOr("DEPLOYER_PRIVATE_KEY", uint256(0));
        DeploymentConfig memory cfg = DeploymentConfig({
            usdt: _optionalAddress("BSC_USDT_ADDRESS"),
            deployMockUsdt: vm.envOr("DEPLOY_MOCK_USDT", uint256(0)) != 0,
            remoteChainId: vm.envOr(
                "BRIDGE_REMOTE_CHAIN_ID",
                block.chainid == BSC_MAINNET_CHAIN_ID ? KRON_MAINNET_CHAIN_ID : KRON_TESTNET_CHAIN_ID
            ),
            admin: _optionalAddress("BRIDGE_ADMIN"),
            pauser: _optionalAddress("BRIDGE_PAUSER"),
            signer: _optionalAddress("BRIDGE_SIGNER"),
            maxSingleAmount: vm.envOr("BRIDGE_MAX_SINGLE_AMOUNT", DEFAULT_MAX_SINGLE),
            dailyLimit: vm.envOr("BRIDGE_DAILY_LIMIT", DEFAULT_DAILY_LIMIT),
            minDepositAmount: vm.envOr("BRIDGE_MIN_DEPOSIT_AMOUNT", DEFAULT_MIN_DEPOSIT),
            withdrawFee: vm.envOr("BRIDGE_WITHDRAW_FEE", DEFAULT_WITHDRAW_FEE)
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
        bool isMainnet = block.chainid == BSC_MAINNET_CHAIN_ID;
        if (isMainnet) {
            if (cfg.admin == address(0)) revert MainnetRequiresExplicitAdmin();
            if (cfg.signer == address(0)) revert MainnetRequiresExplicitSigner();
            if (cfg.deployMockUsdt) revert MainnetForbidsMockUsdt();
        }

        address adminAddr = cfg.admin == address(0) ? deployer : cfg.admin;
        address pauserAddr = cfg.pauser == address(0) ? adminAddr : cfg.pauser;
        address signerAddr = cfg.signer == address(0) ? deployer : cfg.signer;

        address usdtAddr = cfg.usdt;
        if (usdtAddr == address(0)) {
            if (isMainnet) {
                usdtAddr = BSC_MAINNET_USDT;
            } else if (cfg.deployMockUsdt) {
                usdtAddr = address(new MockERC20("Tether USD", "USDT"));
            } else {
                revert MissingUsdtAddress();
            }
        }

        address vaultAddr = _deployVault(usdtAddr, adminAddr, pauserAddr, signerAddr, cfg);

        result = DeploymentResult({
            usdt: usdtAddr,
            vault: vaultAddr,
            remoteChainId: cfg.remoteChainId,
            admin: adminAddr,
            pauser: pauserAddr,
            signer: signerAddr
        });
    }

    function _deployVault(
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
            new KronBridgeVault(usdtAddr, cfg.remoteChainId, security, cfg.minDepositAmount, cfg.withdrawFee)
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
            '  "vault": "',
            vm.toString(r.vault),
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
