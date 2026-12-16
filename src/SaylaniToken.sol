// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @title SaylaniToken (Chain A ka asal token)
/// @notice Ek seedha saada ERC-20. Deploy karne wale ko shuru ki supply mil jaati hai.
/// Yahi token Chain A pe bridge mein LOCK hota hai.
contract SaylaniToken is ERC20 {
    // constructor: deploy karne wale (msg.sender) ko initialSupply mint kar do
    constructor(uint256 initialSupply) ERC20("Saylani Token", "SYT") {
        _mint(msg.sender, initialSupply);
    }
}
