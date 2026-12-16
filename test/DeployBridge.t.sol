// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {DeploySourceChain, DeployDestinationChain} from "../script/DeployBridge.s.sol";
import {SaylaniToken} from "../src/SaylaniToken.sol";
import {SourceBridge} from "../src/SourceBridge.sol";
import {DestinationBridge} from "../src/DestinationBridge.sol";

/// @notice Deploy scripts ka test: dono "chains" deploy karo aur ek poora safar chala ke dekho
contract DeployBridgeTest is Test {
    address relayer = makeAddr("relayer");

    function test_DeployScripts_WireCorrectly() public {
        vm.setEnv("RELAYER_ADDRESS", vm.toString(relayer));
        (SaylaniToken token, SourceBridge source) = new DeploySourceChain().run();
        DestinationBridge destination = new DeployDestinationChain().run();

        assertEq(address(source.token()), address(token));
        assertEq(source.relayer(), relayer);
        assertEq(destination.relayer(), relayer);
        assertEq(destination.wrappedToken().bridge(), address(destination));
        assertEq(token.totalSupply(), 1_000_000 ether);
    }

    function test_DeployedContracts_Work() public {
        DeploySourceChain a = new DeploySourceChain();
        (SaylaniToken token, SourceBridge source) = a.deploy(relayer);
        DestinationBridge destination = new DeployDestinationChain().deploy(relayer);

        address user = makeAddr("user");
        deal(address(token), user, 5 ether);
        vm.startPrank(user);
        token.approve(address(source), 5 ether);
        source.lock(5 ether, user);
        vm.stopPrank();

        uint256 nonce = source.lockNonce(); // pehle parh lo: vm.prank sirf AGLI call pe lagta hai
        vm.prank(relayer);
        destination.mint(user, 5 ether, nonce);
        assertEq(destination.wrappedToken().balanceOf(user), 5 ether);
    }
}
