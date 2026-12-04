// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";
import {EscrowContract} from "./EscrowContract.sol";

/**
 * ═══════════════════════════════════════════════════════════════════════════════════
 *                      🔒 ESCROW FACTORY - SECURITY OVERVIEW 🔒
 * ═══════════════════════════════════════════════════════════════════════════════════
 *
 * This factory creates individual escrow contracts. Each escrow contract it creates
 * has the same security guarantees outlined in EscrowContract.sol.
 *
 * 🔐 FACTORY SECURITY PROMISES:
 * ✅ Only creates legitimate escrow contracts (no malicious code)
 * ✅ Each contract locks money between BUYER and SELLER only
 * ✅ Platform cannot modify contracts after creation
 * ✅ All created contracts follow the same security rules
 *
 * 🛡️ WHAT THIS FACTORY CANNOT DO:
 * ❌ Cannot modify existing escrow contracts
 * ❌ Cannot access money in escrow contracts
 * ❌ Cannot change the BUYER address after creation (the SELLER may reassign only its
 *    own payout address, and only the seller itself can do so - not the factory)
 * ❌ Cannot bypass security mechanisms in individual contracts
 *
 * The factory simply creates secure escrow contracts - it has no power over them afterward.
 *
 * 💳 THE FEE:
 * The factory's rule - max(1% of amount, 0.30 of one token unit), nothing on dust - is
 * public as quoteCreatorFee, so nobody off-chain keeps a copy of it. Every create function
 * charges exactly that, except the ...WithFee variants, where the caller names a fee at or
 * above the rule (and below the amount itself). A chosen fee is committed
 * to in the salt, so an escrow quoted at one fee cannot be occupied at another.
 *
 * 💰 WHERE THE FEE GOES:
 * Nowhere, at first. The escrow SETS IT ASIDE when it is funded and holds it, untouched by
 * every payout, until FEE_SWEEPER releases it with EscrowContract.sweepFees - one call per
 * escrow, naming up to two targets and a basis-point split between them. FEE_SWEEPER is
 * fixed here, once, and stamped into every clone at creation: the factory decides WHO may
 * release fees, and the sweeper decides WHERE each fee goes when it does. Any revenue
 * share with a partner is therefore expressed at sweep time, in the sweeper's call, not
 * baked into the escrow.
 * ═══════════════════════════════════════════════════════════════════════════════════
 */
