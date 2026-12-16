// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test, Vm} from "forge-std/Test.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {SaylaniToken} from "../src/SaylaniToken.sol";
import {SourceBridge} from "../src/SourceBridge.sol";
import {DestinationBridge} from "../src/DestinationBridge.sol";
import {WrappedToken} from "../src/WrappedToken.sol";

/// @notice Dono chains EK hi test mein: "Chain A" = SaylaniToken + SourceBridge,
/// "Chain B" = DestinationBridge + WrappedToken. Test khud relayer ka kirdar ada karta hai:
/// events parhta hai (vm.recordLogs) aur dusri "chain" pe function call karta hai.
contract BridgeTest is Test {
    // Chain A
    SaylaniToken token;
    SourceBridge source;
    // Chain B
    DestinationBridge destination;
    WrappedToken wrapped;

    address relayer = makeAddr("relayer");
    address ali = makeAddr("ali"); // Chain A pe user
    address sara = makeAddr("sara"); // Chain B pe recipient
    address hacker = makeAddr("hacker");

    uint256 constant ALI_BALANCE = 1_000 ether;

    function setUp() public {
        token = new SaylaniToken(1_000_000 ether);
        source = new SourceBridge(address(token), relayer);
        destination = new DestinationBridge(relayer);
        wrapped = destination.wrappedToken();

        token.transfer(ali, ALI_BALANCE);
        vm.prank(ali);
        token.approve(address(source), type(uint256).max); // ali bridge ko ijazat deta hai
    }

    // ================= Relayer helpers (off-chain relayer ki naqal) =================

    /// @dev Ali lock karta hai, phir hum recorded logs mein se Locked event dhoondte hain
    function _lockAndReadEvent(address user, uint256 amount, address recipientOnB)
        internal
        returns (address recipient, uint256 amt, uint256 nonce)
    {
        vm.recordLogs();
        vm.prank(user);
        source.lock(amount, recipientOnB);
        Vm.Log[] memory logs = vm.getRecordedLogs();

        for (uint256 i = 0; i < logs.length; i++) {
            // topics[0] = event signature ka hash. Sirf bridge ka Locked event chahiye
            if (logs[i].emitter == address(source) && logs[i].topics[0] == SourceBridge.Locked.selector) {
                recipient = address(uint160(uint256(logs[i].topics[2]))); // indexed recipientOnB
                nonce = uint256(logs[i].topics[3]); // indexed nonce
                amt = abi.decode(logs[i].data, (uint256)); // non-indexed amount data mein hota hai
                return (recipient, amt, nonce);
            }
        }
        revert("Locked event not found");
    }

    /// @dev Chain B pe burn, phir Burned event parho
    function _burnAndReadEvent(address user, uint256 amount, address recipientOnA)
        internal
        returns (address recipient, uint256 amt, uint256 nonce)
    {
        vm.recordLogs();
        vm.prank(user);
        destination.burn(amount, recipientOnA);
        Vm.Log[] memory logs = vm.getRecordedLogs();

        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter == address(destination) && logs[i].topics[0] == DestinationBridge.Burned.selector) {
                recipient = address(uint160(uint256(logs[i].topics[2])));
                nonce = uint256(logs[i].topics[3]);
                amt = abi.decode(logs[i].data, (uint256));
                return (recipient, amt, nonce);
            }
        }
        revert("Burned event not found");
    }

    /// @dev Poora A → B safar: lock + relayer mint
    function _bridgeToB(address user, uint256 amount, address recipientOnB) internal returns (uint256 nonce) {
        (address r, uint256 a, uint256 n) = _lockAndReadEvent(user, amount, recipientOnB);
        vm.prank(relayer);
        destination.mint(r, a, n);
        return n;
    }

    // ================= Setup =================

    function test_Setup() public view {
        assertEq(address(source.token()), address(token));
        assertEq(source.relayer(), relayer);
        assertEq(destination.relayer(), relayer);
        assertEq(wrapped.bridge(), address(destination)); // token ka malik bridge hai
        assertEq(wrapped.symbol(), "wSYT");
    }

    function test_RevertWhen_ZeroAddressInConstructor() public {
        vm.expectRevert(SourceBridge.ZeroAddress.selector);
        new SourceBridge(address(0), relayer);
        vm.expectRevert(SourceBridge.ZeroAddress.selector);
        new SourceBridge(address(token), address(0));
        vm.expectRevert(DestinationBridge.ZeroAddress.selector);
        new DestinationBridge(address(0));
    }

    // ================= A → B (lock + mint) =================

    function test_Lock_TransfersTokensAndEmits() public {
        vm.expectEmit(true, true, true, true, address(source));
        emit SourceBridge.Locked(ali, sara, 100 ether, 1);

        vm.prank(ali);
        source.lock(100 ether, sara);

        assertEq(token.balanceOf(address(source)), 100 ether);
        assertEq(token.balanceOf(ali), ALI_BALANCE - 100 ether);
        assertEq(source.totalLocked(), 100 ether);
        assertEq(source.lockNonce(), 1);
    }

    function test_FullFlow_AtoB() public {
        uint256 nonce = _bridgeToB(ali, 250 ether, sara);

        assertEq(nonce, 1);
        assertEq(wrapped.balanceOf(sara), 250 ether); // Chain B pe sara ko wrapped mila
        assertEq(wrapped.totalSupply(), 250 ether);
        assertTrue(destination.processedNonces(1));
    }

    function test_NoncesIncrease() public {
        assertEq(_bridgeToB(ali, 1 ether, sara), 1);
        assertEq(_bridgeToB(ali, 2 ether, sara), 2);
        assertEq(_bridgeToB(ali, 3 ether, sara), 3);
        assertEq(wrapped.balanceOf(sara), 6 ether);
    }

    function test_RevertWhen_LockZero() public {
        vm.prank(ali);
        vm.expectRevert(SourceBridge.ZeroAmount.selector);
        source.lock(0, sara);
    }

    function test_RevertWhen_LockToZeroAddress() public {
        vm.prank(ali);
        vm.expectRevert(SourceBridge.ZeroAddress.selector);
        source.lock(1 ether, address(0));
    }

    function test_RevertWhen_LockWithoutApproval() public {
        token.transfer(hacker, 10 ether); // hacker ke paas token hai magar approve nahi kiya
        vm.prank(hacker);
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, address(source), 0, 10 ether)
        );
        source.lock(10 ether, sara);
    }

    // ================= Replay + relayer checks (mint) =================

    function test_RevertWhen_MintReplayed() public {
        (address r, uint256 a, uint256 n) = _lockAndReadEvent(ali, 100 ether, sara);
        vm.startPrank(relayer);
        destination.mint(r, a, n);
        // Wohi event dobara bhejo → double mint nahi hona chahiye
        vm.expectRevert(abi.encodeWithSelector(DestinationBridge.AlreadyProcessed.selector, n));
        destination.mint(r, a, n);
        vm.stopPrank();
        assertEq(wrapped.totalSupply(), 100 ether);
    }

    function test_RevertWhen_NonRelayerMints() public {
        vm.prank(hacker);
        vm.expectRevert(abi.encodeWithSelector(DestinationBridge.NotRelayer.selector, hacker));
        destination.mint(hacker, 1_000_000 ether, 99); // muft ke tokens banane ki koshish
    }

    function test_RevertWhen_MintZeroOrZeroAddress() public {
        vm.startPrank(relayer);
        vm.expectRevert(DestinationBridge.ZeroAmount.selector);
        destination.mint(sara, 0, 1);
        vm.expectRevert(DestinationBridge.ZeroAddress.selector);
        destination.mint(address(0), 1, 1);
        vm.stopPrank();
    }

    function test_RevertWhen_AnyoneCallsWrappedMintDirectly() public {
        // WrappedToken pe sirf bridge mint/burn kar sakta hai, relayer bhi nahi
        vm.prank(relayer);
        vm.expectRevert(abi.encodeWithSelector(WrappedToken.NotBridge.selector, relayer));
        wrapped.mint(relayer, 1 ether);
        vm.prank(hacker);
        vm.expectRevert(abi.encodeWithSelector(WrappedToken.NotBridge.selector, hacker));
        wrapped.burn(sara, 1 ether);
    }

    // ================= B → A (burn + unlock) =================

    function test_FullFlow_BtoA() public {
        _bridgeToB(ali, 300 ether, sara);

        // Sara 100 wrapped jalati hai aur Chain A pe ali ko bhejti hai
        (address r, uint256 a, uint256 n) = _burnAndReadEvent(sara, 100 ether, ali);
        assertEq(n, 1);
        assertEq(wrapped.balanceOf(sara), 200 ether);

        vm.prank(relayer);
        source.unlock(r, a, n);

        assertEq(token.balanceOf(ali), ALI_BALANCE - 300 ether + 100 ether);
        assertEq(token.balanceOf(address(source)), 200 ether);
        assertEq(source.totalLocked(), 200 ether);
        assertTrue(source.processedBurns(1));
    }

    function test_Burn_EmitsEvent() public {
        _bridgeToB(ali, 10 ether, sara);
        vm.expectEmit(true, true, true, true, address(destination));
        emit DestinationBridge.Burned(sara, ali, 4 ether, 1);
        vm.prank(sara);
        destination.burn(4 ether, ali);
    }

    function test_RevertWhen_UnlockReplayed() public {
        _bridgeToB(ali, 300 ether, sara);
        (address r, uint256 a, uint256 n) = _burnAndReadEvent(sara, 100 ether, ali);
        vm.startPrank(relayer);
        source.unlock(r, a, n);
        vm.expectRevert(abi.encodeWithSelector(SourceBridge.AlreadyProcessed.selector, n));
        source.unlock(r, a, n);
        vm.stopPrank();
    }

    function test_RevertWhen_NonRelayerUnlocks() public {
        _bridgeToB(ali, 300 ether, sara);
        vm.prank(hacker);
        vm.expectRevert(abi.encodeWithSelector(SourceBridge.NotRelayer.selector, hacker));
        source.unlock(hacker, 300 ether, 1); // bridge khaali karne ki koshish
    }

    function test_RevertWhen_UnlockMoreThanLocked() public {
        _bridgeToB(ali, 10 ether, sara);
        vm.prank(relayer);
        vm.expectRevert(); // totalLocked -= amount → underflow (0x11 panic)
        source.unlock(ali, 11 ether, 1);
    }

    function test_RevertWhen_UnlockZeroOrZeroAddress() public {
        vm.startPrank(relayer);
        vm.expectRevert(SourceBridge.ZeroAmount.selector);
        source.unlock(ali, 0, 1);
        vm.expectRevert(SourceBridge.ZeroAddress.selector);
        source.unlock(address(0), 1, 1);
        vm.stopPrank();
    }

    function test_RevertWhen_BurnMoreThanBalance() public {
        _bridgeToB(ali, 10 ether, sara);
        vm.prank(sara);
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, sara, 10 ether, 11 ether)
        );
        destination.burn(11 ether, ali);
    }

    function test_RevertWhen_BurnZeroOrZeroAddress() public {
        vm.startPrank(sara);
        vm.expectRevert(DestinationBridge.ZeroAmount.selector);
        destination.burn(0, ali);
        vm.expectRevert(DestinationBridge.ZeroAddress.selector);
        destination.burn(1, address(0));
        vm.stopPrank();
    }

    // ================= Supply invariant =================

    function test_SupplyInvariant_AfterRoundTrip() public {
        _bridgeToB(ali, 500 ether, sara);
        assertEq(token.balanceOf(address(source)), wrapped.totalSupply());

        (address r, uint256 a, uint256 n) = _burnAndReadEvent(sara, 500 ether, ali);
        // Burn ho gaya magar unlock abhi nahi hua: is "darmiyani" waqt mein locked > supply
        assertGt(token.balanceOf(address(source)), wrapped.totalSupply());
        vm.prank(relayer);
        source.unlock(r, a, n);

        assertEq(token.balanceOf(address(source)), 0);
        assertEq(wrapped.totalSupply(), 0);
        assertEq(token.balanceOf(ali), ALI_BALANCE); // ali ko poore paise wapas
    }

    // ================= Fuzz =================

    /// @notice Koi bhi amount lock karo, kuch hissa wapas lao: hisaab hamesha barabar rahe
    function testFuzz_RoundTrip(uint256 lockAmount, uint256 burnAmount) public {
        lockAmount = bound(lockAmount, 1, ALI_BALANCE);
        burnAmount = bound(burnAmount, 1, lockAmount);

        _bridgeToB(ali, lockAmount, sara);
        (address r, uint256 a, uint256 n) = _burnAndReadEvent(sara, burnAmount, ali);
        vm.prank(relayer);
        source.unlock(r, a, n);

        assertEq(token.balanceOf(address(source)), wrapped.totalSupply());
        assertEq(wrapped.balanceOf(sara), lockAmount - burnAmount);
        assertEq(token.balanceOf(ali), ALI_BALANCE - lockAmount + burnAmount);
    }
}
