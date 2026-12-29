// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

import {IKronBridgeSecurity} from "../interfaces/IKronBridge.sol";

/// @title KRON Bridge Shared Security Base
/// @notice Provides EIP-712 M-of-N ascending signer verification, per-tx/daily rate limits, pause, and reentrancy guard.
abstract contract KronBridgeSecurity is IKronBridgeSecurity {
    bytes32 private constant DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
    bytes32 private constant VERSION_HASH = keccak256("1");
    uint256 private constant SECP256K1N_HALF =
        0x7FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF5D576E7357A4501DDFE92F46681B20A0;

    bytes32 private immutable _domainNameHash;
    uint256 private immutable _cachedChainId;
    bytes32 private immutable _cachedDomainSeparator;

    address public override admin;
    address public override pauser;
    bool public override paused;

    uint256 public override threshold;
    address[] private _signers;
    mapping(address => bool) public override isSigner;

    uint256 public override maxSingleAmount;
    uint256 public override dailyLimit;
    uint256 public currentWindowDay;
    uint256 public currentWindowUsed;

    uint256 private _locked;

    constructor(string memory domainName_, SecurityConfig memory security_) {
        if (security_.admin == address(0)) revert ZeroAddress();
        address resolvedPauser = security_.pauser == address(0) ? security_.admin : security_.pauser;

        admin = security_.admin;
        pauser = resolvedPauser;
        emit AdminUpdated(address(0), security_.admin);
        emit PauserUpdated(address(0), resolvedPauser);

        _setSigners(security_.signers, security_.threshold);
        _setLimits(security_.maxSingleAmount, security_.dailyLimit);

        _domainNameHash = keccak256(bytes(domainName_));
        _cachedChainId = block.chainid;
        _cachedDomainSeparator = _buildDomainSeparator();
    }

    function DOMAIN_SEPARATOR() public view override returns (bytes32) {
        return block.chainid == _cachedChainId ? _cachedDomainSeparator : _buildDomainSeparator();
    }

    function signers() external view override returns (address[] memory) {
        return _signers;
    }

    function signerCount() external view override returns (uint256) {
        return _signers.length;
    }

    function remainingDailyLimit() public view override returns (uint256) {
        uint256 today = block.timestamp / 1 days;
        if (today > currentWindowDay) return dailyLimit;
        return dailyLimit > currentWindowUsed ? dailyLimit - currentWindowUsed : 0;
    }

    function pause() external {
        if (msg.sender != admin && msg.sender != pauser) revert Forbidden();
        if (paused) revert BridgePaused();
        paused = true;
        emit Paused(msg.sender);
    }

    function unpause() external {
        _requireAdmin();
        if (!paused) revert BridgeNotPaused();
        paused = false;
        emit Unpaused(msg.sender);
    }

    function setAdmin(address newAdmin) external {
        _requireAdmin();
        if (newAdmin == address(0)) revert ZeroAddress();
        address previous = admin;
        admin = newAdmin;
        emit AdminUpdated(previous, newAdmin);
    }

    function setPauser(address newPauser) external {
        _requireAdmin();
        if (newPauser == address(0)) revert ZeroAddress();
        address previous = pauser;
        pauser = newPauser;
        emit PauserUpdated(previous, newPauser);
    }

    function setSigners(address[] calldata newSigners, uint256 newThreshold) external {
        _requireAdmin();
        _setSigners(newSigners, newThreshold);
    }

    function setLimits(uint256 newMaxSingleAmount, uint256 newDailyLimit) external {
        _requireAdmin();
        _setLimits(newMaxSingleAmount, newDailyLimit);
    }

    function _requireAdmin() internal view {
        if (msg.sender != admin) revert Forbidden();
    }

    function _requireNotPaused() internal view {
        if (paused) revert BridgePaused();
    }

    function _enterNonReentrant() internal {
        if (_locked != 0) revert Reentrancy();
        _locked = 1;
    }

    function _exitNonReentrant() internal {
        _locked = 0;
    }

    function _consumeLimit(uint256 amount) internal {
        if (amount > maxSingleAmount) revert SingleLimitExceeded(amount, maxSingleAmount);
        uint256 today = block.timestamp / 1 days;
        uint256 used = today > currentWindowDay ? 0 : currentWindowUsed;
        if (today > currentWindowDay) {
            currentWindowDay = today;
        }
        uint256 available = dailyLimit > used ? dailyLimit - used : 0;
        if (amount > available) revert DailyLimitExceeded(amount, available);
        currentWindowUsed = used + amount;
    }

    function _verifySignatures(bytes32 structHash, bytes[] calldata signatures) internal view {
        uint256 required = threshold;
        if (signatures.length != required) revert InvalidSignatureCount();

        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", DOMAIN_SEPARATOR(), structHash));
        address prevSigner = address(0);

        for (uint256 i = 0; i < required; ++i) {
            bytes calldata sig = signatures[i];
            if (sig.length != 65) revert InvalidSignature();

            bytes32 r = bytes32(sig[0:32]);
            bytes32 s = bytes32(sig[32:64]);
            uint8 v = uint8(sig[64]);
            if (uint256(s) > SECP256K1N_HALF || (v != 27 && v != 28)) revert InvalidSignature();

            address recovered = ecrecover(digest, v, r, s);
            if (recovered == address(0) || !isSigner[recovered]) revert InvalidSignature();
            // Strictly ascending addresses prevent duplicate signatures from satisfying M-of-N thresholds.
            if (recovered <= prevSigner) revert UnsortedOrDuplicateSigner();
            prevSigner = recovered;
        }
    }

    function _setSigners(address[] memory newSigners, uint256 newThreshold) private {
        uint256 count = newSigners.length;
        if (newThreshold == 0 || newThreshold > count) revert InvalidSignerConfiguration();

        uint256 oldCount = _signers.length;
        for (uint256 i = 0; i < oldCount; ++i) {
            isSigner[_signers[i]] = false;
        }
        delete _signers;

        for (uint256 i = 0; i < count; ++i) {
            address account = newSigners[i];
            if (account == address(0) || isSigner[account]) revert InvalidSignerConfiguration();
            isSigner[account] = true;
            _signers.push(account);
        }

        threshold = newThreshold;
        emit SignersUpdated(newSigners, newThreshold);
    }

    function _setLimits(uint256 newMaxSingleAmount, uint256 newDailyLimit) private {
        if (newMaxSingleAmount == 0 || newDailyLimit < newMaxSingleAmount) {
            revert InvalidLimitConfiguration();
        }
        maxSingleAmount = newMaxSingleAmount;
        dailyLimit = newDailyLimit;
        emit LimitsUpdated(newMaxSingleAmount, newDailyLimit);
    }

    function _buildDomainSeparator() private view returns (bytes32) {
        return keccak256(abi.encode(DOMAIN_TYPEHASH, _domainNameHash, VERSION_HASH, block.chainid, address(this)));
    }
}
