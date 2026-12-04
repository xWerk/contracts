// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity ^0.8.26;

import { SafeUpgradeScript } from "../SafeScript.s.sol";

/// @notice Deploys a new {CompensationModule} implementation and returns the Safe's `upgradeToAndCall` call
/// @dev `bun run safe:propose -- UpgradeCompensationModule <proxy> --ledger`
contract SafeUpgradeCompensationModule is SafeUpgradeScript {
    function run(address compensationModule) public returns (address to, bytes memory data) {
        return upgradeCall(compensationModule, "CompensationModule.sol", "build-info-v1:CompensationModule");
    }
}
