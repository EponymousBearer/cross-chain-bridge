# Notes 21: Cross-Chain Bridge (Lock-and-Mint)

> Practical project: `21-cross-chain-bridge/src/` (SaylaniToken, SourceBridge, WrappedToken, DestinationBridge)
> Tests: `forge test` (22 unit/fuzz + 2 invariants + 2 deploy tests). Code walkthrough isi file ke aakhir mein hai.

**Bridge** woh system hai jo ek blockchain ki value (tokens) ko dusri blockchain pe istemal ke qabil banata hai. Blockchains aapas mein baat nahi kar sakti (Assignment 20 dekho), is liye bridge ek **off-chain relayer** ki madad se ek chain ka event parh kar dusri chain pe transaction karta hai.

---

## 1. Bridge asal mein kya karta hai? ⭐

⭐ **Tokens kabhi ek chain se dusri chain pe "udte" nahi.** Hota yeh hai:

| Step | Chain | Kya hota hai | Hamara function |
|---|---|---|---|
| 1 | A | User asal tokens bridge contract mein **lock** karta hai | `SourceBridge.lock` |
| 2 | off-chain | Relayer `Locked` event dekhta hai | `relayer.js` / test |
| 3 | B | Relayer utne hi **wrapped** tokens **mint** karta hai | `DestinationBridge.mint` |
| 4 | B | Wapsi: user wrapped tokens **burn** karta hai | `DestinationBridge.burn` |
| 5 | off-chain | Relayer `Burned` event dekhta hai | |
| 6 | A | Relayer asal tokens **unlock** karta hai | `SourceBridge.unlock` |

**Misaal (analogy): Coat check / cloakroom.** Shadi hall mein tum apna coat counter pe jama karwate ho (**lock**). Badle mein tumhe ek **token / parchi** milti hai (**wrapped token**). Hall ke andar parchi hi tumhara coat hai: tum use kisi dost ko de bhi sakte ho. Wapas jaate waqt parchi counter pe do (**burn**), aur coat wapas lo (**unlock**).
- Agar counter wala **naqli parchiyan** chhaap de (bina coat ke mint), to aakhir mein coats kam aur parchiyan zyada: kisi ko coat nahi milega. Yahi **bridge hack** hai.
- Agar ek hi parchi se **do dafa** coat le lo: yeh **replay attack** hai. Is liye har parchi pe number (**nonce**) hai aur use hone ke baad cancel (`processed` mapping).

---

## 2. Supply invariant ⭐⭐

```
Chain A pe SourceBridge mein locked tokens  ==  Chain B pe wrappedToken.totalSupply()
```
- Har wrapped token ke peeche ek asal token band hona chahiye ("1:1 backing").
- Agar wrapped supply > locked: wrapped token ki backing nahi, us ki qeemat gir jayegi (hack).
- Burn ke baad aur unlock se pehle thori der ke liye locked > supply hota hai (relayer abhi pohancha nahi). Yeh theek hai, user ka paisa raaste mein hai.
- Hamara `invariant_LockedEqualsWrappedSupply` test 2,048 random lock/burn ke baad bhi yeh check karta hai.

---

## 3. Lock-and-mint vs Burn-and-mint ⭐

| | **Lock and Mint** (hamara project) | **Burn and Mint** |
|---|---|---|
| Source chain pe | Asal token **lock** (contract mein band) | Token **burn** (khatam) |
| Destination pe | **Wrapped** token mint (`wSYT`) | **Asal jaisa hi** token mint |
| Kab | Token sirf ek chain ka native hai, aur hum us ke issuer nahi | Token ka issuer har chain pe mint kar sakta hai |
| Total supply | Asal supply waisi hi, kuch hissa band | Har chain ki supply badalti hai, total wahi |
| Khatra | Lock contract ek bara **honeypot** ban jata hai (saare tokens ek jagah) | Mint ki permission chori ho to unlimited mint |
| Misaal | ETH → wETH on another chain, WBTC | USDC (Circle CCTP), CCIP-BnM |

Ek teesra tareeqa **Lock and Unlock** hai: dono chains pe asal token ke liquidity pools hain. Ek taraf lock, dusri taraf pool se unlock.

---

## 4. Relayer / validator trust ⭐⭐

Contract khud dusri chain nahi dekh sakta. Woh **relayer ki baat pe yaqeen** karta hai. Sab se bara sawal: **relayer pe bharosa kyun karein?**

