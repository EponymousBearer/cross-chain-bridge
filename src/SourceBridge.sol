// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @title SourceBridge (Chain A)
/// @notice User yahan apne asal tokens LOCK karta hai. Relayer yeh event dekh kar
/// Chain B pe wrapped tokens mint karta hai. Wapsi pe (burn ke baad) relayer yahan UNLOCK karta hai.
/// @dev Educational bridge: sirf EK relayer pe bharosa (single trust point). Production mein aisa mat karo.
contract SourceBridge {
    using SafeERC20 for IERC20; // transfer fail ho to khud revert kar deta hai

    // ---------- State ----------
    IERC20 public immutable token; // jo token lock hota hai (Chain A ka asal token)
    address public immutable relayer; // sirf yeh address unlock kar sakta hai

    uint256 public lockNonce; // har lock pe +1. Har lock ki apni unique id
    uint256 public totalLocked; // abhi bridge mein kitne tokens band hain

    // burnNonce => kya yeh burn pehle hi unlock ho chuka? (replay protection)
    mapping(uint256 => bool) public processedBurns;

    // ---------- Events ----------
    /// @notice Relayer isi event ko sunta hai aur Chain B pe mint karta hai
    event Locked(address indexed sender, address indexed recipientOnB, uint256 amount, uint256 indexed nonce);
    event Unlocked(address indexed recipient, uint256 amount, uint256 indexed burnNonce);

    // ---------- Errors ----------
    error ZeroAmount();
    error ZeroAddress();
    error NotRelayer(address caller);
    error AlreadyProcessed(uint256 burnNonce);

    // ---------- Modifier ----------
    modifier onlyRelayer() {
        if (msg.sender != relayer) revert NotRelayer(msg.sender);
        _;
    }

    constructor(address _token, address _relayer) {
        if (_token == address(0) || _relayer == address(0)) revert ZeroAddress();
        token = IERC20(_token);
        relayer = _relayer;
    }

    /// @notice Step 1 (A → B): user tokens lock karta hai.
    /// @dev Pehle user ko `token.approve(bridge, amount)` karna zaroori hai.
    function lock(uint256 amount, address recipientOnB) external {
        if (amount == 0) revert ZeroAmount();
        if (recipientOnB == address(0)) revert ZeroAddress();

        // Effects pehle (checks-effects-interactions)
        lockNonce++; // naya nonce: 1, 2, 3 ...
        totalLocked += amount;

        // Interaction: user se tokens bridge mein khench lo
        token.safeTransferFrom(msg.sender, address(this), amount);

        // Event: relayer isi ko parh kar Chain B pe mint karega
        emit Locked(msg.sender, recipientOnB, amount, lockNonce);
    }

    /// @notice Step 4 (B → A): user ne Chain B pe burn kiya, relayer yahan asal tokens wapas deta hai.
    /// @param burnNonce Chain B ke Burned event ka nonce. Ek nonce sirf EK dafa chal sakta hai.
    function unlock(address recipient, uint256 amount, uint256 burnNonce) external onlyRelayer {
        if (processedBurns[burnNonce]) revert AlreadyProcessed(burnNonce); // replay attack band
        if (amount == 0) revert ZeroAmount();
        if (recipient == address(0)) revert ZeroAddress();

        processedBurns[burnNonce] = true; // pehle mark karo, phir tokens bhejo
        totalLocked -= amount; // zyada unlock karne ki koshish ho to 0.8 underflow pe revert

        token.safeTransfer(recipient, amount);
        emit Unlocked(recipient, amount, burnNonce);
    }
}
