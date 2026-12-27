// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

import {DeploySwap} from "../script/DeploySwap.s.sol";
import {KronSwapFactory} from "../src/swap/core/KronSwapFactory.sol";
import {KronSwapRouter02} from "../src/swap/periphery/KronSwapRouter02.sol";
import {WKRON} from "../src/tokens/WKRON.sol";
import {TestBase} from "./utils/TestBase.sol";

contract DeploySwapHarness is DeploySwap {
    function simulate(address wkron, address setter, address recipient) external returns (DeploymentResult memory) {
        return _deploy(address(this), wkron, setter, recipient);
    }
}

contract DeploySwapTest is TestBase {
    DeploySwapHarness private script;
    address private constant ADMIN = address(0xA11CE);
    address private constant RECIPIENT = address(0xFEE);

    function setUp() external {
        vm.chainId(89600);
        script = new DeploySwapHarness();
    }

    function test_MainnetRequiresExplicitAdmin() external {
        vm.expectRevert(DeploySwap.MainnetRequiresFeeToSetter.selector);
        script.simulate(address(0), address(0), address(0));
    }

    function test_MainnetAcceptsOrdinaryWalletAndExistingWkron() external {
        WKRON wkron = new WKRON();
        DeploySwap.DeploymentResult memory result = script.simulate(address(wkron), ADMIN, address(0));
        assertEq(KronSwapFactory(result.factory).feeToSetter(), ADMIN);
        assertEq(KronSwapRouter02(payable(result.router02)).WETH(), address(wkron));
        assertEq(result.feeTo, address(0));
    }

    function test_RejectsMissingOrUnrelatedWkronCode() external {
        vm.expectRevert(abi.encodeWithSelector(DeploySwap.InvalidWkron.selector, ADMIN));
        script.simulate(ADMIN, ADMIN, address(0));
        vm.expectRevert(abi.encodeWithSelector(DeploySwap.InvalidWkron.selector, address(this)));
        script.simulate(address(this), ADMIN, address(0));
    }

    function test_RejectsFeeRecipientWhenDeployerIsNotAdmin() external {
        vm.expectRevert(DeploySwap.FeeToRequiresDeployerAsSetter.selector);
        script.simulate(address(0), ADMIN, RECIPIENT);
    }

    function test_AdminCanSetFeeRecipientAtDeployment() external {
        DeploySwap.DeploymentResult memory result = script.simulate(address(0), address(script), RECIPIENT);
        assertEq(KronSwapFactory(result.factory).feeTo(), RECIPIENT);
        assertEq(result.feeTo, RECIPIENT);
        assertEq(result.wkron.codehash, keccak256(type(WKRON).runtimeCode));
    }

    function test_TestnetDefaultsAdminToDeployer() external {
        vm.chainId(89601);
        DeploySwap.DeploymentResult memory result = script.simulate(address(0), address(0), address(0));
        assertEq(KronSwapFactory(result.factory).feeToSetter(), address(script));
    }
}
