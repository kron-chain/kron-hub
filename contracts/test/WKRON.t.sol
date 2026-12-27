// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

import {WKRON} from "../src/tokens/WKRON.sol";
import {TestBase} from "./utils/TestBase.sol";

contract SmartWalletReceiver {
    uint256 public receivedCount;

    function depositInto(WKRON wkron) external payable {
        wkron.deposit{value: msg.value}();
    }

    function withdrawFrom(WKRON wkron, uint256 amount) external {
        wkron.withdraw(amount);
    }

    receive() external payable {
        // Consumes more than 2300 gas via SSTORE to prove WKRON.withdraw works with contract wallets.
        receivedCount += 1;
    }
}

contract WKRONTest is TestBase {
    WKRON private wkron;
    address private alice = address(0xA11CE);
    address private bob = address(0xB0B);

    function setUp() external {
        wkron = new WKRON();
        vm.deal(alice, 100 ether);
    }

    function test_DepositAndReceiveWrapNativeKron() external {
        vm.startPrank(alice);
        wkron.deposit{value: 4 ether}();
        (bool ok,) = address(wkron).call{value: 6 ether}("");
        assertTrue(ok);
        vm.stopPrank();

        assertEq(wkron.balanceOf(alice), 10 ether);
        assertEq(wkron.totalSupply(), 10 ether);
    }

    function test_WithdrawToEoaAndContractWallet() external {
        vm.prank(alice);
        wkron.deposit{value: 10 ether}();

        uint256 beforeBal = alice.balance;
        vm.prank(alice);
        wkron.withdraw(3 ether);
        assertEq(alice.balance - beforeBal, 3 ether);
        assertEq(wkron.balanceOf(alice), 7 ether);

        SmartWalletReceiver wallet = new SmartWalletReceiver();
        vm.deal(address(wallet), 5 ether);
        wallet.depositInto{value: 5 ether}(wkron);
        wallet.withdrawFrom(wkron, 2 ether);

        assertEq(wallet.receivedCount(), 1);
        assertEq(wkron.balanceOf(address(wallet)), 3 ether);
    }

    function test_ApproveTransferAndInfiniteAllowance() external {
        vm.startPrank(alice);
        wkron.deposit{value: 10 ether}();
        assertTrue(wkron.approve(bob, type(uint256).max));
        vm.stopPrank();

        vm.prank(bob);
        assertTrue(wkron.transferFrom(alice, bob, 4 ether));
        assertEq(wkron.balanceOf(bob), 4 ether);
        assertEq(wkron.allowance(alice, bob), type(uint256).max);
    }

    function test_UnknownSelectorRevertsInsteadOfFallback() external {
        vm.prank(alice);
        (bool ok,) = address(wkron).call(abi.encodeWithSignature("permit(address,address,uint256)", alice, bob, 1 ether));
        assertTrue(!ok);
    }
}
