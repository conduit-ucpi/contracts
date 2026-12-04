// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";
import {EscrowContract} from "../src/EscrowContract.sol";
import {EscrowContractFactory} from "../src/EscrowContractFactory.sol";

contract DeliveryModeToken is ERC20 {
    constructor() ERC20("Test USD", "TUSD") {}

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

/// A token whose decimals() cannot be read.
contract UnreadableDecimalsToken {
    function decimals() external pure returns (uint8) {
        revert("no decimals");
    }
}

/// A token that answers decimals() with a figure no fee can be worked out from.
contract AbsurdDecimalsToken {
    function decimals() external pure returns (uint8) {
        return 77;
    }
}

/**
 * Delivery mode: the seller marks the payment as delivered, which starts a fixed dispute
 * window for the buyer. When the window closes undisputed the seller can be paid. The payout
 * date set at creation stays in place as a long backstop, so the escrow always pays out.
 *
 * An escrow created with a zero window is not in this mode and behaves as it always has;
 * the rest of the suite is the regression test for that.
 */
contract DeliveryModeTest is Test {
    EscrowContractFactory factory;
    EscrowContract implementation;
    DeliveryModeToken token;

    uint256 constant BUYER_KEY = 0xB0B;
    uint256 constant SELLER_KEY = 0x5E11;
    address buyer = vm.addr(BUYER_KEY);
    address seller = vm.addr(SELLER_KEY);
    address arbiter = address(0xA4B);
    address relayer = address(0x4E1A);
    address stranger = address(0xBAD);
    address newRecipient = address(0x1F);

    uint256 constant AMOUNT = 1000e6;
    uint64 constant WINDOW = 72 hours;
    uint256 constant BACKSTOP = 100 days;
    bytes32 constant MARK_DELIVERED = keccak256("MarkDelivered(uint256 nonce,uint256 deadline)");

    event DeliveryMarked(address indexed escrow, uint256 deliveredAt, uint256 payoutTime);

    function setUp() public {
        vm.warp(1_800_000_000);
        token = new DeliveryModeToken();
        implementation = new EscrowContract(address(0xDEFA17), bytes20(0));
        factory = new EscrowContractFactory(arbiter, address(implementation), address(0), bytes20(0));
    }

    function created(uint256 maturity, uint64 window, uint256 id) internal returns (EscrowContract) {
        return EscrowContract(
            factory.createEscrowContract(
                address(token), buyer, seller, AMOUNT, maturity, "x", arbiter, bytes32(id), window
            )
        );
    }

    /// A funded delivery-mode escrow whose backstop is 100 days out.
    function funded(uint256 id) internal returns (EscrowContract escrow) {
        escrow = created(block.timestamp + BACKSTOP, WINDOW, id);
        token.mint(address(escrow), AMOUNT);
        escrow.checkAndActivate();
    }

    /// A funded escrow that is not in delivery mode.
    function fundedModeOff(uint256 id) internal returns (EscrowContract escrow) {
        escrow = created(block.timestamp + 7 days, 0, id);
        token.mint(address(escrow), AMOUNT);
        escrow.checkAndActivate();
    }

    // ---- creation ----

    function test_a_delivery_mode_escrow_reports_its_window_and_pays_at_maturity_until_marked() public {
        uint256 maturity = block.timestamp + BACKSTOP;
        EscrowContract escrow = funded(1);

        assertEq(escrow.deliveryDisputeWindow(), WINDOW);
        assertEq(escrow.deliveredAt(), 0);
        assertEq(escrow.payoutTime(), maturity);
        assertEq(escrow.ORIGINAL_SELLER(), seller);
    }

    function test_an_escrow_with_a_zero_window_is_not_in_delivery_mode() public {
        uint256 maturity = block.timestamp + 7 days;
        EscrowContract escrow = fundedModeOff(2);

        assertEq(escrow.deliveryDisputeWindow(), 0);
        assertEq(escrow.payoutTime(), maturity);
        assertEq(escrow.maturity(), maturity);
    }

    function test_a_window_shorter_than_72_hours_is_refused() public {
        vm.expectRevert(
            abi.encodeWithSelector(EscrowContract.DeliveryDisputeWindowTooShort.selector, 72 hours - 1, 72 hours)
        );
        created(block.timestamp + BACKSTOP, 72 hours - 1, 3);
    }

    function test_a_window_longer_than_72_hours_is_accepted() public {
        EscrowContract escrow = created(block.timestamp + BACKSTOP, 14 days, 4);
        assertEq(escrow.deliveryDisputeWindow(), 14 days);
    }

    function test_delivery_mode_needs_a_payout_date() public {
        // A zero payout date is an instant transfer: nothing is held, so there is nothing
        // for a dispute window to protect.
        vm.expectRevert(EscrowContract.DeliveryModeNeedsPayoutDate.selector);
        created(0, WINDOW, 5);
    }

    function test_the_rules_hold_for_a_clone_made_without_the_factory() public {
        // initialize is open to anyone, so the rules live in the escrow, not the factory.
        EscrowContract direct = EscrowContract(Clones.clone(address(implementation)));
        vm.expectRevert(abi.encodeWithSelector(EscrowContract.DeliveryDisputeWindowTooShort.selector, 1, 72 hours));
        direct.initialize(address(token), buyer, seller, arbiter, AMOUNT, block.timestamp + BACKSTOP, 1e6, arbiter, 1);
    }

    function test_the_window_is_part_of_the_address() public {
        uint256 maturity = block.timestamp + BACKSTOP;
        address off = factory.getContractAddress(address(token), buyer, seller, AMOUNT, maturity, arbiter, "id", 0);
        address on = factory.getContractAddress(address(token), buyer, seller, AMOUNT, maturity, arbiter, "id", WINDOW);
        address longer =
            factory.getContractAddress(address(token), buyer, seller, AMOUNT, maturity, arbiter, "id", 14 days);
        assertTrue(off != on);
        assertTrue(on != longer);

        address made =
            factory.createEscrowContract(address(token), buyer, seller, AMOUNT, maturity, "x", arbiter, "id", WINDOW);
        assertEq(made, on);
    }

    function test_the_window_is_part_of_the_address_at_a_chosen_fee() public {
        uint256 maturity = block.timestamp + BACKSTOP;
        address off =
            factory.getContractAddressWithFee(address(token), buyer, seller, AMOUNT, maturity, arbiter, "id", 20e6, 0);
        address on = factory.getContractAddressWithFee(
            address(token), buyer, seller, AMOUNT, maturity, arbiter, "id", 20e6, WINDOW
        );
        assertTrue(off != on);

        address made = factory.createEscrowContractWithFee(
            address(token), buyer, seller, AMOUNT, maturity, "x", arbiter, "id", 20e6, WINDOW
        );
        assertEq(made, on);
        assertEq(EscrowContract(made).deliveryDisputeWindow(), WINDOW);
        assertEq(EscrowContract(made).CREATOR_FEE(), 20e6);
    }

    // ---- the backstop: at least 100 days away when the escrow's terms are set ----
    //
    // The terms are set when the escrow's address is first worked out, which may be long
    // before anything is deployed there. The chain cannot see that moment, so the factory
    // offers the check as a view (validateNewTerms) for whoever sets the terms to ask, and
    // applies it itself when an escrow is created ahead of payment. When the money arrives
    // later, fewer days are left, and that is fine.

    function test_new_terms_with_a_backstop_under_100_days_are_refused() public {
        uint256 maturity = block.timestamp + BACKSTOP - 1;
        vm.expectRevert(
            abi.encodeWithSelector(
                EscrowContractFactory.BackstopMaturityTooSoon.selector, maturity, block.timestamp + BACKSTOP
            )
        );
        factory.validateNewTerms(address(token), buyer, seller, AMOUNT, maturity, arbiter, "v", 0, WINDOW);
    }

    function test_new_terms_with_a_backstop_of_exactly_100_days_are_accepted() public view {
        uint256 maturity = block.timestamp + BACKSTOP;
        address accepted =
            factory.validateNewTerms(address(token), buyer, seller, AMOUNT, maturity, arbiter, "v", 0, WINDOW);
        // Accepted terms are answered with the escrow's address, never with nothing.
        assertEq(
            accepted, factory.getContractAddress(address(token), buyer, seller, AMOUNT, maturity, arbiter, "v", WINDOW)
        );
    }

    function test_accepted_terms_at_a_chosen_fee_are_answered_with_that_fee_s_address() public view {
        uint256 maturity = block.timestamp + BACKSTOP;
        address accepted =
            factory.validateNewTerms(address(token), buyer, seller, AMOUNT, maturity, arbiter, "v", 20e6, WINDOW);
        assertEq(
            accepted,
            factory.getContractAddressWithFee(
                address(token), buyer, seller, AMOUNT, maturity, arbiter, "v", 20e6, WINDOW
            )
        );
    }

    function test_new_terms_with_a_window_under_72_hours_are_refused() public {
        vm.expectRevert(
            abi.encodeWithSelector(EscrowContract.DeliveryDisputeWindowTooShort.selector, 1 hours, 72 hours)
        );
        factory.validateNewTerms(
            address(token), buyer, seller, AMOUNT, block.timestamp + BACKSTOP, arbiter, "v", 0, 1 hours
        );
    }

    function test_new_delivery_mode_terms_without_a_payout_date_are_refused() public {
        vm.expectRevert(EscrowContract.DeliveryModeNeedsPayoutDate.selector);
        factory.validateNewTerms(address(token), buyer, seller, AMOUNT, 0, arbiter, "v", 0, WINDOW);
    }

    function test_new_terms_outside_delivery_mode_have_no_backstop_rule() public view {
        factory.validateNewTerms(address(token), buyer, seller, AMOUNT, block.timestamp + 1 hours, arbiter, "v", 0, 0);
    }

    function test_new_terms_are_held_to_the_ordinary_creation_rules_too() public {
        vm.expectRevert(EscrowContractFactory.BuyerSellerMustBeDifferent.selector);
        factory.validateNewTerms(
            address(token), buyer, buyer, AMOUNT, block.timestamp + BACKSTOP, arbiter, "v", 0, WINDOW
        );

        vm.expectRevert(abi.encodeWithSelector(EscrowContractFactory.CreatorFeeBelowMinimum.selector, 1, 10e6));
        factory.validateNewTerms(
            address(token), buyer, seller, AMOUNT, block.timestamp + BACKSTOP, arbiter, "v", 1, WINDOW
        );
    }

    function test_an_escrow_created_ahead_of_payment_needs_a_backstop_100_days_away() public {
        uint256 maturity = block.timestamp + BACKSTOP - 1;
        vm.expectRevert(
            abi.encodeWithSelector(
                EscrowContractFactory.BackstopMaturityTooSoon.selector, maturity, block.timestamp + BACKSTOP
            )
        );
        created(maturity, WINDOW, 10);
    }

    function test_money_that_lands_ten_days_after_the_terms_were_set_starts_the_escrow() public {
        // Terms set today, backstop 100 days out. Nothing is deployed yet.
        uint256 maturity = block.timestamp + BACKSTOP;
        factory.validateNewTerms(address(token), buyer, seller, AMOUNT, maturity, arbiter, "ten", 0, WINDOW);
        address predicted =
            factory.getContractAddress(address(token), buyer, seller, AMOUNT, maturity, arbiter, "ten", WINDOW);

        // The buyer pays ten days later: 90 days are left, and the escrow starts.
        vm.warp(block.timestamp + 10 days);
        token.mint(predicted, AMOUNT);
        factory.createAndActivate(address(token), buyer, seller, AMOUNT, maturity, "x", arbiter, "ten", WINDOW);

        EscrowContract escrow = EscrowContract(predicted);
        assertTrue(escrow.isFunded());
        assertEq(escrow.payoutTime(), maturity);
        assertEq(maturity - block.timestamp, 90 days);
    }

    function test_money_sent_to_an_escrow_created_earlier_starts_it_with_fewer_days_left() public {
        EscrowContract escrow = created(block.timestamp + BACKSTOP, WINDOW, 11);
        vm.warp(block.timestamp + 10 days);
        token.mint(address(escrow), AMOUNT);
        escrow.checkAndActivate();
        assertTrue(escrow.isFunded());
    }

    function test_a_payment_after_the_backstop_to_an_undeployed_address_is_refunded() public {
        uint256 maturity = block.timestamp + BACKSTOP;
        address predicted =
            factory.getContractAddress(address(token), buyer, seller, AMOUNT, maturity, arbiter, "late", WINDOW);
        vm.warp(maturity + 1);
        token.mint(predicted, AMOUNT);

        vm.expectRevert(EscrowContract.CannotActivateAfterExpiry.selector);
        factory.createAndActivate(address(token), buyer, seller, AMOUNT, maturity, "x", arbiter, "late", WINDOW);

        factory.createAndRefund(address(token), buyer, seller, AMOUNT, maturity, "x", arbiter, "late", WINDOW);
        assertEq(token.balanceOf(buyer), AMOUNT);
    }

    function test_the_backstop_rule_does_not_apply_when_the_mode_is_off() public {
        EscrowContract escrow = created(block.timestamp + 1 hours, 0, 13);
        token.mint(address(escrow), AMOUNT);
        escrow.checkAndActivate();
        assertTrue(escrow.isFunded());
    }

    // ---- marking delivery ----

    function test_the_seller_marks_delivery_and_the_window_starts() public {
        EscrowContract escrow = funded(20);
        vm.warp(block.timestamp + 5 days);
        uint256 markedAt = block.timestamp;

        vm.expectEmit(true, false, false, true, address(escrow));
        emit DeliveryMarked(address(escrow), markedAt, markedAt + WINDOW);
        vm.prank(seller);
        escrow.markDelivered();

        assertEq(escrow.deliveredAt(), markedAt);
        assertEq(escrow.payoutTime(), markedAt + WINDOW);
        assertEq(escrow.maturity(), markedAt + WINDOW);
    }

    function test_a_seller_with_no_eth_marks_delivery_through_a_relayer() public {
        EscrowContract escrow = funded(21);
        uint256 deadline = block.timestamp + 1 hours;
        bytes32 message = keccak256(abi.encode(MARK_DELIVERED, uint256(7), deadline));
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", escrow.signedCallDomainSeparator(), message));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(SELLER_KEY, digest);

        assertEq(seller.balance, 0);
        vm.prank(relayer);
        escrow.executeSigned(
            seller, abi.encodeCall(EscrowContract.markDelivered, ()), 7, deadline, abi.encodePacked(r, s, v)
        );

        assertEq(escrow.deliveredAt(), block.timestamp);
    }

    function test_a_delivery_message_signed_by_the_buyer_is_refused() public {
        EscrowContract escrow = funded(22);
        uint256 deadline = block.timestamp + 1 hours;
        bytes32 message = keccak256(abi.encode(MARK_DELIVERED, uint256(7), deadline));
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", escrow.signedCallDomainSeparator(), message));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(BUYER_KEY, digest);

        vm.prank(relayer);
        vm.expectRevert(EscrowContract.OnlyOriginalSeller.selector);
        escrow.executeSigned(
            buyer, abi.encodeCall(EscrowContract.markDelivered, ()), 7, deadline, abi.encodePacked(r, s, v)
        );
    }

    function test_nobody_but_the_seller_can_mark_delivery() public {
        EscrowContract escrow = funded(23);

        vm.prank(buyer);
        vm.expectRevert(EscrowContract.OnlyOriginalSeller.selector);
        escrow.markDelivered();

        vm.prank(stranger);
        vm.expectRevert(EscrowContract.OnlyOriginalSeller.selector);
        escrow.markDelivered();

        vm.prank(arbiter);
        vm.expectRevert(EscrowContract.OnlyOriginalSeller.selector);
        escrow.markDelivered();
    }

    function test_marking_delivery_is_refused_when_the_mode_is_off() public {
        EscrowContract escrow = fundedModeOff(24);
        vm.prank(seller);
        vm.expectRevert(EscrowContract.DeliveryModeOff.selector);
        escrow.markDelivered();
    }

    function test_delivery_can_only_be_marked_once() public {
        EscrowContract escrow = funded(25);
        uint256 markedAt = block.timestamp;
        vm.prank(seller);
        escrow.markDelivered();

        vm.warp(block.timestamp + 1 hours);
        vm.prank(seller);
        vm.expectRevert(abi.encodeWithSelector(EscrowContract.DeliveryAlreadyMarked.selector, markedAt));
        escrow.markDelivered();
        assertEq(escrow.deliveredAt(), markedAt);
    }

    function test_delivery_cannot_be_marked_during_a_dispute() public {
        EscrowContract escrow = funded(26);
        vm.prank(buyer);
        escrow.raiseDispute();

        vm.prank(seller);
        vm.expectRevert(EscrowContract.CannotMarkDeliveredDuringDispute.selector);
        escrow.markDelivered();
    }

    function test_delivery_cannot_be_marked_before_the_escrow_is_funded() public {
        EscrowContract escrow = created(block.timestamp + BACKSTOP, WINDOW, 27);
        vm.prank(seller);
        vm.expectRevert(EscrowContract.NotFundedOrAlreadyProcessed.selector);
        escrow.markDelivered();
    }

    function test_delivery_cannot_be_marked_once_the_payout_time_has_passed() public {
        EscrowContract escrow = funded(28);
        vm.warp(escrow.payoutTime());
        vm.prank(seller);
        vm.expectRevert(EscrowContract.CannotMarkDeliveredAfterPayoutTime.selector);
        escrow.markDelivered();
    }

    function test_delivery_cannot_be_marked_after_the_seller_has_been_paid() public {
        EscrowContract escrow = funded(29);
        vm.warp(escrow.payoutTime());
        escrow.claimFunds();
        vm.prank(seller);
        vm.expectRevert(EscrowContract.NotFundedOrAlreadyProcessed.selector);
        escrow.markDelivered();
    }

    function test_contract_info_reports_the_delivery_window_and_the_payout_time() public {
        EscrowContract escrow = funded(31);
        uint256 maturity = block.timestamp + BACKSTOP;

        (,,, uint256 expiry,,,,,, uint64 window, uint64 delivered, uint256 payout) = escrow.getContractInfo();
        assertEq(expiry, maturity);
        assertEq(window, WINDOW);
        assertEq(delivered, 0);
        assertEq(payout, maturity);

        vm.warp(block.timestamp + 2 days);
        uint256 markedAt = block.timestamp;
        vm.prank(seller);
        escrow.markDelivered();

        (,,, expiry,,,,,, window, delivered, payout) = escrow.getContractInfo();
        assertEq(expiry, maturity, "the backstop does not move");
        assertEq(delivered, markedAt);
        assertEq(payout, markedAt + WINDOW);
    }

    function test_contract_info_outside_delivery_mode_reports_no_window_and_the_payout_date() public {
        EscrowContract escrow = fundedModeOff(32);
        (,,, uint256 expiry,,,,,, uint64 window, uint64 delivered, uint256 payout) = escrow.getContractInfo();
        assertEq(window, 0);
        assertEq(delivered, 0);
        assertEq(payout, expiry);
    }

    // ---- the original seller keeps the right when the payout is reassigned ----

    function test_the_original_seller_still_marks_delivery_after_the_payout_is_reassigned() public {
        EscrowContract escrow = funded(30);
        vm.prank(seller);
        escrow.changeRecipient(newRecipient);

        // Whoever holds the payout now delivered nothing, and cannot say that it arrived.
        vm.prank(newRecipient);
        vm.expectRevert(EscrowContract.OnlyOriginalSeller.selector);
        escrow.markDelivered();

        vm.prank(seller);
        escrow.markDelivered();
        assertEq(escrow.ORIGINAL_SELLER(), seller);

        // The money still goes to the current recipient.
        vm.warp(escrow.payoutTime());
        escrow.claimFunds();
        assertEq(token.balanceOf(newRecipient), AMOUNT - escrow.CREATOR_FEE());
        assertEq(token.balanceOf(seller), 0);
    }

    // ---- the payout time ----

    function test_the_seller_is_paid_when_the_window_closes_and_not_before() public {
        EscrowContract escrow = funded(40);
        vm.prank(seller);
        escrow.markDelivered();
        uint256 payout = block.timestamp + WINDOW;

        vm.warp(payout - 1);
        assertFalse(escrow.canClaim());
        assertFalse(escrow.isExpired());
        vm.expectRevert(EscrowContract.NotExpiredYet.selector);
        escrow.claimFunds();

        vm.warp(payout);
        assertTrue(escrow.canClaim());
        assertTrue(escrow.isExpired());
        escrow.claimFunds();
        assertEq(token.balanceOf(seller), AMOUNT - escrow.CREATOR_FEE());
    }

    function test_the_seller_is_paid_at_maturity_when_delivery_is_never_marked() public {
        EscrowContract escrow = funded(41);
        uint256 maturity = block.timestamp + BACKSTOP;

        vm.warp(maturity - 1);
        vm.expectRevert(EscrowContract.NotExpiredYet.selector);
        escrow.claimFunds();

        vm.warp(maturity);
        escrow.claimFunds();
        assertEq(token.balanceOf(seller), AMOUNT - escrow.CREATOR_FEE());
    }

    function test_the_payout_time_never_moves_past_maturity() public {
        EscrowContract escrow = funded(42);
        uint256 maturity = block.timestamp + BACKSTOP;

        // Marked a day before the backstop: the window would end two days after it.
        vm.warp(maturity - 1 days);
        vm.prank(seller);
        escrow.markDelivered();
        assertEq(escrow.payoutTime(), maturity);

        vm.warp(maturity);
        escrow.claimFunds();
        assertTrue(escrow.isClaimed());
    }

    // ---- disputes ----

    function test_the_buyer_can_dispute_before_delivery_is_marked() public {
        EscrowContract escrow = funded(50);
        vm.warp(block.timestamp + 40 days);
        assertTrue(escrow.canDispute());
        vm.prank(buyer);
        escrow.raiseDispute();
        assertTrue(escrow.isDisputed());
    }

    function test_a_dispute_raised_during_the_window_blocks_the_payout() public {
        EscrowContract escrow = funded(51);
        vm.prank(seller);
        escrow.markDelivered();

        vm.warp(block.timestamp + WINDOW - 1);
        assertTrue(escrow.canDispute());
        vm.prank(buyer);
        escrow.raiseDispute();

        vm.warp(block.timestamp + 200 days);
        vm.expectRevert(EscrowContract.NotFundedOrAlreadyProcessed.selector);
        escrow.claimFunds();
        assertEq(token.balanceOf(seller), 0);
    }

    function test_a_dispute_raised_after_the_window_closes_is_refused() public {
        EscrowContract escrow = funded(52);
        vm.prank(seller);
        escrow.markDelivered();

        // The backstop is still months away, but the window has closed.
        vm.warp(block.timestamp + WINDOW);
        assertFalse(escrow.canDispute());
        vm.prank(buyer);
        vm.expectRevert(EscrowContract.CannotDisputeAfterExpiry.selector);
        escrow.raiseDispute();
    }

    // ---- a token whose decimals cannot be read ----

    function test_a_fee_is_not_quoted_for_a_token_whose_decimals_cannot_be_read() public {
        address unreadable = address(new UnreadableDecimalsToken());
        vm.expectRevert(abi.encodeWithSelector(EscrowContractFactory.TokenDecimalsUnreadable.selector, unreadable));
        factory.quoteCreatorFee(unreadable, AMOUNT);
    }

    function test_an_escrow_is_not_created_for_a_token_whose_decimals_cannot_be_read() public {
        address unreadable = address(new UnreadableDecimalsToken());
        vm.expectRevert(abi.encodeWithSelector(EscrowContractFactory.TokenDecimalsUnreadable.selector, unreadable));
        factory.createEscrowContract(unreadable, buyer, seller, AMOUNT, block.timestamp + 7 days, "x", arbiter, "d", 0);
    }

    function test_a_fee_is_not_quoted_for_a_token_with_unusable_decimals() public {
        address absurd = address(new AbsurdDecimalsToken());
        vm.expectRevert(abi.encodeWithSelector(EscrowContractFactory.TokenDecimalsUnsupported.selector, absurd, 77));
        factory.quoteCreatorFee(absurd, AMOUNT);
    }
}
