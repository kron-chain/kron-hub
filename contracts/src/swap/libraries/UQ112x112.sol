// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

// Binary fixed point numbers (Q112.112) used for Uniswap V2 TWAP cumulative prices.
library UQ112x112 {
    uint224 internal constant Q112 = 2 ** 112;

    function encode(uint112 y) internal pure returns (uint224 z) {
        unchecked {
            z = uint224(y) * Q112;
        }
    }

    function uqdiv(uint224 x, uint112 y) internal pure returns (uint224 z) {
        z = x / uint224(y);
    }
}
