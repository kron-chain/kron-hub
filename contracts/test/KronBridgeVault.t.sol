// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

import {IKronBridgeSecurity} from "../src/bridge/interfaces/IKronBridge.sol";
import {KronBridgeVault} from "../src/bridge/KronBridgeVault.sol";
import {FeeToken, MockERC20} from "./mocks/MockTokens.sol";
import {TestBase} from "./utils/TestBase.sol";

contract KronBridgeVaultTest is TestBase {
    uint256 private constant BSC_CHAIN_ID = 56;
    uint256 private constant KRON_CHAIN_ID = 89600;
    uint256 private constant SIGNER_PK_1 = 0x101;
    uint256 private constant SIGNER_PK_2 = 0x202;
    uint256 private constant SIGNER_PK_3 = 0x303;

    address private constant ADMIN = address(0xAD01);
    address private constant PAUSER = address(0x9A01);
    address private constant ALICE = address(0xA11CE);
    address private constant BOB = address(0xB0B);
    address private constant FEE_TREASURY = address(0xFEE1);

    MockERC20 private usdt;
    KronBridgeVault private vault;
    address private signer1;
    address private signer2;
    address private signer3;

    function setUp() external {
        vm.chainId(BSC_CHAIN_ID);
        vm.warp(1_760_000_000);

        signer1 = vm.addr(SIGNER_PK_1);
        signer2 = vm.addr(SIGNER_PK_2);
        signer3 = vm.addr(SIGNER_PK_3);

        usdt = new MockERC20("Tether USD", "USDT");
        address[] memory initSigners = new address[](1);
        initSigners[0] = signer1;

        IKronBridgeSecurity.SecurityConfig memory security = IKronBridgeSecurity.SecurityConfig({
            admin: ADMIN,
            pauser: PAUSER,
            signers: initSigners,
            threshold: 1,
            maxSingleAmount: 5_000e18,
            dailyLimit: 20_000e18
        });

        vault = new KronBridgeVault(address(usdt), KRON_CHAIN_ID, security, 5e18, 1e18);

        usdt.mint(ALICE, 100_000e18);
        vm.prank(ALICE);
        usdt.approve(address(vault), type(uint256).max);
    }

    function test_DepositLocksPrincipalAndRejectsBelowMinimum() external {
        vm.prank(ALICE);
        vm.expectRevert(abi.encodeWithSelector(IKronBridgeSecurity.AmountBelowMinimum.selector, 4e18, 5e18));
        vault.deposit(4e18, BOB);

        vm.prank(ALICE);
        vm.expectRevert(abi.encodeWithSelector(IKronBridgeSecurity.SingleLimitExceeded.selector, 5_001e18, 5_000e18));
        vault.deposit(5_001e18, BOB);

        vm.prank(ALICE);
        (uint256 nonce, uint256 received) = vault.deposit(100e18, BOB);
        assertEq(nonce, 1);
        assertEq(received, 100e18);
        assertEq(vault.lockedPrincipal(), 100e18);
        assertEq(usdt.balanceOf(address(vault)), 100e18);
    }

    function test_DepositUsesActualReceivedDeltaForFeeToken() external {
        FeeToken feeUsdt = new FeeToken("Fee USDT", "fUSDT", 100); // 1% fee
        address[] memory initSigners = new address[](1);
        initSigners[0] = signer1;

        IKronBridgeSecurity.SecurityConfig memory security = IKronBridgeSecurity.SecurityConfig({
            admin: ADMIN,
            pauser: PAUSER,
            signers: initSigners,
            threshold: 1,
            maxSingleAmount: 5_000e18,
            dailyLimit: 20_000e18
        });

        KronBridgeVault feeVault = new KronBridgeVault(address(feeUsdt), KRON_CHAIN_ID, security, 5e18, 1e18);

        feeUsdt.mint(ALICE, 100e18);
        vm.prank(ALICE);
        feeUsdt.approve(address(feeVault), 100e18);

        vm.prank(ALICE);
        (uint256 nonce, uint256 received) = feeVault.deposit(100e18, BOB);
        assertEq(nonce, 1);
        assertEq(received, 99e18);
        assertEq(feeVault.lockedPrincipal(), 99e18);
    }

    function test_Release1Of1DeductsFeeAndBlocksReplay() external {
        vm.prank(ALICE);
        vault.deposit(100e18, ALICE);

        bytes32 burnTx = keccak256("burn-1");
        bytes[] memory sigs = new bytes[](1);
        sigs[0] = _signRelease(SIGNER_PK_1, KRON_CHAIN_ID, burnTx, 1, BOB, 20e18);

        vault.release(burnTx, 1, BOB, 20e18, sigs);
        assertEq(usdt.balanceOf(BOB), 19e18);
        assertEq(vault.lockedPrincipal(), 80e18);
        assertEq(vault.collectedFees(), 1e18);
        assertTrue(vault.processedBurns(1));

        vm.expectRevert(abi.encodeWithSelector(IKronBridgeSecurity.AlreadyProcessed.selector, 1));
        vault.release(burnTx, 1, BOB, 20e18, sigs);
    }

    function test_Release2Of3EnforcesAscendingUniqueSigners() external {
        vm.prank(ALICE);
        vault.deposit(500e18, ALICE);

        address[] memory multiSigners = new address[](3);
        multiSigners[0] = signer1;
        multiSigners[1] = signer2;
        multiSigners[2] = signer3;
        vm.prank(ADMIN);
        vault.setSigners(multiSigners, 2);

        bytes32 burnTx = keccak256("burn-multi");
        uint256 lowPk = signer1 < signer2 ? SIGNER_PK_1 : SIGNER_PK_2;
        uint256 highPk = signer1 < signer2 ? SIGNER_PK_2 : SIGNER_PK_1;

        bytes[] memory dupSigs = new bytes[](2);
        dupSigs[0] = _signRelease(lowPk, KRON_CHAIN_ID, burnTx, 7, BOB, 50e18);
        dupSigs[1] = dupSigs[0];
        vm.expectRevert(IKronBridgeSecurity.UnsortedOrDuplicateSigner.selector);
        vault.release(burnTx, 7, BOB, 50e18, dupSigs);

        bytes[] memory reversedSigs = new bytes[](2);
        reversedSigs[0] = _signRelease(highPk, KRON_CHAIN_ID, burnTx, 7, BOB, 50e18);
        reversedSigs[1] = _signRelease(lowPk, KRON_CHAIN_ID, burnTx, 7, BOB, 50e18);
        vm.expectRevert(IKronBridgeSecurity.UnsortedOrDuplicateSigner.selector);
        vault.release(burnTx, 7, BOB, 50e18, reversedSigs);

        bytes[] memory validSigs = new bytes[](2);
        validSigs[0] = _signRelease(lowPk, KRON_CHAIN_ID, burnTx, 7, BOB, 50e18);
        validSigs[1] = _signRelease(highPk, KRON_CHAIN_ID, burnTx, 7, BOB, 50e18);
        vault.release(burnTx, 7, BOB, 50e18, validSigs);
        assertEq(usdt.balanceOf(BOB), 49e18);
    }

    function test_RejectsCrossChainAndWrongRemoteChainSignatures() external {
        vm.prank(ALICE);
        vault.deposit(100e18, ALICE);

        bytes32 burnTx = keccak256("burn-wrong-chain");
        bytes[] memory wrongRemote = new bytes[](1);
        wrongRemote[0] = _signRelease(SIGNER_PK_1, 89601, burnTx, 2, BOB, 10e18);
        vm.expectRevert(IKronBridgeSecurity.InvalidSignature.selector);
        vault.release(burnTx, 2, BOB, 10e18, wrongRemote);
    }

    function test_SingleAndDailyLimitsAndDayRollover() external {
        vm.startPrank(ALICE);
        for (uint256 i = 0; i < 6; ++i) {
            vault.deposit(5_000e18, ALICE);
        }
        vm.stopPrank();

        bytes[] memory overSingle = new bytes[](1);
        overSingle[0] = _signRelease(SIGNER_PK_1, KRON_CHAIN_ID, keccak256("s"), 1, BOB, 5_001e18);
        vm.expectRevert(abi.encodeWithSelector(IKronBridgeSecurity.SingleLimitExceeded.selector, 5_001e18, 5_000e18));
        vault.release(keccak256("s"), 1, BOB, 5_001e18, overSingle);

        for (uint256 i = 1; i <= 4; ++i) {
            bytes32 h = keccak256(abi.encodePacked("d", i));
            bytes[] memory sig = new bytes[](1);
            sig[0] = _signRelease(SIGNER_PK_1, KRON_CHAIN_ID, h, i, BOB, 5_000e18);
            vault.release(h, i, BOB, 5_000e18, sig);
        }
        assertEq(vault.remainingDailyLimit(), 0);

        bytes[] memory overDaily = new bytes[](1);
        overDaily[0] = _signRelease(SIGNER_PK_1, KRON_CHAIN_ID, keccak256("d5"), 5, BOB, 10e18);
        vm.expectRevert(abi.encodeWithSelector(IKronBridgeSecurity.DailyLimitExceeded.selector, 10e18, 0));
        vault.release(keccak256("d5"), 5, BOB, 10e18, overDaily);

        vm.warp(block.timestamp + 1 days);
        assertEq(vault.remainingDailyLimit(), 20_000e18);
        vault.release(keccak256("d5"), 5, BOB, 10e18, overDaily);
        assertEq(vault.remainingDailyLimit(), 19_990e18);
    }

    function test_CollectFeesCannotTouchLockedPrincipal() external {
        vm.prank(ALICE);
        vault.deposit(100e18, ALICE);

        bytes32 burnTx = keccak256("fee-check");
        bytes[] memory sigs = new bytes[](1);
        sigs[0] = _signRelease(SIGNER_PK_1, KRON_CHAIN_ID, burnTx, 1, BOB, 20e18);
        vault.release(burnTx, 1, BOB, 20e18, sigs);

        vm.prank(ADMIN);
        vm.expectRevert(abi.encodeWithSelector(IKronBridgeSecurity.InsufficientCollectedFees.selector, 2e18, 1e18));
        vault.collectFees(FEE_TREASURY, 2e18);

        vm.prank(ADMIN);
        vault.collectFees(FEE_TREASURY, 1e18);
        assertEq(usdt.balanceOf(FEE_TREASURY), 1e18);
        assertEq(vault.collectedFees(), 0);
        assertEq(usdt.balanceOf(address(vault)), vault.lockedPrincipal());
    }

    function test_PauseAndUnpausePermissions() external {
        vm.prank(PAUSER);
        vault.pause();
        assertTrue(vault.paused());

        vm.prank(ALICE);
        vm.expectRevert(IKronBridgeSecurity.BridgePaused.selector);
        vault.deposit(10e18, BOB);

        vm.prank(PAUSER);
        vm.expectRevert(IKronBridgeSecurity.Forbidden.selector);
        vault.unpause();

        vm.prank(ADMIN);
        vault.unpause();
        assertTrue(!vault.paused());
    }

    function _signRelease(
        uint256 pk,
        uint256 sourceChainId,
        bytes32 burnTxHash,
        uint256 burnNonce,
        address recipient,
        uint256 grossAmount
    ) private view returns (bytes memory) {
        bytes32 structHash = keccak256(
            abi.encode(vault.RELEASE_TYPEHASH(), sourceChainId, burnTxHash, burnNonce, recipient, grossAmount)
        );
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", vault.DOMAIN_SEPARATOR(), structHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(pk, digest);
        return abi.encodePacked(r, s, v);
    }
}
