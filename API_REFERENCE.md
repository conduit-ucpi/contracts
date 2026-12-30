# contracts reference

Describes `main` at commit `4d802ae` (2026-12-21).

## What it is for

Solidity source (Foundry project) for the Stabledrop on-chain contracts: the single-recipient escrow and its factory, the completion (fan-out) escrow and its factory, and the liquidity marketplace (per-offer vault and its factory). It also holds the deploy scripts, the deploy workflows, the checked-in ABIs and the record of deployed addresses.

## What it owns

- The escrow rules: who may be paid, the states, the dispute vote, payout time, delivery mode, arbiter seat rules, recipient transfer rules.
- The escrow address derivation (CREATE2 salt) and the fee rule. Both live in `EscrowContractFactory`; ask its views (`getContractAddress*`, `validateNewTerms`, `quoteCreatorFee`) instead of recomputing.
- The limits: `MIN_DELIVERY_DISPUTE_WINDOW`, `MIN_BACKSTOP_MATURITY`, `NOMINATION_WINDOW`, `ARBITER_SILENCE_TIMEOUT`, `RECIPIENT_APPROVAL_TTL`, marketplace `MAX_FEE_BPS`.
- The EIP-712 message types for signed calls.
- The ABIs (`*.abi.json` at the root) that other repositories copy.
- `DEPLOYMENT_ADDRESSES.md`: the record of what is deployed where. This reference does not restate which version is live; read that file. It records Base mainnet only and says no other network has a tracked deployment.

All amounts are in the token's smallest unit. All timestamps and durations are in seconds (UNIX time). Percentages are whole numbers 0-100 of the amount refunded to the buyer. Basis points are out of 10000.

## Interface

Six deployable contracts in `src/`. Escrows and vaults are ERC-1167 clones of an implementation; the implementation itself cannot be initialised or used.

### EscrowContract (`src/EscrowContract.sol`)

Constructor: `(address _defaultArbiter, bytes20 _gitCommit)`. Both become immutables shared by every clone.

States (`_state`, private; read through `getContractInfo` or the views): 0 unfunded, 1 funded, 2 disputed, 4 claimed. 3 is never assigned. 255 marks the implementation.

Transitions: 0 to 1 (`checkAndActivate`, expiry not 0); 0 to 4 (`checkAndActivate`, expiry 0, instant transfer to seller); 1 to 2 (`raiseDispute`); 1 to 4 (`claimFunds`); 2 to 4 (two matching votes).

Constants: `MIN_DELIVERY_DISPUTE_WINDOW` 72 hours; `MIN_BACKSTOP_MATURITY` 100 days (enforced by the factory, not the escrow); `NOMINATION_WINDOW` 72 hours; `ARBITER_SILENCE_TIMEOUT` 30 days; `RECIPIENT_APPROVAL_TTL` 5 minutes; `BPS_DENOMINATOR` 10000. Vote value 255 means "not voted"; `resolvedBuyerPercentage` 255 means "no dispute resolution".

Public state getters: `FACTORY`, `tokenAddress`, `BUYER`, `SELLER`, `ARBITER`, `FEE_SWEEPER`, `AMOUNT` (gross, includes fee), `EXPIRY_TIMESTAMP` (0 = instant transfer; the backstop in delivery mode), `CREATOR_FEE`, `createdAt`, `deliveryDisputeWindow` (0 = not delivery mode), `deliveredAt`, `ORIGINAL_SELLER` (set only in delivery mode), `resolutionVotes(address)`, `consensusReached`, `hasBeenSold`, `recipientOperator`, `recipientApprovalExpiry`, `approvedRecipientTarget`, `DEFAULT_ARBITER`, `GIT_COMMIT`, `nominationDeadline`, `lastArbiterActionAt`, `nominatedByBuyer`, `nominatedByRecipient`, `resolvedBuyerPercentage`, `recipientNonce`, `retainedFee`, `signedCallUsed(signer, nonce)`.

"Party or signed" below means the named party calls directly, or signs and anyone delivers through `executeSigned`.

