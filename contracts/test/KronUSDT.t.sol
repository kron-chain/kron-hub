// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

import {KronUSDT} from "../src/tokens/KronUSDT.sol";
import {TestBase} from "./utils/TestBase.sol";

contract KronUSDTTest is TestBase {
    uint256 private constant OWNER_PK = 0xA11CE;
    address private constant ADMIN = address(0xAD01);
    address private constant NEW_ADMIN = address(0xAD02);
    address private constant BRIDGE = address(0xB101);
    address private constant COLLATERAL_VAULT = address(0xC101);
    address private constant SPENDER = address(0x5E01);
    address private constant USER = address(0x1001);

    KronUSDT private usdt;
    address private owner;

    function setUp() external {
        owner = vm.addr(OWNER_PK);
        usdt = new KronUSDT(ADMIN);
        vm.prank(ADMIN);
        usdt.setMinter(BRIDGE, true, true, type(uint256).max);
    }

    function test_MetadataAndInitialRoles() external view {
        assertEq(keccak256(bytes(usdt.name())), keccak256(bytes("Tether USD")));
        assertEq(keccak256(bytes(usdt.symbol())), keccak256(bytes("USDT")));
        assertEq(usdt.decimals(), 18);
        assertEq(usdt.admin(), ADMIN);
        assertTrue(usdt.isMinter(BRIDGE));
        assertEq(usdt.minterCap(BRIDGE), type(uint256).max);
        assertEq(usdt.minterMinted(BRIDGE), 0);
    }

    function test_OnlyActiveMintersCanMintAndBurnWithinLedger() external {
        vm.expectRevert(KronUSDT.Forbidden.selector);
        usdt.mint(USER, 100e18);

        vm.prank(BRIDGE);
        usdt.mint(USER, 100e18);
        assertEq(usdt.balanceOf(USER), 100e18);
        assertEq(usdt.totalSupply(), 100e18);
        assertEq(usdt.minterMinted(BRIDGE), 100e18);

        vm.expectRevert(KronUSDT.Forbidden.selector);
        usdt.minterBurn(USER, 40e18);

        vm.prank(BRIDGE);
        usdt.minterBurn(USER, 40e18);
        assertEq(usdt.balanceOf(USER), 60e18);
        assertEq(usdt.totalSupply(), 60e18);
        assertEq(usdt.minterMinted(BRIDGE), 60e18);
    }

    function test_CollateralMinterCapWindDownAndAllowanceIsolation() external {
        vm.prank(ADMIN);
        usdt.setMinter(COLLATERAL_VAULT, true, false, 50_000e18);

        vm.prank(BRIDGE);
        usdt.mint(USER, 1_000e18);

        vm.prank(COLLATERAL_VAULT);
        usdt.mint(USER, 50_000e18);
        assertEq(usdt.minterMinted(COLLATERAL_VAULT), 50_000e18);
        assertEq(usdt.totalSupply(), 51_000e18);

        // Exceeding collateral cap reverts.
        vm.prank(COLLATERAL_VAULT);
        vm.expectRevert(
            abi.encodeWithSelector(KronUSDT.MinterCapExceeded.selector, COLLATERAL_VAULT, 50_001e18, 50_000e18)
        );
        usdt.mint(USER, 1e18);

        // Collateral minter with canBurnFrom=false cannot burn arbitrary user tokens without allowance.
        vm.prank(COLLATERAL_VAULT);
        vm.expectRevert(KronUSDT.InsufficientAllowance.selector);
        usdt.minterBurn(USER, 100e18);

        // Bridge cannot burn more than its own 1,000 minted ledger even though USER holds 51,000.
        vm.prank(BRIDGE);
        vm.expectRevert(
            abi.encodeWithSelector(KronUSDT.ExceedsMinterMinted.selector, BRIDGE, 1_001e18, 1_000e18)
        );
        usdt.minterBurn(USER, 1_001e18);

        // Setting cap=0 while keeping active=true freezes new mints while allowing debt repayment burns.
        vm.prank(ADMIN);
        usdt.setMinter(COLLATERAL_VAULT, true, false, 0);
        assertEq(usdt.minterMinted(COLLATERAL_VAULT), 50_000e18);

        vm.prank(COLLATERAL_VAULT);
        vm.expectRevert(
            abi.encodeWithSelector(KronUSDT.MinterCapExceeded.selector, COLLATERAL_VAULT, 50_001e18, 0)
        );
        usdt.mint(USER, 1e18);

        // User sends tokens back to collateral minter -> minter burns its own balance without needing allowance.
        vm.prank(USER);
        assertTrue(usdt.transfer(COLLATERAL_VAULT, 10_000e18));
        vm.prank(COLLATERAL_VAULT);
        usdt.minterBurn(COLLATERAL_VAULT, 10_000e18);
        assertEq(usdt.minterMinted(COLLATERAL_VAULT), 40_000e18);

        // Or user approves collateral minter explicitly to burn from user.
        vm.prank(USER);
        assertTrue(usdt.approve(COLLATERAL_VAULT, 5_000e18));
        vm.prank(COLLATERAL_VAULT);
        usdt.minterBurn(USER, 5_000e18);
        assertEq(usdt.minterMinted(COLLATERAL_VAULT), 35_000e18);
        assertEq(usdt.totalSupply(), 36_000e18);
    }

    function test_SetAdminTransfersGovernance() external {
        vm.prank(ADMIN);
        usdt.setAdmin(NEW_ADMIN);
        assertEq(usdt.admin(), NEW_ADMIN);

        vm.prank(ADMIN);
        vm.expectRevert(KronUSDT.Forbidden.selector);
        usdt.setMinter(COLLATERAL_VAULT, true, false, 100e18);

        vm.prank(NEW_ADMIN);
        usdt.setMinter(COLLATERAL_VAULT, true, false, 100e18);
        assertTrue(usdt.isMinter(COLLATERAL_VAULT));
    }

    function test_PermitApprovesAndPreventsReplayOrExpiry() external {
        uint256 deadline = block.timestamp + 1 hours;
        uint256 value = 123e18;
        bytes32 structHash = keccak256(abi.encode(usdt.PERMIT_TYPEHASH(), owner, SPENDER, value, 0, deadline));
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", usdt.DOMAIN_SEPARATOR(), structHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(OWNER_PK, digest);

        usdt.permit(owner, SPENDER, value, deadline, v, r, s);
        assertEq(usdt.allowance(owner, SPENDER), value);
        assertEq(usdt.nonces(owner), 1);

        vm.expectRevert(KronUSDT.InvalidPermitSignature.selector);
        usdt.permit(owner, SPENDER, value, deadline, v, r, s);

        vm.warp(deadline + 1);
        vm.expectRevert(KronUSDT.PermitExpired.selector);
        usdt.permit(owner, SPENDER, value, deadline, v, r, s);
    }

    function test_TransferAndTransferFrom() external {
        vm.prank(BRIDGE);
        usdt.mint(owner, 100e18);

        vm.prank(owner);
        assertTrue(usdt.transfer(USER, 30e18));
        assertEq(usdt.balanceOf(owner), 70e18);
        assertEq(usdt.balanceOf(USER), 30e18);

        vm.prank(owner);
        assertTrue(usdt.approve(SPENDER, 50e18));

        vm.prank(SPENDER);
        assertTrue(usdt.transferFrom(owner, USER, 20e18));
        assertEq(usdt.allowance(owner, SPENDER), 30e18);
        assertEq(usdt.balanceOf(USER), 50e18);
    }
}
