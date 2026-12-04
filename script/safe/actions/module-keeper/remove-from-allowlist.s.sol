// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity ^0.8.26;

import { IModuleKeeper } from "src/interfaces/IModuleKeeper.sol";
import { SafeScript } from "../../SafeScript.s.sol";

/// @notice Removes modules from the {ModuleKeeper} allowlist
/// @dev `bun run safe:propose -- module-keeper/remove-from-allowlist <moduleKeeper> "[<module>,...]" --ledger`
contract SafeModuleKeeperRemoveFromAllowlist is SafeScript {
    function run(
        address moduleKeeper,
        address[] calldata modules
    )
        public
        view
        returns (address to, bytes memory data)
    {
        requireSafeOwner(moduleKeeper);
        require(modules.length > 0, "No modules");
        for (uint256 i; i < modules.length; ++i) {
            if (!IModuleKeeper(moduleKeeper).isAllowlisted(modules[i])) {
                revert(string.concat("Module not allowlisted: ", vm.toString(modules[i])));
            }
        }

        to = moduleKeeper;
        data = abi.encodeCall(IModuleKeeper.removeFromAllowlist, (modules));
    }
}
