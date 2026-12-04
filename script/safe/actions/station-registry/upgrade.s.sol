// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity ^0.8.26;

import { SafeUpgradeScript } from "../../SafeScript.s.sol";

/// @notice Deploys a new {StationRegistry} implementation and upgrades the proxy to it
/// @dev `bun run safe:propose -- station-registry/upgrade <stationRegistry> --ledger`
contract SafeStationRegistryUpgrade is SafeUpgradeScript {
    function run(address stationRegistry) public returns (address to, bytes memory data) {
        return upgradeCall(stationRegistry, "StationRegistry.sol", "build-info-v1:StationRegistry");
    }
}
