// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity ^0.8.26;

import { Upgrades } from "@openzeppelin/foundry-upgrades/src/Upgrades.sol";
import { Options } from "@openzeppelin/foundry-upgrades/src/Options.sol";
import { UUPSUpgradeable } from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import { IAccessControl } from "@openzeppelin/contracts/access/IAccessControl.sol";
import { IOwnable } from "src/interfaces/IOwnable.sol";
import { BaseScript } from "../Base.s.sol";

/// @notice Base for the action scripts behind `bun run safe:propose`.
/// @dev An action is a file `script/safe/actions/<contract>/<action>.s.sol` holding one contract that inherits
/// {SafeScript} (or {SafeUpgradeScript}); its command-line name is `<contract>/<action>`. The contract has exactly
/// one `run(...)` (no overloads: the proposer calls it with `--sig run`), which checks the action against the
/// chain and returns the single call `(to, data)` the Safe must execute; the proposer simulates it from the Safe,
/// signs it and proposes it to the Safe Transaction Service.
/// Only {SafeUpgradeScript} actions broadcast (the implementation deployment). Contract names must be unique.
abstract contract SafeScript is BaseScript {
    /// @dev The Safe executing the call, provided by the proposer (`--safe` or `SAFE_ADDRESS`)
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

    /// @dev Reverts unless the Safe holds `role` on the `target` {AccessControl} contract
    function requireSafeRole(address target, bytes32 role, string memory roleName) internal view {
        if (!IAccessControl(target).hasRole(role, safe())) {
            revert(string.concat("SafeScript: the Safe does not have ", roleName, " on ", vm.toString(target)));
        }
    }

    /// @dev Reverts unless `account` is a contract
    function requireCode(address account, string memory name) internal view {
        if (account.code.length == 0) {
            revert(string.concat("SafeScript: ", name, " ", vm.toString(account), " has no code"));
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
