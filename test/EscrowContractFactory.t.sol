// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, console} from "forge-std/Test.sol";
import {EscrowContractFactory} from "../src/EscrowContractFactory.sol";
import {EscrowContract} from "../src/EscrowContract.sol";

contract MockERC20 is Test {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    string public name = "Mock USDC";
    string public symbol = "MUSDC";
    uint8 public decimals = 6;
    uint256 public totalSupply = 1000000 * 10 ** 6;

    constructor() {
        balanceOf[msg.sender] = totalSupply;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        require(balanceOf[msg.sender] >= amount, "Insufficient balance");
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        require(balanceOf[from] >= amount, "Insufficient balance");
        require(allowance[from][msg.sender] >= amount, "Insufficient allowance");

        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        allowance[from][msg.sender] -= amount;
        return true;
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        return true;
    }

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
        totalSupply += amount;
    }
}

contract EscrowContractFactoryTest is Test {
    EscrowContractFactory public factory;
    MockERC20 public usdc;
    MockERC20 public dai;

    address public owner = address(0x1);
    address public buyer = address(0x2);
    address public seller = address(0x3);
    address public other = address(0x4);

    uint256 public constant AMOUNT = 1000 * 10 ** 6; // 1000 USDC
    uint256 public expiryTimestamp;
    string public description = "Test escrow transaction";

    event ContractCreated(
        address indexed contractAddress,
        address indexed buyer,
        address indexed seller,
        uint256 amount,
        uint256 expiryTimestamp,
        string description
    );

    function setUp() public {
        usdc = new MockERC20();
        dai = new MockERC20();
        EscrowContract implementation = new EscrowContract(address(0xDEFA17), bytes20(0));
        factory = new EscrowContractFactory(owner, address(implementation), address(0), bytes20(0)); // feeSweeper defaults to owner

        expiryTimestamp = block.timestamp + 7 days;

        usdc.mint(buyer, AMOUNT * 10);
        usdc.mint(owner, AMOUNT * 10);
        dai.mint(buyer, AMOUNT * 10);
        dai.mint(owner, AMOUNT * 10);

        vm.prank(buyer);
        usdc.approve(address(factory), AMOUNT * 10);

        vm.prank(buyer);
        dai.approve(address(factory), AMOUNT * 10);

        vm.prank(owner);
        usdc.approve(address(factory), AMOUNT * 10);

        vm.prank(owner);
        dai.approve(address(factory), AMOUNT * 10);
    }

    function testConstructorValidation() public {
        // Constructor should accept valid addresses without reverting
        EscrowContract impl = new EscrowContract(address(0xDEFA17), bytes20(0));
        EscrowContractFactory testFactory = new EscrowContractFactory(owner, address(impl), address(0), bytes20(0));
        assertEq(testFactory.OWNER(), owner);
        assertEq(testFactory.IMPLEMENTATION(), address(impl));
        assertEq(testFactory.FEE_SWEEPER(), owner); // Should default to owner
    }

    function testSuccessfulDeployment() public view {
        assertEq(factory.OWNER(), owner);
        assertTrue(factory.IMPLEMENTATION() != address(0));
        assertEq(factory.FEE_SWEEPER(), owner); // Should default to owner
    }

    function testCreateEscrowContract() public {
        // Gas-payer (owner) calls factory with buyer and seller addresses
        vm.prank(owner);
        address escrowAddress = factory.createEscrowContract(
            address(usdc), buyer, seller, AMOUNT, expiryTimestamp, description, owner, bytes32(uint256(63)), 0
        );

        assertTrue(escrowAddress != address(0));

        EscrowContract escrow = EscrowContract(escrowAddress);
        assertEq(escrow.BUYER(), buyer); // buyer is the actual buyer
        assertEq(escrow.SELLER(), seller);
        assertEq(escrow.ARBITER(), owner); // owner (factory caller) is the arbiter
        assertEq(escrow.FEE_SWEEPER(), owner); // owner is the fee sweeper (default)
        assertEq(escrow.AMOUNT(), AMOUNT);
        assertEq(escrow.EXPIRY_TIMESTAMP(), expiryTimestamp);
        // Description no longer stored in contract (emitted in events only to save gas)

        // Contract starts unfunded - no USDC transferred yet
        assertEq(usdc.balanceOf(escrowAddress), 0);
        assertEq(usdc.balanceOf(buyer), AMOUNT * 10); // buyer's balance unchanged
    }

    function testCreateEscrowWithDifferentTokens() public {
        vm.startPrank(owner);

        // Create USDC escrow
        address usdcEscrow = factory.createEscrowContract(
            address(usdc), buyer, seller, AMOUNT, expiryTimestamp, "USDC escrow", owner, bytes32(uint256(62)), 0
        );

        // Create DAI escrow
        address daiEscrow = factory.createEscrowContract(
            address(dai), buyer, seller, AMOUNT, expiryTimestamp, "DAI escrow", owner, bytes32(uint256(61)), 0
        );

        assertTrue(usdcEscrow != daiEscrow);

        EscrowContract usdcContract = EscrowContract(usdcEscrow);
        EscrowContract daiContract = EscrowContract(daiEscrow);

        assertEq(address(usdcContract.tokenAddress()), address(usdc));
        assertEq(address(daiContract.tokenAddress()), address(dai));

        vm.stopPrank();
    }

    function testAnyoneCanCreateEscrow() public {
        // Test that non-owner addresses can create escrow contracts
        vm.prank(other);
        address contractAddress = factory.createEscrowContract(
            address(usdc), buyer, seller, AMOUNT, expiryTimestamp, description, owner, bytes32(uint256(60)), 0
        );

        // Verify contract was created successfully
        assertTrue(contractAddress != address(0), "Contract should be created");
        EscrowContract escrow = EscrowContract(contractAddress);
        assertEq(address(escrow.BUYER()), buyer);
        assertEq(address(escrow.SELLER()), seller);
    }

    function testExplicitArbiter() public {
        address customArbiter = address(0xABCD);

        vm.prank(other);
        address escrowAddress = factory.createEscrowContract(
            address(usdc), buyer, seller, AMOUNT, expiryTimestamp, description, customArbiter, bytes32(uint256(59)), 0
        );

        EscrowContract escrow = EscrowContract(escrowAddress);
        assertEq(escrow.ARBITER(), customArbiter, "Arbiter should be the explicit address");
    }

    function testCreateEscrowValidation() public {
        vm.startPrank(owner);

        vm.expectRevert(EscrowContractFactory.InvalidTokenAddress.selector);
        factory.createEscrowContract(
            address(0), buyer, seller, AMOUNT, expiryTimestamp, description, owner, bytes32(uint256(57)), 0
        );

        vm.expectRevert(EscrowContractFactory.InvalidBuyerAddress.selector);
        factory.createEscrowContract(
            address(usdc), address(0), seller, AMOUNT, expiryTimestamp, description, owner, bytes32(uint256(56)), 0
        );

        vm.expectRevert(EscrowContractFactory.InvalidSellerAddress.selector);
        factory.createEscrowContract(
            address(usdc), buyer, address(0), AMOUNT, expiryTimestamp, description, owner, bytes32(uint256(55)), 0
        );

        // Test same buyer and seller
        vm.expectRevert(EscrowContractFactory.BuyerSellerMustBeDifferent.selector);
        factory.createEscrowContract(
            address(usdc), buyer, buyer, AMOUNT, expiryTimestamp, description, owner, bytes32(uint256(54)), 0
        );

        vm.expectRevert(EscrowContractFactory.AmountMustBeGreaterThanZero.selector);
        factory.createEscrowContract(
            address(usdc), buyer, seller, 0, expiryTimestamp, description, owner, bytes32(uint256(53)), 0
        );

        // Warp forward so block.timestamp > 1, then test with past timestamp
        vm.warp(block.timestamp + 100);

        vm.expectRevert(EscrowContractFactory.InvalidExpiryTimestamp.selector);
        factory.createEscrowContract(
            address(usdc),
            buyer,
            seller,
            AMOUNT,
            block.timestamp - 1, // This will be 100, which is less than current 101
            description,
            owner,
            bytes32(uint256(69)), 0
        );

        // Test that amounts equal to minimum fee are rejected
        // For USDC (6 decimals), minimum fee is 300,000 (30% of 1,000,000)
        // So amount of exactly 300,000 should be rejected as it can't cover the fee
        vm.expectRevert(EscrowContractFactory.AmountTooSmallForMinFee.selector);
        factory.createEscrowContract(
            address(usdc),
            buyer,
            seller,
            300000, // 0.3 USDC - exactly equal to minimum fee
            expiryTimestamp,
            description,
            owner,
            bytes32(uint256(52)), 0
        );

        // Test with invalid parameters - zero addresses
        vm.expectRevert(EscrowContractFactory.InvalidBuyerAddress.selector);
        factory.createEscrowContract(
            address(usdc), address(0), seller, AMOUNT, expiryTimestamp, description, owner, bytes32(uint256(51)), 0
        );

        vm.stopPrank();
    }

    function testContractCreatedEvent() public {
        vm.expectEmit(false, true, true, true); // Check all except first indexed param (address)
        emit ContractCreated(
            address(0), // We don't know the address beforehand
            buyer,
            seller,
            AMOUNT,
            expiryTimestamp,
            description
        );

        vm.prank(owner);
        address escrowAddress = factory.createEscrowContract(
            address(usdc), buyer, seller, AMOUNT, expiryTimestamp, description, owner, bytes32(uint256(50)), 0
        );

        assertTrue(escrowAddress != address(0));
    }

    function testMultipleContracts() public {
        vm.startPrank(owner);

        string memory firstDesc = "First escrow";
        string memory secondDesc = "Second escrow";

        address escrow1 = factory.createEscrowContract(
            address(usdc), buyer, seller, AMOUNT, expiryTimestamp, firstDesc, owner, bytes32(uint256(49)), 0
        );

        address escrow2 = factory.createEscrowContract(
            address(usdc), buyer, seller, AMOUNT * 2, expiryTimestamp + 1 days, secondDesc, owner, bytes32(uint256(48)), 0
        );

        assertTrue(escrow1 != escrow2);
        assertTrue(escrow1 != address(0));
        assertTrue(escrow2 != address(0));

        EscrowContract contract1 = EscrowContract(escrow1);
        EscrowContract contract2 = EscrowContract(escrow2);

        assertEq(contract1.AMOUNT(), AMOUNT);
        assertEq(contract2.AMOUNT(), AMOUNT * 2);
        // Description no longer stored in contract (emitted in events only to save gas)

        vm.stopPrank();
    }

    // ═══════════════════════════════════════════════════════════════════════════
    // Counterfactual funding: money arrives BEFORE the escrow exists
    // ═══════════════════════════════════════════════════════════════════════════

    function testCreateAndActivateOnAnAddressFundedBeforeItExisted() public {
        bytes32 externalId = keccak256("pending-contract-1");
        address predicted =
            factory.getContractAddress(address(usdc), buyer, seller, AMOUNT, expiryTimestamp, owner, externalId, 0);

        // Nothing is deployed there yet - it is empty space.
        assertEq(predicted.code.length, 0, "must not exist yet");

        // The payer sends to the bare address. This is a ledger update inside the TOKEN
        // contract: no code runs at `predicted`, nothing is triggered, nobody is notified.
        vm.prank(buyer);
        usdc.transfer(predicted, AMOUNT);
        assertEq(usdc.balanceOf(predicted), AMOUNT);
        assertEq(predicted.code.length, 0, "a transfer does not deploy anything");

        // Someone - anyone - then brings the escrow into existence on top of those funds.
        vm.prank(other);
        address deployed = factory.createAndActivate(
            address(usdc), buyer, seller, AMOUNT, expiryTimestamp, description, owner, externalId, 0
        );

        assertEq(deployed, predicted, "deployed where the money already was");

        EscrowContract escrow = EscrowContract(deployed);
        assertTrue(escrow.isFunded(), "activated from the pre-existing balance");
        assertEq(escrow.BUYER(), buyer);
        assertEq(escrow.SELLER(), seller);
        assertEq(escrow.ARBITER(), owner);
        assertEq(escrow.AMOUNT(), AMOUNT);
        assertEq(escrow.EXPIRY_TIMESTAMP(), expiryTimestamp);
    }

    function testCreateAndActivateIsAllOrNothingWhenUnfunded() public {
        bytes32 externalId = keccak256("pending-contract-1");
        address predicted =
            factory.getContractAddress(address(usdc), buyer, seller, AMOUNT, expiryTimestamp, owner, externalId, 0);

        // checkAndActivate reverts without the balance, and it is in the same transaction
        // as the deploy - so the whole thing rolls back rather than leaving a deployed but
        // unfunded escrow sitting at the predicted address.
        vm.prank(owner);
        vm.expectRevert(EscrowContract.InsufficientDirectPayment.selector);
        factory.createAndActivate(address(usdc), buyer, seller, AMOUNT, expiryTimestamp, description, owner, externalId, 0);

        assertEq(predicted.code.length, 0, "nothing may be left behind");
    }

    function testCreateAndActivateSettlesAnInstantTransferStraightToSeller() public {
        bytes32 externalId = keccak256("instant");
        // expiryTimestamp == 0 is the instant-transfer branch: no escrow period, no dispute.
        address predicted = factory.getContractAddress(address(usdc), buyer, seller, AMOUNT, 0, owner, externalId, 0);

        vm.prank(buyer);
        usdc.transfer(predicted, AMOUNT);

        uint256 sellerBefore = usdc.balanceOf(seller);

        vm.prank(other);
        address deployed =
            factory.createAndActivate(address(usdc), buyer, seller, AMOUNT, 0, description, owner, externalId, 0);

        EscrowContract escrow = EscrowContract(deployed);
        assertGt(usdc.balanceOf(seller) - sellerBefore, 0, "seller paid immediately");
        assertEq(usdc.balanceOf(deployed), escrow.CREATOR_FEE(), "nothing retained but the fee");
        assertFalse(escrow.canDispute(), "an instant transfer has no dispute window");
    }

    /**
     * Money that arrives after the dispute window has closed is returned, not started.
     *
     * Earlier factories deployed it funded-and-expired (seller could claim at once, buyer
     * could never dispute) because refusing would strand it at an address with no code.
     * createAndRefund now deploys the escrow there and hands the money back instead.
     */
    function testLateFundingIsRefusedAndThenRefundedToTheBuyer() public {
        bytes32 externalId = keccak256("late");
        address predicted =
            factory.getContractAddress(address(usdc), buyer, seller, AMOUNT, expiryTimestamp, owner, externalId, 0);
        uint256 buyerBefore = usdc.balanceOf(buyer);

        vm.prank(buyer);
        usdc.transfer(predicted, AMOUNT);
        vm.warp(expiryTimestamp + 1);

        vm.prank(other);
        vm.expectRevert(EscrowContract.CannotActivateAfterExpiry.selector);
        factory.createAndActivate(address(usdc), buyer, seller, AMOUNT, expiryTimestamp, description, owner, externalId, 0);
        assertEq(predicted.code.length, 0, "all-or-nothing: nothing deployed");

        vm.prank(other); // anyone may send it; only the buyer is paid
        address deployed = factory.createAndRefund(
            address(usdc), buyer, seller, AMOUNT, expiryTimestamp, description, owner, externalId, 0
        );
        assertEq(deployed, predicted, "deployed at the address that was paid");
        assertEq(usdc.balanceOf(buyer), buyerBefore, "the buyer has every unit back");
        assertEq(usdc.balanceOf(deployed), 0);
        assertFalse(EscrowContract(deployed).isFunded(), "never started");
    }

    /// A short payment to an undeployed address, after the payout date: the case that was
    /// stuck for good, since neither create path would deploy there.
    function testAShortPaymentAfterThePayoutDateIsRefunded() public {
        bytes32 externalId = keccak256("short-and-late");
        address predicted =
            factory.getContractAddress(address(usdc), buyer, seller, AMOUNT, expiryTimestamp, owner, externalId, 0);
        uint256 buyerBefore = usdc.balanceOf(buyer);
        vm.prank(buyer);
        usdc.transfer(predicted, AMOUNT - 1);
        vm.warp(expiryTimestamp + 1);

        vm.expectRevert(EscrowContractFactory.InvalidExpiryTimestamp.selector);
        factory.createEscrowContract(
            address(usdc), buyer, seller, AMOUNT, expiryTimestamp, description, owner, externalId, 0
        );

        factory.createAndRefund(address(usdc), buyer, seller, AMOUNT, expiryTimestamp, description, owner, externalId, 0);
        assertEq(usdc.balanceOf(buyer), buyerBefore);
    }

    /// The refund goes to the named buyer, never to whoever sent the money or called.
    function testARefundGoesToTheNamedBuyerNotTheSender() public {
        address stranger = makeAddr("stranger");
        bytes32 externalId = keccak256("stranger-paid");
        address predicted =
            factory.getContractAddress(address(usdc), buyer, seller, AMOUNT, expiryTimestamp, owner, externalId, 0);
        usdc.mint(stranger, 10);
        vm.prank(stranger);
        usdc.transfer(predicted, 10);
        uint256 buyerBefore = usdc.balanceOf(buyer);

        vm.prank(stranger);
        factory.createAndRefund(address(usdc), buyer, seller, AMOUNT, expiryTimestamp, description, owner, externalId, 0);
        assertEq(usdc.balanceOf(buyer) - buyerBefore, 10, "to the buyer");
        assertEq(usdc.balanceOf(stranger), 0, "not back to the sender");
    }

    /// Nothing there, nothing deployed.
    function testARefundWithNothingToReturnDeploysNothing() public {
        bytes32 externalId = keccak256("empty");
        address predicted =
            factory.getContractAddress(address(usdc), buyer, seller, AMOUNT, expiryTimestamp, owner, externalId, 0);
        vm.expectRevert(EscrowContract.NoTokensToSweep.selector);
        factory.createAndRefund(address(usdc), buyer, seller, AMOUNT, expiryTimestamp, description, owner, externalId, 0);
        assertEq(predicted.code.length, 0);
    }

    /// The chosen-fee variant lands at the chosen-fee address and refunds there.
    function testRefundAtAChosenFee() public {
        bytes32 externalId = keccak256("fee-late");
        uint256 fee = factory.quoteCreatorFee(address(usdc), AMOUNT) + 1;
        address predicted = factory.getContractAddressWithFee(
            address(usdc), buyer, seller, AMOUNT, expiryTimestamp, owner, externalId, fee, 0
        );
        uint256 buyerBefore = usdc.balanceOf(buyer);
        vm.prank(buyer);
        usdc.transfer(predicted, AMOUNT);
        vm.warp(expiryTimestamp + 1);

        address deployed = factory.createAndRefundWithFee(
            address(usdc), buyer, seller, AMOUNT, expiryTimestamp, description, owner, externalId, fee, 0
        );
        assertEq(deployed, predicted);
        assertEq(usdc.balanceOf(buyer), buyerBefore);
    }

    /// A fresh escrow whose window has already closed is a caller bug, and there is no
    /// stranded money to rescue - so the ordinary entry point still rejects it.
    function testCreateEscrowContractStillRejectsAPastExpiry() public {
        vm.warp(block.timestamp + 100);
        vm.prank(owner);
        vm.expectRevert(EscrowContractFactory.InvalidExpiryTimestamp.selector);
        factory.createEscrowContract(
            address(usdc), buyer, seller, AMOUNT, block.timestamp - 1, description, owner, keccak256("past"), 0
        );
    }

    // ═══════════════════════════════════════════════════════════════════════════
    // The wallet that pays is not the wallet that holds the buyer's rights
    // ═══════════════════════════════════════════════════════════════════════════
    //
    // An ERC20 transfer is a balance entry inside the token contract, so an escrow has no way
    // of knowing who funded it and never asks. BUYER is fixed by the terms its address was
    // derived from, which is what lets a payment link be paid from any wallet at all - and
    // what means the dispute right and any refund stay with the named buyer rather than
    // following the money back to its source.

    /// Funds an escrow from `funder` and brings it into existence around them.
    function _fundedByStranger(address funder, uint256 sent) internal returns (EscrowContract) {
        bytes32 externalId = keccak256("stranger-funded");
        address predicted =
            factory.getContractAddress(address(usdc), buyer, seller, AMOUNT, expiryTimestamp, owner, externalId, 0);

        usdc.mint(funder, sent);
        vm.prank(funder);
        usdc.transfer(predicted, sent);

        vm.prank(funder);
        return EscrowContract(
            factory.createAndActivate(
                address(usdc), buyer, seller, AMOUNT, expiryTimestamp, description, owner, externalId, 0
            )
        );
    }

    function testAnyWalletMayFundAnEscrowWithoutBecomingItsBuyer() public {
        address stranger = makeAddr("stranger");
        EscrowContract escrow = _fundedByStranger(stranger, AMOUNT);

        assertTrue(escrow.isFunded(), "a stranger's money funds it just the same");
        assertEq(escrow.BUYER(), buyer, "the named buyer is unchanged by who paid");
        assertTrue(escrow.BUYER() != stranger, "funding confers nothing");
    }

    function testOnlyTheNamedBuyerMayDispute() public {
        address stranger = makeAddr("stranger");
        EscrowContract escrow = _fundedByStranger(stranger, AMOUNT);

        // Paying for it does not buy the right to dispute it.
        vm.prank(stranger);
        vm.expectRevert(EscrowContract.OnlyBuyer.selector);
        escrow.raiseDispute();

        vm.prank(buyer);
        escrow.raiseDispute();
        assertTrue(escrow.hasActiveDispute(), "the named buyer may");
    }

    /**
     * The consequence worth knowing about: a refund does not go back where the money came
     * from. It goes to BUYER, which is whoever was named when the address was derived.
     */
    function testARefundReturnsToTheNamedBuyerNotTheFunder() public {
        address stranger = makeAddr("stranger");
        EscrowContract escrow = _fundedByStranger(stranger, AMOUNT);
        uint256 escrowAmount = escrow.payoutAmount();

        vm.prank(buyer);
        escrow.raiseDispute();

        uint256 buyerBefore = usdc.balanceOf(buyer);

        // Two matching votes settle it: the buyer's and the arbiter's.
        vm.prank(buyer);
        escrow.submitResolutionVote(100);
        vm.prank(owner);
        escrow.submitResolutionVote(100);

        assertEq(usdc.balanceOf(buyer) - buyerBefore, escrowAmount, "the refund went to the named buyer");
        assertEq(usdc.balanceOf(stranger), 0, "and not to whoever paid");
    }

    /// Short of the amount, there is nothing to activate - and the money waits rather than
    /// being lost. Any later transfer to the same address completes it.
    function testAnUnderfundedEscrowCannotActivateUntilToppedUp() public {
        bytes32 externalId = keccak256("short");
        address predicted =
            factory.getContractAddress(address(usdc), buyer, seller, AMOUNT, expiryTimestamp, owner, externalId, 0);

        vm.prank(buyer);
        usdc.transfer(predicted, AMOUNT - 1);

        vm.prank(owner);
        vm.expectRevert(EscrowContract.InsufficientDirectPayment.selector);
        factory.createAndActivate(address(usdc), buyer, seller, AMOUNT, expiryTimestamp, description, owner, externalId, 0);

        // The shortfall can come from anywhere too.
        address stranger = makeAddr("stranger");
        usdc.mint(stranger, 1);
        vm.prank(stranger);
        usdc.transfer(predicted, 1);

        vm.prank(owner);
        address deployed = factory.createAndActivate(
            address(usdc), buyer, seller, AMOUNT, expiryTimestamp, description, owner, externalId, 0
        );
        assertTrue(EscrowContract(deployed).isFunded(), "topped up, it activates");
    }

    /// An overpayment is recoverable, but only once the escrow has settled - and it too goes
    /// to the named buyer rather than back to the wallet that sent it.
    function testAnOverpaymentReturnsToTheNamedBuyerOnceClaimed() public {
        address stranger = makeAddr("stranger");
        uint256 extra = 1_000_000;
        EscrowContract escrow = _fundedByStranger(stranger, AMOUNT + extra);

        // Still held while the escrow is live.
        vm.expectRevert(EscrowContract.CannotSweepEscrowToken.selector);
        escrow.sweepToken(address(usdc));

        vm.warp(expiryTimestamp + 1);
        escrow.claimFunds();

        uint256 buyerBefore = usdc.balanceOf(buyer);
        escrow.sweepToken(address(usdc));
        assertEq(usdc.balanceOf(buyer) - buyerBefore, extra, "the overpayment returns to the named buyer");
        assertEq(usdc.balanceOf(stranger), 0, "not to whoever sent it");
    }

    function testPredictedAddressMatchesDeployment() public {
        vm.startPrank(owner);

        bytes32 externalId = keccak256("pending-contract-1");

        address predicted =
            factory.getContractAddress(address(usdc), buyer, seller, AMOUNT, expiryTimestamp, owner, externalId, 0);

        address deployed = factory.createEscrowContract(
            address(usdc), buyer, seller, AMOUNT, expiryTimestamp, description, owner, externalId, 0
        );

        // The whole point: the address was knowable before anything was on-chain.
        assertEq(deployed, predicted);

        vm.stopPrank();
    }

    function testExternalIdSeparatesOtherwiseIdenticalEscrows() public {
        vm.startPrank(owner);

        address a = factory.createEscrowContract(
            address(usdc), buyer, seller, AMOUNT, expiryTimestamp, description, owner, keccak256("pending-a"), 0
        );
        address b = factory.createEscrowContract(
            address(usdc), buyer, seller, AMOUNT, expiryTimestamp, description, owner, keccak256("pending-b"), 0
        );

        // Same terms, same block - previously separated by block.timestamp, now by externalId.
        assertTrue(a != b);

        vm.stopPrank();
    }

    function testRedeployingTheSameEscrowReverts() public {
        vm.startPrank(owner);

        bytes32 externalId = keccak256("pending-contract-1");
        factory.createEscrowContract(
            address(usdc), buyer, seller, AMOUNT, expiryTimestamp, description, owner, externalId, 0
        );

        // Clones.cloneDeterministic reverts when the address is already occupied, so a
        // predicted address cannot be quietly taken over after the fact.
        vm.expectRevert();
        factory.createEscrowContract(
            address(usdc), buyer, seller, AMOUNT, expiryTimestamp, description, owner, externalId, 0
        );

        vm.stopPrank();
    }

    /**
     * Every initialize parameter must be in the salt, or an attacker could front-run the
     * deploy of a known address and choose that parameter themselves. Changing any one of
     * them must move the address.
     */
    function testEveryParameterChangesThePredictedAddress() public {
        bytes32 externalId = keccak256("pending-contract-1");
        address base =
            factory.getContractAddress(address(usdc), buyer, seller, AMOUNT, expiryTimestamp, owner, externalId, 0);

        assertTrue(
            base != factory.getContractAddress(address(dai), buyer, seller, AMOUNT, expiryTimestamp, owner, externalId, 0),
            "token must change the address"
        );
        assertTrue(
            base
                != factory.getContractAddress(address(usdc), other, seller, AMOUNT, expiryTimestamp, owner, externalId, 0),
            "buyer must change the address"
        );
        assertTrue(
            base != factory.getContractAddress(address(usdc), buyer, other, AMOUNT, expiryTimestamp, owner, externalId, 0),
            "seller must change the address"
        );
        assertTrue(
            base
                != factory.getContractAddress(
                    address(usdc), buyer, seller, AMOUNT + 1, expiryTimestamp, owner, externalId, 0
                ),
            "amount must change the address"
        );
        assertTrue(
            base
                != factory.getContractAddress(
                    address(usdc), buyer, seller, AMOUNT, expiryTimestamp + 1, owner, externalId, 0
                ),
            "expiry must change the address"
        );
        assertTrue(
            base
                != factory.getContractAddress(address(usdc), buyer, seller, AMOUNT, expiryTimestamp, other, externalId, 0),
            "arbiter must change the address"
        );
        assertTrue(
            base
                != factory.getContractAddress(
                    address(usdc), buyer, seller, AMOUNT, expiryTimestamp, owner, keccak256("other"), 0
                ),
            "externalId must change the address"
        );
    }

    function testArbiterMustBeStatedExplicitly() public {
        vm.prank(owner);
        // address(0) used to mean "default to msg.sender", which made the address
        // unpredictable to everyone but the caller. It is now rejected.
        vm.expectRevert(EscrowContractFactory.InvalidArbiterAddress.selector);
        factory.createEscrowContract(
            address(usdc), buyer, seller, AMOUNT, expiryTimestamp, description, address(0), keccak256("x"), 0
        );
    }

    function testNoFeeThreshold() public {
        vm.startPrank(owner);

        // Test amount at no-fee threshold (1/1000 of one unit)
        // For USDC (6 decimals): 1 unit = 1,000,000, so threshold = 1,000
        uint256 noFeeAmount = 1000; // 1000 microUSDC = 0.001 USDC

        address escrowAddress = factory.createEscrowContract(
            address(usdc), buyer, seller, noFeeAmount, expiryTimestamp, "No fee test", owner, bytes32(uint256(45)), 0
        );

        EscrowContract escrow = EscrowContract(escrowAddress);
        assertEq(escrow.CREATOR_FEE(), 0); // Should be 0 fee

        // Test amount just above threshold - should have minimum fee
        // For USDC minimum fee is 300,000, so amount must be > 300,000
        uint256 smallFeeAmount = 400000; // 0.4 USDC - above threshold and minimum fee

        address escrowAddress2 = factory.createEscrowContract(
            address(usdc), buyer, seller, smallFeeAmount, expiryTimestamp, "Small fee test", owner, bytes32(uint256(44)), 0
        );

        EscrowContract escrow2 = EscrowContract(escrowAddress2);
        uint256 expectedMinFee = 300000; // 30% of 1,000,000
        assertEq(escrow2.CREATOR_FEE(), expectedMinFee); // Should have minimum fee

        vm.stopPrank();
    }

    function testAmountTooSmallForMinFee() public {
        vm.prank(owner);

        // Test amount that's above no-fee threshold but below minimum fee
        // For USDC: no-fee threshold = 1,000, minimum fee = 300,000
        // So amounts between 1,001 and 300,000 should be rejected
        uint256 tooSmallAmount = 200000; // 0.2 USDC - above threshold but can't cover 0.3 USDC min fee

        vm.expectRevert(EscrowContractFactory.AmountTooSmallForMinFee.selector);
        factory.createEscrowContract(
            address(usdc),
            buyer,
            seller,
            tooSmallAmount,
            expiryTimestamp,
            "Too small amount test",
            owner,
            bytes32(uint256(43)), 0
        );
    }

    function testReentrancyProtection() public {
        vm.prank(owner);
        address escrowAddress = factory.createEscrowContract(
            address(usdc), buyer, seller, AMOUNT, expiryTimestamp, description, owner, bytes32(uint256(42)), 0
        );

        assertTrue(escrowAddress != address(0));
    }

    function testAPoorBuyerCanBeNamedButCannotActivate() public {
        // Creation moves no money, so naming a buyer with no balance succeeds ...
        address poorBuyer = address(0x5);
        vm.prank(owner);
        address escrowAddress = factory.createEscrowContract(
            address(usdc), poorBuyer, seller, AMOUNT, expiryTimestamp, description, owner, bytes32(uint256(41)), 0
        );
        assertTrue(escrowAddress != address(0));

        // ... and the escrow simply waits, unfunded, until the full amount arrives.
        vm.expectRevert(EscrowContract.InsufficientDirectPayment.selector);
        EscrowContract(escrowAddress).checkAndActivate();
    }

    function testCustomFeeSweeperInFactory() public {
        // Test factory with custom fee sweeper address
        address customFeeSweeper = address(0x999);

        EscrowContract impl = new EscrowContract(address(0xDEFA17), bytes20(0));
        EscrowContractFactory customFactory =
            new EscrowContractFactory(owner, address(impl), customFeeSweeper, bytes20(0));

        assertEq(customFactory.OWNER(), owner);
        assertEq(customFactory.FEE_SWEEPER(), customFeeSweeper); // Should use custom fee sweeper

        // Create escrow contract and verify it inherits custom fee sweeper
        vm.prank(owner);
        address escrowAddress = customFactory.createEscrowContract(
            address(usdc),
            buyer,
            seller,
            AMOUNT,
            expiryTimestamp,
            "Custom fee sweeper test",
            owner,
            bytes32(uint256(39)), 0
        );

        EscrowContract escrow = EscrowContract(escrowAddress);
        assertEq(escrow.FEE_SWEEPER(), customFeeSweeper); // Escrow should inherit custom fee sweeper
        assertEq(escrow.BUYER(), buyer);
        assertEq(escrow.SELLER(), seller);
        assertEq(escrow.ARBITER(), owner); // ARBITER is the factory caller (owner)
    }

    function testDefaultFeeSweeperWhenAddressZero() public {
        // Test that address(0) defaults to OWNER
        EscrowContract impl = new EscrowContract(address(0xDEFA17), bytes20(0));
        EscrowContractFactory defaultFactory = new EscrowContractFactory(owner, address(impl), address(0), bytes20(0));

        assertEq(defaultFactory.FEE_SWEEPER(), owner); // Should default to owner

        // Create escrow contract and verify it uses owner as fee sweeper
        vm.prank(owner);
        address escrowAddress = defaultFactory.createEscrowContract(
            address(usdc),
            buyer,
            seller,
            AMOUNT,
            expiryTimestamp,
            "Default fee sweeper test",
            owner,
            bytes32(uint256(38)), 0
        );

        EscrowContract escrow = EscrowContract(escrowAddress);
        assertEq(escrow.FEE_SWEEPER(), owner); // Escrow should use owner as fee sweeper
    }

    function testAllEscrowsInheritSameFeeSweeper() public {
        // Test that all escrows from same factory inherit same fee sweeper
        address customFeeSweeper = address(0x888);

        EscrowContract impl = new EscrowContract(address(0xDEFA17), bytes20(0));
        EscrowContractFactory customFactory =
            new EscrowContractFactory(owner, address(impl), customFeeSweeper, bytes20(0));

        vm.startPrank(owner);

        // Create multiple escrow contracts
        address escrow1 = customFactory.createEscrowContract(
            address(usdc), buyer, seller, AMOUNT, expiryTimestamp, "First escrow", owner, bytes32(uint256(37)), 0
        );

        address escrow2 = customFactory.createEscrowContract(
            address(usdc),
            address(0x7),
            address(0x8),
            AMOUNT * 2,
            expiryTimestamp + 1 days,
            "Second escrow",
            owner,
            bytes32(uint256(36)), 0
        );

        vm.stopPrank();

        // Both should have same fee sweeper
        assertEq(EscrowContract(escrow1).FEE_SWEEPER(), customFeeSweeper);
        assertEq(EscrowContract(escrow2).FEE_SWEEPER(), customFeeSweeper);
    }

    function testFeeSweeperReleasesTheFee() public {
        // The fee is set aside at deposit; only the factory's sweeper can release it, to a target it names
        address customFeeSweeper = address(0x777);

        EscrowContract impl = new EscrowContract(address(0xDEFA17), bytes20(0));
        EscrowContractFactory customFactory =
            new EscrowContractFactory(owner, address(impl), customFeeSweeper, bytes20(0));

        vm.prank(owner);
        address escrowAddress = customFactory.createEscrowContract(
            address(usdc), buyer, seller, AMOUNT, expiryTimestamp, "Fee test", owner, bytes32(uint256(35)), 0
        );

        EscrowContract escrow = EscrowContract(escrowAddress);
        uint256 expectedFee = escrow.CREATOR_FEE();

        uint256 feeRecipientBalanceBefore = usdc.balanceOf(customFeeSweeper);

        // Buyer funds by direct transfer
        vm.prank(buyer);
        usdc.transfer(escrowAddress, AMOUNT);
        escrow.checkAndActivate();

        // Nothing is paid out at deposit: the fee is retained in the escrow
        assertEq(usdc.balanceOf(customFeeSweeper), feeRecipientBalanceBefore);
        assertEq(escrow.retainedFee(), expectedFee);

        // Nobody else can release it
        vm.prank(buyer);
        vm.expectRevert(EscrowContract.OnlyFeeSweeper.selector);
        escrow.sweepFees(buyer, 10_000, address(0), 0);

        // The sweeper can, to whatever target it names
        address treasury = address(0x7777);
        vm.prank(customFeeSweeper);
        escrow.sweepFees(treasury, 10_000, address(0), 0);
        assertEq(usdc.balanceOf(treasury), expectedFee);
        assertEq(escrow.retainedFee(), 0);
    }
}
