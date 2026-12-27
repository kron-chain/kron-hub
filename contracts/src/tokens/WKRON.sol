// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

import {IWKRON} from "./interfaces/IWKRON.sol";

/// @title Wrapped KRON (WKRON)
/// @notice Canonical ERC-20 wrapper for native KRON. Uses receive() only (no fallback)
///         to prevent silent permit-spoofing calls, and emits ERC-20 Transfer on mint/burn
///         for accurate Blockscout holder indexing.
contract WKRON is IWKRON {
    string public constant override name = "Wrapped KRON";
    string public constant override symbol = "WKRON";
    uint8 public constant override decimals = 18;

    mapping(address => uint256) public override balanceOf;
    mapping(address => mapping(address => uint256)) public override allowance;

    receive() external payable {
        deposit();
    }

    function deposit() public payable override {
        balanceOf[msg.sender] += msg.value;
        emit Deposit(msg.sender, msg.value);
        emit Transfer(address(0), msg.sender, msg.value);
    }

    function withdraw(uint256 wad) external override {
        require(balanceOf[msg.sender] >= wad, "WKRON: INSUFFICIENT_BALANCE");
        balanceOf[msg.sender] -= wad;
        emit Withdrawal(msg.sender, wad);
        emit Transfer(msg.sender, address(0), wad);

        (bool success, ) = msg.sender.call{value: wad}("");
        require(success, "WKRON: KRON_TRANSFER_FAILED");
    }

    function totalSupply() external view override returns (uint256) {
        return address(this).balance;
    }

    function approve(address guy, uint256 wad) external override returns (bool) {
        allowance[msg.sender][guy] = wad;
        emit Approval(msg.sender, guy, wad);
        return true;
    }

    function transfer(address dst, uint256 wad) external override returns (bool) {
        return transferFrom(msg.sender, dst, wad);
    }

    function transferFrom(address src, address dst, uint256 wad) public override returns (bool) {
        require(balanceOf[src] >= wad, "WKRON: INSUFFICIENT_BALANCE");

        if (src != msg.sender && allowance[src][msg.sender] != type(uint256).max) {
            require(allowance[src][msg.sender] >= wad, "WKRON: INSUFFICIENT_ALLOWANCE");
            allowance[src][msg.sender] -= wad;
        }

        balanceOf[src] -= wad;
        balanceOf[dst] += wad;

        emit Transfer(src, dst, wad);
        return true;
    }
}
