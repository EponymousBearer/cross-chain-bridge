// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {WrappedToken} from "./WrappedToken.sol";

/// @title DestinationBridge (Chain B)
/// @notice Relayer yahan wrapped tokens MINT karta hai (Chain A ke lock ke baad).
/// User wapas jaane ke liye yahan BURN karta hai, aur relayer Chain A pe unlock karta hai.
contract DestinationBridge {
    // ---------- State ----------
    WrappedToken public immutable wrappedToken; // bridge ka apna banaya hua token
    address public immutable relayer; // sirf yeh mint kar sakta hai

    uint256 public burnNonce; // har burn pe +1

    // Chain A ka lockNonce => kya is pe mint ho chuka? (replay protection)
    mapping(uint256 => bool) public processedNonces;

    // ---------- Events ----------
    event Minted(address indexed recipient, uint256 amount, uint256 indexed sourceNonce);
    /// @notice Relayer isi event ko sunta hai aur Chain A pe unlock karta hai
    event Burned(address indexed sender, address indexed recipientOnA, uint256 amount, uint256 indexed nonce);

    // ---------- Errors ----------
    error ZeroAmount();
    error ZeroAddress();
    error NotRelayer(address caller);
    error AlreadyProcessed(uint256 sourceNonce);

    modifier onlyRelayer() {
        if (msg.sender != relayer) revert NotRelayer(msg.sender);
        _;
    }

    constructor(address _relayer) {
        if (_relayer == address(0)) revert ZeroAddress();
        relayer = _relayer;
        // Bridge khud token deploy karta hai, taake token ka "bridge" yahi contract ho
        wrappedToken = new WrappedToken();
    }

    /// @notice Step 2 (A → B): relayer ne Chain A pe Locked event dekha, ab yahan mint karo.
    /// @param sourceNonce Chain A ke Locked event ka nonce. Ek nonce pe sirf EK dafa mint.
    function mint(address recipient, uint256 amount, uint256 sourceNonce) external onlyRelayer {
        if (processedNonces[sourceNonce]) revert AlreadyProcessed(sourceNonce); // double mint band
        if (amount == 0) revert ZeroAmount();
        if (recipient == address(0)) revert ZeroAddress();

        processedNonces[sourceNonce] = true;
        wrappedToken.mint(recipient, amount);
        emit Minted(recipient, amount, sourceNonce);
    }

    /// @notice Step 3 (B → A): user apne wrapped tokens jala deta hai.
    /// @dev Approve ki zaroorat nahi: bridge hi token ka malik (minter/burner) hai.
    function burn(uint256 amount, address recipientOnA) external {
        if (amount == 0) revert ZeroAmount();
        if (recipientOnA == address(0)) revert ZeroAddress();

        burnNonce++;
        wrappedToken.burn(msg.sender, amount); // balance kam ho to ERC20 khud revert karega

        emit Burned(msg.sender, recipientOnA, amount, burnNonce);
    }
}
