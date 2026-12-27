// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

import {IWKRON} from "../../tokens/interfaces/IWKRON.sol";
import {IERC20} from "../interfaces/IERC20.sol";
import {IKronSwapFactory} from "../interfaces/IKronSwapFactory.sol";
import {IKronSwapPair} from "../interfaces/IKronSwapPair.sol";
import {IKronSwapRouter02} from "../interfaces/IKronSwapRouter02.sol";
import {KronSwapLibrary} from "../libraries/KronSwapLibrary.sol";
import {TransferHelper} from "../libraries/TransferHelper.sol";

/// @title KronSwap Liquidity Base
/// @notice Liquidity provisioning and withdrawal logic shared by KronSwapRouter02.
abstract contract KronSwapLiquidity is IKronSwapRouter02 {
    error ZeroAddress();
    error InitCodeHashMismatch();
    error DeadlineExpired();
    error OnlyWrappedNative();
    error InsufficientAAmount();
    error InsufficientBAmount();
    error InsufficientTokenAmount();
    error InsufficientNativeAmount();

    address public immutable override factory;
    address public immutable override WETH;

    modifier withinDeadline(uint256 deadline) {
        if (deadline < block.timestamp) revert DeadlineExpired();
        _;
    }

    constructor(address factory_, address wkron_) {
        if (factory_ == address(0) || wkron_ == address(0)) revert ZeroAddress();
        if (IKronSwapFactory(factory_).INIT_CODE_PAIR_HASH() != KronSwapLibrary.INIT_CODE_PAIR_HASH) {
            revert InitCodeHashMismatch();
        }
        factory = factory_;
        WETH = wkron_;
    }

    receive() external payable {
        if (msg.sender != WETH) revert OnlyWrappedNative();
    }

    function addLiquidity(
        address tokenA,
        address tokenB,
        uint256 amountADesired,
        uint256 amountBDesired,
        uint256 amountAMin,
        uint256 amountBMin,
        address to,
        uint256 deadline
    ) external override withinDeadline(deadline) returns (uint256 amountA, uint256 amountB, uint256 liquidity) {
        (amountA, amountB) =
            _computeLiquidityAmounts(tokenA, tokenB, amountADesired, amountBDesired, amountAMin, amountBMin);
        address pair = KronSwapLibrary.pairFor(factory, tokenA, tokenB);
        TransferHelper.safeTransferFrom(tokenA, msg.sender, pair, amountA);
        TransferHelper.safeTransferFrom(tokenB, msg.sender, pair, amountB);
        liquidity = IKronSwapPair(pair).mint(to);
    }

    function addLiquidityETH(
        address token,
        uint256 amountTokenDesired,
        uint256 amountTokenMin,
        uint256 amountETHMin,
        address to,
        uint256 deadline
    )
        external
        payable
        override
        withinDeadline(deadline)
        returns (uint256 amountToken, uint256 amountETH, uint256 liquidity)
    {
        (amountToken, amountETH) =
            _computeLiquidityAmounts(token, WETH, amountTokenDesired, msg.value, amountTokenMin, amountETHMin);
        address pair = KronSwapLibrary.pairFor(factory, token, WETH);
        TransferHelper.safeTransferFrom(token, msg.sender, pair, amountToken);
        IWKRON(WETH).deposit{value: amountETH}();
        TransferHelper.safeTransfer(WETH, pair, amountETH);
        liquidity = IKronSwapPair(pair).mint(to);

        if (msg.value > amountETH) {
            TransferHelper.safeTransferETH(msg.sender, msg.value - amountETH);
        }
    }

    function removeLiquidity(
        address tokenA,
        address tokenB,
        uint256 liquidity,
        uint256 amountAMin,
        uint256 amountBMin,
        address to,
        uint256 deadline
    ) public override withinDeadline(deadline) returns (uint256 amountA, uint256 amountB) {
        address pair = KronSwapLibrary.pairFor(factory, tokenA, tokenB);
        TransferHelper.safeTransferFrom(pair, msg.sender, pair, liquidity);
        (uint256 amount0, uint256 amount1) = IKronSwapPair(pair).burn(to);
        (address token0,) = KronSwapLibrary.sortTokens(tokenA, tokenB);
        (amountA, amountB) = tokenA == token0 ? (amount0, amount1) : (amount1, amount0);
        if (amountA < amountAMin) revert InsufficientAAmount();
        if (amountB < amountBMin) revert InsufficientBAmount();
    }

    function removeLiquidityETH(
        address token,
        uint256 liquidity,
        uint256 amountTokenMin,
        uint256 amountETHMin,
        address to,
        uint256 deadline
    ) public override withinDeadline(deadline) returns (uint256 amountToken, uint256 amountETH) {
        (amountToken, amountETH) =
            removeLiquidity(token, WETH, liquidity, amountTokenMin, amountETHMin, address(this), deadline);
        TransferHelper.safeTransfer(token, to, amountToken);
        IWKRON(WETH).withdraw(amountETH);
        TransferHelper.safeTransferETH(to, amountETH);
    }

    function removeLiquidityWithPermit(
        address tokenA,
        address tokenB,
        uint256 liquidity,
        uint256 amountAMin,
        uint256 amountBMin,
        address to,
        uint256 deadline,
        bool approveMax,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external override returns (uint256 amountA, uint256 amountB) {
        address pair = KronSwapLibrary.pairFor(factory, tokenA, tokenB);
        uint256 allowanceValue = approveMax ? type(uint256).max : liquidity;
        IKronSwapPair(pair).permit(msg.sender, address(this), allowanceValue, deadline, v, r, s);
        (amountA, amountB) = removeLiquidity(tokenA, tokenB, liquidity, amountAMin, amountBMin, to, deadline);
    }

    function removeLiquidityETHWithPermit(
        address token,
        uint256 liquidity,
        uint256 amountTokenMin,
        uint256 amountETHMin,
        address to,
        uint256 deadline,
        bool approveMax,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external override returns (uint256 amountToken, uint256 amountETH) {
        address pair = KronSwapLibrary.pairFor(factory, token, WETH);
        uint256 allowanceValue = approveMax ? type(uint256).max : liquidity;
        IKronSwapPair(pair).permit(msg.sender, address(this), allowanceValue, deadline, v, r, s);
        (amountToken, amountETH) = removeLiquidityETH(token, liquidity, amountTokenMin, amountETHMin, to, deadline);
    }

    function removeLiquidityETHSupportingFeeOnTransferTokens(
        address token,
        uint256 liquidity,
        uint256 amountTokenMin,
        uint256 amountETHMin,
        address to,
        uint256 deadline
    ) public override withinDeadline(deadline) returns (uint256 amountETH) {
        (, amountETH) = removeLiquidity(token, WETH, liquidity, amountTokenMin, amountETHMin, address(this), deadline);
        TransferHelper.safeTransfer(token, to, IERC20(token).balanceOf(address(this)));
        IWKRON(WETH).withdraw(amountETH);
        TransferHelper.safeTransferETH(to, amountETH);
    }

    function removeLiquidityETHWithPermitSupportingFeeOnTransferTokens(
        address token,
        uint256 liquidity,
        uint256 amountTokenMin,
        uint256 amountETHMin,
        address to,
        uint256 deadline,
        bool approveMax,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external override returns (uint256 amountETH) {
        address pair = KronSwapLibrary.pairFor(factory, token, WETH);
        uint256 allowanceValue = approveMax ? type(uint256).max : liquidity;
        IKronSwapPair(pair).permit(msg.sender, address(this), allowanceValue, deadline, v, r, s);
        amountETH = removeLiquidityETHSupportingFeeOnTransferTokens(
            token, liquidity, amountTokenMin, amountETHMin, to, deadline
        );
    }

    function _computeLiquidityAmounts(
        address tokenA,
        address tokenB,
        uint256 amountADesired,
        uint256 amountBDesired,
        uint256 amountAMin,
        uint256 amountBMin
    ) private returns (uint256 amountA, uint256 amountB) {
        if (IKronSwapFactory(factory).getPair(tokenA, tokenB) == address(0)) {
            IKronSwapFactory(factory).createPair(tokenA, tokenB);
        }

        (uint256 resA, uint256 resB) = KronSwapLibrary.getReserves(factory, tokenA, tokenB);
        if (resA == 0 && resB == 0) {
            return (amountADesired, amountBDesired);
        }

        uint256 optimalB = KronSwapLibrary.quote(amountADesired, resA, resB);
        if (optimalB <= amountBDesired) {
            if (optimalB < amountBMin) revert InsufficientBAmount();
            return (amountADesired, optimalB);
        }

        uint256 optimalA = KronSwapLibrary.quote(amountBDesired, resB, resA);
        if (optimalA > amountADesired || optimalA < amountAMin) revert InsufficientAAmount();
        return (optimalA, amountBDesired);
    }
}
