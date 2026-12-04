// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity ^0.8.26;

import { IOwnable } from "src/interfaces/IOwnable.sol";
import { SafeScript } from "../../SafeScript.s.sol";

/// @notice Transfers the ownership of any Safe-owned contract ({ModuleKeeper}, {StationRegistry}, {PaymentModule},
/// {CompensationModule}). Single-step: the new owner takes over as soon as the Safe executes the call, so
/// double-check `newOwner`.
/// @dev `bun run safe:propose -- ownable/transfer-ownership <target> <newOwner> --ledger`
contract SafeOwnableTransferOwnership is SafeScript {
    function run(address target, address newOwner) public view returns (address to, bytes memory data) {
        requireSafeOwner(target);
        require(newOwner != address(0), "Zero new owner");
        require(newOwner != safe(), "The Safe already owns the target");

        to = target;
        data = abi.encodeCall(IOwnable.transferOwnership, (newOwner));
    }
}