| Model | Kaun "haan" kehta hai | Khatra |
|---|---|---|
| **Single relayer** (hamara project) | Ek private key | Key chori = bridge khaali. Relayer jhoot bole to koi rok nahi |
| **Multisig validators (M-of-N)** | Misaal 5 mein se 3 | M keys chori ho jayein to khatam (Ronin) |
| **Decentralized oracle network** (CCIP) | Bohat saare independent nodes + alag RMN | Bohat mushkil, kai alag parties ko dhoka dena parega |
| **Light client / ZK proof** | Dusri chain ke block headers ka math proof | Sab se trustless, magar mehnga aur complex |

- Hamare code mein trust ka matlab yeh line hai: `if (msg.sender != relayer) revert NotRelayer(msg.sender);`
- **EIP-191 signature** (Assignment 11) se bhi kiya ja sakta tha: relayer off-chain sign kare, koi bhi tx bheje, contract `ecrecover` se check kare. Trust phir bhi wahi ek key pe hai, sirf gas koi aur de sakta hai. Simple rakhne ke liye hum ne `msg.sender` check use kiya.

---

## 5. Replay protection ⭐

| Chain | Mapping | Key | Error |
|---|---|---|---|
| B | `processedNonces` | Chain A ka `lockNonce` | `AlreadyProcessed(sourceNonce)` |
| A | `processedBurns` | Chain B ka `burnNonce` | `AlreadyProcessed(burnNonce)` |

- Har `lock` se `lockNonce++`, har `burn` se `burnNonce++`. Nonce **unique id** hai.
- Relayer crash ho kar dobara chale aur wohi event phir bheje, ya koi purani tx dobara bheje: contract mana kar deta hai.
- ⭐ **Pehle mark karo, phir paise bhejo** (checks-effects-interactions): `processedBurns[n] = true;` transfer se **pehle**.

---

## 6. Mashhoor bridge hacks ⭐⭐

| Hack | Kab | Nuqsan | Kya hua | Sabaq |
|---|---|---|---|---|
| **Ronin** (Axie Infinity) | March 2022 | ~$625M | 9 validators mein se 5 ki signature chahiye thi. Hackers (North Korea ka Lazarus group) ne fake job offer ke zariye Sky Mavis ke system mein ghus kar **4 keys** churayin, aur ek purani **allowlist** (jo Axie DAO ne Sky Mavis ko di thi aur kabhi wapas nahi li) se **5vi signature** bhi mil gayi. 6 din tak kisi ko pata nahi chala | **Validator keys chori** (compromised keys). Kam validators + ek hi company ke paas zyada keys = centralization |
| **Wormhole** | Feb 2022 | ~$325M (120,000 wETH) | Solana side pe guardian **signature verification** wala code ek purana (deprecated) function use kar raha tha jo check nahi karta tha ke diya gaya account asal system account hai. Attacker ne **naqli account** de kar verification bypass kiya aur bina ETH lock kiye 120k wETH mint kar liye | **Signature verification bug**. Mint bina asal lock ke = invariant toot gaya |
| **Nomad** | Aug 2022 | ~$190M | Ek upgrade mein trusted root ko **`0x00`** se initialize kar diya. Har unproven message ka root bhi default `0x00` hota hai, to contract ne **har message ko valid** maan liya. Pehle hacker ki tx copy kar ke sirf address badal kar **sainkdon logon** ne loot liya ("crowd-sourced hack") | **Bad initialization**. Default value (0) ko "valid" maan lena |

⭐ **Teeno ka nichor:** jis cheez ki wajah se contract "haan, Chain A pe lock hua tha" maanta hai, wahi sab se kamzor kari hai. Keys, signature check, ya initialization: koi bhi toota to **bina lock ke mint** ho gaya.

---

## 7. CCIP is se kaise behtar hai? ⭐

| | Hamara bridge | Chainlink CCIP |
|---|---|---|
| Message kaun laata hai | 1 relayer key | **DON**: bohat saare independent node operators |
| Dobara check | Koi nahi | **Risk Management Network**: alag code, alag operators, gadbad pe "curse" kar ke rok deta hai |
| Nuqsan ki hadd | Poora bridge | **Rate limits** (token pools mein kitna per time) |
| Replay protection | nonce mapping | Built-in (message id, sequence numbers) |
| Upgrades | N/A | Timelock aur multiple parties |
| Fees | Relayer ki apni gas | LINK ya native fees |

Is liye asal projects mein khud ka bridge banane ke bajaye CCIP jaisa tested protocol use karna behtar hai. Yeh assignment sirf **samajhne** ke liye hai.

---

## 8. Code walkthrough: SourceBridge.sol (Chain A)

