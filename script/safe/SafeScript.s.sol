// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity ^0.8.26;

import { Upgrades } from "@openzeppelin/foundry-upgrades/src/Upgrades.sol";
import { Options } from "@openzeppelin/foundry-upgrades/src/Options.sol";
import { UUPSUpgradeable } from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import { IOwnable } from "src/interfaces/IOwnable.sol";
import { BaseScript } from "../Base.s.sol";

/// @notice Base for the scripts behind `bun run safe:propose`.
/// @dev Each script has exactly one `run(...)` (no overloads: the proposer calls it with `--sig run`), which
/// returns the single call `(to, data)` the Safe must execute; the proposer simulates it from the Safe, signs
/// it and proposes it to the Safe Transaction Service.
/// Scripts in `script/safe/actions/` must not broadcast; scripts in `script/safe/upgrades/` broadcast the new
/// implementation deployment. The contract name must be the file name, prefixed with `Safe`.
abstract contract SafeScript is BaseScript {
    /// @dev The Safe owning the target contracts, provided by the proposer (`--safe` or `SAFE_ADDRESS`)
    function safe() internal view returns (address) {
        return vm.envAddress("SAFE_ADDRESS");
    }

    /// @dev Reverts unless `target` is owned by the Safe
    function requireSafeOwner(address target) internal view {
        address owner = IOwnable(target).owner();
        if (owner != safe()) {
            revert(
                string.concat(
                    "SafeScript: ", vm.toString(target), " is owned by ", vm.toString(owner), ", not by the Safe"
                )
            );
        }
    }
}

/// @notice Base for UUPS upgrades executed by the Safe
abstract contract SafeUpgradeScript is SafeScript {
    /// @dev Build of the implementations currently behind the proxies, used for the storage-layout validation.
    /// Refresh it after every upgrade so the next one is validated against what is actually deployed.
    string internal constant REFERENCE_BUILD_INFO_DIR = "./out-optimized-old/build-info-v1/";

    /// @dev Validates `contractFile` against `referenceContract`, deploys it and returns the
    /// `upgradeToAndCall` call for the Safe. Requires `--ffi` (OpenZeppelin validation).
    function upgradeCall(
        address proxy,
        string memory contractFile,
        string memory referenceContract
    )
        internal
        returns (address to, bytes memory data)
    {
        requireSafeOwner(proxy);

        Options memory opts;
        opts.referenceBuildInfoDir = REFERENCE_BUILD_INFO_DIR;
        opts.referenceContract = referenceContract;

        vm.startBroadcast();
        address implementation = Upgrades.prepareUpgrade(contractFile, opts);
        vm.stopBroadcast();

        to = proxy;
        data = abi.encodeCall(UUPSUpgradeable.upgradeToAndCall, (implementation, ""));
    }
}
