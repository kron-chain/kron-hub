// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

import {IERC20} from "../../src/swap/interfaces/IERC20.sol";

contract MockERC20 is IERC20 {
    string public override name;
    string public override symbol;
    uint8 public constant override decimals = 18;

    uint256 public override totalSupply;
    mapping(address => uint256) public override balanceOf;
    mapping(address => mapping(address => uint256)) public override allowance;

    constructor(string memory name_, string memory symbol_) {
        name = name_;
        symbol = symbol_;
    }

    function mint(address to, uint256 amount) external {
        totalSupply += amount;
        balanceOf[to] += amount;
        emit Transfer(address(0), to, amount);
    }

    function approve(address spender, uint256 value) external override returns (bool) {
        allowance[msg.sender][spender] = value;
        emit Approval(msg.sender, spender, value);
        return true;
    }

    function transfer(address to, uint256 value) external virtual override returns (bool) {
        _transfer(msg.sender, to, value);
        return true;
    }

    function transferFrom(address from, address to, uint256 value) external virtual override returns (bool) {
        uint256 allowed = allowance[from][msg.sender];
        if (allowed != type(uint256).max) {
            require(allowed >= value, "MockERC20: ALLOWANCE");
            allowance[from][msg.sender] = allowed - value;
        }
        _transfer(from, to, value);
        return true;
    }

    function _transfer(address from, address to, uint256 value) internal virtual {
        require(balanceOf[from] >= value, "MockERC20: BALANCE");
        balanceOf[from] -= value;
        balanceOf[to] += value;
        emit Transfer(from, to, value);
    }
}

/// @notice ERC-20 mock that burns a configurable basis-point fee on every transfer.
contract FeeToken is MockERC20 {
    uint256 public immutable feeBps;

    constructor(string memory name_, string memory symbol_, uint256 feeBps_) MockERC20(name_, symbol_) {
        require(feeBps_ < 10_000, "FeeToken: BPS");
        feeBps = feeBps_;
    }

    function _transfer(address from, address to, uint256 value) internal override {
        require(balanceOf[from] >= value, "FeeToken: BALANCE");
        uint256 fee = (value * feeBps) / 10_000;
        uint256 net = value - fee;

        balanceOf[from] -= value;
        balanceOf[to] += net;
        totalSupply -= fee;

        emit Transfer(from, to, net);
        if (fee > 0) emit Transfer(from, address(0), fee);
    }
}