| Function | Who may call | What it does |
|---|---|---|
| `initialize(address token, address buyer, address seller, address arbiter, uint256 amount, uint256 expiryTimestamp, uint256 creatorFee, address feeSweeper, uint64 deliveryDisputeWindow)` | Anyone, once per clone; caller becomes `FACTORY` | Sets terms. Rejects zero addresses, buyer = seller, arbiter = a party, a party = `DEFAULT_ARBITER`, fee >= amount, window below the minimum, delivery mode with expiry 0. |
| `checkAndActivate()` | Anyone | The only funding path. Needs token balance >= `AMOUNT` and, unless expiry is 0, time before `EXPIRY_TIMESTAMP`. Sets the fee aside (`retainedFee`). Expiry 0: pays `AMOUNT - CREATOR_FEE` to the seller at once. |
| `claimFunds()` | Anyone | State 1 and `block.timestamp >= payoutTime()`: pays `AMOUNT - CREATOR_FEE` to `SELLER`. |
| `raiseDispute()` | Buyer or signed | State 1, expiry not 0, before `payoutTime()`. Opens the nomination window if the arbiter seat is empty, else starts the eviction clock. |
| `submitResolutionVote(uint256 buyerPercentage)` | Buyer, seller, seated arbiter, or signed | State 2. Votes can change until two match; then the split executes: buyer gets `payout * pct / 100`, seller the rest. |
| `markDelivered()` | `ORIGINAL_SELLER` or signed | Delivery mode only, state 1, once, before `EXPIRY_TIMESTAMP`. Sets `deliveredAt`. |
| `changeRecipient(address newSeller)` | Current seller or signed | State 1 only (not disputed). New seller may not be zero, current seller, buyer, arbiter or `DEFAULT_ARBITER`. Bumps `recipientNonce`, clears any approval. |
| `approveRecipientTransfer(address operator, address newRecipient)` | Current seller or signed | State 1. One-shot approval for one operator and one destination, valid `RECIPIENT_APPROVAL_TTL`. Operator zero revokes. |
| `transferRecipientFrom(address newRecipient)` | The approved operator | Executes the approved move, sets `hasBeenSold`, empties the arbiter seat. |
| `nominateArbiter(address candidate)` | Buyer or current seller, or signed | State 1 or 2. When both nominate the same address it is seated at once, replacing any incumbent. Candidate may not be zero, a party or the seated arbiter. |
| `seatDefaultArbiter()` | Anyone | State 2, seat empty, after `nominationDeadline`: seats `DEFAULT_ARBITER`. |
| `evictArbiter()` | Buyer or current seller, or signed | State 2, arbiter seated and silent longer than `ARBITER_SILENCE_TIMEOUT`. Empties the seat, restarts the nomination window. |
| `resignArbiter()` | Seated arbiter or signed | State 1 or 2. Empties the seat, restarts the nomination window. |
| `sweepFees(address target1, uint16 bps1, address target2, uint16 bps2)` | `FEE_SWEEPER` only (not signable) | Releases the whole retained fee once, split by basis points that must sum to 10000. Independent of state after funding. |
| `sweepToken(address token)` | Anyone | Sends the balance of `token` to `BUYER`. For the escrow token only in state 0 or 4, and never the retained fee. |
| `executeSigned(address signer, bytes call, uint256 nonce, uint256 deadline, bytes signature)` | Anyone | Runs `call` as `signer` if the EIP-712 signature is valid (ERC-1271 accepted). Nonces are unordered, single use. |
| `cancelSignedCall(uint256 cancelledNonce)` | Any address for its own nonce, or signed | Spends a nonce so a signature cannot run. |

Views: `payoutTime()` (`EXPIRY_TIMESTAMP`, or the earlier of that and `deliveredAt + deliveryDisputeWindow` once delivery is marked); `getContractInfo()` returns `(buyer, seller, amount, expiryTimestamp, currentState uint8, currentTimestamp, creatorFee, createdAt, tokenAddress, deliveryDisputeWindow uint64, deliveredAt uint64, payoutTime)`; `isExpired()`, `canClaim()`, `canDispute()`, `isFunded()` (state >= 1), `canDeposit()` (state 0), `isDisputed()`, `isClaimed()`; marketplace adapters `recipient()`, `maturity()` (= `payoutTime()`), `hasActiveDispute()`, `token()`, `payoutAmount()` (`AMOUNT - CREATOR_FEE`); `signedCallDomainSeparator()`.

