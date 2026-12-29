// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

import {IKronUSDT} from "./interfaces/IKronUSDT.sol";

/// @title KRON USDT (Multi-Minter Bridged & Collateral-Issuable Stablecoin)
/// @notice 18-decimal ERC-20 with EIP-2612 permit and per-minter caps, burn-from permissions, and minted ledgers.
contract KronUSDT is IKronUSDT {
    error ZeroAddress();
    error ZeroAmount();
    error Forbidden();
    error PermitExpired();
    error InvalidPermitSignature();
    error InsufficientBalance();
    error InsufficientAllowance();
    error MinterCapExceeded(address minter, uint256 nextMinted, uint256 cap);
    error ExceedsMinterMinted(address minter, uint256 burnAmount, uint256 minted);

    string public constant override name = "Tether USD";
    string public constant override symbol = "USDT";
    uint8 public constant override decimals = 18;

    bytes32 public constant override PERMIT_TYPEHASH =
        keccak256("Permit(address owner,address spender,uint256 value,uint256 nonce,uint256 deadline)");

    bytes32 private constant DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
    bytes32 private constant VERSION_HASH = keccak256("1");
    uint256 private constant SECP256K1N_HALF =
        0x7FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF5D576E7357A4501DDFE92F46681B20A0;

    uint256 private immutable _cachedChainId;
    bytes32 private immutable _cachedDomainSeparator;

    address public override admin;
    mapping(address => MinterInfo) private _minters;

    uint256 public override totalSupply;
    mapping(address => uint256) public override balanceOf;
    mapping(address => mapping(address => uint256)) public override allowance;
    mapping(address => uint256) public override nonces;

    constructor(address admin_) {
        if (admin_ == address(0)) revert ZeroAddress();
        admin = admin_;
        _cachedChainId = block.chainid;
        _cachedDomainSeparator = _buildDomainSeparator();

        emit AdminUpdated(address(0), admin_);
    }

    function DOMAIN_SEPARATOR() public view override returns (bytes32) {
        return block.chainid == _cachedChainId ? _cachedDomainSeparator : _buildDomainSeparator();
    }

    function minters(address minter)
        external
        view
        override
        returns (bool active, bool canBurnFrom, uint256 cap, uint256 minted)
    {
        MinterInfo storage info = _minters[minter];
        return (info.active, info.canBurnFrom, info.cap, info.minted);
    }

    function isMinter(address minter) external view override returns (bool) {
        return _minters[minter].active;
    }

    function minterCap(address minter) external view override returns (uint256) {
        return _minters[minter].cap;
    }

    function minterMinted(address minter) external view override returns (uint256) {
        return _minters[minter].minted;
    }

    function setAdmin(address newAdmin) external override {
        if (msg.sender != admin) revert Forbidden();
        if (newAdmin == address(0)) revert ZeroAddress();
        address previous = admin;
        admin = newAdmin;
        emit AdminUpdated(previous, newAdmin);
    }

    // Preserves existing minted ledger so cap adjustments or wind-downs (active=true, cap=0) keep accounting exact.
    function setMinter(address minter, bool active, bool canBurnFrom, uint256 cap) external override {
        if (msg.sender != admin) revert Forbidden();
        if (minter == address(0)) revert ZeroAddress();

        MinterInfo storage info = _minters[minter];
        info.active = active;
        info.canBurnFrom = canBurnFrom;
        info.cap = cap;
        emit MinterConfigured(minter, active, canBurnFrom, cap);
    }

    function mint(address to, uint256 amount) external override {
        MinterInfo storage info = _minters[msg.sender];
        if (!info.active) revert Forbidden();
        if (to == address(0)) revert ZeroAddress();
        if (amount == 0) revert ZeroAmount();

        uint256 nextMinted = info.minted + amount;
        if (nextMinted > info.cap) revert MinterCapExceeded(msg.sender, nextMinted, info.cap);

        info.minted = nextMinted;
        totalSupply += amount;
        balanceOf[to] += amount;
        emit Transfer(address(0), to, amount);
    }

    // Each minter can only burn up to its own minted ledger; third-party burns require allowance unless canBurnFrom=true.
    function minterBurn(address from, uint256 amount) external override {
        MinterInfo storage info = _minters[msg.sender];
        if (!info.active) revert Forbidden();
        if (from == address(0)) revert ZeroAddress();
        if (amount == 0) revert ZeroAmount();
        if (info.minted < amount) revert ExceedsMinterMinted(msg.sender, amount, info.minted);

        if (from != msg.sender && !info.canBurnFrom) {
            uint256 currentAllowance = allowance[from][msg.sender];
            if (currentAllowance != type(uint256).max) {
                if (currentAllowance < amount) revert InsufficientAllowance();
                unchecked {
                    allowance[from][msg.sender] = currentAllowance - amount;
                }
            }
        }

        uint256 bal = balanceOf[from];
        if (bal < amount) revert InsufficientBalance();
        unchecked {
            info.minted -= amount;
            balanceOf[from] = bal - amount;
            totalSupply -= amount;
        }
        emit Transfer(from, address(0), amount);
    }

    function approve(address spender, uint256 value) external override returns (bool) {
        _setAllowance(msg.sender, spender, value);
        return true;
    }

    function transfer(address to, uint256 value) external override returns (bool) {
        _move(msg.sender, to, value);
        return true;
    }

    function transferFrom(address from, address to, uint256 value) external override returns (bool) {
        uint256 currentAllowance = allowance[from][msg.sender];
        if (currentAllowance != type(uint256).max) {
            if (currentAllowance < value) revert InsufficientAllowance();
            unchecked {
                allowance[from][msg.sender] = currentAllowance - value;
            }
        }
        _move(from, to, value);
        return true;
    }

    function permit(
        address owner,
        address spender,
        uint256 value,
        uint256 deadline,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external override {
        if (block.timestamp > deadline) revert PermitExpired();
        if (uint256(s) > SECP256K1N_HALF || (v != 27 && v != 28)) revert InvalidPermitSignature();

        uint256 currentNonce = nonces[owner];
        unchecked {
            nonces[owner] = currentNonce + 1;
        }

        bytes32 structHash = keccak256(abi.encode(PERMIT_TYPEHASH, owner, spender, value, currentNonce, deadline));
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", DOMAIN_SEPARATOR(), structHash));

        address signer = ecrecover(digest, v, r, s);
        if (signer == address(0) || signer != owner) revert InvalidPermitSignature();

        _setAllowance(owner, spender, value);
    }

    function _setAllowance(address owner, address spender, uint256 amount) private {
        allowance[owner][spender] = amount;
        emit Approval(owner, spender, amount);
    }

    function _move(address from, address to, uint256 amount) private {
        if (to == address(0)) revert ZeroAddress();
        uint256 bal = balanceOf[from];
        if (bal < amount) revert InsufficientBalance();
        unchecked {
            balanceOf[from] = bal - amount;
        }
        balanceOf[to] += amount;
        emit Transfer(from, to, amount);
    }

    function _buildDomainSeparator() private view returns (bytes32) {
        return keccak256(
            abi.encode(DOMAIN_TYPEHASH, keccak256(bytes(name)), VERSION_HASH, block.chainid, address(this))
        );
    }
}
