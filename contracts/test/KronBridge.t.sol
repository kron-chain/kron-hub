// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

import {IKronBridgeSecurity} from "../src/bridge/interfaces/IKronBridge.sol";
import {KronBridge} from "../src/bridge/KronBridge.sol";
import {KronUSDT} from "../src/tokens/KronUSDT.sol";
import {TestBase} from "./utils/TestBase.sol";

contract RejectNativeReceiver {
    receive() external payable {
        revert("NO_NATIVE");
    }
}

contract KronBridgeTest is TestBase {
    uint256 private constant KRON_CHAIN_ID = 89600;
    uint256 private constant BSC_CHAIN_ID = 56;
    uint256 private constant SIGNER_PK_1 = 0x111;
    uint256 private constant SIGNER_PK_2 = 0x222;

    address private constant ADMIN = address(0xAD01);
    address private constant PAUSER = address(0x9A01);
    address private constant NEW_USER = address(0x5501);
    address private constant FUNDED_USER = address(0x5502);
    address private constant BSC_RECIPIENT = address(0xB5C1);

    KronUSDT private usdt;
    KronBridge private bridge;

    function setUp() external {
        vm.chainId(KRON_CHAIN_ID);
        vm.warp(1_760_000_000);

        address[] memory initSigners = new address[](1);
        initSigners[0] = vm.addr(SIGNER_PK_1);

        IKronBridgeSecurity.SecurityConfig memory security = IKronBridgeSecurity.SecurityConfig({
            admin: ADMIN,
            pauser: PAUSER,
            signers: initSigners,
            threshold: 1,
            maxSingleAmount: 5_000e18,
            dailyLimit: 20_000e18
        });

        usdt = new KronUSDT(ADMIN);
        bridge = new KronBridge(address(usdt), BSC_CHAIN_ID, security, 10e18, 0.02 ether, 10e18);

        vm.prank(ADMIN);
        usdt.setMinter(address(bridge), true, true, type(uint256).max);

        vm.deal(address(bridge), 1 ether);
        vm.deal(FUNDED_USER, 0.5 ether);
    }

    function test_MintDropsGasToEmptyWalletOnce() external {
        assertEq(NEW_USER.balance, 0);

        bytes32 tx1 = keccak256("dep-1");
        bytes[] memory sig1 = new bytes[](1);
        sig1[0] = _signMint(SIGNER_PK_1, BSC_CHAIN_ID, tx1, 1, NEW_USER, 50e18);

        bridge.mint(tx1, 1, NEW_USER, 50e18, sig1);
        assertEq(usdt.balanceOf(NEW_USER), 50e18);
        assertEq(NEW_USER.balance, 0.02 ether);
        assertEq(address(bridge).balance, 0.98 ether);

        // Second deposit should not drop gas again because balance is now non-zero.
        bytes32 tx2 = keccak256("dep-2");
        bytes[] memory sig2 = new bytes[](1);
        sig2[0] = _signMint(SIGNER_PK_1, BSC_CHAIN_ID, tx2, 2, NEW_USER, 50e18);
        bridge.mint(tx2, 2, NEW_USER, 50e18, sig2);
        assertEq(usdt.balanceOf(NEW_USER), 100e18);
        assertEq(NEW_USER.balance, 0.02 ether);
    }

    function test_MintSkipsGasDropBelowThresholdOrWhenFunded() external {
        address smallUser = address(0x5503);
        bytes32 tx1 = keccak256("dep-small");
        bytes[] memory sig1 = new bytes[](1);
        sig1[0] = _signMint(SIGNER_PK_1, BSC_CHAIN_ID, tx1, 10, smallUser, 5e18);

        bridge.mint(tx1, 10, smallUser, 5e18, sig1);
        assertEq(usdt.balanceOf(smallUser), 5e18);
        assertEq(smallUser.balance, 0);

        bytes32 tx2 = keccak256("dep-funded");
        bytes[] memory sig2 = new bytes[](1);
        sig2[0] = _signMint(SIGNER_PK_1, BSC_CHAIN_ID, tx2, 11, FUNDED_USER, 50e18);
        bridge.mint(tx2, 11, FUNDED_USER, 50e18, sig2);
        assertEq(FUNDED_USER.balance, 0.5 ether);
    }

    function test_MintDoesNotRevertWhenRecipientRejectsNativeGasDrop() external {
        RejectNativeReceiver hostile = new RejectNativeReceiver();
        assertEq(address(hostile).balance, 0);

        bytes32 tx1 = keccak256("dep-hostile");
        bytes[] memory sig1 = new bytes[](1);
        sig1[0] = _signMint(SIGNER_PK_1, BSC_CHAIN_ID, tx1, 20, address(hostile), 50e18);

        bridge.mint(tx1, 20, address(hostile), 50e18, sig1);
        assertEq(usdt.balanceOf(address(hostile)), 50e18);
        assertEq(address(hostile).balance, 0);
        assertEq(address(bridge).balance, 1 ether);
    }

    function test_BurnWithoutApproveAndEnforcesMinimum() external {
        bytes32 tx1 = keccak256("dep-burn-1");
        bytes[] memory sig1 = new bytes[](1);
        sig1[0] = _signMint(SIGNER_PK_1, BSC_CHAIN_ID, tx1, 30, NEW_USER, 3_000e18);
        bridge.mint(tx1, 30, NEW_USER, 3_000e18, sig1);

        bytes32 tx2 = keccak256("dep-burn-2");
        bytes[] memory sig2 = new bytes[](1);
        sig2[0] = _signMint(SIGNER_PK_1, BSC_CHAIN_ID, tx2, 31, NEW_USER, 3_000e18);
        bridge.mint(tx2, 31, NEW_USER, 3_000e18, sig2);

        vm.prank(NEW_USER);
        vm.expectRevert(abi.encodeWithSelector(IKronBridgeSecurity.AmountBelowMinimum.selector, 9e18, 10e18));
        bridge.burn(9e18, BSC_RECIPIENT);

        vm.prank(NEW_USER);
        vm.expectRevert(abi.encodeWithSelector(IKronBridgeSecurity.SingleLimitExceeded.selector, 5_001e18, 5_000e18));
        bridge.burn(5_001e18, BSC_RECIPIENT);

        // User burns directly without prior ERC-20 approve.
        vm.prank(NEW_USER);
        uint256 nonce = bridge.burn(40e18, BSC_RECIPIENT);
        assertEq(nonce, 1);
        assertEq(usdt.balanceOf(NEW_USER), 5_960e18);
        assertEq(usdt.totalSupply(), 5_960e18);
    }

    function test_ReplayLimitsPauseAndGasReserveWithdraw() external {
        bytes32 tx1 = keccak256("dep-replay");
        bytes[] memory sig1 = new bytes[](1);
        sig1[0] = _signMint(SIGNER_PK_1, BSC_CHAIN_ID, tx1, 40, FUNDED_USER, 100e18);
        bridge.mint(tx1, 40, FUNDED_USER, 100e18, sig1);

        vm.expectRevert(abi.encodeWithSelector(IKronBridgeSecurity.AlreadyProcessed.selector, 40));
        bridge.mint(tx1, 40, FUNDED_USER, 100e18, sig1);

        vm.prank(PAUSER);
        bridge.pause();
        vm.prank(FUNDED_USER);
        vm.expectRevert(IKronBridgeSecurity.BridgePaused.selector);
        bridge.burn(20e18, BSC_RECIPIENT);

        vm.prank(ADMIN);
        bridge.withdrawGasReserve(ADMIN, 0.4 ether);
        assertEq(ADMIN.balance, 0.4 ether);
        assertEq(address(bridge).balance, 0.6 ether);
    }

    function test_MultiSigner2Of2Mint() external {
        address s1 = vm.addr(SIGNER_PK_1);
        address s2 = vm.addr(SIGNER_PK_2);
        address[] memory signers = new address[](2);
        signers[0] = s1;
        signers[1] = s2;

        vm.prank(ADMIN);
        bridge.setSigners(signers, 2);

        bytes32 tx1 = keccak256("dep-2of2");
        uint256 lowPk = s1 < s2 ? SIGNER_PK_1 : SIGNER_PK_2;
        uint256 highPk = s1 < s2 ? SIGNER_PK_2 : SIGNER_PK_1;
        bytes[] memory sigs = new bytes[](2);
        sigs[0] = _signMint(lowPk, BSC_CHAIN_ID, tx1, 50, FUNDED_USER, 25e18);
        sigs[1] = _signMint(highPk, BSC_CHAIN_ID, tx1, 50, FUNDED_USER, 25e18);

        bridge.mint(tx1, 50, FUNDED_USER, 25e18, sigs);
        assertEq(usdt.balanceOf(FUNDED_USER), 25e18);
    }

    function test_LocalCollateralMintDoesNotAllowBurningBeyondBridgedSupply() external {
        bytes32 tx1 = keccak256("dep-collateral-cap");
        bytes[] memory sig1 = new bytes[](1);
        sig1[0] = _signMint(SIGNER_PK_1, BSC_CHAIN_ID, tx1, 60, FUNDED_USER, 100e18);
        bridge.mint(tx1, 60, FUNDED_USER, 100e18, sig1);

        address collateralVault = address(0xC011);
        vm.prank(ADMIN);
        usdt.setMinter(collateralVault, true, false, 1_000e18);
        vm.prank(collateralVault);
        usdt.mint(FUNDED_USER, 500e18);

        assertEq(usdt.totalSupply(), 600e18);
        assertEq(bridge.bridgedSupply(), 100e18);

        // User holds 600 USDT, but cannot burn more than the 100 USDT backed in BSC Vault.
        vm.prank(FUNDED_USER);
        vm.expectRevert(
            abi.encodeWithSelector(KronUSDT.ExceedsMinterMinted.selector, address(bridge), 120e18, 100e18)
        );
        bridge.burn(120e18, BSC_RECIPIENT);
        assertEq(usdt.balanceOf(FUNDED_USER), 600e18);

        // Burning up to the 100 USDT bridged supply succeeds cleanly.
        vm.prank(FUNDED_USER);
        bridge.burn(100e18, BSC_RECIPIENT);
        assertEq(bridge.bridgedSupply(), 0);
        assertEq(usdt.totalSupply(), 500e18);
    }

    function _signMint(
        uint256 pk,
        uint256 sourceChainId,
        bytes32 depositTxHash,
        uint256 depositNonce,
        address recipient,
        uint256 amount
    ) private view returns (bytes memory) {
        bytes32 structHash = keccak256(
            abi.encode(bridge.MINT_TYPEHASH(), sourceChainId, depositTxHash, depositNonce, recipient, amount)
        );
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", bridge.DOMAIN_SEPARATOR(), structHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(pk, digest);
        return abi.encodePacked(r, s, v);
    }
}