Signed calls: EIP-712 domain `name "Stabledrop"`, `version "1"`, `chainId`, `verifyingContract` = the escrow. Message types (fields are the function arguments, then `nonce`, `deadline`): `RaiseDispute`, `Vote(uint256 refundToBuyerPercent,...)`, `NominateArbiter(address candidate,...)`, `EvictArbiter`, `ResignArbiter`, `ChangeRecipient(address newRecipient,...)`, `ApproveRecipientTransfer(address operator,address newRecipient,...)`, `MarkDelivered`, `CancelSignedCall(uint256 cancelledNonce,...)`. No other function can be signed for.

Events: `FundsDeposited(buyer, escrowAmount, timestamp)`; `FeeRetained(feeAmount, timestamp)`; `FeesSwept(target indexed, bps, amount, timestamp)`; `DisputeRaised(timestamp)`; `DisputeResolved(buyerPercentage, sellerPercentage, timestamp)`; `FundsClaimed(recipient, amount, timestamp)`; `VoteSubmitted(voter indexed, buyerPercentage)`; `TokensSwept(token indexed, recipient indexed, amount)`; `RecipientChanged(previousSeller indexed, newSeller indexed, timestamp)`; `RecipientTransferApproved(operator indexed, newRecipient indexed, expiry)`; `ArbiterUnseated(previousArbiter indexed)`; `ArbiterNominated(nominator indexed, candidate indexed)`; `ArbiterSeated(arbiter indexed, byAgreement)`; `ArbiterEvicted(previousArbiter indexed)`; `ArbiterReplaced(previousArbiter indexed, newArbiter indexed)`; `ArbiterResigned(previousArbiter indexed)`; `DeliveryMarked(escrow indexed, deliveredAt, payoutTime)`; `SignedCallExecuted(signer indexed, nonce, selector)`; `SignedCallCancelled(signer indexed, nonce)`.

Errors: `AlreadyInitialized`, `ImplementationCannotBeInitialized`, `InvalidTokenAddress`, `InvalidBuyerAddress`, `InvalidSellerAddress`, `InvalidArbiterAddress`, `InvalidFeeSweeperAddress`, `BuyerSellerMustBeDifferent`, `ArbiterMustBeDistinct`, `CreatorFeeMustBeLessThanAmount`, `NotInitialized`, `OnlyBuyer`, `OnlySeller`, `NotApprovedOperator`, `ApprovedTargetMismatch`, `RecipientApprovalExpired`, `CannotChangeRecipientDuringDispute`, `RecipientUnchanged`, `OnlyArbiter`, `AlreadyFundedOrClaimed`, `CannotDisputeInstantTransfer`, `CannotDisputeAfterExpiry`, `CannotActivateAfterExpiry`, `NotFundedOrAlreadyProcessed`, `InstantTransferAlreadyCompleted`, `NotExpiredYet`, `ConsensusAlreadyReached`, `InvalidPercentage`, `NotAuthorizedToVote`, `ContractMustBeDisputed`, `InsufficientDirectPayment`, `CannotSweepEscrowToken`, `NoTokensToSweep`, `OnlyFeeSweeper`, `NoFeesToSweep`, `InvalidSweepTarget`, `InvalidSweepBps`, `InvalidDefaultArbiterAddress`, `NotDisputeParty(address)`, `ArbiterAlreadySeated(address)`, `NoArbiterSeated`, `ArbiterNotSilent(uint256 lastActionAt)`, `NominationWindowStillOpen(uint256 deadline)`, `InvalidArbiterCandidate(address)`, `PartyCannotBeDefaultArbiter`, `DeliveryDisputeWindowTooShort(uint256 window, uint256 minimum)`, `DeliveryModeNeedsPayoutDate`, `DeliveryModeOff`, `OnlyOriginalSeller`, `DeliveryAlreadyMarked(uint256)`, `CannotMarkDeliveredDuringDispute`, `CannotMarkDeliveredAfterPayoutTime`, `SignedCallExpired`, `SignedCallAlreadyUsed`, `SignedCallNotSignedBy(address)`, `SignedCallNotAllowed(bytes4)`, `SignedCallMalformed`.

