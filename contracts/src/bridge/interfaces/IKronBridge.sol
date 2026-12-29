// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

/// @title Shared Bridge Security Errors, Events, and Views
interface IKronBridgeSecurity {
    struct SecurityConfig {
        address admin;
        address pauser;
        address[] signers;
        uint256 threshold;
        uint256 maxSingleAmount;
        uint256 dailyLimit;
    }

    error ZeroAddress();
    error ZeroAmount();
    error Forbidden();
    error BridgePaused();
    error BridgeNotPaused();
    error InvalidSignerConfiguration();
    error InvalidSignatureCount();
    error InvalidSignature();
    error UnsortedOrDuplicateSigner();
    error AlreadyProcessed(uint256 sourceNonce);
    error AmountBelowMinimum(uint256 amount, uint256 minimum);
    error SingleLimitExceeded(uint256 amount, uint256 limit);
    error DailyLimitExceeded(uint256 requested, uint256 available);
    error InvalidLimitConfiguration();
    error InvalidFeeConfiguration();
    error InsufficientCollectedFees(uint256 requested, uint256 available);
    error PrincipalInvariantViolation();
    error InsufficientGasReserve(uint256 requested, uint256 available);
    error Reentrancy();

    event AdminUpdated(address indexed previousAdmin, address indexed newAdmin);
    event PauserUpdated(address indexed previousPauser, address indexed newPauser);
    event Paused(address indexed account);
    event Unpaused(address indexed account);
    event SignersUpdated(address[] signers, uint256 threshold);
    event LimitsUpdated(uint256 maxSingleAmount, uint256 dailyLimit);

    function DOMAIN_SEPARATOR() external view returns (bytes32);
    function admin() external view returns (address);
    function pauser() external view returns (address);
    function paused() external view returns (bool);
    function threshold() external view returns (uint256);
    function signers() external view returns (address[] memory);
    function signerCount() external view returns (uint256);
    function isSigner(address account) external view returns (bool);
    function maxSingleAmount() external view returns (uint256);
    function dailyLimit() external view returns (uint256);
    function remainingDailyLimit() external view returns (uint256);
}

/// @title BSC Lock Vault Interface
interface IKronBridgeVault is IKronBridgeSecurity {
    event Deposited(uint256 indexed nonce, address indexed sender, address indexed recipient, uint256 amount);
    event Released(
        uint256 indexed burnNonce,
        bytes32 indexed burnTxHash,
        address indexed recipient,
        uint256 netAmount,
        uint256 fee
    );
    event FeesCollected(address indexed to, uint256 amount);
    event VaultConfigUpdated(uint256 minDepositAmount, uint256 withdrawFee);

    function token() external view returns (address);
    function remoteChainId() external view returns (uint256);
    function minDepositAmount() external view returns (uint256);
    function withdrawFee() external view returns (uint256);
    function depositNonce() external view returns (uint256);
    function lockedPrincipal() external view returns (uint256);
    function collectedFees() external view returns (uint256);
    function processedBurns(uint256 burnNonce) external view returns (bool);

    function deposit(uint256 amount, address recipient) external returns (uint256 nonce, uint256 receivedAmount);
    function release(
        bytes32 burnTxHash,
        uint256 burnNonce,
        address recipient,
        uint256 grossAmount,
        bytes[] calldata signatures
    ) external;
    function collectFees(address to, uint256 amount) external;
    function setVaultConfig(uint256 newMinDepositAmount, uint256 newWithdrawFee) external;
}

/// @title KRON Mint/Burn Bridge Interface
interface IKronBridge is IKronBridgeSecurity {
    event Minted(
        uint256 indexed depositNonce,
        bytes32 indexed depositTxHash,
        address indexed recipient,
        uint256 amount,
        uint256 gasDropped
    );
    event Burned(uint256 indexed nonce, address indexed sender, address indexed bscRecipient, uint256 amount);
    event BridgeConfigUpdated(uint256 minBurnAmount, uint256 gasDropAmount, uint256 minGasDropDeposit);
    event GasReserveDeposited(address indexed sender, uint256 amount);
    event GasReserveWithdrawn(address indexed to, uint256 amount);

    function token() external view returns (address);
    function remoteChainId() external view returns (uint256);
    function minBurnAmount() external view returns (uint256);
    function gasDropAmount() external view returns (uint256);
    function minGasDropDeposit() external view returns (uint256);
    function burnNonce() external view returns (uint256);
    function bridgedSupply() external view returns (uint256);
    function processedDeposits(uint256 depositNonce) external view returns (bool);

    function mint(
        bytes32 depositTxHash,
        uint256 depositNonce,
        address recipient,
        uint256 amount,
        bytes[] calldata signatures
    ) external;
    function burn(uint256 amount, address bscRecipient) external returns (uint256 nonce);
    function setBridgeConfig(uint256 newMinBurnAmount, uint256 newGasDropAmount, uint256 newMinGasDropDeposit)
        external;
    function withdrawGasReserve(address to, uint256 amount) external;
}
