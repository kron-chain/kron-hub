// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

import {TransferHelper} from "../swap/libraries/TransferHelper.sol";
import {IKronUSDT} from "../tokens/interfaces/IKronUSDT.sol";
import {IKronBridge} from "./interfaces/IKronBridge.sol";
import {KronBridgeSecurity} from "./base/KronBridgeSecurity.sol";

/// @title KRON Bridge Mint/Burn Controller
/// @notice Mints bridged KronUSDT on KRON with optional non-blocking first-time native KRON gas drop, and burns for BSC release.
contract KronBridge is KronBridgeSecurity, IKronBridge {
    bytes32 public constant MINT_TYPEHASH =
        keccak256("Mint(uint256 sourceChainId,bytes32 depositTxHash,uint256 depositNonce,address recipient,uint256 amount)");

    uint256 private constant GAS_DROP_STIPEND = 30_000;

    address public immutable override token;
    uint256 public immutable override remoteChainId;

    uint256 public override minBurnAmount;
    uint256 public override gasDropAmount;
    uint256 public override minGasDropDeposit;
    uint256 public override burnNonce;

    mapping(uint256 => bool) public override processedDeposits;

    constructor(
        address token_,
        uint256 remoteChainId_,
        SecurityConfig memory security_,
        uint256 minBurnAmount_,
        uint256 gasDropAmount_,
        uint256 minGasDropDeposit_
    ) KronBridgeSecurity("KronBridge", security_) {
        if (token_ == address(0)) revert ZeroAddress();
        if (remoteChainId_ == 0 || remoteChainId_ == block.chainid) revert InvalidLimitConfiguration();
        token = token_;
        remoteChainId = remoteChainId_;
        _setBridgeConfig(minBurnAmount_, gasDropAmount_, minGasDropDeposit_);
    }

    receive() external payable {
        emit GasReserveDeposited(msg.sender, msg.value);
    }

    function bridgedSupply() external view override returns (uint256) {
        return IKronUSDT(token).minterMinted(address(this));
    }

    function mint(
        bytes32 depositTxHash,
        uint256 depositNonce,
        address recipient,
        uint256 amount,
        bytes[] calldata signatures
    ) external override {
        _requireNotPaused();
        _enterNonReentrant();
        if (recipient == address(0)) revert ZeroAddress();
        if (depositTxHash == bytes32(0)) revert InvalidSignature();
        if (amount == 0) revert ZeroAmount();
        if (processedDeposits[depositNonce]) revert AlreadyProcessed(depositNonce);

        _consumeLimit(amount);

        bytes32 structHash =
            keccak256(abi.encode(MINT_TYPEHASH, remoteChainId, depositTxHash, depositNonce, recipient, amount));
        _verifySignatures(structHash, signatures);

        processedDeposits[depositNonce] = true;

        uint256 gasToDrop = (
            gasDropAmount > 0 && amount >= minGasDropDeposit && recipient.balance == 0
                && address(this).balance >= gasDropAmount
        ) ? gasDropAmount : 0;

        IKronUSDT(token).mint(recipient, amount);

        uint256 gasDropped = 0;
        if (gasToDrop > 0) {
            // Capped gas and non-reverting so contract recipients rejecting native KRON cannot block USDT minting.
            (bool ok,) = recipient.call{value: gasToDrop, gas: GAS_DROP_STIPEND}("");
            if (ok) {
                gasDropped = gasToDrop;
            }
        }

        emit Minted(depositNonce, depositTxHash, recipient, amount, gasDropped);
        _exitNonReentrant();
    }

    function burn(uint256 amount, address bscRecipient) external override returns (uint256 nonce) {
        _requireNotPaused();
        _enterNonReentrant();
        if (bscRecipient == address(0)) revert ZeroAddress();
        if (amount < minBurnAmount) revert AmountBelowMinimum(amount, minBurnAmount);
        if (amount > maxSingleAmount) revert SingleLimitExceeded(amount, maxSingleAmount);

        nonce = ++burnNonce;
        IKronUSDT(token).minterBurn(msg.sender, amount);
        emit Burned(nonce, msg.sender, bscRecipient, amount);

        _exitNonReentrant();
    }

    function setBridgeConfig(uint256 newMinBurnAmount, uint256 newGasDropAmount, uint256 newMinGasDropDeposit)
        external
        override
    {
        _requireAdmin();
        _setBridgeConfig(newMinBurnAmount, newGasDropAmount, newMinGasDropDeposit);
    }

    function withdrawGasReserve(address to, uint256 amount) external override {
        _requireAdmin();
        _enterNonReentrant();
        if (to == address(0)) revert ZeroAddress();
        if (amount == 0) revert ZeroAmount();
        uint256 available = address(this).balance;
        if (amount > available) revert InsufficientGasReserve(amount, available);

        TransferHelper.safeTransferETH(to, amount);
        emit GasReserveWithdrawn(to, amount);
        _exitNonReentrant();
    }

    function _setBridgeConfig(uint256 newMinBurnAmount, uint256 newGasDropAmount, uint256 newMinGasDropDeposit)
        private
    {
        if (newMinBurnAmount == 0) revert InvalidLimitConfiguration();
        minBurnAmount = newMinBurnAmount;
        gasDropAmount = newGasDropAmount;
        minGasDropDeposit = newMinGasDropDeposit;
        emit BridgeConfigUpdated(newMinBurnAmount, newGasDropAmount, newMinGasDropDeposit);
    }
}
