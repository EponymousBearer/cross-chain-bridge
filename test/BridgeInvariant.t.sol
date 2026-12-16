// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {SaylaniToken} from "../src/SaylaniToken.sol";
import {SourceBridge} from "../src/SourceBridge.sol";
import {DestinationBridge} from "../src/DestinationBridge.sol";
import {WrappedToken} from "../src/WrappedToken.sol";

/// @notice Handler: Foundry isi ke functions random order mein bar bar chalata hai.
/// Har function ek POORA bridge safar karta hai (user action + relayer action).
contract BridgeHandler is Test {
    SaylaniToken public token;
    SourceBridge public source;
    DestinationBridge public destination;
    WrappedToken public wrapped;
    address public relayer;

    address[] public users;

    constructor(SaylaniToken _t, SourceBridge _s, DestinationBridge _d, address _relayer) {
        token = _t;
        source = _s;
        destination = _d;
        wrapped = _d.wrappedToken();
        relayer = _relayer;
        users.push(makeAddr("u1"));
        users.push(makeAddr("u2"));
        users.push(makeAddr("u3"));
    }

    /// @dev A → B: lock + mint
    function lockAndMint(uint256 userSeed, uint256 amount) external {
        address user = users[userSeed % users.length];
        uint256 bal = token.balanceOf(user);
        if (bal == 0) return;
        amount = bound(amount, 1, bal);

        vm.startPrank(user);
        token.approve(address(source), amount);
        source.lock(amount, user);
        vm.stopPrank();

        // Nonce pehle parho: vm.prank sirf AGLI external call pe lagta hai (lockNonce() bhi call hai!)
        uint256 nonce = source.lockNonce();
        vm.prank(relayer); // relayer ne event dekha
        destination.mint(user, amount, nonce);
    }

    /// @dev B → A: burn + unlock
    function burnAndUnlock(uint256 userSeed, uint256 amount) external {
        address user = users[userSeed % users.length];
        uint256 bal = wrapped.balanceOf(user);
        if (bal == 0) return;
        amount = bound(amount, 1, bal);

        vm.prank(user);
        destination.burn(amount, user);

        uint256 nonce = destination.burnNonce();
        vm.prank(relayer);
        source.unlock(user, amount, nonce);
    }
}

contract BridgeInvariantTest is Test {
    SaylaniToken token;
    SourceBridge source;
    DestinationBridge destination;
    BridgeHandler handler;
    address relayer = makeAddr("relayer");

    function setUp() public {
        token = new SaylaniToken(0);
        source = new SourceBridge(address(token), relayer);
        destination = new DestinationBridge(relayer);
        handler = new BridgeHandler(token, source, destination, relayer);

        // Har user ko kuch tokens do (deal ERC20 balance set karta hai)
        for (uint256 i = 0; i < 3; i++) {
            deal(address(token), handler.users(i), 1_000 ether, true);
        }
        targetContract(address(handler)); // sirf handler ke functions random chalenge
    }

    /// @notice SAB SE ZAROORI: Chain A pe jitna lock hai == Chain B pe jitna wrapped hai
    function invariant_LockedEqualsWrappedSupply() public view {
        assertEq(token.balanceOf(address(source)), destination.wrappedToken().totalSupply());
        assertEq(source.totalLocked(), destination.wrappedToken().totalSupply());
    }

    /// @notice Total asal tokens kabhi kam ya zyada nahi hote (sirf jagah badalti hai)
    function invariant_TotalTokensConstant() public view {
        assertEq(token.totalSupply(), 3_000 ether);
    }
}
