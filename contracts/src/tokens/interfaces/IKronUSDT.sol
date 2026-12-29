// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

import {IKronSwapERC20} from "../../swap/interfaces/IKronSwapERC20.sol";

/// @title Bridged and Collateral-Mintable USDT Token Interface on KRON
interface IKronUSDT is IKronSwapERC20 {
    struct MinterInfo {
        bool active;
        bool canBurnFrom;
        uint256 cap;
        uint256 minted;
    }

    event AdminUpdated(address indexed previousAdmin, address indexed newAdmin);
    event MinterConfigured(address indexed minter, bool active, bool canBurnFrom, uint256 cap);

    function admin() external view returns (address);
    function minters(address minter)
        external
        view
        returns (bool active, bool canBurnFrom, uint256 cap, uint256 minted);
    function isMinter(address minter) external view returns (bool);
    function minterCap(address minter) external view returns (uint256);
    function minterMinted(address minter) external view returns (uint256);

    function setAdmin(address newAdmin) external;
    function setMinter(address minter, bool active, bool canBurnFrom, uint256 cap) external;
    function mint(address to, uint256 amount) external;
    function minterBurn(address from, uint256 amount) external;
}