### Part 1: State
```solidity
using SafeERC20 for IERC20;
IERC20 public immutable token;        // jo token lock hota hai
address public immutable relayer;     // sirf yeh unlock kar sakta hai
uint256 public lockNonce;             // har lock ki unique id
uint256 public totalLocked;           // bridge mein kitna band hai
mapping(uint256 => bool) public processedBurns;   // replay protection
```
- `immutable`: deploy ke baad relayer badal hi nahi sakta (simple, magar key rotate karna bhi mumkin nahi).
- `SafeERC20`: kuch tokens `transfer` pe `false` return karte hain bajaye revert ke. `safeTransfer` dono surton mein revert karta hai.

### Part 2: lock
```solidity
function lock(uint256 amount, address recipientOnB) external {
    if (amount == 0) revert ZeroAmount();
    if (recipientOnB == address(0)) revert ZeroAddress();
    lockNonce++;
    totalLocked += amount;
    token.safeTransferFrom(msg.sender, address(this), amount);
    emit Locked(msg.sender, recipientOnB, amount, lockNonce);
}
```
1. Checks: 0 amount ya 0 address mana.
2. Effects: nonce aur total pehle update.
3. Interaction: `safeTransferFrom` user se tokens khenchta hai. Is ke liye user ne pehle `approve` kiya hona chahiye, warna `ERC20InsufficientAllowance`.
4. Event: yahi Chain B ke liye "message" hai. `nonce` `indexed` hai taake relayer filter kar sake.

### Part 3: unlock
```solidity
function unlock(address recipient, uint256 amount, uint256 burnNonce) external onlyRelayer {
    if (processedBurns[burnNonce]) revert AlreadyProcessed(burnNonce);
    if (amount == 0) revert ZeroAmount();
    if (recipient == address(0)) revert ZeroAddress();
    processedBurns[burnNonce] = true;
    totalLocked -= amount;
    token.safeTransfer(recipient, amount);
    emit Unlocked(recipient, amount, burnNonce);
}
```
- `onlyRelayer`: koi aur bridge khaali na kar sake.
- `processedBurns` check + mark: ek burn sirf ek dafa.
- `totalLocked -= amount`: zyada unlock ki koshish ho to Solidity 0.8 **underflow** pe khud revert.

---

## 9. Code walkthrough: WrappedToken.sol + DestinationBridge.sol (Chain B)

### WrappedToken
```solidity
address public immutable bridge;
modifier onlyBridge() { if (msg.sender != bridge) revert NotBridge(msg.sender); _; }
constructor() ERC20("Wrapped Saylani Token", "wSYT") { bridge = msg.sender; }
function mint(address to, uint256 amount) external onlyBridge { _mint(to, amount); }
function burn(address from, uint256 amount) external onlyBridge { _burn(from, amount); }
```
- ⭐ `bridge = msg.sender`: token ko **DestinationBridge khud deploy** karta hai, is liye `msg.sender` bridge hi hai. Is se "pehle token ya pehle bridge?" wala masla (chicken and egg) khatam.
- Relayer bhi seedha `wrapped.mint` nahi kar sakta. Sirf bridge contract, jo nonce check karta hai.

### DestinationBridge
```solidity
constructor(address _relayer) {
    if (_relayer == address(0)) revert ZeroAddress();
    relayer = _relayer;
    wrappedToken = new WrappedToken();      // bridge = yeh contract
}

function mint(address recipient, uint256 amount, uint256 sourceNonce) external onlyRelayer {
    if (processedNonces[sourceNonce]) revert AlreadyProcessed(sourceNonce);
    ...
    processedNonces[sourceNonce] = true;
    wrappedToken.mint(recipient, amount);
    emit Minted(recipient, amount, sourceNonce);
}

function burn(uint256 amount, address recipientOnA) external {
    ...
    burnNonce++;
    wrappedToken.burn(msg.sender, amount);   // balance kam ho to ERC20InsufficientBalance
    emit Burned(msg.sender, recipientOnA, amount, burnNonce);
}
```
- `burn` mein **approve ki zaroorat nahi**, kyunke bridge hi token ka "malik" (minter/burner) hai aur sirf `msg.sender` ke apne tokens jalata hai.
- `Burned` event Chain A ke `unlock` ke liye "message" hai.

---

## 10. Tests: dono chains ek test mein

Foundry mein ek hi EVM hai, is liye dono "chains" ke contracts ek hi test mein deploy kiye. **Test khud relayer** hai:

```solidity
vm.recordLogs();                              // ab se saare events record karo
vm.prank(user);
source.lock(amount, recipientOnB);
Vm.Log[] memory logs = vm.getRecordedLogs();  // recorded events lo

for (...) {
    if (logs[i].emitter == address(source) && logs[i].topics[0] == SourceBridge.Locked.selector) {
        recipient = address(uint160(uint256(logs[i].topics[2])));  // indexed recipientOnB
        nonce     = uint256(logs[i].topics[3]);                    // indexed nonce
        amt       = abi.decode(logs[i].data, (uint256));           // non-indexed amount
    }
}
vm.prank(relayer);
destination.mint(recipient, amt, nonce);
```

