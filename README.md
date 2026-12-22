# Assignment 21: Cross-Chain Bridge (Lock-and-Mint)

**Course:** Saylani Mass IT Training. Blockchain & Smart Contract Development
**Topic:** How a token bridge works (educational, single-relayer trust model)
**Tooling:** Solidity 0.8.24 · Foundry · OpenZeppelin Contracts v5.1.0

A **bridge** moves value between two blockchains that cannot talk to each other. Tokens never
really "move". Instead:

1. **Chain A:** the user **locks** real tokens in `SourceBridge`, which emits `Locked`.
2. An off-chain **relayer** sees the event and calls `DestinationBridge.mint` on **Chain B**, which
   mints the same amount of **wrapped** tokens (`wSYT`).
3. **Back again:** the user **burns** wrapped tokens on Chain B (`Burned` event), and the relayer
   calls `SourceBridge.unlock` on Chain A to release the original tokens.

The core safety rule is the **supply invariant**: *tokens locked on A == wrapped supply on B.*
Each side keeps a `processed` mapping keyed by the other side's nonce, so the same event can never
be relayed twice (**replay protection**).

> ⚠️ This bridge trusts **one relayer key**. That makes it easy to understand but it is exactly the
> design weakness behind several real bridge hacks. See the notes for Ronin, Wormhole and Nomad,
> and for how Chainlink CCIP (Assignment 20) reduces this trust.

- 📘 Theory notes and a line-by-line code walkthrough (Roman Urdu): [NOTES.md](NOTES.md)

---

## 1. Project structure

```
21-cross-chain-bridge/
├── src/
│   ├── SaylaniToken.sol          Chain A: the original ERC-20 (SYT)
│   ├── SourceBridge.sol          Chain A: lock() and relayer-only unlock()
│   ├── WrappedToken.sol          Chain B: wSYT, mint/burn only by the bridge
│   └── DestinationBridge.sol     Chain B: relayer-only mint() and user burn(); deploys WrappedToken
├── test/
│   ├── Bridge.t.sol              22 tests: both chains in one test, test acts as relayer (incl. fuzz)
│   ├── BridgeInvariant.t.sol     Handler-based invariant tests (locked == wrapped supply)
│   └── DeployBridge.t.sol        2 tests that run the deploy scripts
├── script/DeployBridge.s.sol     DeploySourceChain (Chain A) and DeployDestinationChain (Chain B)
├── relayer/relayer.js            Off-chain relayer (Node + ethers v6). Not run by tests; used for the live demo (section 7)
└── NOTES.md
```

## 2. How to run

```bash
git clone --recursive <this-repo>
cd 21-cross-chain-bridge
forge build
forge test -vv
```

Deploying to two testnets (example: Sepolia as Chain A, Arbitrum Sepolia as Chain B):

```bash
export RELAYER_ADDRESS=<relayer-wallet>
forge script script/DeployBridge.s.sol:DeploySourceChain      --rpc-url $SEPOLIA_RPC_URL          --account <keystore> --broadcast
forge script script/DeployBridge.s.sol:DeployDestinationChain --rpc-url $ARBITRUM_SEPOLIA_RPC_URL --account <keystore> --broadcast
# then run the relayer against both RPCs (see section 7 for the exact command)
```

## 3. Flow

```
A → B
  Chain A: user ── lock(amount, recipientOnB) ──► SourceBridge      (tokens held, emits Locked(..., nonce))
  Relayer: reads Locked event
  Chain B: relayer ── mint(recipient, amount, nonce) ──► DestinationBridge ──► WrappedToken.mint
           processedNonces[nonce] = true   (second time → AlreadyProcessed)

B → A
  Chain B: user ── burn(amount, recipientOnA) ──► DestinationBridge ──► WrappedToken.burn  (emits Burned(..., burnNonce))
  Relayer: reads Burned event
  Chain A: relayer ── unlock(recipient, amount, burnNonce) ──► SourceBridge  (tokens released)
           processedBurns[burnNonce] = true   (second time → AlreadyProcessed)
```

## 4. Contract functions

