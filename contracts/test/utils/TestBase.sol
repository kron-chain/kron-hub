// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

interface Vm {
    function prank(address msgSender) external;
    function startPrank(address msgSender) external;
    function stopPrank() external;
    function deal(address who, uint256 newBalance) external;
    function warp(uint256 newTimestamp) external;
    function chainId(uint256 newChainId) external;
    function expectRevert() external;
    function expectRevert(bytes4 revertData) external;
    function expectRevert(bytes calldata revertData) external;
    function sign(uint256 privateKey, bytes32 digest) external pure returns (uint8 v, bytes32 r, bytes32 s);
    function addr(uint256 privateKey) external pure returns (address keyAddr);
}

abstract contract TestBase {
    bool public constant IS_TEST = true;
    Vm internal constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    error AssertEqUintFailed(uint256 left, uint256 right);
    error AssertEqAddressFailed(address left, address right);
    error AssertEqBytes32Failed(bytes32 left, bytes32 right);
    error AssertTrueFailed();
    error AssertGtFailed(uint256 left, uint256 right);

    function assertEq(uint256 left, uint256 right) internal pure {
        if (left != right) revert AssertEqUintFailed(left, right);
    }

    function assertEq(address left, address right) internal pure {
        if (left != right) revert AssertEqAddressFailed(left, right);
    }

    function assertEq(bytes32 left, bytes32 right) internal pure {
        if (left != right) revert AssertEqBytes32Failed(left, right);
    }

    function assertTrue(bool condition) internal pure {
        if (!condition) revert AssertTrueFailed();
    }

    function assertGt(uint256 left, uint256 right) internal pure {
        if (left <= right) revert AssertGtFailed(left, right);
    }
}
