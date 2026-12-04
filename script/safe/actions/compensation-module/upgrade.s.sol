// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity ^0.8.26;

import { SafeUpgradeScript } from "../../SafeScript.s.sol";

/// @notice Deploys a new {CompensationModule} implementation and upgrades the proxy to it
/// @dev `bun run safe:propose -- compensation-module/upgrade <compensationModule> --ledger`
contract SafeCompensationModuleUpgrade is SafeUpgradeScript {
    function run(address compensationModule) public returns (address to, bytes memory data) {
        return upgradeCall(compensationModule, "CompensationModule.sol", "build-info-v1:CompensationModule");
    }
}
