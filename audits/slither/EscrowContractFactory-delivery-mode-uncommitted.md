# Slither results: EscrowContractFactory.sol with delivery mode (not yet committed)

This is the output of [Slither](https://github.com/crytic/slither) 0.11.4 (all 100 detectors,
solc 0.8.26) for `src/EscrowContractFactory.sol` as it stood in the working tree on
4 December 2026: commit `4156594` plus the delivery-mode change (the `deliveryDisputeWindow`
argument, `validateNewTerms`, and refusing a token whose `decimals()` cannot be read). **This
code is not deployed and had no commit of its own when the run was made.** Run it again at the
commit that is deployed.

The factory imports the escrow, so Slither reports on both: **50 results: no High, 2 Medium,
14 Low, 34 Informational. None is a vulnerability.** 43 of them are the escrow's, covered in
[EscrowContract-delivery-mode-uncommitted.md](EscrowContract-delivery-mode-uncommitted.md).
The seven in the factory itself:

| Detector | Impact | Result | Assessment |
|---|---|---|---|
| `reentrancy-events` | Low | `_create` emits `ContractCreated` after calling `initialize` | Not exploitable. The call is to the clone the factory has just deployed from its own implementation, which calls nothing back. Unchanged by this work. |
| `timestamp` | Low | `_validate` | Expected. It refuses a payout date in the past and, in delivery mode, one less than 100 days away. |
| `cyclomatic-complexity` | Informational | `_validate` | All of its branches are input checks. |
| `naming-convention` | Informational | 4 results | Style only (upper-case immutables such as `OWNER`). Renaming would change the deployed interface. |

A first run of this analysis reported one more Medium, `uninitialized-local`, on the `decimals`
variable in `_calculateCreatorFee`. That was a real weakness in how the new code was written, not
a false positive, and it was fixed (the read moved into `_tokenDecimals`) before this run.

The run used `--exclude-dependencies` and the command in the README, with `src/EscrowContractFactory.sol`
in place of the escrow, and `cbor2` held below version 6 as described in the escrow's report.

Slither is an automated, pattern-based tool. It is not a manual audit, and a clean result does
not prove the absence of logic errors.

Everything below this line is Slither's output, unedited apart from the removal of its
"checklist is not complete" banner.

---

