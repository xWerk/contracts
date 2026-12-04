// SPDX-License-Identifier: GPL-3.0-or-later
pragma solidity ^0.8.26;

import { SafeUpgradeScript } from "../SafeScript.s.sol";

/// @notice Deploys a new {PaymentModule} implementation and returns the Safe's `upgradeToAndCall` call
/// @dev `bun run safe:propose -- UpgradePaymentModule <proxy> --ledger`
contract SafeUpgradePaymentModule is SafeUpgradeScript {
    function run(address paymentModule) public returns (address to, bytes memory data) {
        return upgradeCall(paymentModule, "PaymentModule.sol", "build-info-v1:PaymentModule");
    }
}
