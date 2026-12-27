// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

import {IWKRON} from "../../tokens/interfaces/IWKRON.sol";
import {IERC20} from "../interfaces/IERC20.sol";
import {IKronSwapPair} from "../interfaces/IKronSwapPair.sol";
import {KronSwapLibrary} from "../libraries/KronSwapLibrary.sol";
import {TransferHelper} from "../libraries/TransferHelper.sol";
import {KronSwapLiquidity} from "./KronSwapLiquidity.sol";

/// @title KronSwap Router02
/// @notice Stateless swap and liquidity router compatible with Uniswap V2 Router02 interfaces.
contract KronSwapRouter02 is KronSwapLiquidity {
    error InsufficientOutputAmount();
    error ExcessiveInputAmount();
    error InvalidPath();

    constructor(address factory_, address wkron_) KronSwapLiquidity(factory_, wkron_) {}

    function swapExactTokensForTokens(
        uint256 amountIn,
        uint256 amountOutMin,
        address[] calldata path,
        address to,
        uint256 deadline
    ) external override withinDeadline(deadline) returns (uint256[] memory amounts) {
        amounts = KronSwapLibrary.getAmountsOut(factory, amountIn, path);
        if (amounts[amounts.length - 1] < amountOutMin) revert InsufficientOutputAmount();
        TransferHelper.safeTransferFrom(
            path[0], msg.sender, KronSwapLibrary.pairFor(factory, path[0], path[1]), amounts[0]
        );
        _executeSwapPath(amounts, path, to);
    }

    function swapTokensForExactTokens(
        uint256 amountOut,
        uint256 amountInMax,
        address[] calldata path,
        address to,
        uint256 deadline
    ) external override withinDeadline(deadline) returns (uint256[] memory amounts) {
        amounts = KronSwapLibrary.getAmountsIn(factory, amountOut, path);
        if (amounts[0] > amountInMax) revert ExcessiveInputAmount();
        TransferHelper.safeTransferFrom(
            path[0], msg.sender, KronSwapLibrary.pairFor(factory, path[0], path[1]), amounts[0]
        );
        _executeSwapPath(amounts, path, to);
    }

    function swapExactETHForTokens(uint256 amountOutMin, address[] calldata path, address to, uint256 deadline)
        external
        payable
        override
        withinDeadline(deadline)
        returns (uint256[] memory amounts)
    {
        if (path.length < 2 || path[0] != WETH) revert InvalidPath();
        amounts = KronSwapLibrary.getAmountsOut(factory, msg.value, path);
        if (amounts[amounts.length - 1] < amountOutMin) revert InsufficientOutputAmount();

        IWKRON(WETH).deposit{value: amounts[0]}();
        TransferHelper.safeTransfer(WETH, KronSwapLibrary.pairFor(factory, path[0], path[1]), amounts[0]);
        _executeSwapPath(amounts, path, to);
    }

    function swapTokensForExactETH(
        uint256 amountOut,
        uint256 amountInMax,
        address[] calldata path,
        address to,
        uint256 deadline
    ) external override withinDeadline(deadline) returns (uint256[] memory amounts) {
        if (path.length < 2 || path[path.length - 1] != WETH) revert InvalidPath();
        amounts = KronSwapLibrary.getAmountsIn(factory, amountOut, path);
        if (amounts[0] > amountInMax) revert ExcessiveInputAmount();

        TransferHelper.safeTransferFrom(
            path[0], msg.sender, KronSwapLibrary.pairFor(factory, path[0], path[1]), amounts[0]
        );
        _executeSwapPath(amounts, path, address(this));
        IWKRON(WETH).withdraw(amounts[amounts.length - 1]);
        TransferHelper.safeTransferETH(to, amounts[amounts.length - 1]);
    }

    function swapExactTokensForETH(
        uint256 amountIn,
        uint256 amountOutMin,
        address[] calldata path,
        address to,
        uint256 deadline
    ) external override withinDeadline(deadline) returns (uint256[] memory amounts) {
        if (path.length < 2 || path[path.length - 1] != WETH) revert InvalidPath();
        amounts = KronSwapLibrary.getAmountsOut(factory, amountIn, path);
        if (amounts[amounts.length - 1] < amountOutMin) revert InsufficientOutputAmount();

        TransferHelper.safeTransferFrom(
            path[0], msg.sender, KronSwapLibrary.pairFor(factory, path[0], path[1]), amounts[0]
        );
        _executeSwapPath(amounts, path, address(this));
        IWKRON(WETH).withdraw(amounts[amounts.length - 1]);
        TransferHelper.safeTransferETH(to, amounts[amounts.length - 1]);
    }

    function swapETHForExactTokens(uint256 amountOut, address[] calldata path, address to, uint256 deadline)
        external
        payable
        override
        withinDeadline(deadline)
        returns (uint256[] memory amounts)
    {
        if (path.length < 2 || path[0] != WETH) revert InvalidPath();
        amounts = KronSwapLibrary.getAmountsIn(factory, amountOut, path);
        if (amounts[0] > msg.value) revert ExcessiveInputAmount();

        IWKRON(WETH).deposit{value: amounts[0]}();
        TransferHelper.safeTransfer(WETH, KronSwapLibrary.pairFor(factory, path[0], path[1]), amounts[0]);
        _executeSwapPath(amounts, path, to);

        if (msg.value > amounts[0]) {
            TransferHelper.safeTransferETH(msg.sender, msg.value - amounts[0]);
        }
    }

    function swapExactTokensForTokensSupportingFeeOnTransferTokens(
        uint256 amountIn,
        uint256 amountOutMin,
        address[] calldata path,
        address to,
        uint256 deadline
    ) external override withinDeadline(deadline) {
        if (path.length < 2) revert InvalidPath();
        TransferHelper.safeTransferFrom(
            path[0], msg.sender, KronSwapLibrary.pairFor(factory, path[0], path[1]), amountIn
        );
        uint256 balanceBefore = IERC20(path[path.length - 1]).balanceOf(to);
        _executeFeeTokenSwapPath(path, to);
        if (IERC20(path[path.length - 1]).balanceOf(to) - balanceBefore < amountOutMin) {
            revert InsufficientOutputAmount();
        }
    }

    function swapExactETHForTokensSupportingFeeOnTransferTokens(
        uint256 amountOutMin,
        address[] calldata path,
        address to,
        uint256 deadline
    ) external payable override withinDeadline(deadline) {
        if (path.length < 2 || path[0] != WETH) revert InvalidPath();
        uint256 amountIn = msg.value;
        IWKRON(WETH).deposit{value: amountIn}();
        TransferHelper.safeTransfer(WETH, KronSwapLibrary.pairFor(factory, path[0], path[1]), amountIn);

        uint256 balanceBefore = IERC20(path[path.length - 1]).balanceOf(to);
        _executeFeeTokenSwapPath(path, to);
        if (IERC20(path[path.length - 1]).balanceOf(to) - balanceBefore < amountOutMin) {
            revert InsufficientOutputAmount();
        }
    }

    function swapExactTokensForETHSupportingFeeOnTransferTokens(
        uint256 amountIn,
        uint256 amountOutMin,
        address[] calldata path,
        address to,
        uint256 deadline
    ) external override withinDeadline(deadline) {
        if (path.length < 2 || path[path.length - 1] != WETH) revert InvalidPath();
        TransferHelper.safeTransferFrom(
            path[0], msg.sender, KronSwapLibrary.pairFor(factory, path[0], path[1]), amountIn
        );
        _executeFeeTokenSwapPath(path, address(this));

        uint256 amountOut = IERC20(WETH).balanceOf(address(this));
        if (amountOut < amountOutMin) revert InsufficientOutputAmount();
        IWKRON(WETH).withdraw(amountOut);
        TransferHelper.safeTransferETH(to, amountOut);
    }

    function quote(uint256 amountA, uint256 reserveA, uint256 reserveB)
        external
        pure
        override
        returns (uint256 amountB)
    {
        return KronSwapLibrary.quote(amountA, reserveA, reserveB);
    }

    function getAmountOut(uint256 amountIn, uint256 reserveIn, uint256 reserveOut)
        external
        pure
        override
        returns (uint256 amountOut)
    {
        return KronSwapLibrary.getAmountOut(amountIn, reserveIn, reserveOut);
    }

    function getAmountIn(uint256 amountOut, uint256 reserveIn, uint256 reserveOut)
        external
        pure
        override
        returns (uint256 amountIn)
    {
        return KronSwapLibrary.getAmountIn(amountOut, reserveIn, reserveOut);
    }

    function getAmountsOut(uint256 amountIn, address[] calldata path)
        external
        view
        override
        returns (uint256[] memory amounts)
    {
        return KronSwapLibrary.getAmountsOut(factory, amountIn, path);
    }

    function getAmountsIn(uint256 amountOut, address[] calldata path)
        external
        view
        override
        returns (uint256[] memory amounts)
    {
        return KronSwapLibrary.getAmountsIn(factory, amountOut, path);
    }

    function _executeSwapPath(uint256[] memory amounts, address[] calldata path, address finalRecipient) private {
        uint256 hops = path.length - 1;
        for (uint256 i = 0; i < hops; ++i) {
            (address tokenIn, address tokenOut) = (path[i], path[i + 1]);
            (address token0,) = KronSwapLibrary.sortTokens(tokenIn, tokenOut);
            uint256 outAmount = amounts[i + 1];
            (uint256 out0, uint256 out1) = tokenIn == token0 ? (uint256(0), outAmount) : (outAmount, uint256(0));
            address nextRecipient = i < hops - 1 ? KronSwapLibrary.pairFor(factory, tokenOut, path[i + 2]) : finalRecipient;
            IKronSwapPair(KronSwapLibrary.pairFor(factory, tokenIn, tokenOut)).swap(out0, out1, nextRecipient, "");
        }
    }

    function _executeFeeTokenSwapPath(address[] calldata path, address finalRecipient) private {
        uint256 hops = path.length - 1;
        for (uint256 i = 0; i < hops; ++i) {
            (address tokenIn, address tokenOut) = (path[i], path[i + 1]);
            (address token0,) = KronSwapLibrary.sortTokens(tokenIn, tokenOut);
            IKronSwapPair pair = IKronSwapPair(KronSwapLibrary.pairFor(factory, tokenIn, tokenOut));

            uint256 outAmount;
            {
                (uint112 res0, uint112 res1,) = pair.getReserves();
                (uint256 resIn, uint256 resOut) = tokenIn == token0 ? (uint256(res0), uint256(res1)) : (uint256(res1), uint256(res0));
                uint256 actualIn = IERC20(tokenIn).balanceOf(address(pair)) - resIn;
                outAmount = KronSwapLibrary.getAmountOut(actualIn, resIn, resOut);
            }

            (uint256 out0, uint256 out1) = tokenIn == token0 ? (uint256(0), outAmount) : (outAmount, uint256(0));
            address nextRecipient = i < hops - 1 ? KronSwapLibrary.pairFor(factory, tokenOut, path[i + 2]) : finalRecipient;
            pair.swap(out0, out1, nextRecipient, "");
        }
    }
}
