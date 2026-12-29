// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

import {DeployBridgeBSC} from "../script/DeployBridgeBSC.s.sol";
import {DeployBridgeKRON} from "../script/DeployBridgeKRON.s.sol";
import {KronBridge} from "../src/bridge/KronBridge.sol";
import {KronBridgeVault} from "../src/bridge/KronBridgeVault.sol";
import {KronUSDT} from "../src/tokens/KronUSDT.sol";
import {TestBase} from "./utils/TestBase.sol";

contract DeployBridgeBSCHarness is DeployBridgeBSC {
    function simulate(DeploymentConfig memory cfg) external returns (DeploymentResult memory) {
        return _deploy(address(this), cfg);
    }
}

contract DeployBridgeKRONHarness is DeployBridgeKRON {
    function simulate(DeploymentConfig memory cfg) external returns (DeploymentResult memory) {
        return _deploy(address(this), cfg);
    }
}

contract DeployBridgeTest is TestBase {
    address private constant ADMIN = address(0xAD01);
    address private constant SIGNER = address(0x5101);
    address private constant PAUSER = address(0x9A01);

    DeployBridgeBSCHarness private bscScript;
    DeployBridgeKRONHarness private kronScript;

    function setUp() external {
        bscScript = new DeployBridgeBSCHarness();
        kronScript = new DeployBridgeKRONHarness();
    }

    function test_BscMainnetGuardsAndCanonicalUsdt() external {
        vm.chainId(56);
        DeployBridgeBSC.DeploymentConfig memory cfg = _defaultBscCfg(89600);

        vm.expectRevert(DeployBridgeBSC.MainnetRequiresExplicitAdmin.selector);
        bscScript.simulate(cfg);

        cfg.admin = ADMIN;
        vm.expectRevert(DeployBridgeBSC.MainnetRequiresExplicitSigner.selector);
        bscScript.simulate(cfg);

        cfg.signer = SIGNER;
        cfg.deployMockUsdt = true;
        vm.expectRevert(DeployBridgeBSC.MainnetForbidsMockUsdt.selector);
        bscScript.simulate(cfg);

        cfg.deployMockUsdt = false;
        DeployBridgeBSC.DeploymentResult memory res = bscScript.simulate(cfg);
        assertEq(res.usdt, 0x55d398326f99059fF775485246999027B3197955);
        assertEq(KronBridgeVault(res.vault).admin(), ADMIN);
        assertTrue(KronBridgeVault(res.vault).isSigner(SIGNER));
    }

    function test_BscTestnetAllowsMockUsdtAndDefaultsToDeployer() external {
        vm.chainId(97);
        DeployBridgeBSC.DeploymentConfig memory cfg = _defaultBscCfg(89601);
        cfg.deployMockUsdt = true;

        DeployBridgeBSC.DeploymentResult memory res = bscScript.simulate(cfg);
        assertTrue(res.usdt != address(0));
        assertEq(KronBridgeVault(res.vault).admin(), address(bscScript));
        assertTrue(KronBridgeVault(res.vault).isSigner(address(bscScript)));
    }

    function test_KronMainnetGuardsAndAtomicBridgeWiring() external {
        vm.chainId(89600);
        DeployBridgeKRON.DeploymentConfig memory cfg = _defaultKronCfg(56);

        vm.expectRevert(DeployBridgeKRON.MainnetRequiresExplicitAdmin.selector);
        kronScript.simulate(cfg);

        cfg.admin = ADMIN;
        vm.expectRevert(DeployBridgeKRON.MainnetRequiresExplicitSigner.selector);
        kronScript.simulate(cfg);

        cfg.signer = SIGNER;
        cfg.pauser = PAUSER;
        DeployBridgeKRON.DeploymentResult memory res = kronScript.simulate(cfg);
        assertTrue(res.bridgeWired);
        assertTrue(KronUSDT(res.usdt).isMinter(res.bridge));
        assertEq(KronUSDT(res.usdt).minterCap(res.bridge), type(uint256).max);
        assertEq(KronUSDT(res.usdt).admin(), ADMIN);
        assertEq(KronBridge(payable(res.bridge)).admin(), ADMIN);
        assertEq(KronBridge(payable(res.bridge)).pauser(), PAUSER);
        assertTrue(KronBridge(payable(res.bridge)).isSigner(SIGNER));
    }

    function test_KronTestnetDefaultsAndExistingUsdtReuse() external {
        vm.chainId(89601);
        DeployBridgeKRON.DeploymentConfig memory cfg = _defaultKronCfg(97);

        DeployBridgeKRON.DeploymentResult memory first = kronScript.simulate(cfg);
        assertEq(KronUSDT(first.usdt).admin(), address(kronScript));
        assertTrue(KronUSDT(first.usdt).isMinter(first.bridge));

        cfg.existingUsdt = first.usdt;
        DeployBridgeKRON.DeploymentResult memory second = kronScript.simulate(cfg);
        assertEq(second.usdt, first.usdt);
        assertTrue(second.bridgeWired);
        assertTrue(KronUSDT(first.usdt).isMinter(second.bridge));
    }

    function _defaultBscCfg(uint256 remoteChainId) private pure returns (DeployBridgeBSC.DeploymentConfig memory) {
        return DeployBridgeBSC.DeploymentConfig({
            usdt: address(0),
            deployMockUsdt: false,
            remoteChainId: remoteChainId,
            admin: address(0),
            pauser: address(0),
            signer: address(0),
            maxSingleAmount: 5_000e18,
            dailyLimit: 20_000e18,
            minDepositAmount: 5e18,
            withdrawFee: 1e18
        });
    }

    function _defaultKronCfg(uint256 remoteChainId) private pure returns (DeployBridgeKRON.DeploymentConfig memory) {
        return DeployBridgeKRON.DeploymentConfig({
            existingUsdt: address(0),
            remoteChainId: remoteChainId,
            admin: address(0),
            pauser: address(0),
            signer: address(0),
            maxSingleAmount: 5_000e18,
            dailyLimit: 20_000e18,
            minBurnAmount: 10e18,
            gasDropAmount: 0.02 ether,
            minGasDropDeposit: 10e18,
            bridgeMinterCap: type(uint256).max
        });
    }
}