contract EscrowContractFactory {
    // Custom errors (saves gas compared to require strings)
    error InvalidOwnerAddress();
    error InvalidImplementationAddress();
    error OnlyOwner();
    error InvalidTokenAddress();
    error InvalidBuyerAddress();
    error InvalidSellerAddress();
    error BuyerSellerMustBeDifferent();
    error ArbiterMustBeDistinct();
    error InvalidArbiterAddress();
    error AmountMustBeGreaterThanZero();
    error InvalidExpiryTimestamp();
    error AmountTooSmallForMinFee();
    error CreatorFeeMustBeLessThanAmount();
    error CreatorFeeBelowMinimum(uint256 chosen, uint256 minimum);
    error TokenDecimalsUnreadable(address token);
    error BackstopMaturityTooSoon(uint256 maturity, uint256 earliestAllowed);
    error TokenDecimalsUnsupported(address token, uint8 decimals);

    // 🔒 IMMUTABLE FACTORY SETTINGS: These CANNOT be changed after deployment
    address public immutable OWNER; // Platform address - can create contracts but NOT access money
    address public immutable IMPLEMENTATION; // Template contract - ensures all escrows have same security
    address public immutable FEE_SWEEPER; // The only address that may release escrows' fees via sweepFees (defaults to OWNER if not set)
    bytes20 public immutable GIT_COMMIT; // Commit this factory was built from, stamped at deploy

    // 📢 PUBLIC EVENT: Records every escrow contract creation (permanent blockchain record)
    // Description stored here instead of contract storage to save ~20k gas per deployment
    event ContractCreated(
        address indexed contractAddress,
        address indexed buyer,
        address indexed seller,
        uint256 amount,
        uint256 expiryTimestamp,
        string description
    );

    /**
     * @param _feeSweeper The one address every escrow from this factory lets call sweepFees.
     *        Zero defaults to OWNER, but OWNER is the relayer's hot key - a dedicated key (or
     *        a multisig) keeps a relayer compromise from also being a fee-diversion
     *        compromise. It can direct fees anywhere, so treat it as a treasury key. It is
     *        immutable and stamped into every clone: rotating it means a new factory, and
     *        escrows already created keep the sweeper they were born with.
     * @param _gitCommit The commit the deployed bytecode was built from.
     */
    constructor(address _owner, address _implementation, address _feeSweeper, bytes20 _gitCommit) {
        if (_owner == address(0)) revert InvalidOwnerAddress();
        if (_implementation == address(0)) revert InvalidImplementationAddress();

        OWNER = _owner;
        IMPLEMENTATION = _implementation;
        // Default to OWNER if feeSweeper not specified
        FEE_SWEEPER = _feeSweeper == address(0) ? _owner : _feeSweeper;
        GIT_COMMIT = _gitCommit;
    }

    /**
     * 🏭 CREATE NEW ESCROW CONTRACT
     *
     * 🔒 SECURITY GUARANTEE: This creates a secure escrow contract with the same protections
     *                        outlined in EscrowContract.sol
     *
     * What this function does:
     * ✅ Creates a new escrow contract between BUYER and SELLER
     * ✅ Locks in the BUYER address (immutable); the SELLER may later reassign only its
     *    own payout address via changeRecipient (seller-controlled)
     * ✅ Sets up all security mechanisms to protect both parties
     * ✅ Ensures only BUYER and SELLER can receive the escrowed money
     *
     * 🛡️ SECURITY VERIFICATION:
     * - Each contract is created from the same secure template
     * - Factory cannot modify contracts after creation
     * - All contracts have identical security guarantees
     * - Platform can only facilitate - never access escrowed funds
     */
    /**
     * ⚠️ THE SIGNATURE CHANGED HERE, unlike every previous factory revision.
     *
     * `arbiter` is no longer optional and `externalId` is new, because the escrow address is
     * now a pure function of these arguments (see _salt). A caller that passed address(0) for
     * the arbiter and let the factory substitute msg.sender would get an address nobody but
     * the relayer could have predicted, which defeats the purpose.
     *
     * The arbiter nomination window used after a marketplace sale is still the escrow's
     * NOMINATION_WINDOW constant (72 hours), not a per-escrow parameter — see
     * EscrowContract.NOMINATION_WINDOW for why.
     */
    function createEscrowContract(
        address tokenAddress,
        address buyer,
        address seller,
        uint256 amount,
        uint256 expiryTimestamp,
        string memory description,
        address arbiter,
        bytes32 externalId,
        uint64 deliveryDisputeWindow
    ) external returns (address) {
        return _create(
            Terms(tokenAddress, buyer, seller, amount, expiryTimestamp, arbiter, externalId, 0, deliveryDisputeWindow), description, true
        );
    }

    /**
     * 🏭 CREATE AN ESCROW AT A FEE THE CALLER CHOOSES
     *
     * As createEscrowContract, but charging `creatorFee` rather than the factory's rule.
     * Open to anyone: the fee can only be RAISED (it must be at least quoteCreatorFee, and
     * less than the amount), and every unit of it is set aside for FEE_SWEEPER exactly as
     * the default fee is. There is no cap beyond that: the buyer sees the fee before funding.
     * The fee is in the salt, so this lands at a different address from the same terms at
     * the default fee - see getContractAddressWithFee.
     */
    function createEscrowContractWithFee(
        address tokenAddress,
        address buyer,
        address seller,
        uint256 amount,
        uint256 expiryTimestamp,
        string memory description,
        address arbiter,
        bytes32 externalId,
        uint256 creatorFee,
        uint64 deliveryDisputeWindow
    ) external returns (address) {
        return _create(
            Terms(tokenAddress, buyer, seller, amount, expiryTimestamp, arbiter, externalId, creatorFee, deliveryDisputeWindow),
            description,
            true
        );
    }

    /**
     * 🏭 CREATE AND ACTIVATE — for an address that was funded BEFORE it was deployed.
     *
     * Because the address is counterfactual, a payer can send tokens to it while it is still
     * empty space. Nothing happens when they do: an ERC20 transfer is a ledger update inside
     * the TOKEN contract, so no code runs here and no event of ours fires. Somebody must then
     * send this transaction to bring the escrow into existence on top of those funds.
     *
     * Deploy and activation are one transaction on purpose. checkAndActivate() reverts unless
     * the balance is already there, so this is all-or-nothing: either the escrow exists AND is
     * funded, or the chain state is untouched. There is no window in which a deployed escrow
     * sits unfunded because the second half failed.
     *
     * Permissionless, like checkAndActivate() itself — the parameters are fixed by the salt,
     * so a caller cannot influence where the money goes. Whoever calls it only pays the gas.
     *
     * ⚠️ NOT AFTER THE PAYOUT DATE. The escrow's checkAndActivate refuses then
     *    (CannotActivateAfterExpiry), so this reverts and nothing is deployed. Earlier
     *    factories deployed anyway, landing the escrow funded-and-expired: the seller could
     *    claim at once and the buyer could never dispute, a bargain the buyer never chose.
     *    That was the price of not stranding the money, since a short or refused payment at
     *    an address with no code had no way out. It has one now: createAndRefund deploys
     *    the escrow there and returns the balance to the buyer. A late payment is refunded.
     *
     * Likewise a SHORT payment reverts here (InsufficientDirectPayment), and is refunded
     * with createAndRefund rather than topped up.
     *
     * The factory still passes requireFutureExpiry = false so that the error a caller sees
     * is the escrow's own, which names the reason.
     */
    function createAndActivate(
        address tokenAddress,
        address buyer,
        address seller,
        uint256 amount,
        uint256 expiryTimestamp,
        string memory description,
        address arbiter,
        bytes32 externalId,
        uint64 deliveryDisputeWindow
    ) external returns (address clone) {
        clone = _create(
            Terms(tokenAddress, buyer, seller, amount, expiryTimestamp, arbiter, externalId, 0, deliveryDisputeWindow), description, false
        );
        EscrowContract(clone).checkAndActivate();
    }

    /// 🏭 CREATE AND ACTIVATE AT A CHOSEN FEE — the late-funding path for createEscrowContractWithFee.
    function createAndActivateWithFee(
        address tokenAddress,
        address buyer,
        address seller,
        uint256 amount,
        uint256 expiryTimestamp,
        string memory description,
        address arbiter,
        bytes32 externalId,
        uint256 creatorFee,
        uint64 deliveryDisputeWindow
    ) external returns (address clone) {
        clone = _create(
            Terms(tokenAddress, buyer, seller, amount, expiryTimestamp, arbiter, externalId, creatorFee, deliveryDisputeWindow),
            description,
            false
        );
        EscrowContract(clone).checkAndActivate();
    }

    /**
     * 💸 CREATE AND REFUND — for an address that was paid but must not start.
     *
     * A payer can send money to an escrow's address before it exists. If that payment is
     * short (below AMOUNT) or late (the payout date has passed), it can never activate, and
     * since the address holds no code nothing could move it. This deploys the escrow there,
     * unactivated, and sweeps the whole balance of the escrow token to the BUYER in the same
     * transaction.
     *
     * Permissionless, like createAndActivate: the parameters are fixed by the salt and
     * sweepToken only ever pays the named BUYER, so a caller cannot redirect anything. Past
     * payout dates are accepted, because that is exactly when it is needed.
     *
     * It also refunds a full, on-time payment that nobody has activated yet. That is the
     * buyer's money until the escrow starts, so it may go back: whoever activates first
     * decides. Callers must therefore treat only an ACTIVATED escrow (isFunded) as paid.
     *
     * Reverts with NoTokensToSweep, deploying nothing, when there is nothing to return.
     * Once deployed by either function, the escrow lives at that address; a later payment
     * there can be activated (if on time and in full) or swept directly with sweepToken.
     */
    function createAndRefund(
        address tokenAddress,
        address buyer,
        address seller,
        uint256 amount,
        uint256 expiryTimestamp,
        string memory description,
        address arbiter,
        bytes32 externalId,
        uint64 deliveryDisputeWindow
    ) external returns (address clone) {
        clone = _create(
            Terms(tokenAddress, buyer, seller, amount, expiryTimestamp, arbiter, externalId, 0, deliveryDisputeWindow), description, false
        );
        EscrowContract(clone).sweepToken(tokenAddress);
    }

    /// 💸 CREATE AND REFUND AT A CHOSEN FEE — the refund path for createEscrowContractWithFee.
    function createAndRefundWithFee(
        address tokenAddress,
        address buyer,
        address seller,
        uint256 amount,
        uint256 expiryTimestamp,
        string memory description,
        address arbiter,
        bytes32 externalId,
        uint256 creatorFee,
        uint64 deliveryDisputeWindow
    ) external returns (address clone) {
        clone = _create(
            Terms(tokenAddress, buyer, seller, amount, expiryTimestamp, arbiter, externalId, creatorFee, deliveryDisputeWindow),
            description,
            false
        );
        EscrowContract(clone).sweepToken(tokenAddress);
    }

    /**
     * The address of an escrow with these parameters, whether or not it exists yet.
     *
     * The services ask THIS for every address (an eth_call, no gas) rather than repeating the
     * CREATE2 arithmetic themselves, so a change to the salt can never leave a copy behind.
     */
    function getContractAddress(
        address tokenAddress,
        address buyer,
        address seller,
        uint256 amount,
        uint256 expiryTimestamp,
        address arbiter,
        bytes32 externalId,
        uint64 deliveryDisputeWindow
    ) external view returns (address) {
        return Clones.predictDeterministicAddress(
            IMPLEMENTATION,
            _salt(Terms(tokenAddress, buyer, seller, amount, expiryTimestamp, arbiter, externalId, 0, deliveryDisputeWindow)),
            address(this)
        );
    }

    /**
     * ✅ WOULD THESE TERMS BE ACCEPTED IF THEY WERE SET RIGHT NOW? Reverts with the reason if
     * not; returns the escrow's address if so. A view: asking costs an eth_call, no gas.
     *
     * It answers with the address, and not with nothing, so that "accepted" can never be
     * confused with no answer at all: a call to an address that holds no factory also comes
     * back empty. The address is the one getContractAddress (or getContractAddressWithFee,
     * for a chosen fee) gives for the same terms.
     *
     * An escrow's terms are set when its address is first worked out (getContractAddress),
     * usually before anything is deployed, so there is no transaction at that moment for a
     * rule to live in. Whoever sets the terms asks this first. It applies every rule
     * createEscrowContract applies, including the ones that only make sense at that moment:
     * the payout date is in the future and, in delivery mode, at least
     * EscrowContract.MIN_BACKSTOP_MATURITY away.
     *
     * ⚠️ ASK IT ONCE, WHEN THE TERMS ARE SET - not again later. Terms that were valid then
     *    stay valid: money that lands ten days on starts an escrow with ninety days left.
     *    getContractAddress deliberately does not check any of this, so the address of an
     *    existing agreement can always be worked out again.
     *
     * ⚠️ ASK IT BEFORE ANYONE IS TOLD THE ADDRESS. Terms initialize would refuse can never be
     *    deployed, not even by createAndRefund, so money sent to their address has no way out.
     *
     * creatorFee is 0 for the factory's rule, as in the ...WithFee functions.
     */
    function validateNewTerms(
        address tokenAddress,
        address buyer,
        address seller,
        uint256 amount,
        uint256 expiryTimestamp,
        address arbiter,
        bytes32 externalId,
        uint256 creatorFee,
        uint64 deliveryDisputeWindow
    ) external view returns (address) {
        Terms memory t =
            Terms(tokenAddress, buyer, seller, amount, expiryTimestamp, arbiter, externalId, creatorFee, deliveryDisputeWindow);
        _validate(t, true);
        _validateFee(t);
        // The default fee has rules of its own (a readable token, an amount that covers the
        // minimum); a chosen fee was just checked against the same calculation.
        if (creatorFee == 0) _calculateCreatorFee(tokenAddress, amount);
        return Clones.predictDeterministicAddress(IMPLEMENTATION, _salt(t), address(this));
    }

    /// The address of an escrow created with createEscrowContractWithFee / createAndActivateWithFee.
    function getContractAddressWithFee(
        address tokenAddress,
        address buyer,
        address seller,
        uint256 amount,
        uint256 expiryTimestamp,
        address arbiter,
        bytes32 externalId,
        uint256 creatorFee,
        uint64 deliveryDisputeWindow
    ) external view returns (address) {
        return Clones.predictDeterministicAddress(
            IMPLEMENTATION,
            _salt(Terms(tokenAddress, buyer, seller, amount, expiryTimestamp, arbiter, externalId, creatorFee, deliveryDisputeWindow)),
            address(this)
        );
    }

    /**
     * 💳 The fee every default create function charges on `amount` of `tokenAddress`, and the
     * minimum a ...WithFee caller may choose. Reverts AmountTooSmallForMinFee where creating
     * the escrow would revert. A view: asking costs an eth_call, no gas. This is the only
     * statement of the rule - services quote fees by asking it, never by copying it.
     */
    function quoteCreatorFee(address tokenAddress, uint256 amount) external view returns (uint256) {
        return _calculateCreatorFee(tokenAddress, amount);
    }

    /**
     * 🔐 THE SALT — and why every initialize parameter is in it.
     *
     * initialize() on the clone is `external` with no caller restriction; its only guard is
     * that it runs once. So whoever deploys a given address first chooses that escrow's terms.
     * Because the salt now has to be predictable (that is the whole point), the address is no
     * longer a secret, and "deploy it first" is something anyone can attempt.
     *
     * That is safe ONLY while every parameter initialize() consumes is committed to here: an
     * attacker who wants a different buyer, seller, amount, expiry or arbiter necessarily
     * computes a different salt, and therefore a different address, and therefore cannot
     * occupy this one. Front-running collapses into building exactly the escrow that was
     * asked for, at the attacker's own gas expense.
     *
     * ⚠️ If a parameter is ever added to initialize(), it MUST be added here too.
     *    (deliveryDisputeWindow was, and is: see the first branch below.)
     *
     * A chosen fee is (createEscrowContractWithFee): appended when non-zero, so the same
     * terms at a chosen fee land at a different address from the default, and nobody can
     * pre-deploy a quoted address at a different fee. At the default fee the encoding is
     * unchanged, so every existing address stays where it was.
     *
     * FEE_SWEEPER is NOT in it: it is a factory immutable, already pinned by the factory
     * address that CREATE2 hashes in.
     *
     * `description` is deliberately absent: it is advisory metadata, emitted in the event and
     * never stored, and it feeds no permission or fund-flow decision. Keeping it out also
     * keeps this an unambiguous encoding of fixed-size values — abi.encodePacked over mixed
     * dynamic types is where hash-collision footguns live.
     *
     * `externalId` is opaque to this contract: any value unique per intended escrow. Callers
     * use the pending contract's id, which exists before payment and is therefore known to
     * both sides at prediction time. It is what lets two escrows with otherwise identical
     * terms occupy different addresses.
     */
    function _salt(Terms memory t) internal pure returns (bytes32) {
        // 📦 Delivery mode: the window is an initialize parameter, so it is committed to
        // here like the rest - the same terms with and without the mode, or at two
        // different windows, are different escrows at different addresses. abi.encode
        // (nine full words) so this can never share a length with the packed encodings
        // below; the fee is always present here, zero meaning the factory's rule.
        if (t.deliveryDisputeWindow != 0) {
            return keccak256(
                abi.encode(
                    t.tokenAddress,
                    t.buyer,
                    t.seller,
                    t.amount,
                    t.expiryTimestamp,
                    t.arbiter,
                    t.externalId,
                    t.creatorFee,
                    t.deliveryDisputeWindow
                )
            );
        }
        // A chosen fee is appended (32 bytes), so the two encodings never share a length
        // and cannot collide.
        if (t.creatorFee != 0) {
            return keccak256(
                abi.encodePacked(
                    t.tokenAddress,
                    t.buyer,
                    t.seller,
                    t.amount,
                    t.expiryTimestamp,
                    t.arbiter,
                    t.externalId,
                    t.creatorFee
                )
            );
        }
        return keccak256(
            abi.encodePacked(t.tokenAddress, t.buyer, t.seller, t.amount, t.expiryTimestamp, t.arbiter, t.externalId)
        );
    }

    function _validate(Terms memory t, bool requireFutureExpiry) internal view {
        if (t.tokenAddress == address(0)) revert InvalidTokenAddress();
        if (t.buyer == address(0)) revert InvalidBuyerAddress();
        if (t.seller == address(0)) revert InvalidSellerAddress();
        if (t.buyer == t.seller) revert BuyerSellerMustBeDifferent();
        if (t.amount == 0) revert AmountMustBeGreaterThanZero();
        if (requireFutureExpiry && t.expiryTimestamp != 0 && t.expiryTimestamp <= block.timestamp) {
            revert InvalidExpiryTimestamp();
        }
        // No msg.sender default any more. The arbiter is in the salt, so it has to be a value
        // the caller states and a client can reproduce — silently substituting the relayer
        // would make the address unpredictable to everyone except the relayer itself.
        if (t.arbiter == address(0)) revert InvalidArbiterAddress();
        // The arbiter must be an independent third party. Sharing the arbiter address
        // with the buyer or seller would hand that party 2-of-3 dispute votes. This
        // also blocks the footgun of a buyer/seller creating their own escrow and
        // defaulting the arbiter to themselves.
        if (t.arbiter == t.buyer || t.arbiter == t.seller) revert ArbiterMustBeDistinct();

        // 📦 Delivery mode. The escrow's initialize enforces the first two itself; they are
        // repeated here, with the escrow's own errors and its own figures, so that
        // validateNewTerms can refuse such terms before anyone is given an address for them.
        if (t.deliveryDisputeWindow != 0) {
            EscrowContract implementation = EscrowContract(IMPLEMENTATION);
            uint64 minimumWindow = implementation.MIN_DELIVERY_DISPUTE_WINDOW();
            if (t.deliveryDisputeWindow < minimumWindow) {
                revert EscrowContract.DeliveryDisputeWindowTooShort(t.deliveryDisputeWindow, minimumWindow);
            }
            if (t.expiryTimestamp == 0) revert EscrowContract.DeliveryModeNeedsPayoutDate();
            // The backstop must be far enough away WHEN THE TERMS ARE SET. requireFutureExpiry
            // is exactly that moment: createEscrowContract and validateNewTerms. The functions
            // that deploy onto money already sent (createAndActivate, createAndRefund) pass
            // false, because the terms were set earlier and time has rightly moved on.
            if (requireFutureExpiry) {
                uint256 earliestAllowed = block.timestamp + implementation.MIN_BACKSTOP_MATURITY();
                if (t.expiryTimestamp < earliestAllowed) {
                    revert BackstopMaturityTooSoon(t.expiryTimestamp, earliestAllowed);
                }
            }
        }
    }

    /**
     * Terms bundled into a struct rather than passed flat: every one of them has to stay
     * live right through the initialize() call below, and eight loose stack slots plus the
     * call arguments overflows the stack with via_ir off. The external signatures stay flat.
     */
    struct Terms {
        address tokenAddress;
        address buyer;
        address seller;
        uint256 amount;
        uint256 expiryTimestamp;
        address arbiter;
        bytes32 externalId;
        /// 0 = the factory's rule (quoteCreatorFee); otherwise the fee the caller chose.
        uint256 creatorFee;
        /// 0 = not in delivery mode; otherwise the buyer's dispute window, in seconds, that
        /// starts when the seller marks delivery. The escrow enforces its minimum.
        uint64 deliveryDisputeWindow;
    }

    /**
     * A chosen fee: never below the factory's rule, and less than the amount (the escrow
     * refuses one that would leave nothing to escrow; said here, before anything is cloned).
     * No upper cap otherwise.
     */
    function _validateFee(Terms memory t) internal view {
        if (t.creatorFee == 0) return;
        uint256 minimum = _calculateCreatorFee(t.tokenAddress, t.amount);
        if (t.creatorFee < minimum) revert CreatorFeeBelowMinimum(t.creatorFee, minimum);
        if (t.creatorFee >= t.amount) revert CreatorFeeMustBeLessThanAmount();
    }

    function _create(Terms memory t, string memory description, bool requireFutureExpiry)
        internal
        returns (address clone)
    {
        _validate(t, requireFutureExpiry);
        _validateFee(t);

        // 🏭 Create from the secure template, at the address the salt determines
        clone = Clones.cloneDeterministic(IMPLEMENTATION, _salt(t));

        uint256 creatorFee = t.creatorFee != 0 ? t.creatorFee : _calculateCreatorFee(t.tokenAddress, t.amount);

        // 🔒 Initialize with IMMUTABLE security settings
        // Note: description is NOT passed to initialize - only emitted in event
        EscrowContract(clone)
            .initialize(
                t.tokenAddress, // ERC20 token to be used for this escrow
                t.buyer, // ONLY this address can dispute; refunds go to it (anyone may fund)
                t.seller, // ONLY this address can receive funds (with buyer)
                t.arbiter, // Arbiter - can vote on disputes but NOT take money
                t.amount,
                t.expiryTimestamp,
                creatorFee, // Platform fee (transparent and upfront); set aside at funding
                FEE_SWEEPER, // The only address that can release that fee (sweepFees)
                t.deliveryDisputeWindow // 0 = not in delivery mode
            );

        // 📝 Record this contract creation permanently on blockchain
        emit ContractCreated(clone, t.buyer, t.seller, t.amount, t.expiryTimestamp, description);

        // ✅ SECURITY CONFIRMATION: The new contract now has all the security guarantees
        //    described in EscrowContract.sol. Factory has no further control over it.
    }

    /// The token's own decimals(), or a revert naming the token when it cannot be read.
    function _tokenDecimals(address tokenAddress) private view returns (uint8) {
        try IERC20Metadata(tokenAddress).decimals() returns (uint8 d) {
            return d;
        } catch {
            revert TokenDecimalsUnreadable(tokenAddress);
        }
    }

    /**
     * Calculates the creator fee for a given token and amount.
     * - Amounts at or below 1/1000 of one token unit: zero fee.
     * - Otherwise: max(1% of amount, 30% of one token unit).
     *   Reverts if the amount is too small to cover the minimum fee.
     */
    function _calculateCreatorFee(address tokenAddress, uint256 amount) internal view returns (uint256) {
        // The fee is counted in units of the token, so it cannot be worked out without the
        // token's own decimals(). A read that fails is a failure, not an answer: earlier
        // factories assumed 18 decimals when it did, and charged a fee measured against a
        // token they had not read. This one refuses. A token that does not answer decimals()
        // (it is an optional ERC20 extension) cannot be escrowed here. Nor can one answering
        // more than 36, where 10**decimals stops being a usable unit.
        uint8 decimals = _tokenDecimals(tokenAddress);
        if (decimals > 36) revert TokenDecimalsUnsupported(tokenAddress, decimals);

        uint256 oneUnit = 10 ** decimals;
        uint256 noFeeThreshold = oneUnit / 1000;

        if (amount <= noFeeThreshold) return 0;

        uint256 minFee = (oneUnit * 30) / 100;
        if (amount <= minFee) revert AmountTooSmallForMinFee();

        uint256 onePercentFee = amount / 100;
        uint256 fee = onePercentFee > minFee ? onePercentFee : minFee;

        if (fee >= amount) revert CreatorFeeMustBeLessThanAmount();
        return fee;
    }
}
