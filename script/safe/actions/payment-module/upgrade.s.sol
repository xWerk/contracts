// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity ^0.8.26;

import { SafeUpgradeScript } from "../../SafeScript.s.sol";

/// @notice Deploys a new {PaymentModule} implementation and upgrades the proxy to it
/// @dev `bun run safe:propose -- payment-module/upgrade <paymentModule> --ledger`
contract SafePaymentModuleUpgrade is SafeUpgradeScript {
    function run(address paymentModule) public returns (address to, bytes memory data) {
        return upgradeCall(paymentModule, "PaymentModule.sol", "build-info-v1:PaymentModule");
    }
}
