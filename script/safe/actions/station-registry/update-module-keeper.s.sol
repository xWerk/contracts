// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity ^0.8.26;

import { IModuleKeeper } from "src/interfaces/IModuleKeeper.sol";
import { IStationRegistry } from "src/interfaces/IStationRegistry.sol";
import { SafeScript } from "../../SafeScript.s.sol";

/// @notice Points the {StationRegistry} at a new {ModuleKeeper}
/// @dev `bun run safe:propose -- station-registry/update-module-keeper <stationRegistry> <newModuleKeeper> --ledger`
contract SafeStationRegistryUpdateModuleKeeper is SafeScript {
    function run(
        address stationRegistry,
        address newModuleKeeper
    )
        public
        view
        returns (address to, bytes memory data)
    {
        requireSafeOwner(stationRegistry);
        requireCode(newModuleKeeper, "ModuleKeeper");
        require(
            address(IStationRegistry(stationRegistry).moduleKeeper()) != newModuleKeeper, "ModuleKeeper already set"
        );

        to = stationRegistry;
        data = abi.encodeCall(IStationRegistry.updateModuleKeeper, (IModuleKeeper(newModuleKeeper)));
    }
}
