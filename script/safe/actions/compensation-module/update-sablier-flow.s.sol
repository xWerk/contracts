// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity ^0.8.26;

import { ISablierFlow } from "@sablier/flow/src/interfaces/ISablierFlow.sol";
import { IFlowStreamManager } from "src/modules/compensation-module/sablier-flow/interfaces/IFlowStreamManager.sol";
import { SafeScript } from "../../SafeScript.s.sol";

/// @notice Updates the {SablierFlow} used by the {CompensationModule}
/// @dev `bun run safe:propose -- compensation-module/update-sablier-flow <compensationModule> <newSablierFlow> --ledger`
contract SafeCompensationModuleUpdateSablierFlow is SafeScript {
    function run(
        address compensationModule,
        address newSablierFlow
    )
        public
        view
        returns (address to, bytes memory data)
    {
        requireSafeOwner(compensationModule);
        requireCode(newSablierFlow, "SablierFlow");
        require(
            address(IFlowStreamManager(compensationModule).SABLIER_FLOW()) != newSablierFlow, "SablierFlow already set"
        );

        to = compensationModule;
        data = abi.encodeCall(IFlowStreamManager.updateSablierFlow, (ISablierFlow(newSablierFlow)));
    }
}
