# contracts code map

Describes `main` at commit `4d802ae` (2026-12-21).

## Layout

| Path | What lives there |
|---|---|
| `src/` | The six deployable contracts, one per file. |
| `script/` | Foundry deploy scripts (`*.s.sol`) and two keystore wrapper shell scripts. |
| `test/` | Foundry tests (`*.t.sol`), with their mock tokens inline. |
| `lib/openzeppelin-contracts` | Git submodule, pinned by `foundry.lock`. The only entry in `.gitmodules`. |
| `*.abi.json` (root) | Checked-in ABIs for `EscrowContract`, `EscrowContractFactory`, `OfferVault`, `OfferVaultFactory`. |
| `DEPLOYMENT_ADDRESSES.md` | Record of deployed addresses, build commits and constructor values. |
| `audits/slither/` | Saved Slither output for named commits. |
| `.github/workflows/` | `build.yml`, `deploy-completion.yml`, `deploy-marketplace.yml`, `verify.yml`. |
| `foundry.toml`, `.env.example` | Compiler settings; variable names for local deploys. |
| `verify-implementation.sh` | One-off manual Blockscout verification command with a fixed address. |
| `MARKETPLACE_OPENSPEC.md`, `PLANNING.md`, `VOTING_IMPLEMENTATION_SUMMARY.md`, `GAS_OPTIMIZATION_RESULTS.md` | Design and planning notes. Not checked against the code for this map. |

## Shared building blocks

Contract patterns (all in `src/`):

| Name | File | What it does; when to use |
|---|---|---|
| Clone plus `initialize` | every implementation and its factory | Implementation constructor marks itself unusable; the first caller of `initialize` becomes `FACTORY`. Follow it for any new per-deal contract. |
| `Terms` struct, `_validate`, `_validateFee`, `_salt`, `_create` | `EscrowContractFactory.sol` | The one statement of creation checks, fee floor and address salt. Every create, address and validate function goes through them. |
| `_calculateCreatorFee`, `_tokenDecimals` | `EscrowContractFactory.sol` | Default fee from token decimals. Exposed as `quoteCreatorFee`. |
| `payoutTime()` | `EscrowContract.sol` | The one rule for when the seller can be paid and disputes end. All timing checks and views ask it. |
| `_actor()` | `EscrowContract.sol`, `OfferVault.sol` | Returns the caller, or the signer when the contract is delivering a signed call to itself. Every party check must use it, not `msg.sender`. |
| `executeSigned`, `_signedMessage`, `cancelSignedCall`, `signedCallDomainSeparator` | `EscrowContract.sol`, `OfferVault.sol` | EIP-712 signed-call delivery. `_signedMessage` is the allow-list mapping a selector to its type hash and argument count. Only fixed-size (uint256, address) arguments are supported. |
| `_transferRecipient` | `EscrowContract.sol` | Shared guards and effects for `changeRecipient` and `transferRecipientFrom`. |
| `_seatArbiter`, `_unseatArbiter`, `_nominationDeadlineFromNow` | `EscrowContract.sol` | Arbiter seat changes; seating always resets the vote and clears nominations. |
| `_checkAndExecuteConsensus`, `_executeResolution` | `EscrowContract.sol`, `CompletionEscrowContract.sol` | 2-of-3 vote check and payout. |
| `_retainFee`, `sweepFees` | `EscrowContract.sol` | Fee set aside at funding, released separately. |
| `_distributeToPayees`, `_validatePayees` | `CompletionEscrowContract.sol` | Basis-point split across payees; last payee takes the remainder. |
| `IStabledropEscrow`, `IOfferVaultFactory` | `OfferVault.sol` | Interfaces the marketplace uses. Import `IStabledropEscrow` when another contract must read an escrow. |
| `_quote`, `Quote` | `OfferVaultFactory.sol` | All offer creation checks and fee arithmetic. |
| `GIT_COMMIT` immutable | all implementations and factories except the marketplace pair | Build commit stamped at deploy. |

Deploy scripts (`script/`):

| Name | File | What it does |
|---|---|---|
| `DeployEscrow.deployEscrow`, `_readEscrowConfig`, `_envAddressOr` | `DeployEscrow.s.sol` | Deploys escrow implementation and factory; reads and checks env. Reused by `DeployEscrowKeystore` and `DeploymentScript`. |
| `DeployCompletionEscrow.deployCompletion`, `_readGitCommit`, `_readFeeRecipient` | `DeployCompletionEscrow.s.sol` | Same for the completion pair. Reused by `DeployCompletionEscrowKeystore` and `DeploymentScript`. |
| `DeployMarketplace` | `DeployMarketplace.s.sol` | Checks the trusted implementation on-chain, then deploys `OfferVault` and `OfferVaultFactory`. |
| `deploy-escrow-keystore.sh`, `deploy-completion-keystore.sh` | `script/` | Local keystore deploys; refuse a dirty tree and set `GIT_COMMIT` from `HEAD`. |

Test helpers (`test/`):

| Name | File | Use |
|---|---|---|
| `MockERC20` | `EscrowContractFactory.t.sol` | Imported by `FeeSweep.t.sol` and `ChosenFee.t.sol`. Import it in new tests. |
| `FeeOnTransferERC20`, `NoDecimalsERC20` | `EscrowContract.t.sol` | Awkward-token cases. |
| `UnreadableDecimalsToken`, `AbsurdDecimalsToken` | `DeliveryMode.t.sol` | Factory decimals checks. |
| `SignedCallsWallet`, `TypedDataHasher` | `SignedCalls.t.sol` | ERC-1271 wallet and typed-data hashing for signed-call tests. |
| `EscrowHandler`, `MarketplaceHandler` | `InvariantEscrow.t.sol`, `InvariantMarketplace.t.sol` | Invariant-test handlers. |

