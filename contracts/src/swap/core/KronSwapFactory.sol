// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

import {IKronSwapFactory} from "../interfaces/IKronSwapFactory.sol";
import {IKronSwapPair} from "../interfaces/IKronSwapPair.sol";
import {KronSwapPair} from "./KronSwapPair.sol";

/// @title KronSwap Factory
/// @notice Deterministic CREATE2 pool registry compatible with Uniswap V2 interfaces and events.
contract KronSwapFactory is IKronSwapFactory {
    error IdenticalAddresses();
    error ZeroAddress();
    error PairAlreadyExists();
    error Forbidden();

    address public override feeTo;
    address public override feeToSetter;

    mapping(address => mapping(address => address)) public override getPair;
    address[] public override allPairs;

    constructor(address feeToSetter_) {
        if (feeToSetter_ == address(0)) revert ZeroAddress();
        feeToSetter = feeToSetter_;
    }

    function allPairsLength() external view override returns (uint256) {
        return allPairs.length;
    }

    function INIT_CODE_PAIR_HASH() external pure override returns (bytes32) {
        return keccak256(type(KronSwapPair).creationCode);
    }

    function createPair(address tokenA, address tokenB) external override returns (address pair) {
        if (tokenA == tokenB) revert IdenticalAddresses();
        (address token0, address token1) = tokenA < tokenB ? (tokenA, tokenB) : (tokenB, tokenA);
        if (token0 == address(0)) revert ZeroAddress();
        if (getPair[token0][token1] != address(0)) revert PairAlreadyExists();

        bytes32 salt = keccak256(abi.encodePacked(token0, token1));
        pair = address(new KronSwapPair{salt: salt}());
        IKronSwapPair(pair).initialize(token0, token1);

        getPair[token0][token1] = pair;
        getPair[token1][token0] = pair;
        allPairs.push(pair);

        emit PairCreated(token0, token1, pair, allPairs.length);
    }

    function setFeeTo(address feeTo_) external override {
        if (msg.sender != feeToSetter) revert Forbidden();
        feeTo = feeTo_;
    }

    function setFeeToSetter(address feeToSetter_) external override {
        if (msg.sender != feeToSetter) revert Forbidden();
        if (feeToSetter_ == address(0)) revert ZeroAddress();
        feeToSetter = feeToSetter_;
    }
}