| Log ka hissa | Kya hota hai |
|---|---|
| `topics[0]` | Event signature ka hash (`keccak256("Locked(address,address,uint256,uint256)")`) = `Locked.selector` |
| `topics[1..3]` | `indexed` parameters (sender, recipientOnB, nonce), har ek 32 byte |
| `data` | Baaqi (non-indexed) parameters, ABI encoded (amount) |

Bilkul yahi kaam asal relayer (`relayer/relayer.js`) ethers.js ke `contract.on("Locked", ...)` se karta hai.

### Invariant test (handler)
`BridgeHandler` ke do functions hain: `lockAndMint` aur `burnAndUnlock`. Foundry inhe random order aur random amounts ke saath 64 runs × 32 calls chalata hai, aur har call ke baad check karta hai: `locked == wrappedSupply`. `fail_on_revert = true` hai, to agar handler ki koi call fail ho to test fail.

| Test | Kya prove karta hai |
|---|---|
| `test_FullFlow_AtoB` | lock → event parho → mint: sara ko wSYT mile |
| `test_FullFlow_BtoA` | burn → event parho → unlock: ali ko SYT wapas |
| `test_RevertWhen_MintReplayed` | Wohi nonce dobara: `AlreadyProcessed`, supply nahi badhi |
| `test_RevertWhen_UnlockReplayed` | Wohi burnNonce dobara: `AlreadyProcessed` |
| `test_RevertWhen_NonRelayerMints/Unlocks` | Hacker mint/unlock nahi kar sakta |
| `test_RevertWhen_AnyoneCallsWrappedMintDirectly` | Relayer bhi seedha token mint nahi kar sakta |
| `test_SupplyInvariant_AfterRoundTrip` | Poora safar ke baad sab 0, ali ke poore paise wapas |
| `testFuzz_RoundTrip` | Koi bhi amount, hisaab barabar |
| `invariant_LockedEqualsWrappedSupply` | Random sequence ke baad bhi locked == supply |

---

## 11. Common mistakes ⚠️

| Ghalti | Nateeja | Sahi tareeqa |
|---|---|---|
| Processed mapping na rakhna | Ek lock pe bar bar mint (replay) | `processedNonces[nonce] = true` |
| Mark karne se pehle transfer | Reentrancy se double unlock ka khatra | Pehle state update, phir transfer |
| `mint` pe access control na lagana | Koi bhi muft tokens bana le | `onlyRelayer` + token pe `onlyBridge` |
| Lock bina `approve` ke | `ERC20InsufficientAllowance` | Pehle `token.approve(bridge, amount)` |
| Default value (0) ko valid maan lena | Nomad jaisa hack | Initialization aur zero values ka khayal |
| Ek hi key pe poora bridge | Key chori = sab khatam (Ronin) | Multisig / DON / light client |
| Event confirm hone se pehle mint | Chain A pe reorg ho jaye to lock gayab, mint baaqi | Relayer kuch blocks (finality) ka intezar kare |
| Test mein `vm.prank(relayer); destination.mint(x, y, source.lockNonce());` | `prank` `lockNonce()` wali call pe lag jata hai, mint test contract se hota hai → `NotRelayer` | Nonce pehle variable mein parho, phir `prank` |

---

## 12. Ek line mein yaad karo
- **Bridge** = ek chain pe lock/burn, dusri pe mint/unlock. Tokens udte nahi.
- **Lock & mint** = asal band, wrapped bana. **Burn & mint** = ek taraf khatam, dusri taraf naya.
- **Supply invariant** = locked on A == wrapped supply on B. Toota = hack.
- **Relayer** = events parh kar dusri chain pe tx karne wala. Is pe trust hi sab se bari kamzori.
- **Nonce + processed mapping** = replay protection. Pehle mark, phir transfer.
- **WrappedToken** = sirf bridge mint/burn kar sakta hai (`bridge = msg.sender` constructor mein).
- **Ronin** ~$625M = validator keys chori. **Wormhole** ~$325M = signature verification bug. **Nomad** ~$190M = bad initialization (root 0x00).
- **CCIP** = DON + Risk Management Network + rate limits, ek relayer key nahi.
- **vm.recordLogs / getRecordedLogs** = test mein relayer ki naqal: `topics[0]` = event selector, indexed = topics, baaqi = data.
