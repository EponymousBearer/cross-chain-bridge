// ============================================================================
// Off-chain relayer (EXAMPLE CODE, sirf samajhne ke liye. Tests mein iski zaroorat nahi)
// ----------------------------------------------------------------------------
// Kaam: Chain A pe "Locked" events suno  -> Chain B pe mint() call karo
//       Chain B pe "Burned" events suno  -> Chain A pe unlock() call karo
//
// Chalane ka tareeqa (agar chahiye):
//   cd relayer && npm install
//   .env mein: RPC_A, RPC_B, RELAYER_PRIVATE_KEY, SOURCE_BRIDGE, DESTINATION_BRIDGE
//   node relayer.js
//
// ⚠️ Yeh poora bridge ISI ek private key pe chalta hai. Key chori = bridge khaali.
//    (Ronin hack mein bhi validator keys hi chori hui thin.)
// ============================================================================
require("dotenv").config();
const { ethers } = require("ethers");

// Sirf woh hisse jo relayer ko chahiye (Human-readable ABI)
const SOURCE_ABI = [
  "event Locked(address indexed sender, address indexed recipientOnB, uint256 amount, uint256 indexed nonce)",
  "function unlock(address recipient, uint256 amount, uint256 burnNonce)",
  "function processedBurns(uint256) view returns (bool)",
];
const DEST_ABI = [
  "event Burned(address indexed sender, address indexed recipientOnA, uint256 amount, uint256 indexed nonce)",
  "function mint(address recipient, uint256 amount, uint256 sourceNonce)",
  "function processedNonces(uint256) view returns (bool)",
];

async function main() {
  // Do alag chains, do alag providers, magar EK hi relayer key
  const providerA = new ethers.JsonRpcProvider(process.env.RPC_A);
  const providerB = new ethers.JsonRpcProvider(process.env.RPC_B);
  const walletA = new ethers.Wallet(process.env.RELAYER_PRIVATE_KEY, providerA);
  const walletB = new ethers.Wallet(process.env.RELAYER_PRIVATE_KEY, providerB);

  const source = new ethers.Contract(process.env.SOURCE_BRIDGE, SOURCE_ABI, walletA);
  const destination = new ethers.Contract(process.env.DESTINATION_BRIDGE, DEST_ABI, walletB);

  console.log("Relayer:", walletA.address, "listening...");

  // A -> B: Locked dekha to mint karo
  source.on("Locked", async (sender, recipientOnB, amount, nonce, event) => {
    console.log(`Locked #${nonce}: ${ethers.formatEther(amount)} for ${recipientOnB}`);
    // Asal relayer yahan kuch blocks (confirmations) intezar karta hai, taake reorg ka khatra na rahe
    await event.getTransactionReceipt?.();
    if (await destination.processedNonces(nonce)) return; // pehle ho chuka (contract bhi rokega)
    const tx = await destination.mint(recipientOnB, amount, nonce);
    await tx.wait();
    console.log(`  minted on B, tx ${tx.hash}`);
  });

  // B -> A: Burned dekha to unlock karo
  destination.on("Burned", async (sender, recipientOnA, amount, nonce) => {
    console.log(`Burned #${nonce}: ${ethers.formatEther(amount)} for ${recipientOnA}`);
    if (await source.processedBurns(nonce)) return;
    const tx = await source.unlock(recipientOnA, amount, nonce);
    await tx.wait();
    console.log(`  unlocked on A, tx ${tx.hash}`);
  });
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
