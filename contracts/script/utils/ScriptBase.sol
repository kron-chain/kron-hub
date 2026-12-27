// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity 0.8.24;

interface ScriptVm {
    // Keep the order aligned with Foundry's VmSafe.ForgeContext.
    enum ForgeContext {
        TestGroup,
        Test,
        Coverage,
        Snapshot,
        ScriptGroup,
        ScriptDryRun,
        ScriptBroadcast,
        ScriptResume,
        Unknown
    }

    function isContext(ForgeContext context) external view returns (bool);
    function envOr(string calldata name, string calldata defaultValue) external view returns (string memory);
    function envAddress(string calldata name) external view returns (address);
    function envOr(string calldata name, uint256 defaultValue) external view returns (uint256 value);
    function readCallers() external view returns (uint8 mode, address sender, address origin);
    function startBroadcast() external;
    function startBroadcast(uint256 privateKey) external;
    function stopBroadcast() external;
    function writeFile(string calldata path, string calldata data) external;
    function toString(address value) external pure returns (string memory stringifiedValue);
    function toString(uint256 value) external pure returns (string memory stringifiedValue);
    function toString(bytes32 value) external pure returns (string memory stringifiedValue);
}

abstract contract ScriptBase {
    // Foundry recognizes IS_SCRIPT to exclude off-chain deployment scripts from EIP-170 size limits.
    bool public constant IS_SCRIPT = true;
    ScriptVm internal constant vm = ScriptVm(address(uint160(uint256(keccak256("hevm cheat code")))));
}