### EscrowContractFactory (`src/EscrowContractFactory.sol`)

Constructor: `(address _owner, address _implementation, address _feeSweeper, bytes20 _gitCommit)`. Immutables: `OWNER`, `IMPLEMENTATION`, `FEE_SWEEPER` (owner when passed zero), `GIT_COMMIT`. No function is restricted to `OWNER`; every function below may be called by anyone.

Shared arguments, in order: `tokenAddress, buyer, seller, amount, expiryTimestamp, [description,] arbiter, bytes32 externalId, [uint256 creatorFee,] uint64 deliveryDisputeWindow`. `description` is only emitted, never stored. `creatorFee` 0 means the default fee.

| Function | What it does |
|---|---|
| `createEscrowContract(...)` / `createEscrowContractWithFee(...)` | Deploys and initialises the clone. Requires a future expiry (or 0). Returns the address. |
| `createAndActivate(...)` / `createAndActivateWithFee(...)` | Deploys, then calls `checkAndActivate`. For an address already paid. No future-expiry check in the factory; the escrow refuses a passed expiry. |
| `createAndRefund(...)` / `createAndRefundWithFee(...)` | Deploys, then calls `sweepToken(tokenAddress)` to return a payment to the buyer. |
| `getContractAddress(...)` / `getContractAddressWithFee(...)` (view) | Predicted clone address. No validation. |
| `validateNewTerms(..., creatorFee, deliveryDisputeWindow)` (view) | Runs every creation check as of now and returns the predicted address; reverts with the creation error otherwise. |
| `quoteCreatorFee(address tokenAddress, uint256 amount)` (view) | The default (minimum) fee. |

Fee rule, with `unit = 10 ** decimals`: amount <= `unit / 1000` gives fee 0; otherwise amount must exceed `0.30 unit` and the fee is the larger of 1% of amount and `0.30 unit`. A chosen fee must be at least that and below the amount. Decimals above 36 or unreadable are refused.

Salt: three shapes, chosen by which of `deliveryDisputeWindow` and `creatorFee` are non-zero, over `(token, buyer, seller, amount, expiry, arbiter, externalId[, creatorFee[, deliveryDisputeWindow]])`. Do not reproduce it off-chain.

Delivery mode checks (window not 0): window >= `MIN_DELIVERY_DISPUTE_WINDOW`; expiry not 0; on `createEscrowContract*` and `validateNewTerms`, expiry >= now + `MIN_BACKSTOP_MATURITY`.

Event: `ContractCreated(contractAddress indexed, buyer indexed, seller indexed, amount, expiryTimestamp, description)`.

Errors: `InvalidOwnerAddress`, `InvalidImplementationAddress`, `OnlyOwner` (declared, never used), `InvalidTokenAddress`, `InvalidBuyerAddress`, `InvalidSellerAddress`, `BuyerSellerMustBeDifferent`, `ArbiterMustBeDistinct`, `InvalidArbiterAddress`, `AmountMustBeGreaterThanZero`, `InvalidExpiryTimestamp`, `AmountTooSmallForMinFee`, `CreatorFeeMustBeLessThanAmount`, `CreatorFeeBelowMinimum(uint256 chosen, uint256 minimum)`, `TokenDecimalsUnreadable(address)`, `BackstopMaturityTooSoon(uint256 maturity, uint256 earliestAllowed)`, `TokenDecimalsUnsupported(address, uint8)`. Also reverts with the escrow's `DeliveryDisputeWindowTooShort` and `DeliveryModeNeedsPayoutDate`.

### OfferVaultFactory (`src/OfferVaultFactory.sol`)

`Ownable2Step`, `Pausable`. Constructor: `(vaultImplementation, trustedImplementation, initialFeeRateBps, initialMinOfferBps, initialDefaultOfferDuration, initialFeeRecipient, initialOwner)`. Immutables: `VAULT_IMPLEMENTATION`, `TRUSTED_IMPLEMENTATION`, `EXPECTED_ESCROW_CODEHASH` (the ERC-1167 clone codehash of the trusted escrow implementation). Settings: `feeRateBps`, `minOfferBps`, `defaultOfferDuration`, `feeRecipient`. Constants: `MAX_FEE_BPS` 1000, `BPS_DENOMINATOR` 10000. The factory holds no offer funds.

