// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

import {IERC20} from "../swap/interfaces/IERC20.sol";
import {TransferHelper} from "../swap/libraries/TransferHelper.sol";
import {IKronBridgeVault} from "./interfaces/IKronBridge.sol";
import {KronBridgeSecurity} from "./base/KronBridgeSecurity.sol";

/// @title KRON Bridge BSC Lock Vault
/// @notice Pure lock-and-release USDT vault on BSC. Admin can only withdraw accumulated withdrawal fees, never user principal.
contract KronBridgeVault is KronBridgeSecurity, IKronBridgeVault {
    bytes32 public constant RELEASE_TYPEHASH =
        keccak256("Release(uint256 sourceChainId,bytes32 burnTxHash,uint256 burnNonce,address recipient,uint256 grossAmount)");

    address public immutable override token;
    uint256 public immutable override remoteChainId;

    uint256 public override minDepositAmount;
    uint256 public override withdrawFee;
    uint256 public override depositNonce;
    uint256 public override lockedPrincipal;
    uint256 public override collectedFees;

    mapping(uint256 => bool) public override processedBurns;

    constructor(
        address token_,
        uint256 remoteChainId_,
        SecurityConfig memory security_,
        uint256 minDepositAmount_,
        uint256 withdrawFee_
    ) KronBridgeSecurity("KronBridgeVault", security_) {
        if (token_ == address(0)) revert ZeroAddress();
        if (remoteChainId_ == 0 || remoteChainId_ == block.chainid) revert InvalidLimitConfiguration();
        token = token_;
        remoteChainId = remoteChainId_;
        _setVaultConfig(minDepositAmount_, withdrawFee_);
    }

    function deposit(uint256 amount, address recipient)
        external
        override
        returns (uint256 nonce, uint256 receivedAmount)
    {
        _requireNotPaused();
        _enterNonReentrant();
        if (recipient == address(0)) revert ZeroAddress();
        if (amount == 0) revert ZeroAmount();

        uint256 balanceBefore = IERC20(token).balanceOf(address(this));
        TransferHelper.safeTransferFrom(token, msg.sender, address(this), amount);
        receivedAmount = IERC20(token).balanceOf(address(this)) - balanceBefore;
        if (receivedAmount < minDepositAmount) revert AmountBelowMinimum(receivedAmount, minDepositAmount);
        if (receivedAmount > maxSingleAmount) revert SingleLimitExceeded(receivedAmount, maxSingleAmount);

        nonce = ++depositNonce;
        lockedPrincipal += receivedAmount;
        emit Deposited(nonce, msg.sender, recipient, receivedAmount);

        _exitNonReentrant();
    }

    function release(
        bytes32 burnTxHash,
        uint256 burnNonce,
        address recipient,
        uint256 grossAmount,
        bytes[] calldata signatures
    ) external override {
        _requireNotPaused();
        _enterNonReentrant();
        if (recipient == address(0)) revert ZeroAddress();
        if (burnTxHash == bytes32(0)) revert InvalidSignature();
        if (grossAmount <= withdrawFee) revert AmountBelowMinimum(grossAmount, withdrawFee + 1);
        if (processedBurns[burnNonce]) revert AlreadyProcessed(burnNonce);
        if (grossAmount > lockedPrincipal) revert PrincipalInvariantViolation();

        _consumeLimit(grossAmount);

        bytes32 structHash =
            keccak256(abi.encode(RELEASE_TYPEHASH, remoteChainId, burnTxHash, burnNonce, recipient, grossAmount));
        _verifySignatures(structHash, signatures);

        processedBurns[burnNonce] = true;
        uint256 fee = withdrawFee;
        uint256 netAmount = grossAmount - fee;
        unchecked {
            lockedPrincipal -= grossAmount;
        }
        collectedFees += fee;

        TransferHelper.safeTransfer(token, recipient, netAmount);
        if (IERC20(token).balanceOf(address(this)) < lockedPrincipal + collectedFees) {
            revert PrincipalInvariantViolation();
        }

        emit Released(burnNonce, burnTxHash, recipient, netAmount, fee);
        _exitNonReentrant();
    }

    // Admin may only collect accumulated fees and can never withdraw locked user principal.
    function collectFees(address to, uint256 amount) external override {
        _requireAdmin();
        _enterNonReentrant();
        if (to == address(0)) revert ZeroAddress();
        if (amount == 0) revert ZeroAmount();
        if (amount > collectedFees) revert InsufficientCollectedFees(amount, collectedFees);

        unchecked {
            collectedFees -= amount;
        }
        TransferHelper.safeTransfer(token, to, amount);
        if (IERC20(token).balanceOf(address(this)) < lockedPrincipal + collectedFees) {
            revert PrincipalInvariantViolation();
        }

        emit FeesCollected(to, amount);
        _exitNonReentrant();
    }

    function setVaultConfig(uint256 newMinDepositAmount, uint256 newWithdrawFee) external override {
        _requireAdmin();
        _setVaultConfig(newMinDepositAmount, newWithdrawFee);
    }

    function _setVaultConfig(uint256 newMinDepositAmount, uint256 newWithdrawFee) private {
        if (newMinDepositAmount == 0 || newMinDepositAmount <= newWithdrawFee) {
            revert InvalidFeeConfiguration();
        }
        minDepositAmount = newMinDepositAmount;
        withdrawFee = newWithdrawFee;
        emit VaultConfigUpdated(newMinDepositAmount, newWithdrawFee);
    }
}
