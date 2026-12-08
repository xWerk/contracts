// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.26;

import { SubscriptionModule_Unit_Concrete_Test } from "../SubscriptionModule.t.sol";
import { Constants } from "test/utils/Constants.sol";
import { Errors } from "src/modules/subscription-module/libraries/Errors.sol";
import { ISubscriptionModule } from "src/modules/subscription-module/interfaces/ISubscriptionModule.sol";
import { Types } from "src/modules/subscription-module/libraries/Types.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract charge_Unit_Concrete_Test is SubscriptionModule_Unit_Concrete_Test {
    function setUp() public override {
        SubscriptionModule_Unit_Concrete_Test.setUp();
    }

    function test_RevertWhen_CallerNotRelayer() external givenSubscribed {
        // Expect the next call to revert with the {OnlyRelayer} error
        vm.expectRevert(Errors.OnlyRelayer.selector);

        // Run the test: charge from an address that is not the trusted relayer
        vm.prank({ msgSender: users.bob });
        subscriptionModule.charge({ subscriptionId: MOCK_SUBSCRIPTION_ID, amount: Constants.SUBSCRIPTION_AMOUNT });
    }

    function test_RevertWhen_SubscriptionNull() external {
        // Expect the next call to revert with the {SubscriptionNull} error
        vm.expectRevert(Errors.SubscriptionNull.selector);

        // Run the test: charge a `subscriptionId` that was never registered
        _charge(Constants.SUBSCRIPTION_AMOUNT);
    }

    function test_RevertWhen_SubscriptionRevoked() external givenSubscribed {
        // Revoke the subscription through Eve's Space
        vm.prank({ msgSender: users.eve });
        space.execute({
            module: address(subscriptionModule),
            value: 0,
            data: abi.encodeWithSignature("revoke(bytes32)", MOCK_SUBSCRIPTION_ID)
        });

        // Expect the next call to revert with the {SubscriptionRevoked} error
        vm.expectRevert(Errors.SubscriptionRevoked.selector);

        // Run the test
        _charge(Constants.SUBSCRIPTION_AMOUNT);
    }

    function test_RevertWhen_SubscriptionEnded() external givenSubscribed {
        // Charge every remaining cycle (cycle 0 was charged at subscribe): warp to each cycle's start and charge it
        for (uint256 cycle = 1; cycle < Constants.SUBSCRIPTION_CYCLES; ++cycle) {
            vm.warp({ newTimestamp: _cycleStart(cycle) });
            _charge(Constants.SUBSCRIPTION_AMOUNT);
        }

        // Warp far beyond the whole billing window so time is not the limiting factor
        vm.warp({ newTimestamp: block.timestamp + uint256(Constants.SUBSCRIPTION_INTERVAL) });

        // Expect the next call to revert with the {SubscriptionEnded} error
        vm.expectRevert(Errors.SubscriptionEnded.selector);

        // Run the test: all `cycles` cycles have been charged
        _charge(Constants.SUBSCRIPTION_AMOUNT);
    }

    function test_RevertWhen_CycleNotDue() external givenSubscribed {
        // Expect the next call to revert with the {CycleNotDue} error
        vm.expectRevert(Errors.CycleNotDue.selector);

        // Run the test: this is the double-charge guard — cycle 0 was charged at subscribe, so the counter is at
        // cycle 1, which only becomes due one interval after `start`; an immediate relayer charge must revert
        _charge(Constants.SUBSCRIPTION_AMOUNT);
    }

    function test_RevertWhen_SpaceHasNotApprovedModule() external {
        // Register the subscription with an allowance that only covers the first cycle, charged at subscribe
        Types.SubscribeInput memory input = _defaultInput();
        bytes memory signature = _signInput(input);

        address[] memory targets = new address[](2);
        targets[0] = address(usdt);
        targets[1] = address(subscriptionModule);

        uint256[] memory values = new uint256[](2);

        bytes[] memory data = new bytes[](2);
        data[0] = abi.encodeWithSignature(
            "approve(address,uint256)", address(subscriptionModule), uint256(input.firstCycleAmount)
        );
        data[1] = _subscribeData(input, signature);

        vm.prank({ msgSender: users.eve });
        space.executeBatch({ modules: targets, values: values, data: data });

        // Warp into cycle 1 so the charge is due
        vm.warp({ newTimestamp: _cycleStart(1) });

        // Expect the next call to revert (the token's `safeTransferFrom` fails on the used-up allowance)
        vm.expectRevert();

        // Run the test
        _charge(Constants.SUBSCRIPTION_AMOUNT);
    }

    function test_Charge() external givenSubscribed {
        // Warp into cycle 1, the first cycle the relayer charges (cycle 0 was charged at subscribe)
        vm.warp({ newTimestamp: _cycleStart(1) });

        // Snapshot the balances before the charge
        uint256 spaceBalanceBefore = IERC20(address(usdt)).balanceOf(address(space));
        uint256 treasuryBalanceBefore = IERC20(address(usdt)).balanceOf(werkTreasury);

        // Cycle 1's `paidUntil` is the start of cycle 2
        uint40 expectedPaidUntil = uint40(_cycleStart(2));

        // Expect the {SubscriptionCharged} event to be emitted with the relayer-supplied amount and `paidUntil`
        vm.expectEmit(address(subscriptionModule));
        emit ISubscriptionModule.SubscriptionCharged({
            space: address(space),
            subscriptionId: MOCK_SUBSCRIPTION_ID,
            cycle: 1,
            amount: Constants.SUBSCRIPTION_AMOUNT,
            paidUntil: expectedPaidUntil
        });

        // Run the test as the trusted relayer
        _charge(Constants.SUBSCRIPTION_AMOUNT);

        // Assert the cycle was marked as charged
        assertTrue(subscriptionModule.isCharged(MOCK_SUBSCRIPTION_ID, 1));

        // Assert the charged-cycle counter was bumped
        assertEq(subscriptionModule.getSubscription(MOCK_SUBSCRIPTION_ID).cyclesCharged, 2);

        // Assert the amount moved from the {Space} to the treasury
        assertEq(IERC20(address(usdt)).balanceOf(address(space)), spaceBalanceBefore - Constants.SUBSCRIPTION_AMOUNT);
        assertEq(IERC20(address(usdt)).balanceOf(werkTreasury), treasuryBalanceBefore + Constants.SUBSCRIPTION_AMOUNT);
    }

    function test_Charge_PriceChangesBetweenCycles() external givenSubscribed {
        // Snapshot the treasury balance before charging
        uint256 treasuryBalanceBefore = IERC20(address(usdt)).balanceOf(werkTreasury);

        // Warp into cycle 1 and charge it at the base price
        uint128 firstAmount = Constants.SUBSCRIPTION_AMOUNT;
        vm.warp({ newTimestamp: _cycleStart(1) });
        _charge(firstAmount);

        // Warp into cycle 2 and charge it at a higher price (a mid-life price increase, still within the buffer)
        vm.warp({ newTimestamp: _cycleStart(2) });
        uint128 secondAmount = Constants.SUBSCRIPTION_AMOUNT * 2;
        _charge(secondAmount);

        // Assert both cycles were charged with their respective amounts, on top of cycle 0 charged at subscribe
        assertEq(subscriptionModule.getSubscription(MOCK_SUBSCRIPTION_ID).cyclesCharged, 3);
        assertEq(
            IERC20(address(usdt)).balanceOf(werkTreasury),
            treasuryBalanceBefore + uint256(firstAmount) + uint256(secondAmount)
        );
    }

    function test_Charge_CatchUp() external givenSubscribed {
        // Warp into cycle 3's window so three cycles (1, 2 and 3) are due and unpaid; cycle 0 was paid at subscribe
        vm.warp({ newTimestamp: _cycleStart(3) });

        // Snapshot the treasury balance before catching up
        uint256 treasuryBalanceBefore = IERC20(address(usdt)).balanceOf(werkTreasury);

        // Charge the arrears: consecutive calls succeed while cycles remain overdue, in strict order
        _charge(Constants.SUBSCRIPTION_AMOUNT);
        _charge(Constants.SUBSCRIPTION_AMOUNT);
        _charge(Constants.SUBSCRIPTION_AMOUNT);

        // Assert cycles 0-3 are charged, the counter kept pace and exactly three payments were pulled
        assertTrue(subscriptionModule.isCharged(MOCK_SUBSCRIPTION_ID, 3));
        assertFalse(subscriptionModule.isCharged(MOCK_SUBSCRIPTION_ID, 4));
        assertEq(subscriptionModule.getSubscription(MOCK_SUBSCRIPTION_ID).cyclesCharged, 4);
        assertEq(
            IERC20(address(usdt)).balanceOf(werkTreasury),
            treasuryBalanceBefore + 3 * uint256(Constants.SUBSCRIPTION_AMOUNT)
        );

        // Assert the subscription is paid up ({Active}) and a fourth charge reverts: cycle 4 is not due yet
        assertEq(uint8(subscriptionModule.statusOf(MOCK_SUBSCRIPTION_ID)), uint8(Types.Status.Active));
        vm.expectRevert(Errors.CycleNotDue.selector);
        _charge(Constants.SUBSCRIPTION_AMOUNT);
    }

    /// @dev Returns the timestamp at which `cycle` becomes chargeable for the default mock subscription
    function _cycleStart(uint256 cycle) internal view returns (uint256) {
        Types.Subscription memory subscription = subscriptionModule.getSubscription(MOCK_SUBSCRIPTION_ID);
        return uint256(subscription.start) + cycle * uint256(subscription.interval);
    }
}
