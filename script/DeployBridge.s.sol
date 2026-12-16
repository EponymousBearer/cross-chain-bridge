// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console2} from "forge-std/Script.sol";
import {SaylaniToken} from "../src/SaylaniToken.sol";
import {SourceBridge} from "../src/SourceBridge.sol";
import {DestinationBridge} from "../src/DestinationBridge.sol";

/// @title DeploySourceChain (Chain A pe chalao, misaal: Sepolia)
/// @notice SaylaniToken + SourceBridge deploy karta hai. RELAYER_ADDRESS env variable se aata hai.
contract DeploySourceChain is Script {
    uint256 public constant INITIAL_SUPPLY = 1_000_000 ether;

    function run() external returns (SaylaniToken token, SourceBridge source) {
        return deploy(vm.envAddress("RELAYER_ADDRESS"));
    }

    function deploy(address relayer) public returns (SaylaniToken token, SourceBridge source) {
        vm.startBroadcast();
        token = new SaylaniToken(INITIAL_SUPPLY); // supply deploy karne wale ko
        source = new SourceBridge(address(token), relayer);
        vm.stopBroadcast();
        console2.log("SaylaniToken:", address(token));
        console2.log("SourceBridge:", address(source));
    }
}

/// @title DeployDestinationChain (Chain B pe chalao, misaal: Arbitrum Sepolia)
/// @notice DestinationBridge deploy karta hai, jo khud WrappedToken bana leta hai.
contract DeployDestinationChain is Script {
    function run() external returns (DestinationBridge destination) {
        return deploy(vm.envAddress("RELAYER_ADDRESS"));
    }

    function deploy(address relayer) public returns (DestinationBridge destination) {
        vm.startBroadcast();
        destination = new DestinationBridge(relayer);
        vm.stopBroadcast();
        console2.log("DestinationBridge:", address(destination));
        console2.log("WrappedToken:", address(destination.wrappedToken()));
    }
}