| Function | Who | What it does |
|---|---|---|
| `createOffer(address escrowContract, address lp, uint256 offerAmount, uint256 holdback, uint256 offerDurationSeconds)` | Anyone, when not paused | Deploys an `OfferVault` clone in `PENDING`. Requires: escrow codehash trusted; maturity not 0; funded, undisputed, unclaimed; offer expiry before maturity; `lp` not seller, buyer or arbiter; offer >= `minimumOffer`; `fee + holdback <= offerAmount`; no holdback if `hasBeenSold`. Duration 0 uses the default. Returns the vault. |
| `setFeeRate`, `setMinOfferBps`, `setDefaultOfferDuration`, `setFeeRecipient`, `pause`, `unpause`, `sweepToken(token, to)` | Owner | Settings and recovery of tokens sent to the factory. |
| `minimumOffer(address escrow)`, `isTrustedEscrow(address escrow)` | View | Floor (`payoutAmount * minOfferBps / 10000`, at least 1); codehash check. |

Events: `OfferCreated(escrowContract indexed, lp indexed, seller indexed, vault, token, offerAmount, netAmount, fee, holdback, offerExpiry)`, `FeeRateUpdated`, `MinOfferUpdated`, `DefaultOfferDurationUpdated`, `FeeRecipientUpdated`, `TokenSwept(token indexed, to, amount)`.

Errors: `UntrustedEscrow(address)`, `InstantEscrowNotSupported(address)`, `EscrowNotSellable(address)`, `OfferExpiryExceedsEscrowMaturity(uint256, uint256)`, `LpCannotBeEscrowParty(address)`, `OfferBelowMinimum(uint256, uint256)`, `HoldbackExceedsOffer(uint256, uint256, uint256)`, `HoldbackOnResale(address)`, `FeeTooHigh(uint256, uint256)`, `MinOfferTooHigh(uint256, uint256)`, `ZeroOfferDuration`, `ZeroAddress`, `NothingToSweep(address)`.

### OfferVault (`src/OfferVault.sol`)

One clone per offer. `Status` enum: `NONE` 0, `PENDING` 1, `OPEN` 2, `CANCELLED` 3, `ACCEPTED` 4, `SETTLED` 5. Getters: `FACTORY`, `escrowContract`, `seller`, `lp`, `token`, `offerAmount`, `holdback`, `netAmount`, `fee`, `offerExpiry`, `sellerNonce`, `status`, `signedCallUsed`.

Transitions: `PENDING` to `OPEN` (`fund`); `OPEN` to `SETTLED` or, with a holdback, `ACCEPTED` (`accept`); `OPEN` to `CANCELLED` (`reject`); `PENDING`/`OPEN`/`CANCELLED` to `SETTLED` (`withdraw`); `ACCEPTED` to `SETTLED` (`releaseHoldback`).

| Function | Who | What it does |
|---|---|---|
| `initialize(...)` | The factory (first caller) | Sets the offer terms. |
| `fund()` | Anyone | Needs balance >= `offerAmount` (sent by direct transfer) before `offerExpiry`. |
| `accept()` | Escrow's current recipient, or signed | Requires factory not paused, `recipientNonce` unchanged, escrow sellable. Calls `escrow.transferRecipientFrom(lp)`, so the seller must first call `approveRecipientTransfer(vault, lp)` on the escrow. Pays `fee` to the factory's `feeRecipient`, `netAmount` to `seller`, any excess over the holdback to `lp`. |
| `reject()` | `seller`, or signed | Cancels an open offer. |
| `withdraw()` | Anyone | When `isWithdrawable()`: sends the whole balance to `lp`. |
| `releaseHoldback()` | Anyone | After the escrow is claimed: pays the current escrow recipient `min(holdback, payoutAmount * resolvedBuyerPercentage / 100)` and the rest to `seller`. |
| `sweep(address token)` | Factory owner | Sends anything beyond `owed()` to the factory's `feeRecipient`. |
| `executeSigned(...)`, `cancelSignedCall(uint256)` | As on the escrow | Signable: `AcceptOffer(uint256 nonce,uint256 deadline)`, `RejectOffer(...)`, `CancelSignedCall(...)`. Same domain name and version; `verifyingContract` = the vault. |