Summary
 - [incorrect-equality](#incorrect-equality) (2 results) (Medium)
 - [reentrancy-events](#reentrancy-events) (1 results) (Low)
 - [timestamp](#timestamp) (13 results) (Low)
 - [assembly](#assembly) (2 results) (Informational)
 - [pragma](#pragma) (1 results) (Informational)
 - [cyclomatic-complexity](#cyclomatic-complexity) (2 results) (Informational)
 - [low-level-calls](#low-level-calls) (1 results) (Informational)
 - [naming-convention](#naming-convention) (26 results) (Informational)
 - [unindexed-event-address](#unindexed-event-address) (2 results) (Informational)
## incorrect-equality
Impact: Medium
Confidence: High
 - [ ] ID-0
[EscrowContract.sweepToken(address)](src/EscrowContract.sol#L1119-L1136) uses a dangerous strict equality:
	- [balance == 0](src/EscrowContract.sol#L1131)

src/EscrowContract.sol#L1119-L1136


 - [ ] ID-1
[EscrowContract.payoutTime()](src/EscrowContract.sol#L1617-L1622) uses a dangerous strict equality:
	- [delivered == 0](src/EscrowContract.sol#L1619)

src/EscrowContract.sol#L1617-L1622


## reentrancy-events
Impact: Low
Confidence: Medium
 - [ ] ID-2
Reentrancy in [EscrowContractFactory._create(EscrowContractFactory.Terms,string,bool)](src/EscrowContractFactory.sol#L553-L585):
	External calls:
	- [EscrowContract(clone).initialize(t.tokenAddress,t.buyer,t.seller,t.arbiter,t.amount,t.expiryTimestamp,creatorFee,FEE_SWEEPER,t.deliveryDisputeWindow)](src/EscrowContractFactory.sol#L567-L578)
	Event emitted after the call(s):
	- [ContractCreated(clone,t.buyer,t.seller,t.amount,t.expiryTimestamp,description)](src/EscrowContractFactory.sol#L581)

src/EscrowContractFactory.sol#L553-L585


## timestamp
Impact: Low
Confidence: Medium
 - [ ] ID-3
[EscrowContract.canClaim()](src/EscrowContract.sol#L1966-L1968) uses timestamp for comparisons
	Dangerous comparisons:
	- [_state == 1 && EXPIRY_TIMESTAMP != 0 && block.timestamp >= payoutTime()](src/EscrowContract.sol#L1967)

src/EscrowContract.sol#L1966-L1968


 - [ ] ID-4
[EscrowContract.isExpired()](src/EscrowContract.sol#L1922-L1924) uses timestamp for comparisons
	Dangerous comparisons:
	- [block.timestamp >= payoutTime()](src/EscrowContract.sol#L1923)

src/EscrowContract.sol#L1922-L1924


 - [ ] ID-5
[EscrowContractFactory._validate(EscrowContractFactory.Terms,bool)](src/EscrowContractFactory.sol#L479-L519) uses timestamp for comparisons
	Dangerous comparisons:
	- [requireFutureExpiry && t.expiryTimestamp != 0 && t.expiryTimestamp <= block.timestamp](src/EscrowContractFactory.sol#L485)
	- [t.expiryTimestamp < earliestAllowed](src/EscrowContractFactory.sol#L514)

src/EscrowContractFactory.sol#L479-L519


 - [ ] ID-6
[EscrowContract.seatDefaultArbiter()](src/EscrowContract.sol#L1461-L1467) uses timestamp for comparisons
	Dangerous comparisons:
	- [block.timestamp <= nominationDeadline](src/EscrowContract.sol#L1464)

src/EscrowContract.sol#L1461-L1467


 - [ ] ID-7
[EscrowContract.executeSigned(address,bytes,uint256,uint256,bytes)](src/EscrowContract.sol#L712-L747) uses timestamp for comparisons
	Dangerous comparisons:
	- [block.timestamp > deadline](src/EscrowContract.sol#L719)

src/EscrowContract.sol#L712-L747


 - [ ] ID-8
[EscrowContract.evictArbiter()](src/EscrowContract.sol#L1524-L1540) uses timestamp for comparisons
	Dangerous comparisons:
	- [block.timestamp <= lastArbiterActionAt + ARBITER_SILENCE_TIMEOUT](src/EscrowContract.sol#L1529)

src/EscrowContract.sol#L1524-L1540


 - [ ] ID-9
[EscrowContract.markDelivered()](src/EscrowContract.sol#L1593-L1605) uses timestamp for comparisons
	Dangerous comparisons:
	- [deliveredAt != 0](src/EscrowContract.sol#L1598)
	- [block.timestamp >= EXPIRY_TIMESTAMP](src/EscrowContract.sol#L1600)

src/EscrowContract.sol#L1593-L1605


 - [ ] ID-10
[EscrowContract.payoutTime()](src/EscrowContract.sol#L1617-L1622) uses timestamp for comparisons
	Dangerous comparisons:
	- [delivered == 0](src/EscrowContract.sol#L1619)
	- [windowEnds < EXPIRY_TIMESTAMP](src/EscrowContract.sol#L1621)

src/EscrowContract.sol#L1617-L1622


 - [ ] ID-11
[EscrowContract.canDispute()](src/EscrowContract.sol#L1970-L1972) uses timestamp for comparisons
	Dangerous comparisons:
	- [_state == 1 && EXPIRY_TIMESTAMP != 0 && block.timestamp < payoutTime()](src/EscrowContract.sol#L1971)

src/EscrowContract.sol#L1970-L1972


 - [ ] ID-12
[EscrowContract.transferRecipientFrom(address)](src/EscrowContract.sol#L1239-L1265) uses timestamp for comparisons
	Dangerous comparisons:
	- [block.timestamp > recipientApprovalExpiry](src/EscrowContract.sol#L1242)

src/EscrowContract.sol#L1239-L1265


 - [ ] ID-13
[EscrowContract.checkAndActivate()](src/EscrowContract.sol#L938-L982) uses timestamp for comparisons
	Dangerous comparisons:
	- [EXPIRY_TIMESTAMP != 0 && block.timestamp >= EXPIRY_TIMESTAMP](src/EscrowContract.sol#L944)

src/EscrowContract.sol#L938-L982


 - [ ] ID-14
[EscrowContract.claimFunds()](src/EscrowContract.sol#L1870-L1891) uses timestamp for comparisons
	Dangerous comparisons:
	- [block.timestamp < payoutTime()](src/EscrowContract.sol#L1873)

src/EscrowContract.sol#L1870-L1891


 - [ ] ID-15
[EscrowContract.raiseDispute()](src/EscrowContract.sol#L1650-L1676) uses timestamp for comparisons
	Dangerous comparisons:
	- [block.timestamp >= payoutTime()](src/EscrowContract.sol#L1655)

src/EscrowContract.sol#L1650-L1676


## assembly
Impact: Informational
Confidence: High
 - [ ] ID-16
[EscrowContract._actor()](src/EscrowContract.sol#L795-L800) uses assembly
	- [INLINE ASM](src/EscrowContract.sol#L797-L799)

src/EscrowContract.sol#L795-L800


 - [ ] ID-17
[EscrowContract.executeSigned(address,bytes,uint256,uint256,bytes)](src/EscrowContract.sol#L712-L747) uses assembly
	- [INLINE ASM](src/EscrowContract.sol#L743-L745)

src/EscrowContract.sol#L712-L747


## pragma
Impact: Informational
Confidence: High
 - [ ] ID-18
6 different versions of Solidity are used:
	- Version constraint >=0.5.0 is used by:
		-[>=0.5.0](lib/openzeppelin-contracts/contracts/interfaces/IERC1271.sol#L4)
		-[>=0.5.0](lib/openzeppelin-contracts/contracts/interfaces/IERC7913.sol#L4)
	- Version constraint >=0.6.2 is used by:
		-[>=0.6.2](lib/openzeppelin-contracts/contracts/interfaces/IERC1363.sol#L4)
		-[>=0.6.2](lib/openzeppelin-contracts/contracts/token/ERC20/extensions/IERC20Metadata.sol#L4)
	- Version constraint >=0.4.16 is used by:
		-[>=0.4.16](lib/openzeppelin-contracts/contracts/interfaces/IERC165.sol#L4)
		-[>=0.4.16](lib/openzeppelin-contracts/contracts/interfaces/IERC20.sol#L4)
		-[>=0.4.16](lib/openzeppelin-contracts/contracts/token/ERC20/IERC20.sol#L4)
		-[>=0.4.16](lib/openzeppelin-contracts/contracts/utils/introspection/IERC165.sol#L4)
	- Version constraint ^0.8.20 is used by:
		-[^0.8.20](lib/openzeppelin-contracts/contracts/proxy/Clones.sol#L4)
		-[^0.8.20](lib/openzeppelin-contracts/contracts/token/ERC20/utils/SafeERC20.sol#L4)
		-[^0.8.20](lib/openzeppelin-contracts/contracts/utils/Create2.sol#L4)
		-[^0.8.20](lib/openzeppelin-contracts/contracts/utils/Errors.sol#L4)
		-[^0.8.20](lib/openzeppelin-contracts/contracts/utils/Panic.sol#L4)
		-[^0.8.20](lib/openzeppelin-contracts/contracts/utils/ReentrancyGuard.sol#L4)
		-[^0.8.20](lib/openzeppelin-contracts/contracts/utils/cryptography/ECDSA.sol#L4)
		-[^0.8.20](lib/openzeppelin-contracts/contracts/utils/math/Math.sol#L4)
		-[^0.8.20](lib/openzeppelin-contracts/contracts/utils/math/SafeCast.sol#L5)
	- Version constraint ^0.8.24 is used by:
		-[^0.8.24](lib/openzeppelin-contracts/contracts/utils/Bytes.sol#L4)
		-[^0.8.24](lib/openzeppelin-contracts/contracts/utils/cryptography/SignatureChecker.sol#L4)
	- Version constraint 0.8.26 is used by:
		-[0.8.26](src/EscrowContract.sol#L2)
		-[0.8.26](src/EscrowContractFactory.sol#L2)

lib/openzeppelin-contracts/contracts/interfaces/IERC1271.sol#L4


## cyclomatic-complexity
Impact: Informational
Confidence: High
 - [ ] ID-19
[EscrowContractFactory._validate(EscrowContractFactory.Terms,bool)](src/EscrowContractFactory.sol#L479-L519) has a high cyclomatic complexity (14).

src/EscrowContractFactory.sol#L479-L519


 - [ ] ID-20
[EscrowContract.initialize(address,address,address,address,uint256,uint256,uint256,address,uint64)](src/EscrowContract.sol#L818-L901) has a high cyclomatic complexity (15).

src/EscrowContract.sol#L818-L901


## low-level-calls
Impact: Informational
Confidence: High
 - [ ] ID-21
Low level call in [EscrowContract.executeSigned(address,bytes,uint256,uint256,bytes)](src/EscrowContract.sol#L712-L747):
	- [(ok,answer) = address(this).call(abi.encodePacked(call,signer))](src/EscrowContract.sol#L740)

src/EscrowContract.sol#L712-L747


## naming-convention
Impact: Informational
Confidence: High
 - [ ] ID-22
Variable [EscrowContract.SELLER](src/EscrowContract.sol#L321) is not in mixedCase

src/EscrowContract.sol#L321


 - [ ] ID-23
Variable [EscrowContract.ORIGINAL_SELLER](src/EscrowContract.sol#L540) is not in mixedCase

src/EscrowContract.sol#L540


 - [ ] ID-24
Variable [EscrowContract.AMOUNT](src/EscrowContract.sol#L332) is not in mixedCase

src/EscrowContract.sol#L332


 - [ ] ID-25
Parameter [EscrowContract.initialize(address,address,address,address,uint256,uint256,uint256,address,uint64)._feeSweeper](src/EscrowContract.sol#L826) is not in mixedCase

src/EscrowContract.sol#L826


 - [ ] ID-26
Parameter [EscrowContract.initialize(address,address,address,address,uint256,uint256,uint256,address,uint64)._amount](src/EscrowContract.sol#L823) is not in mixedCase

src/EscrowContract.sol#L823


 - [ ] ID-27
Variable [EscrowContract.BUYER](src/EscrowContract.sol#L320) is not in mixedCase

src/EscrowContract.sol#L320


 - [ ] ID-28
Variable [EscrowContract.EXPIRY_TIMESTAMP](src/EscrowContract.sol#L333) is not in mixedCase

src/EscrowContract.sol#L333


 - [ ] ID-29
Variable [EscrowContract.FACTORY](src/EscrowContract.sol#L318) is not in mixedCase

src/EscrowContract.sol#L318


 - [ ] ID-30
Parameter [EscrowContract.initialize(address,address,address,address,uint256,uint256,uint256,address,uint64)._buyer](src/EscrowContract.sol#L820) is not in mixedCase

src/EscrowContract.sol#L820


 - [ ] ID-31
Parameter [EscrowContract.initialize(address,address,address,address,uint256,uint256,uint256,address,uint64)._deliveryDisputeWindow](src/EscrowContract.sol#L827) is not in mixedCase

src/EscrowContract.sol#L827


 - [ ] ID-32
Variable [EscrowContract.GIT_COMMIT](src/EscrowContract.sol#L471) is not in mixedCase

src/EscrowContract.sol#L471


 - [ ] ID-33
Parameter [EscrowContract.initialize(address,address,address,address,uint256,uint256,uint256,address,uint64)._tokenAddress](src/EscrowContract.sol#L819) is not in mixedCase

src/EscrowContract.sol#L819


 - [ ] ID-34
Parameter [EscrowContract.initialize(address,address,address,address,uint256,uint256,uint256,address,uint64)._creatorFee](src/EscrowContract.sol#L825) is not in mixedCase

src/EscrowContract.sol#L825


 - [ ] ID-35
Variable [EscrowContract.DEFAULT_ARBITER](src/EscrowContract.sol#L465) is not in mixedCase

src/EscrowContract.sol#L465


 - [ ] ID-36
Parameter [EscrowContract.initialize(address,address,address,address,uint256,uint256,uint256,address,uint64)._seller](src/EscrowContract.sol#L821) is not in mixedCase

src/EscrowContract.sol#L821


 - [ ] ID-37
Parameter [EscrowContract.submitResolutionVote(uint256)._buyerPercentage](src/EscrowContract.sol#L1732) is not in mixedCase

src/EscrowContract.sol#L1732


 - [ ] ID-38
Variable [EscrowContract.CREATOR_FEE](src/EscrowContract.sol#L335) is not in mixedCase

src/EscrowContract.sol#L335


 - [ ] ID-39
Variable [EscrowContractFactory.GIT_COMMIT](src/EscrowContractFactory.sol#L73) is not in mixedCase

src/EscrowContractFactory.sol#L73


 - [ ] ID-40
Parameter [EscrowContract.initialize(address,address,address,address,uint256,uint256,uint256,address,uint64)._expiryTimestamp](src/EscrowContract.sol#L824) is not in mixedCase

src/EscrowContract.sol#L824


 - [ ] ID-41
Variable [EscrowContract.FEE_SWEEPER](src/EscrowContract.sol#L329) is not in mixedCase

src/EscrowContract.sol#L329


 - [ ] ID-42
Variable [EscrowContractFactory.IMPLEMENTATION](src/EscrowContractFactory.sol#L71) is not in mixedCase

src/EscrowContractFactory.sol#L71


 - [ ] ID-43
Variable [EscrowContractFactory.OWNER](src/EscrowContractFactory.sol#L70) is not in mixedCase

src/EscrowContractFactory.sol#L70


 - [ ] ID-44
Variable [EscrowContract.ARBITER](src/EscrowContract.sol#L328) is not in mixedCase

src/EscrowContract.sol#L328


 - [ ] ID-45
Parameter [EscrowContract.initialize(address,address,address,address,uint256,uint256,uint256,address,uint64)._arbiter](src/EscrowContract.sol#L822) is not in mixedCase

src/EscrowContract.sol#L822


 - [ ] ID-46
Parameter [EscrowContract.sweepToken(address)._token](src/EscrowContract.sol#L1119) is not in mixedCase

src/EscrowContract.sol#L1119


 - [ ] ID-47
Variable [EscrowContractFactory.FEE_SWEEPER](src/EscrowContractFactory.sol#L72) is not in mixedCase

src/EscrowContractFactory.sol#L72


## unindexed-event-address
Impact: Informational
Confidence: High
 - [ ] ID-48
Event [EscrowContract.FundsClaimed(address,uint256,uint256)](src/EscrowContract.sol#L588) has address parameters but no indexed parameters

 - [ ] ID-49
Event [EscrowContract.FundsDeposited(address,uint256,uint256)](src/EscrowContract.sol#L577) has address parameters but no indexed parameters

