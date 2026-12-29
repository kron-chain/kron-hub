// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

/// @title KRON Genesis Predeploys and Active EVM Precompiles
/// @notice Canonical address constants matching KRON mainnet (89600) and testnet (89601) Cancun + Parlia configuration.
library KronPrecompiles {
    // --- Genesis Predeployed Utility Contracts ---
    address internal constant MULTICALL3 = 0xcA11bde05977b3631167028862bE2a173976CA11;
    address internal constant CREATE2_FACTORY = 0x4e59b44847b379578588920cA78FbF26c0B4956C;
    address internal constant SAFE_SINGLETON_FACTORY = 0x914d7Fec6aaC8cd542e72Bca78B30650d45643d7;

    // --- Standard Ethereum Cancun Precompiled Contracts (0x01..0x0A) ---
    address internal constant ECRECOVER = address(0x01);
    address internal constant SHA256 = address(0x02);
    address internal constant RIPEMD160 = address(0x03);
    address internal constant IDENTITY = address(0x04);
    address internal constant MODEXP = address(0x05);
    address internal constant BN256_ADD = address(0x06);
    address internal constant BN256_SCALAR_MUL = address(0x07);
    address internal constant BN256_PAIRING = address(0x08);
    address internal constant BLAKE2F = address(0x09);
    address internal constant KZG_POINT_EVALUATION = address(0x0A);

    // --- Parlia / BSC Extension Precompiled Contracts (0x64..0x69) ---
    address internal constant TM_HEADER_VALIDATE = address(0x64);
    address internal constant IAVL_MERKLE_PROOF_VALIDATE = address(0x65);
    address internal constant BLS_SIGNATURE_VERIFY = address(0x66);
    address internal constant COMETBFT_LIGHT_BLOCK_VALIDATE = address(0x67);
    address internal constant VERIFY_DOUBLE_SIGN_EVIDENCE = address(0x68);
    address internal constant SECP256K1_SIGNATURE_RECOVER = address(0x69);
}
