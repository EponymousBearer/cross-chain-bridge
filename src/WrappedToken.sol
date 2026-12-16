// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @title WrappedToken (Chain B pe asal token ki "parchi")
/// @notice Har wrapped token ke peeche Chain A pe ek asal token lock hota hai.
/// Sirf bridge contract hi mint aur burn kar sakta hai.
contract WrappedToken is ERC20 {
    address public immutable bridge; // DestinationBridge ka address

    error NotBridge(address caller);

    modifier onlyBridge() {
        if (msg.sender != bridge) revert NotBridge(msg.sender);
        _;
    }

    // DestinationBridge khud is token ko deploy karta hai, is liye msg.sender = bridge
    constructor() ERC20("Wrapped Saylani Token", "wSYT") {
        bridge = msg.sender;
    }

    /// @notice Naye wrapped tokens banao (jab Chain A pe lock hua ho)
    function mint(address to, uint256 amount) external onlyBridge {
        _mint(to, amount);
    }

    /// @notice Wrapped tokens khatam karo (jab user wapas Chain A jana chahe)
    function burn(address from, uint256 amount) external onlyBridge {
        _burn(from, amount);
    }
}
