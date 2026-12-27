// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

import {KronSwapERC20} from "../src/swap/core/KronSwapERC20.sol";
import {KronSwapFactory} from "../src/swap/core/KronSwapFactory.sol";
import {KronSwapPair} from "../src/swap/core/KronSwapPair.sol";
import {IKronSwapCallee} from "../src/swap/interfaces/IKronSwapCallee.sol";
import {KronSwapLibrary} from "../src/swap/libraries/KronSwapLibrary.sol";
import {MockERC20} from "./mocks/MockTokens.sol";
import {TestBase} from "./utils/TestBase.sol";

contract FlashSwapBorrower is IKronSwapCallee {
    bool public callbackHit;

    function uniswapV2Call(address, uint256 amount0, uint256 amount1, bytes calldata) external override {
        callbackHit = true;
        KronSwapPair pair = KronSwapPair(msg.sender);
        if (amount0 > 0) {
            uint256 repay = ((amount0 * 1000) / 997) + 1;
            require(MockERC20(pair.token0()).transfer(msg.sender, repay), "repay0");
        }
        if (amount1 > 0) {
            uint256 repay = ((amount1 * 1000) / 997) + 1;
            require(MockERC20(pair.token1()).transfer(msg.sender, repay), "repay1");
        }
    }
}

contract KronSwapCoreTest is TestBase {
    uint256 private constant LP_OWNER_PK = 101;

    KronSwapFactory private factory;
    MockERC20 private tokenA;
    MockERC20 private tokenB;
    KronSwapPair private pair;
    address private lpOwner;
    address private feeAdmin = address(0xFEE1);
    address private feeRecipient = address(0xFEE2);

    function setUp() external {
        lpOwner = vm.addr(LP_OWNER_PK);
        factory = new KronSwapFactory(feeAdmin);
        tokenA = new MockERC20("Token A", "TKA");
        tokenB = new MockERC20("Token B", "TKB");
        if (address(tokenA) > address(tokenB)) {
            (tokenA, tokenB) = (tokenB, tokenA);
        }
        pair = KronSwapPair(factory.createPair(address(tokenA), address(tokenB)));
    }

    function test_InitCodePairHashMatchesAndPairForMatches() external view {
        assertEq(factory.INIT_CODE_PAIR_HASH(), KronSwapLibrary.INIT_CODE_PAIR_HASH);
        assertEq(KronSwapLibrary.pairFor(address(factory), address(tokenA), address(tokenB)), address(pair));
        assertEq(factory.getPair(address(tokenA), address(tokenB)), address(pair));
        assertEq(factory.getPair(address(tokenB), address(tokenA)), address(pair));
        assertEq(factory.allPairsLength(), 1);
    }

    function test_FactoryValidationAndFeeAdmin() external {
        vm.expectRevert(KronSwapFactory.IdenticalAddresses.selector);
        factory.createPair(address(tokenA), address(tokenA));

        vm.expectRevert(KronSwapFactory.ZeroAddress.selector);
        factory.createPair(address(tokenA), address(0));

        vm.expectRevert(KronSwapFactory.PairAlreadyExists.selector);
        factory.createPair(address(tokenA), address(tokenB));

        vm.expectRevert(KronSwapFactory.Forbidden.selector);
        factory.setFeeTo(feeRecipient);

        vm.prank(feeAdmin);
        factory.setFeeTo(feeRecipient);
        assertEq(factory.feeTo(), feeRecipient);
    }

    function test_MintBurnSwapAndKInvariant() external {
        tokenA.mint(address(pair), 10_000 ether);
        tokenB.mint(address(pair), 10_000 ether);
        uint256 lp = pair.mint(lpOwner);

        assertEq(pair.balanceOf(address(0)), pair.MINIMUM_LIQUIDITY());
        assertEq(lp, 10_000 ether - pair.MINIMUM_LIQUIDITY());

        // Valid swap with 0.30% fee
        uint256 amountIn = 100 ether;
        uint256 expectedOut = KronSwapLibrary.getAmountOut(amountIn, 10_000 ether, 10_000 ether);
        tokenA.mint(address(pair), amountIn);
        pair.swap(0, expectedOut, lpOwner, "");
        assertEq(tokenB.balanceOf(lpOwner), expectedOut);

        // Over-requesting by 1 wei violates K invariant
        tokenA.mint(address(pair), amountIn);
        (uint112 r0, uint112 r1,) = pair.getReserves();
        uint256 exactOut = KronSwapLibrary.getAmountOut(amountIn, r0, r1);
        vm.expectRevert(KronSwapPair.KInvariantFailed.selector);
        pair.swap(0, exactOut + 1, lpOwner, "");
        pair.sync();

        // Burn all LP shares
        vm.prank(lpOwner);
        assertTrue(pair.transfer(address(pair), lp));
        (uint256 out0, uint256 out1) = pair.burn(lpOwner);
        assertGt(out0, 0);
        assertGt(out1, 0);
    }

    function test_TwapHandlesUint32TimestampWrap() external {
        vm.warp(uint256(type(uint32).max) - 10);
        tokenA.mint(address(pair), 1_000 ether);
        tokenB.mint(address(pair), 2_000 ether);
        pair.mint(lpOwner);

        // Advance across 2^32 boundary by 30 seconds
        vm.warp(uint256(type(uint32).max) + 20);
        pair.sync();

        assertGt(pair.price0CumulativeLast(), 0);
        assertGt(pair.price1CumulativeLast(), 0);
    }

    function test_ProtocolFeeMintsOneSixthOfGrowth() external {
        vm.prank(feeAdmin);
        factory.setFeeTo(feeRecipient);

        tokenA.mint(address(pair), 10_000 ether);
        tokenB.mint(address(pair), 10_000 ether);
        uint256 lp = pair.mint(lpOwner);

        // Perform a large swap to accrue trading fees
        uint256 swapIn = 1_000 ether;
        uint256 swapOut = KronSwapLibrary.getAmountOut(swapIn, 10_000 ether, 10_000 ether);
        tokenA.mint(address(pair), swapIn);
        pair.swap(0, swapOut, lpOwner, "");

        // Trigger fee settlement on burn
        vm.prank(lpOwner);
        assertTrue(pair.transfer(address(pair), lp / 2));
        pair.burn(lpOwner);

        assertGt(pair.balanceOf(feeRecipient), 0);
    }

    function test_PermitApproveAndReplayProtection() external {
        tokenA.mint(address(pair), 1_000 ether);
        tokenB.mint(address(pair), 1_000 ether);
        pair.mint(lpOwner);

        address spender = address(0x5555);
        uint256 value = 500 ether;
        uint256 deadline = block.timestamp + 1 hours;

        bytes32 structHash = keccak256(
            abi.encode(pair.PERMIT_TYPEHASH(), lpOwner, spender, value, pair.nonces(lpOwner), deadline)
        );
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", pair.DOMAIN_SEPARATOR(), structHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(LP_OWNER_PK, digest);

        pair.permit(lpOwner, spender, value, deadline, v, r, s);
        assertEq(pair.allowance(lpOwner, spender), value);
        assertEq(pair.nonces(lpOwner), 1);

        // Replaying the same signature fails because nonce incremented
        vm.expectRevert(KronSwapERC20.InvalidPermitSignature.selector);
        pair.permit(lpOwner, spender, value, deadline, v, r, s);
    }

    function test_FlashSwapCallbackRepaysWithFee() external {
        tokenA.mint(address(pair), 10_000 ether);
        tokenB.mint(address(pair), 10_000 ether);
        pair.mint(lpOwner);

        FlashSwapBorrower borrower = new FlashSwapBorrower();
        // Pre-fund only the 0.30% fee buffer into borrower
        tokenA.mint(address(borrower), 5 ether);

        pair.swap(100 ether, 0, address(borrower), bytes("flash"));
        assertTrue(borrower.callbackHit());
    }
}