Views: `isWithdrawable()`, `isOpen()`, `isReleasable()`, `owed()`, `signedCallDomainSeparator()`.

Events: `OfferAccepted(escrowContract indexed, lp indexed, seller indexed, netAmount, fee, holdback)`, `OfferFunded(escrowContract indexed, lp indexed, token, amount)`, `OfferRejected(escrowContract indexed, lp indexed)`, `FundsWithdrawn(escrowContract indexed, lp indexed, token, amount)`, `HoldbackReleased(escrowContract indexed, funder indexed, beneficiary indexed, toFunder, toBeneficiary)`, `TokenSwept`, `SignedCallExecuted`, `SignedCallCancelled`.

Errors: `AlreadyInitialized`, `ImplementationCannotBeInitialized`, `NotInitialized`, `OfferNotOpen`, `OfferExpiredError`, `OfferStale`, `NotEscrowRecipient(address)`, `EscrowNotSellable`, `NothingToWithdraw`, `NoHoldback`, `EscrowNotSettled`, `InsufficientDirectPayment`, `OffersPaused`, `OnlyFactoryOwner(address)`, `NothingToSweep`, and the five `SignedCall*` errors.

The file also declares `IStabledropEscrow` (the escrow functions the marketplace reads) and `IOfferVaultFactory`.

### CompletionEscrowContract (`src/CompletionEscrowContract.sol`)

No expiry and no signed calls. Roles: `BUYER`, `LEAD_SUPPLIER`, `VERIFIER` (buyer when passed zero), `ARBITER`, `PLATFORM_FEE_WALLET`; `payees[]` with `payeeBps[]` (1 to `MAX_PAYEES` = 10, each > 0, sum 10000). The fee is paid to `PLATFORM_FEE_WALLET` at funding (not retained).

States: 0 unfunded, 1 funded, 2 disputed, 3 complete pending verification, 4 claimed. Transitions: 0 to 1 (`depositFunds` or `checkAndActivate`); 1 to 3 (`markComplete`); 3 to 4 (`verifyComplete`); 1 or 3 to 2 (`raiseDispute`); 2 to 4 (two matching votes).

| Function | Who | What it does |
|---|---|---|
| `initialize(InitParams p)` | First caller (the factory) | `InitParams`: `tokenAddress, buyer, leadSupplier, arbiter, amount, creatorFee, platformFeeWallet, payees[], payeeBps[], verifier`. |
| `depositFunds()` | Buyer or arbiter | Pulls `AMOUNT` from `BUYER` (needs ERC-20 approval); reverts if less arrives. |
| `checkAndActivate()` | Buyer or arbiter | Activates from a balance already >= `AMOUNT`. |
| `markComplete()` | Lead supplier | State 1 to 3. |
| `verifyComplete()` | Verifier | Pays `AMOUNT - CREATOR_FEE` to payees by bps; the last payee takes the rounding remainder. |
| `raiseDispute()` | Buyer or arbiter | State 1 or 3. |
| `submitResolutionVote(uint256 buyerPercentage)` | Buyer, lead supplier, arbiter | 2-of-3; buyer share to `BUYER`, the rest split across payees. |
| `sweepToken(address token)` | Anyone | Balance to `BUYER`; the escrow token only in state 4. |

Views: `getContractInfo()` returns `(buyer, leadSupplier, amount, currentState, currentTimestamp, creatorFee, createdAt, tokenAddress)`; `getPayees()`; `isFunded`, `canDeposit`, `tokenBalance`, `canActivateFromBalance`, `isDisputed`, `isAwaitingVerification`, `isClaimed`, `canDispute`; getters for the roles, `payees(i)`, `payeeBps(i)`, `AMOUNT`, `CREATOR_FEE`, `createdAt`, `GIT_COMMIT`, `resolutionVotes`, `consensusReached`.

Events: `FundsDeposited`, `PlatformFeeCollected(feeWallet, feeAmount, timestamp)`, `MarkedComplete(leadSupplier, timestamp)`, `CompletionVerified(buyer, timestamp)`, `DisputeRaised`, `DisputeResolved(buyerPercentage, supplierPercentage, timestamp)`, `FundsClaimed(payee, amount, timestamp)`, `VoteSubmitted`, `TokensSwept`.

