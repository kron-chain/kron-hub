// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

interface IKronSwapCallee {
    // Keep exact Uniswap V2 flash swap callback selector for ecosystem compatibility.
    function uniswapV2Call(address sender, uint256 amount0, uint256 amount1, bytes calldata data) external;
}