| Contract | Function | Who | Description |
|---|---|---|---|
| `SaylaniToken` | `constructor(initialSupply)` | deployer | Mints the supply to the deployer |
| `SourceBridge` | `lock(amount, recipientOnB)` | anyone | Pulls tokens (needs `approve`), `lockNonce++`, emits `Locked` |
| `SourceBridge` | `unlock(recipient, amount, burnNonce)` | **relayer** | Releases tokens once per `burnNonce`; emits `Unlocked` |
| `SourceBridge` | `token`, `relayer`, `lockNonce`, `totalLocked`, `processedBurns` | view | State |
| `DestinationBridge` | `constructor(relayer)` | deployer | Deploys its own `WrappedToken` (so the token's `bridge` is this contract) |
| `DestinationBridge` | `mint(recipient, amount, sourceNonce)` | **relayer** | Mints wSYT once per `sourceNonce`; emits `Minted` |
| `DestinationBridge` | `burn(amount, recipientOnA)` | holder | Burns caller's wSYT, `burnNonce++`, emits `Burned` |
| `DestinationBridge` | `wrappedToken`, `relayer`, `burnNonce`, `processedNonces` | view | State |
| `WrappedToken` | `mint(to, amount)` / `burn(from, amount)` | **bridge only** | Supply control |

## 5. Concepts → where in code

| Concept | Where |
|---|---|
| Lock (Chain A) | `SourceBridge.lock` → `safeTransferFrom(user, bridge, amount)` |
| Mint wrapped (Chain B) | `DestinationBridge.mint` → `WrappedToken.mint` |
| Burn wrapped (Chain B) | `DestinationBridge.burn` → `WrappedToken.burn` |
| Unlock (Chain A) | `SourceBridge.unlock` → `safeTransfer` |
| Events as the cross-chain "message" | `Locked`, `Burned` (nonce is `indexed`) |
| Nonce | `lockNonce`, `burnNonce` |
| Replay protection | `processedNonces[sourceNonce]`, `processedBurns[burnNonce]` + `AlreadyProcessed` |
| Trust model (single relayer) | `immutable relayer` + `onlyRelayer` |
| Only the bridge controls supply | `WrappedToken.onlyBridge`, `bridge = msg.sender` in constructor |
| Supply invariant | `invariant_LockedEqualsWrappedSupply`, `test_SupplyInvariant_AfterRoundTrip`, `testFuzz_RoundTrip` |
| Relayer reading events | `vm.recordLogs` / `vm.getRecordedLogs` in `Bridge.t.sol`; `relayer/relayer.js` |
| Checks-effects-interactions | `lock` / `unlock` update state before the token call |

## 6. Tests

| Area | Tests |
|---|---|
| A → B | lock moves tokens + event, full lock → read event → mint, nonces increase |
| B → A | burn event, full burn → read event → unlock |
| Replay | same `Locked` relayed twice → `AlreadyProcessed`; same `Burned` twice → `AlreadyProcessed` |
| Access control | non-relayer mint / unlock, anyone calling `WrappedToken.mint/burn` directly |
| Input checks | zero amount, zero address, lock without approval, burn more than balance, unlock more than locked |
| Invariant | after round trip and under 2,048 random handler calls: locked on A == wrapped supply on B; total SYT supply constant |
| Fuzz | `testFuzz_RoundTrip(lockAmount, burnAmount)` |
| Deploy scripts | both scripts deploy, wire the relayer and work end-to-end |

Note: Foundry counts the invariant contract as one entry, so the summary says 25 tests
(22 + 2 + 1 invariant suite containing 2 invariants).

### `forge test` output

```
$ forge test

Ran 2 tests for test/DeployBridge.t.sol:DeployBridgeTest
[PASS] test_DeployScripts_WireCorrectly() (gas: 7799086)
[PASS] test_DeployedContracts_Work() (gas: 8303967)
Suite result: ok. 2 passed; 0 failed; 0 skipped; finished in 2.91ms (3.97ms CPU time)

Ran 22 tests for test/Bridge.t.sol:BridgeTest
[PASS] testFuzz_RoundTrip(uint256,uint256) (runs: 256, μ: 411530, ~: 414066)
[PASS] test_Burn_EmitsEvent() (gas: 301766)
[PASS] test_FullFlow_AtoB() (gas: 254786)
[PASS] test_FullFlow_BtoA() (gas: 428955)
[PASS] test_Lock_TransfersTokensAndEmits() (gas: 154444)
[PASS] test_NoncesIncrease() (gas: 498449)
[PASS] test_RevertWhen_AnyoneCallsWrappedMintDirectly() (gas: 64484)
[PASS] test_RevertWhen_BurnMoreThanBalance() (gas: 287926)
[PASS] test_RevertWhen_BurnZeroOrZeroAddress() (gas: 59615)
[PASS] test_RevertWhen_LockToZeroAddress() (gas: 33453)
[PASS] test_RevertWhen_LockWithoutApproval() (gas: 146812)
[PASS] test_RevertWhen_LockZero() (gas: 35820)
[PASS] test_RevertWhen_MintReplayed() (gas: 265436)
[PASS] test_RevertWhen_MintZeroOrZeroAddress() (gas: 64974)
[PASS] test_RevertWhen_NonRelayerMints() (gas: 35415)
[PASS] test_RevertWhen_NonRelayerUnlocks() (gas: 261227)
[PASS] test_RevertWhen_UnlockMoreThanLocked() (gas: 282674)
[PASS] test_RevertWhen_UnlockReplayed() (gas: 404319)
[PASS] test_RevertWhen_UnlockZeroOrZeroAddress() (gas: 65040)
[PASS] test_RevertWhen_ZeroAddressInConstructor() (gas: 714059)
[PASS] test_Setup() (gas: 44765)
[PASS] test_SupplyInvariant_AfterRoundTrip() (gas: 435812)
Suite result: ok. 22 passed; 0 failed; 0 skipped; finished in 28.84ms (33.21ms CPU time)

Ran 1 test for test/BridgeInvariant.t.sol:BridgeInvariantTest
[PASS]
BridgeInvariantTest invariants:
[PASS] invariant_LockedEqualsWrappedSupply
[PASS] invariant_TotalTokensConstant
 BridgeInvariantTest invariants (runs: 64, calls: 2048, reverts: 0)

╭---------------+---------------+-------+---------+----------╮
| Contract      | Selector      | Calls | Reverts | Discards |
+============================================================+
| BridgeHandler | burnAndUnlock | 1004  | 0       | 0        |
|---------------+---------------+-------+---------+----------|
| BridgeHandler | lockAndMint   | 1044  | 0       | 0        |
╰---------------+---------------+-------+---------+----------╯

Suite result: ok. 1 passed; 0 failed; 0 skipped; finished in 341.39ms (336.12ms CPU time)

Ran 3 test suites in 345.33ms (373.13ms CPU time): 25 tests passed, 0 failed, 0 skipped (25 total tests)
```

## 7. Live deployment (Sepolia → Arbitrum Sepolia)

The bridge is deployed on two real testnets. Chain A is **Ethereum Sepolia**, Chain B is **Arbitrum Sepolia**.
All contracts are verified, and `relayer/relayer.js` was run against both RPCs to relay one lock → mint
and one burn → unlock.

### Contracts

| Chain | Contract | Address | Deploy tx |
|---|---|---|---|
| Sepolia | `SaylaniToken` (SYT) | [`0x30C6d1B738cae1faD8b1409787e26F85A8EeAC79`](https://sepolia.etherscan.io/address/0x30C6d1B738cae1faD8b1409787e26F85A8EeAC79#code) | [`0x79caa086…`](https://sepolia.etherscan.io/tx/0x79caa0864c0f39889700889dfa200f6b4f8f4e3271b2d1af3de0390c0ea19482) |
| Sepolia | `SourceBridge` | [`0x638e549b971D0347d75742e37E457c85d54DB286`](https://sepolia.etherscan.io/address/0x638e549b971D0347d75742e37E457c85d54DB286#code) | [`0x313c360c…`](https://sepolia.etherscan.io/tx/0x313c360c0980906e3ecbd5f6c3d2283e25dda55176c5737408f2e8648558c8a8) |
| Arbitrum Sepolia | `DestinationBridge` | [`0xEB935967e92a157ae37Afe0758830279Eec5C3d7`](https://sepolia.arbiscan.io/address/0xEB935967e92a157ae37Afe0758830279Eec5C3d7#code) | [`0x51a6c344…`](https://sepolia.arbiscan.io/tx/0x51a6c344f2797aef1de09e89b1f1d9b6e96fe9575bd83d31e13203c1fdd0dcbb) |
| Arbitrum Sepolia | `WrappedToken` (wSYT) | [`0x914c12f01D3eC47957b5b5f959D09E244A8B9942`](https://sepolia.arbiscan.io/address/0x914c12f01D3eC47957b5b5f959D09E244A8B9942#code) | created inside the `DestinationBridge` constructor |

Relayer = the deployer wallet `0xE4A1B4F4b145eaaE81AAf90211e35A60c1A1d7D4` (a test-only wallet).

### Round trip

| Step | Chain | What happened | Tx |
|---|---|---|---|
| 1 | Sepolia | `approve(SourceBridge, 100 SYT)` | [`0xa25a9ccb…`](https://sepolia.etherscan.io/tx/0xa25a9ccb573d6005d494da8da299a5bdfe1cf9b10b47f302aac905e92447abff) |
| 2 | Sepolia | `lock(100 SYT, recipient)` → `Locked(nonce 1)` | [`0xc60c13a2…`](https://sepolia.etherscan.io/tx/0xc60c13a290637a7b755c2a36730e5f8997fd5a0762337ef018a64e4f1dd3483e) |
| 3 | Arbitrum Sepolia | relayer `mint(recipient, 100, 1)` → 100 wSYT | [`0x96644305…`](https://sepolia.arbiscan.io/tx/0x96644305c2d23698b68b94bf6942a54d872b33ee866398c5d3203452d78d64d2) |
| 4 | Arbitrum Sepolia | `burn(40 wSYT, recipient)` → `Burned(nonce 1)` | [`0xa4c2e458…`](https://sepolia.arbiscan.io/tx/0xa4c2e4581131bdd90b5e6a487dd0d0ead8a1a6043f32e796aca4a2e92592fbe0) |
| 5 | Sepolia | relayer `unlock(recipient, 40, 1)` → 40 SYT back | [`0xa8ec2dc7…`](https://sepolia.etherscan.io/tx/0xa8ec2dc751e20f0181500e7eb9a0d034b084c07575fe51f4c758002fe1d2b3bf) |

Relayer log:

```
Relayer: 0xE4A1B4F4b145eaaE81AAf90211e35A60c1A1d7D4 listening...
Locked #1: 100.0 for 0xE4A1B4F4b145eaaE81AAf90211e35A60c1A1d7D4
  minted on B, tx 0x96644305c2d23698b68b94bf6942a54d872b33ee866398c5d3203452d78d64d2
Burned #1: 40.0 for 0xE4A1B4F4b145eaaE81AAf90211e35A60c1A1d7D4
  unlocked on A, tx 0xa8ec2dc751e20f0181500e7eb9a0d034b084c07575fe51f4c758002fe1d2b3bf
```

### Supply invariant, checked on-chain after the round trip

```bash
cast call <SourceBridge>  "totalLocked()(uint256)"        --rpc-url $SEPOLIA_RPC_URL           # 60e18
cast call <SaylaniToken>  "balanceOf(address)(uint256)" <SourceBridge> --rpc-url $SEPOLIA_RPC_URL  # 60e18
cast call <WrappedToken>  "totalSupply()(uint256)"        --rpc-url $ARBITRUM_SEPOLIA_RPC_URL  # 60e18
```

| Check | Value |
|---|---|
| `SourceBridge.totalLocked()` (Sepolia) | 60 SYT |
| `SaylaniToken.balanceOf(SourceBridge)` (Sepolia) | 60 SYT |
| `WrappedToken.totalSupply()` (Arbitrum Sepolia) | 60 wSYT |
| `DestinationBridge.processedNonces(1)` / `SourceBridge.processedBurns(1)` | `true` / `true` (replay protected) |

**locked == wrapped supply (60 == 60).**

How the relayer was run (values come from your own environment, never from a committed file):

```bash
cd relayer && npm install
RPC_A=$SEPOLIA_RPC_URL RPC_B=$ARBITRUM_SEPOLIA_RPC_URL RELAYER_PRIVATE_KEY=<test key> \
SOURCE_BRIDGE=0x638e549b971D0347d75742e37E457c85d54DB286 \
DESTINATION_BRIDGE=0xEB935967e92a157ae37Afe0758830279Eec5C3d7 node relayer.js
```