There is no shared library file, no i18n, no UI.

## Where to extend

A deployed contract's source is never edited in place. Deployed bytecode cannot change, and `DEPLOYMENT_ADDRESSES.md` ties each address to the commit it was built from. A change to any file in `src/` means a new version: a new implementation and factory deployed under a new release tag, recorded in `DEPLOYMENT_ADDRESSES.md`, with the services moved to it. A new escrow implementation has a new clone codehash, so the marketplace must also be redeployed with it as `TRUSTED_IMPLEMENTATION` (`OfferVaultFactory` constructor).

- To add an escrow action a party can also sign: add the function using `_actor()` for the party check, add a type hash constant and a line in `_signedMessage` in `src/EscrowContract.sol`. Example: `markDelivered` with `MARK_DELIVERED_TYPEHASH`. Tests as in `test/SignedCalls.t.sol` and `test/DeliveryMode.t.sol`.
- To add a creation term: add the field to `Terms`, `_validate` and `_salt` in `src/EscrowContractFactory.sol`, to every create, address and `validateNewTerms` signature, and to `EscrowContract.initialize`. Keep the old salt shape for the zero value. Example: `deliveryDisputeWindow`.
- To add a new escrow variable: declare it at the tail of storage, as `ORIGINAL_SELLER`, `retainedFee` and `recipientNonce` are, and set any non-zero default inside `initialize` (clone storage starts at zero).
- After any ABI change: run `forge inspect <Name> abi --json > <Name>.abi.json` for the four names listed in `.github/workflows/build.yml`, commit them, and update the copies in `chainservice/src/main/resources/abi/` and `webapp/packages/whitelabel-sdk/src/lib/abi/`.
- To add a deploy variant: extend the base script and override `run()`, as `script/DeployEscrowKeystore.s.sol` extends `DeployEscrow`.
- To change the Foundry version: change the `version:` pin in every workflow in the same commit (stated in `build.yml`).

## Tests

All tests are Foundry tests in `test/`, 15 files. Kinds: unit and lifecycle tests per contract (`EscrowContract.t.sol`, `EscrowContractFactory.t.sol`, `CompletionEscrowContract.t.sol`, `OfferVault.t.sol`, `VotingResolution.t.sol`, `EscrowArbiter.t.sol`, `ArbiterNominationWindow.t.sol`, `DeliveryMode.t.sol`, `FeeSweep.t.sol`, `ChosenFee.t.sol`, `SignedCalls.t.sol`, `OfferVaultSignedCalls.t.sol`); gas ceilings (`GasOptimisationSafetyNet.t.sol`, measured with `isolate = true`); invariant tests (`InvariantEscrow.t.sol`, `InvariantMarketplace.t.sol`). No tests run against a live network.

Commands used by CI (`.github/workflows/build.yml`):

- `forge build`
- `forge test -vvv`
- ABI check: `forge inspect "$name" abi --json > "$name.abi.json"` for each of the four names, then `git diff --quiet -- '*.abi.json'`.

No lint, format or coverage step is defined in CI or `foundry.toml`. `CONTRIBUTING.md` mentions `forge coverage` and `forge test --gas-report`; neither runs in CI.

## Known duplicates

- Signed-call machinery (`executeSigned`, `cancelSignedCall`, `signedCallDomainSeparator`, `_actor`, the five `SignedCall*` errors and two events) is copied between `src/EscrowContract.sol` and `src/OfferVault.sol`. Only `_signedMessage` differs.
- 2-of-3 voting (`submitResolutionVote`, `_checkAndExecuteConsensus`, `_executeResolution`, `ResolutionVote`) is copied between `src/EscrowContract.sol` and `src/CompletionEscrowContract.sol`. The copies have diverged: the completion copy uses `msg.sender`, an unchecked multiply and no empty-seat guard.
- Creation checks (zero addresses, buyer = seller, arbiter distinct, fee < amount) are stated in both each factory and its escrow's `initialize`. Deliberate, since `initialize` is open to anyone.
- `script/deploy-escrow-keystore.sh` and `script/deploy-completion-keystore.sh` are the same script apart from the forge target and one required variable.
- `GIT_COMMIT` reading and checking appears in both `DeployEscrow._readEscrowConfig` and `DeployCompletionEscrow._readGitCommit`; optional-address reading in both `_envAddressOr` and `_readFeeRecipient`.
- The "Verify pinned dependencies" and "Export deploy configuration" steps are repeated in `build.yml`, `deploy-completion.yml` and `deploy-marketplace.yml`.
- A `MockERC20` is defined separately in `test/ArbiterNominationWindow.t.sol`, `test/CompletionEscrowContract.t.sol`, `test/EscrowArbiter.t.sol`, `test/EscrowContract.t.sol`, `test/EscrowContractFactory.t.sol`, `test/OfferVault.t.sol` and `test/VotingResolution.t.sol`; further mock tokens under other names in the remaining test files. `FeeOnTransferERC20` is defined in both `test/EscrowContract.t.sol` and `test/CompletionEscrowContract.t.sol`.
- ABI JSON files are copied into `chainservice/src/main/resources/abi/`, `webapp/packages/whitelabel-sdk/src/lib/abi/` and (completion) `fanOutChainService/src/main/resources/abi/`.
