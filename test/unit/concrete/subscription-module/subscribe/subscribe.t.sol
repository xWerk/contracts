// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.26;

import { SubscriptionModule_Unit_Concrete_Test } from "../SubscriptionModule.t.sol";
import { Constants } from "test/utils/Constants.sol";
import { Errors } from "src/modules/subscription-module/libraries/Errors.sol";
import { ISubscriptionModule } from "src/modules/subscription-module/interfaces/ISubscriptionModule.sol";
import { Types } from "src/modules/subscription-module/libraries/Types.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract subscribe_Unit_Concrete_Test is SubscriptionModule_Unit_Concrete_Test {
    function setUp() public override {
        SubscriptionModule_Unit_Concrete_Test.setUp();
    }

    function test_RevertWhen_CallerNotSubscriptionSpace() external {
        // Build a valid signed input for Eve's Space
        Types.SubscribeInput memory input = _defaultInput();
        bytes memory signature = _signInput(input);

        // Make Bob the direct caller: `msg.sender` (Bob) != `input.space` (Eve's Space)
        vm.prank({ msgSender: users.bob });

        // Expect the next call to revert with the {OnlySubscriptionSpace} error
        vm.expectRevert(Errors.OnlySubscriptionSpace.selector);

        // Run the test
        subscriptionModule.subscribe(input, signature);
    }

    function test_RevertWhen_SignatureExpired() external whenCallerSpace {
        // Build a valid signed input, then warp past its `validUntil` expiry
        Types.SubscribeInput memory input = _defaultInput();
        bytes memory signature = _signInput(input);
        vm.warp(input.validUntil + 1);

        // Expect the next call to revert with the {SignatureExpired} error
        vm.expectRevert(Errors.SignatureExpired.selector);

        // Run the test
        space.execute({ module: address(subscriptionModule), value: 0, data: _subscribeData(input, signature) });
    }

    function test_RevertWhen_InvalidRelayerSignature() external whenCallerSpace {
        Types.SubscribeInput memory input = _defaultInput();

        // Sign the exact terms with the correct relayer, then alter a signed field (interval) after signing
        bytes memory signature = _signInput(input);
        input.interval = Constants.SUBSCRIPTION_INTERVAL + 1;

        // Expect the next call to revert with the {InvalidRelayerSignature} error
        vm.expectRevert(Errors.InvalidRelayerSignature.selector);

        // Run the test
        space.execute({ module: address(subscriptionModule), value: 0, data: _subscribeData(input, signature) });
    }

    function test_RevertWhen_SubscriptionAlreadyExists() external whenValidBackendSignature givenSubscribed {
        // The `givenSubscribed` modifier already registered the default subscription; a second attempt with the
        // same `subscriptionId` must revert
        Types.SubscribeInput memory input = _defaultInput();
        bytes memory signature = _signInput(input);

        // Make Eve the caller
        vm.prank({ msgSender: users.eve });

        // Expect the next call to revert with the {SubscriptionAlreadyExists} error
        vm.expectRevert(Errors.SubscriptionAlreadyExists.selector);

        // Run the test
        space.execute({ module: address(subscriptionModule), value: 0, data: _subscribeData(input, signature) });
    }

    function test_RevertWhen_FirstCycleAmountAltered() external whenCallerSpace {
        Types.SubscribeInput memory input = _defaultInput();

        // Sign the exact terms, then lower the first-cycle amount: the {Space} must not be able to pick its own price
        bytes memory signature = _signInput(input);
        input.firstCycleAmount = Constants.SUBSCRIPTION_AMOUNT - 1;

        // Expect the next call to revert with the {InvalidRelayerSignature} error
        vm.expectRevert(Errors.InvalidRelayerSignature.selector);

        // Run the test
        space.execute({ module: address(subscriptionModule), value: 0, data: _subscribeData(input, signature) });
    }

    function test_RevertWhen_SpaceHasNotApprovedModule()
        external
        whenCallerSpace
        whenValidBackendSignature
        givenSubscriptionNotRegistered
    {
        Types.SubscribeInput memory input = _defaultInput();
        bytes memory signature = _signInput(input);

        // Expect the next call to revert: the cycle 0 charge fails on the missing allowance
        vm.expectRevert();

        // Run the test: subscribe without granting any allowance to the module
        space.execute({ module: address(subscriptionModule), value: 0, data: _subscribeData(input, signature) });

        // Assert the subscription was not registered: it never exists without its first payment
        assertEq(uint8(subscriptionModule.statusOf(input.subscriptionId)), uint8(Types.Status.Null));
    }

    function test_RevertWhen_SpaceBalanceTooLow()
        external
        whenSpaceApprovedModule
        whenCallerSpace
        whenValidBackendSignature
        givenSubscriptionNotRegistered
    {
        Types.SubscribeInput memory input = _defaultInput();
        bytes memory signature = _signInput(input);

        // Leave the {Space} one unit short of the first-cycle amount
        deal({ token: address(usdt), to: address(space), give: Constants.SUBSCRIPTION_AMOUNT - 1 });

        // Expect the next call to revert: the cycle 0 charge fails on the insufficient balance
        vm.expectRevert();

        // Run the test
        space.execute({ module: address(subscriptionModule), value: 0, data: _subscribeData(input, signature) });

        // Assert the subscription was not registered: it never exists without its first payment
        assertEq(uint8(subscriptionModule.statusOf(input.subscriptionId)), uint8(Types.Status.Null));
    }

    function test_Subscribe()
        external
        whenSpaceApprovedModule
        whenCallerSpace
        whenValidBackendSignature
        givenSubscriptionNotRegistered
    {
        Types.SubscribeInput memory input = _defaultInput();
        bytes memory signature = _signInput(input);

        // Snapshot the balances before subscribing
        uint256 spaceBalanceBefore = IERC20(address(usdt)).balanceOf(address(space));
        uint256 treasuryBalanceBefore = IERC20(address(usdt)).balanceOf(werkTreasury);

        // The `start` is pinned to the current block timestamp
        uint40 expectedStart = uint40(block.timestamp);

        // Expect the {Subscribed} event to be emitted with the signed terms
        vm.expectEmit(address(subscriptionModule));
        emit ISubscriptionModule.Subscribed({
            space: address(space),
            subscriptionId: input.subscriptionId,
            asset: input.asset,
            interval: input.interval,
            cycles: input.cycles,
            start: expectedStart
        });

        // Expect the {SubscriptionCharged} event for cycle 0, paid until the start of cycle 1
        vm.expectEmit(address(subscriptionModule));
        emit ISubscriptionModule.SubscriptionCharged({
            space: address(space),
            subscriptionId: input.subscriptionId,
            cycle: 0,
            amount: input.firstCycleAmount,
            paidUntil: expectedStart + input.interval
        });

        // Run the test
        space.execute({ module: address(subscriptionModule), value: 0, data: _subscribeData(input, signature) });

        // Assert the subscription details were pinned on-chain, with cycle 0 already charged
        Types.Subscription memory subscription = subscriptionModule.getSubscription(input.subscriptionId);
        assertEq(subscription.space, address(space));
        assertEq(subscription.interval, input.interval);
        assertEq(subscription.cycles, input.cycles);
        assertEq(subscription.start, expectedStart);
        assertEq(subscription.asset, input.asset);
        assertFalse(subscription.isRevoked);
        assertEq(subscription.cyclesCharged, 1);

        // Assert the derived status is Active right after subscribing: cycle 0 is paid
        assertEq(uint8(subscriptionModule.statusOf(input.subscriptionId)), uint8(Types.Status.Active));
        assertTrue(subscriptionModule.isCharged(input.subscriptionId, 0));

        // Assert the first-cycle amount moved from the {Space} to the treasury
        assertEq(IERC20(address(usdt)).balanceOf(address(space)), spaceBalanceBefore - input.firstCycleAmount);
        assertEq(IERC20(address(usdt)).balanceOf(werkTreasury), treasuryBalanceBefore + input.firstCycleAmount);
    }
}
