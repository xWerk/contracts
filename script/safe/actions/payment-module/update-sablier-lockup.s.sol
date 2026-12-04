// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity ^0.8.26;

import { ISablierLockup } from "@sablier/lockup/src/interfaces/ISablierLockup.sol";
import { IStreamManager } from "src/modules/payment-module/sablier-lockup/interfaces/IStreamManager.sol";
import { SafeScript } from "../../SafeScript.s.sol";

/// @notice Updates the {SablierLockup} used by the {PaymentModule}
/// @dev `bun run safe:propose -- payment-module/update-sablier-lockup <paymentModule> <newSablierLockup> --ledger`
contract SafePaymentModuleUpdateSablierLockup is SafeScript {
    function run(
        address paymentModule,
        address newSablierLockup
    )
        public
        view
        returns (address to, bytes memory data)
    {
        requireSafeOwner(paymentModule);
        requireCode(newSablierLockup, "SablierLockup");
        require(
            address(IStreamManager(paymentModule).SABLIER_LOCKUP()) != newSablierLockup, "SablierLockup already set"
        );

        to = paymentModule;
        data = abi.encodeCall(IStreamManager.updateSablierLockup, (ISablierLockup(newSablierLockup)));
    }
}