Errors: `AlreadyInitialized`, `ImplementationCannotBeInitialized`, `InvalidTokenAddress`, `InvalidBuyerAddress`, `InvalidLeadSupplierAddress`, `InvalidArbiterAddress`, `BuyerAndLeadSupplierMustDiffer`, `ArbiterMustBeDistinct`, `NoPayees`, `TooManyPayees`, `PayeeArrayLengthMismatch`, `InvalidPayeeAddress`, `InvalidPayeeBps`, `PayeeBpsSumNot10000`, `CreatorFeeMustBeLessThanAmount`, `TransferAmountMismatch`, `NotInitialized`, `OnlyBuyer`, `OnlyLeadSupplier`, `OnlyVerifier`, `VerifierCannotBeLeadSupplier`, `OnlyBuyerOrArbiter`, `AlreadyFundedOrClaimed`, `InsufficientBalanceToActivate`, `NotFunded`, `NotAwaitingVerification`, `CannotDisputeNow`, `ConsensusAlreadyReached`, `InvalidPercentage`, `NotAuthorizedToVote`, `ContractMustBeDisputed`, `CannotSweepEscrowToken`, `NoTokensToSweep`.

### CompletionEscrowContractFactory (`src/CompletionEscrowContractFactory.sol`)

Constructor: `(address _owner, address _implementation, address _platformFeeWallet, bytes20 _gitCommit)`. Immutables: `OWNER` (also the arbiter of every escrow it creates), `IMPLEMENTATION`, `PLATFORM_FEE_WALLET` (owner when zero), `GIT_COMMIT`.

- `createEscrowContract(tokenAddress, buyer, leadSupplier, amount, address[] payees, uint256[] payeeBps, verifier, string description)`: anyone; fee = `quoteCreatorFee(amount)`.
- `createChildEscrowContract(...same...)`: `OWNER` only; fee 0.
- `quoteCreatorFee(uint256 amount)` (pure): `amount / 100`.
- `getContractAddress(tokenAddress, buyer, leadSupplier, amount, payees, payeeBps, uint256 creationTimestamp)` (view): the salt includes the creation block timestamp, so the address is only known for a given timestamp.
- Event: `ContractCreated(contractAddress indexed, buyer indexed, leadSupplier indexed, amount, payees, payeeBps, verifier, description)`.
- Errors: `InvalidOwnerAddress`, `InvalidImplementationAddress`, `InvalidTokenAddress`, `InvalidBuyerAddress`, `InvalidLeadSupplierAddress`, `BuyerAndLeadSupplierMustDiffer`, `ArbiterMustBeDistinct` (buyer or lead supplier = `OWNER`), `VerifierCannotBeLeadSupplier`, `AmountMustBeGreaterThanZero`, `OnlyOwner`.

## Served OpenAPI

none. ABIs are checked in at the root: `EscrowContract.abi.json`, `EscrowContractFactory.abi.json`, `OfferVault.abi.json`, `OfferVaultFactory.abi.json`. They are produced with `forge inspect <Name> abi --json > <Name>.abi.json`; `.github/workflows/build.yml` regenerates them and fails if a committed file differs. No ABI is checked in here for the two completion contracts.

Copies exist in sibling repositories and must be updated by hand: `chainservice/src/main/resources/abi/` and `webapp/packages/whitelabel-sdk/src/lib/abi/` (the four above; byte-identical at this commit), and `fanOutChainService/src/main/resources/abi/` (the two completion ABIs).

## What it calls

- The ERC-20 token of each escrow: `balanceOf`, `transfer`, `transferFrom` (completion `depositFunds` only), `decimals` (factory fee rule).
- OpenZeppelin Contracts, git submodule `lib/openzeppelin-contracts`, pinned in `foundry.lock`: `SafeERC20`, `ReentrancyGuard`, `Math`, `SignatureChecker`, `Clones`, `Ownable2Step`, `Pausable`.
- `OfferVault` and `OfferVaultFactory` call the escrow through `IStabledropEscrow`; `OfferVault` calls its factory for `feeRecipient()`, `paused()`, `owner()`.
- Deploy and verify tooling: the RPC in `NETWORK_RPC_URL`; Blockscout at `VERIFIER_URL`; `verify.yml` also uses Sourcify and Basescan with fixed Base mainnet settings (chain id 8453).

