// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity ^0.8.26;

import { IERC165 } from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import { ISpace } from "src/interfaces/ISpace.sol";
import { IStationRegistry } from "src/interfaces/IStationRegistry.sol";
import { SafeScript } from "../../SafeScript.s.sol";

/// @dev Getters of {StationRegistry} and {Space} that are not part of their interfaces
interface ISpaceFactoryGetters {
    function accountImplementation() external view returns (address);
    function entrypoint() external view returns (address);
}

interface ISpaceImplementationGetters {
    function factory() external view returns (address);
    function entryPoint() external view returns (address);
}

/// @notice Points the {StationRegistry} at an already deployed {Space} implementation, used for new spaces
/// @dev `bun run safe:propose -- station-registry/update-space-implementation <stationRegistry> <newSpaceImplementation> --ledger`
contract SafeStationRegistryUpdateSpaceImplementation is SafeScript {
    function run(
        address stationRegistry,
        address newSpaceImplementation
    )
        public
        view
        returns (address to, bytes memory data)
    {
        requireSafeOwner(stationRegistry);
        requireCode(newSpaceImplementation, "Space implementation");
        require(
            ISpaceFactoryGetters(stationRegistry).accountImplementation() != newSpaceImplementation,
            "Space implementation already set"
        );
        require(
            IERC165(newSpaceImplementation).supportsInterface(type(ISpace).interfaceId), "Not a Space implementation"
        );
        // The implementation is bound to its factory and EntryPoint through immutables
        require(
            ISpaceImplementationGetters(newSpaceImplementation).factory() == stationRegistry,
            "Space factory is not the StationRegistry"
        );
        require(
            ISpaceImplementationGetters(newSpaceImplementation).entryPoint()
                == ISpaceFactoryGetters(stationRegistry).entrypoint(),
            "Space EntryPoint mismatch"
        );

        to = stationRegistry;
        data = abi.encodeCall(IStationRegistry.updateSpaceImplementation, (ISpace(payable(newSpaceImplementation))));
    }
}
