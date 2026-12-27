// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

import {KronSwapFactory} from "../src/swap/core/KronSwapFactory.sol";
import {KronSwapPair} from "../src/swap/core/KronSwapPair.sol";
import {KronSwapLiquidity} from "../src/swap/periphery/KronSwapLiquidity.sol";
import {KronSwapRouter02} from "../src/swap/periphery/KronSwapRouter02.sol";
import {WKRON} from "../src/tokens/WKRON.sol";
import {FeeToken, MockERC20} from "./mocks/MockTokens.sol";
import {TestBase} from "./utils/TestBase.sol";

contract KronSwapRouterTest is TestBase {
    uint256 private constant TRADER_PK = 202;

    WKRON private wkron;
    KronSwapFactory private factory;
    KronSwapRouter02 private router;
    MockERC20 private tokenA;
    MockERC20 private tokenB;
    FeeToken private feeToken;

    address private trader;
    address private feeAdmin = address(0xFEE1);

    function setUp() external {
        trader = vm.addr(TRADER_PK);
        wkron = new WKRON();
        factory = new KronSwapFactory(feeAdmin);
        router = new KronSwapRouter02(address(factory), address(wkron));

        tokenA = new MockERC20("USD Tether", "USDT");
        tokenB = new MockERC20("Ecosystem Token", "ECO");
        feeToken = new FeeToken("Tax Token", "TAX", 200); // 2% transfer fee

        vm.deal(trader, 500 ether);
        tokenA.mint(trader, 100_000 ether);
        tokenB.mint(trader, 100_000 ether);
        feeToken.mint(trader, 100_000 ether);

        vm.startPrank(trader);
        tokenA.approve(address(router), type(uint256).max);
        tokenB.approve(address(router), type(uint256).max);
        feeToken.approve(address(router), type(uint256).max);
        vm.stopPrank();
    }

    struct PermitSig {
        uint8 v;
        bytes32 r;
        bytes32 s;
    }

    function _signPairPermit(address pairAddr, address spender, uint256 value, uint256 deadline)
        private
        view
        returns (PermitSig memory sig)
    {
        KronSwapPair pair = KronSwapPair(pairAddr);
        bytes32 structHash = keccak256(
            abi.encode(pair.PERMIT_TYPEHASH(), trader, spender, value, pair.nonces(trader), deadline)
        );
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", pair.DOMAIN_SEPARATOR(), structHash));
        (sig.v, sig.r, sig.s) = vm.sign(TRADER_PK, digest);
    }

    function test_AddAndRemoveLiquidityWithPermit() external {
        uint256 deadline = block.timestamp + 1 hours;
        uint256 lp;
        {
            vm.prank(trader);
            (uint256 usedA, uint256 usedB, uint256 minted) =
                router.addLiquidity(address(tokenA), address(tokenB), 10_000 ether, 20_000 ether, 0, 0, trader, deadline);
            assertEq(usedA, 10_000 ether);
            assertEq(usedB, 20_000 ether);
            assertGt(minted, 0);
            lp = minted;
        }

        PermitSig memory sig =
            _signPairPermit(factory.getPair(address(tokenA), address(tokenB)), address(router), lp, deadline);

        vm.prank(trader);
        (uint256 outA, uint256 outB) = router.removeLiquidityWithPermit(
            address(tokenA), address(tokenB), lp, 1, 1, trader, deadline, false, sig.v, sig.r, sig.s
        );

        assertGt(outA, 9_999 ether);
        assertGt(outB, 19_999 ether);
    }

    function test_AddAndRemoveNativeKronLiquidityAndRefundExcess() external {
        uint256 deadline = block.timestamp + 1 hours;

        // Initial pool at 1000 USDT : 100 KRON
        vm.prank(trader);
        (,, uint256 lp1) = router.addLiquidityETH{value: 100 ether}(address(tokenA), 1_000 ether, 0, 0, trader, deadline);
        assertGt(lp1, 0);

        // Second deposit sends 25 KRON while desiring only 100 USDT (optimal KRON = 10), excess 15 KRON must refund
        uint256 balBefore = trader.balance;
        vm.prank(trader);
        (, uint256 usedKron, uint256 lp2) =
            router.addLiquidityETH{value: 25 ether}(address(tokenA), 100 ether, 0, 0, trader, deadline);

        assertEq(usedKron, 10 ether);
        assertEq(balBefore - trader.balance, 10 ether);

        KronSwapPair pair = KronSwapPair(factory.getPair(address(tokenA), address(wkron)));
        vm.startPrank(trader);
        pair.approve(address(router), lp2);
        uint256 kronBeforeRemove = trader.balance;
        (uint256 tokenOut, uint256 kronOut) = router.removeLiquidityETH(address(tokenA), lp2, 1, 1, trader, deadline);
        vm.stopPrank();

        assertGt(tokenOut, 99 ether);
        assertGt(kronOut, 9 ether);
        assertEq(trader.balance - kronBeforeRemove, kronOut);
    }

    function test_MultiHopSwapTokens() external {
        uint256 deadline = block.timestamp + 1 hours;

        vm.startPrank(trader);
        router.addLiquidityETH{value: 100 ether}(address(tokenA), 10_000 ether, 0, 0, trader, deadline);
        router.addLiquidityETH{value: 100 ether}(address(tokenB), 5_000 ether, 0, 0, trader, deadline);

        // 2-hop exact-in swap: TokenA -> WKRON -> TokenB
        address[] memory twoHop = new address[](3);
        twoHop[0] = address(tokenA);
        twoHop[1] = address(wkron);
        twoHop[2] = address(tokenB);

        uint256[] memory quoteOut = router.getAmountsOut(1_000 ether, twoHop);
        uint256 tokenBBefore = tokenB.balanceOf(trader);
        uint256[] memory actualOut = router.swapExactTokensForTokens(1_000 ether, quoteOut[2], twoHop, trader, deadline);
        assertEq(actualOut[2], quoteOut[2]);
        assertEq(tokenB.balanceOf(trader) - tokenBBefore, quoteOut[2]);

        // Exact-out ERC20 swap: TokenA -> TokenB
        uint256[] memory quoteIn = router.getAmountsIn(100 ether, twoHop);
        uint256 tokenABefore = tokenA.balanceOf(trader);
        router.swapTokensForExactTokens(100 ether, quoteIn[0], twoHop, trader, deadline);
        assertEq(tokenABefore - tokenA.balanceOf(trader), quoteIn[0]);
        vm.stopPrank();
    }

    function test_NativeKronSwapsAndRefundExcess() external {
        uint256 deadline = block.timestamp + 1 hours;

        vm.startPrank(trader);
        router.addLiquidityETH{value: 100 ether}(address(tokenA), 10_000 ether, 0, 0, trader, deadline);

        // Exact-out native KRON -> TokenA swap refunds excess KRON
        address[] memory kronToA = new address[](2);
        kronToA[0] = address(wkron);
        kronToA[1] = address(tokenA);

        uint256[] memory quoteIn = router.getAmountsIn(500 ether, kronToA);
        uint256 kronBefore = trader.balance;
        router.swapETHForExactTokens{value: quoteIn[0] + 5 ether}(500 ether, kronToA, trader, deadline);
        assertEq(kronBefore - trader.balance, quoteIn[0]);

        // Exact-in native KRON -> TokenA
        uint256 tokenABefore = tokenA.balanceOf(trader);
        uint256[] memory buyAmounts = router.swapExactETHForTokens{value: 2 ether}(1, kronToA, trader, deadline);
        assertEq(tokenA.balanceOf(trader) - tokenABefore, buyAmounts[1]);

        // Exact-in TokenA -> native KRON
        address[] memory aToKron = new address[](2);
        aToKron[0] = address(tokenA);
        aToKron[1] = address(wkron);

        uint256 kronBeforeSell = trader.balance;
        uint256[] memory sellAmounts = router.swapExactTokensForETH(500 ether, 1, aToKron, trader, deadline);
        assertEq(trader.balance - kronBeforeSell, sellAmounts[1]);
        vm.stopPrank();
    }

    function test_FeeOnTransferTokenSwapAndRemoveLiquidity() external {
        uint256 deadline = block.timestamp + 1 hours;

        vm.startPrank(trader);
        (,, uint256 lp) = router.addLiquidityETH{value: 50 ether}(address(feeToken), 5_000 ether, 0, 0, trader, deadline);

        address[] memory sellPath = new address[](2);
        sellPath[0] = address(feeToken);
        sellPath[1] = address(wkron);

        uint256 kronBefore = trader.balance;
        router.swapExactTokensForETHSupportingFeeOnTransferTokens(500 ether, 1, sellPath, trader, deadline);
        assertGt(trader.balance, kronBefore);

        address[] memory buyPath = new address[](2);
        buyPath[0] = address(wkron);
        buyPath[1] = address(feeToken);

        uint256 feeTokenBefore = feeToken.balanceOf(trader);
        router.swapExactETHForTokensSupportingFeeOnTransferTokens{value: 2 ether}(1, buyPath, trader, deadline);
        assertGt(feeToken.balanceOf(trader), feeTokenBefore);

        KronSwapPair pair = KronSwapPair(factory.getPair(address(feeToken), address(wkron)));
        pair.approve(address(router), lp / 2);
        uint256 ethOut = router.removeLiquidityETHSupportingFeeOnTransferTokens(
            address(feeToken), lp / 2, 1, 1, trader, deadline
        );
        assertGt(ethOut, 0);
        vm.stopPrank();
    }

    function test_SlippageAndDeadlineProtections() external {
        uint256 deadline = block.timestamp + 1 hours;

        vm.startPrank(trader);
        router.addLiquidity(address(tokenA), address(tokenB), 1_000 ether, 1_000 ether, 0, 0, trader, deadline);

        address[] memory path = new address[](2);
        path[0] = address(tokenA);
        path[1] = address(tokenB);

        // Expired deadline reverts
        vm.expectRevert(KronSwapLiquidity.DeadlineExpired.selector);
        router.swapExactTokensForTokens(10 ether, 0, path, trader, block.timestamp - 1);

        // Slippage check reverts when min output exceeds quoted amount
        uint256[] memory quoted = router.getAmountsOut(10 ether, path);
        vm.expectRevert(KronSwapRouter02.InsufficientOutputAmount.selector);
        router.swapExactTokensForTokens(10 ether, quoted[1] + 1, path, trader, deadline);
        vm.stopPrank();
    }
}