## Configuration

Names from `.env.example`, the deploy scripts and the workflows.

| Name | For |
|---|---|
| `RELAYER_WALLET_PRIVATE_KEY` | Deployer key (secret). The deployer becomes the factory `OWNER`. |
| `RELAYER_ADDRESS`, `ACCOUNT`, `VERIFY` | Keystore deploy scripts: signer address (derived), keystore account name, whether to verify. |
| `NETWORK`, `CHAIN_ID`, `NETWORK_RPC_URL` | Target network; scripts refuse a chain id mismatch. |
| `GIT_COMMIT` | `0x` + 40 hex commit SHA stamped into implementation and factory. Required. |
| `DEFAULT_ARBITER_ADDRESS` | Fallback arbiter baked into the escrow implementation. Must have code and differ from the deployer. |
| `FEE_SWEEPER_ADDRESS` | Optional; escrow factory `FEE_SWEEPER`. |
| `FEE_RECIPIENT_ADDRESS` | Optional; completion factory `PLATFORM_FEE_WALLET`. |
| `TRUSTED_IMPLEMENTATION_ADDRESS`, `MARKETPLACE_OWNER_ADDRESS`, `MARKETPLACE_FEE_RECIPIENT`, `MARKETPLACE_FEE_BPS`, `MARKETPLACE_OFFER_DURATION_SECS`, `MARKETPLACE_MIN_OFFER_BPS` (optional, default 1000) | Marketplace deploy. |
| `VERIFIER_URL`, `VERIFIER_API_KEY`, `ETHERSCAN_API_KEY` | Source verification. |
| `USDC_CONTRACT_ADDRESS` | Exported by `build.yml`; not read by any script. |
| `FACTORY_ADDRESS` | `script/VerifyImplementation.s.sol` only. |

`foundry.toml`: solc `0.8.26`, optimizer 200 runs, `via_ir = false`, `evm_version = "cancun"`, `isolate = true`, fuzz and invariant 256 runs.

## Release

Every deploy workflow uses Foundry `v1.8.4`, checks the OpenZeppelin submodule against `foundry.lock`, runs `forge build` and `forge test -vvv`, then broadcasts and verifies on Blockscout. A tag chooses the GitHub environment (`production` or `test`); the network comes from that environment's `NETWORK`, `CHAIN_ID` and `NETWORK_RPC_URL` variables.

| Workflow | Tag patterns | Environment | Runs |
|---|---|---|---|
| `build.yml` | `'v*'`, `'test*'`, excluding `'!verify-*'` | `v` tags: `production`; otherwise `test` | `script/DeployEscrow.s.sol:DeployEscrow` (escrow implementation and factory only); also the ABI currency check |
| `deploy-completion.yml` | `'completion-v*'`, `'completion-test*'` | `completion-v`: `production`; otherwise `test` | `script/DeployCompletionEscrow.s.sol:DeployCompletionEscrow` |
| `deploy-marketplace.yml` | `'offervault-v*'`, `'offervault-test*'` | `offervault-v`: `production`; otherwise `test` | `script/DeployMarketplace.s.sol:DeployMarketplace` |
| `verify.yml` | `'verify-v*'` (must be `verify-vX.Y.Z`), or manual dispatch with `release_tag` | none; fixed to Base mainnet | Publishes escrow and factory source for that release to Sourcify, then Blockscout and Basescan (both allowed to fail). Deploys nothing. |

Local deploys: `script/deploy-escrow-keystore.sh` and `script/deploy-completion-keystore.sh` (refuse a dirty tree; sign with a Foundry keystore account). `script/DeploymentScript.s.sol:DeploymentScript` deploys the escrow and completion pairs together.

After a deploy, addresses are recorded by hand in `DEPLOYMENT_ADDRESSES.md`. Any deployed contract reports its build commit through `GIT_COMMIT()`. `src/` and `script/` at this commit are unchanged since `c92cc96`.
