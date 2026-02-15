// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test, console} from "forge-std/Test.sol";
import {PrizePoolDemo} from "../src/PrizePoolDemo.sol";

contract PrizePoolDemoTest is Test {
    // Re-declare events for expectEmit (solc 0.8.20 compat)
    event Deposited(address indexed user, uint256 amount);
    event Withdrawn(address indexed user, uint256 amount);
    event ResultSubmitted(bytes32 resultHash, uint256 winnersCount);
    event Claimed(address indexed user, uint256 amount);
    event Refunded(address indexed user, uint256 amount);
    event OracleUpdated(address indexed oldOracle, address indexed newOracle);
    event FeesWithdrawn(address indexed to, uint256 amount);

    PrizePoolDemo public pool;

    address admin = makeAddr("admin");
    address oracle = makeAddr("oracle");
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");
    address charlie = makeAddr("charlie");
    address dave = makeAddr("dave");

    uint256 constant START = 1000;
    uint256 constant END = 1360; // 6-min window
    uint256 constant N_WINNERS = 2;
    uint256 constant FEE_BPS = 100; // 1%
    uint256 constant GRACE = 3600; // 1 hour

    function setUp() public {
        vm.prank(admin);
        pool = new PrizePoolDemo(oracle, START, END, N_WINNERS, FEE_BPS, GRACE);

        // Fund test accounts
        vm.deal(alice, 10 ether);
        vm.deal(bob, 10 ether);
        vm.deal(charlie, 10 ether);
        vm.deal(dave, 10 ether);
    }

    // ═══════════════════ Helpers ═══════════════════

    function _depositAs(address user, uint256 amount) internal {
        vm.prank(user);
        pool.deposit{value: amount}();
    }

    function _depositAll() internal {
        vm.warp(START + 1);
        _depositAs(alice, 1 ether);
        _depositAs(bob, 2 ether);
        _depositAs(charlie, 1 ether);
    }

    function _settleDefault() internal {
        _depositAll();
        vm.warp(END + 1);

        // totalDeposits = 4 ether, fee = 0.04 ether, distributable = 3.96 ether
        address[] memory winners = new address[](2);
        uint256[] memory amounts = new uint256[](2);
        winners[0] = alice;
        winners[1] = bob;
        amounts[0] = 2 ether;
        amounts[1] = 1.96 ether;

        vm.prank(oracle);
        pool.submitResult(winners, amounts, keccak256("round1"));
    }

    // ═══════════════════ P0: deposit ═══════════════════

    function test_deposit_success() public {
        vm.warp(START + 1);
        _depositAs(alice, 1 ether);

        assertEq(pool.balances(alice), 1 ether);
        assertEq(pool.totalDeposits(), 1 ether);
        assertEq(pool.depositorCount(), 1);
    }

    function test_deposit_multiple_same_user() public {
        vm.warp(START + 1);
        _depositAs(alice, 1 ether);
        _depositAs(alice, 0.5 ether);

        assertEq(pool.balances(alice), 1.5 ether);
        assertEq(pool.depositorCount(), 1); // still 1 unique depositor
    }

    function test_deposit_revert_before_window() public {
        vm.warp(START - 1);
        vm.prank(alice);
        vm.expectRevert(PrizePoolDemo.OutsideDepositWindow.selector);
        pool.deposit{value: 1 ether}();
    }

    function test_deposit_revert_after_window() public {
        vm.warp(END + 1);
        vm.prank(alice);
        vm.expectRevert(PrizePoolDemo.OutsideDepositWindow.selector);
        pool.deposit{value: 1 ether}();
    }

    function test_deposit_revert_zero_amount() public {
        vm.warp(START + 1);
        vm.prank(alice);
        vm.expectRevert(PrizePoolDemo.ZeroAmount.selector);
        pool.deposit{value: 0}();
    }

    function test_deposit_revert_when_paused() public {
        vm.prank(admin);
        pool.pause();

        vm.warp(START + 1);
        vm.prank(alice);
        vm.expectRevert(); // EnforcedPause
        pool.deposit{value: 1 ether}();
    }

    function test_deposit_emits_event() public {
        vm.warp(START + 1);
        vm.expectEmit(true, false, false, true);
        emit Deposited(alice, 1 ether);
        _depositAs(alice, 1 ether);
    }

    // ═══════════════════ P0: withdrawEarly ═══════════════════

    function test_withdrawEarly_success() public {
        vm.warp(START + 1);
        _depositAs(alice, 1 ether);

        uint256 balBefore = alice.balance;
        vm.prank(alice);
        pool.withdrawEarly();

        assertEq(alice.balance, balBefore + 1 ether);
        assertEq(pool.balances(alice), 0);
        assertEq(pool.totalDeposits(), 0);
    }

    function test_withdrawEarly_revert_after_settled() public {
        _settleDefault();

        vm.prank(charlie); // charlie deposited but not a winner
        vm.expectRevert(PrizePoolDemo.AlreadySettled.selector);
        pool.withdrawEarly();
    }

    function test_withdrawEarly_revert_no_deposit() public {
        vm.warp(START + 1);
        vm.prank(dave); // never deposited
        vm.expectRevert(PrizePoolDemo.NoDeposit.selector);
        pool.withdrawEarly();
    }

    function test_withdrawEarly_revert_when_paused() public {
        vm.warp(START + 1);
        _depositAs(alice, 1 ether);

        vm.prank(admin);
        pool.pause();

        vm.prank(alice);
        vm.expectRevert(); // EnforcedPause
        pool.withdrawEarly();
    }

    // ═══════════════════ P0: submitResult ═══════════════════

    function test_submitResult_success() public {
        _depositAll();
        vm.warp(END + 1);

        address[] memory winners = new address[](2);
        uint256[] memory amounts = new uint256[](2);
        winners[0] = alice;
        winners[1] = bob;
        amounts[0] = 2 ether;
        amounts[1] = 1.96 ether;

        vm.prank(oracle);
        pool.submitResult(winners, amounts, keccak256("round1"));

        assertTrue(pool.settled());
        assertEq(pool.claimable(alice), 2 ether);
        assertEq(pool.claimable(bob), 1.96 ether);
        assertEq(pool.accumulatedFees(), 0.04 ether);
    }

    function test_submitResult_revert_not_oracle() public {
        _depositAll();
        vm.warp(END + 1);

        address[] memory winners = new address[](1);
        uint256[] memory amounts = new uint256[](1);
        winners[0] = alice;
        amounts[0] = 1 ether;

        vm.prank(alice);
        vm.expectRevert(PrizePoolDemo.NotOracle.selector);
        pool.submitResult(winners, amounts, keccak256("x"));
    }

    function test_submitResult_revert_duplicate() public {
        _settleDefault();

        address[] memory winners = new address[](1);
        uint256[] memory amounts = new uint256[](1);
        winners[0] = alice;
        amounts[0] = 1 ether;

        vm.prank(oracle);
        vm.expectRevert(PrizePoolDemo.AlreadySettled.selector);
        pool.submitResult(winners, amounts, keccak256("x"));
    }

    function test_submitResult_revert_array_mismatch() public {
        _depositAll();
        vm.warp(END + 1);

        address[] memory winners = new address[](2);
        uint256[] memory amounts = new uint256[](1);
        winners[0] = alice;
        winners[1] = bob;
        amounts[0] = 1 ether;

        vm.prank(oracle);
        vm.expectRevert(PrizePoolDemo.ArrayLengthMismatch.selector);
        pool.submitResult(winners, amounts, keccak256("x"));
    }

    function test_submitResult_revert_total_exceeds_pool() public {
        _depositAll();
        vm.warp(END + 1);

        // totalDeposits = 4 ether, distributable = 3.96 ether
        address[] memory winners = new address[](1);
        uint256[] memory amounts = new uint256[](1);
        winners[0] = alice;
        amounts[0] = 3.97 ether; // > distributable

        vm.prank(oracle);
        vm.expectRevert(PrizePoolDemo.WinnersTotalExceedsPool.selector);
        pool.submitResult(winners, amounts, keccak256("x"));
    }

    function test_submitResult_emits_event() public {
        _depositAll();
        vm.warp(END + 1);

        address[] memory winners = new address[](1);
        uint256[] memory amounts = new uint256[](1);
        winners[0] = alice;
        amounts[0] = 1 ether;

        bytes32 hash = keccak256("round1");
        vm.expectEmit(false, false, false, true);
        emit ResultSubmitted(hash, 1);

        vm.prank(oracle);
        pool.submitResult(winners, amounts, hash);
    }

    // ═══════════════════ P0: claim ═══════════════════

    function test_claim_success() public {
        _settleDefault();

        uint256 balBefore = alice.balance;
        vm.prank(alice);
        pool.claim();

        assertEq(alice.balance, balBefore + 2 ether);
        assertTrue(pool.claimed(alice));
    }

    function test_claim_revert_duplicate() public {
        _settleDefault();

        vm.prank(alice);
        pool.claim();

        vm.prank(alice);
        vm.expectRevert(PrizePoolDemo.AlreadyClaimed.selector);
        pool.claim();
    }

    function test_claim_revert_non_winner() public {
        _settleDefault();

        vm.prank(charlie); // deposited but not a winner
        vm.expectRevert(PrizePoolDemo.NothingToClaim.selector);
        pool.claim();
    }

    function test_claim_revert_not_settled() public {
        _depositAll();

        vm.prank(alice);
        vm.expectRevert(PrizePoolDemo.NotSettled.selector);
        pool.claim();
    }

    function test_claim_emits_event() public {
        _settleDefault();

        vm.expectEmit(true, false, false, true);
        emit Claimed(alice, 2 ether);

        vm.prank(alice);
        pool.claim();
    }

    // ═══════════════════ P0: refund ═══════════════════

    function test_refund_success() public {
        _depositAll();
        vm.warp(END + GRACE + 1); // past grace period, not settled

        uint256 balBefore = alice.balance;
        vm.prank(alice);
        pool.refund();

        assertEq(alice.balance, balBefore + 1 ether);
        assertEq(pool.balances(alice), 0);
    }

    function test_refund_revert_already_settled() public {
        _settleDefault();
        vm.warp(END + GRACE + 1);

        vm.prank(charlie);
        vm.expectRevert(PrizePoolDemo.AlreadySettled.selector);
        pool.refund();
    }

    function test_refund_revert_too_early() public {
        _depositAll();
        vm.warp(END + GRACE - 1); // not yet past grace period

        vm.prank(alice);
        vm.expectRevert(PrizePoolDemo.RefundTooEarly.selector);
        pool.refund();
    }

    function test_refund_revert_no_deposit() public {
        vm.warp(END + GRACE + 1);

        vm.prank(dave);
        vm.expectRevert(PrizePoolDemo.NoDeposit.selector);
        pool.refund();
    }

    function test_refund_emits_event() public {
        _depositAll();
        vm.warp(END + GRACE + 1);

        vm.expectEmit(true, false, false, true);
        emit Refunded(alice, 1 ether);

        vm.prank(alice);
        pool.refund();
    }

    // ═══════════════════ P1: pause / unpause ═══════════════════

    function test_pause_unpause() public {
        vm.prank(admin);
        pool.pause();
        assertTrue(pool.paused());

        vm.prank(admin);
        pool.unpause();
        assertFalse(pool.paused());
    }

    function test_pause_revert_non_admin() public {
        vm.prank(alice);
        vm.expectRevert(); // OwnableUnauthorizedAccount
        pool.pause();
    }

    // ═══════════════════ P1: setOracle ═══════════════════

    function test_setOracle_success() public {
        address newOracle = makeAddr("newOracle");
        vm.prank(admin);
        pool.setOracle(newOracle);
        assertEq(pool.oracle(), newOracle);
    }

    function test_setOracle_revert_non_admin() public {
        vm.prank(alice);
        vm.expectRevert(); // OwnableUnauthorizedAccount
        pool.setOracle(alice);
    }

    // ═══════════════════ P1: withdrawFees ═══════════════════

    function test_withdrawFees_success() public {
        _settleDefault();

        uint256 balBefore = admin.balance;
        vm.prank(admin);
        pool.withdrawFees();

        assertEq(admin.balance, balBefore + 0.04 ether);
        assertEq(pool.accumulatedFees(), 0);
    }

    function test_withdrawFees_revert_not_settled() public {
        _depositAll();
        vm.prank(admin);
        vm.expectRevert(PrizePoolDemo.NotSettled.selector);
        pool.withdrawFees();
    }

    function test_withdrawFees_revert_non_admin() public {
        _settleDefault();
        vm.prank(alice);
        vm.expectRevert(); // OwnableUnauthorizedAccount
        pool.withdrawFees();
    }

    function test_withdrawFees_revert_double_withdraw() public {
        _settleDefault();

        vm.prank(admin);
        pool.withdrawFees();

        vm.prank(admin);
        vm.expectRevert(PrizePoolDemo.NoFeesToWithdraw.selector);
        pool.withdrawFees();
    }

    // ═══════════════════ P1: constructor validation ═══════════════════

    function test_constructor_revert_fee_too_high() public {
        vm.prank(admin);
        vm.expectRevert(PrizePoolDemo.InvalidFeeBps.selector);
        new PrizePoolDemo(oracle, START, END, N_WINNERS, 101, GRACE);
    }

    // ═══════════════════ P1: reentrancy guard ═══════════════════

    function test_reentrancy_on_claim() public {
        // Deploy attacker contract
        ReentrancyAttacker attacker = new ReentrancyAttacker(address(pool));
        vm.deal(address(attacker), 10 ether);

        // Deposit as attacker
        vm.warp(START + 1);
        attacker.doDeposit(1 ether);

        // Also deposit as bob
        _depositAs(bob, 1 ether);

        vm.warp(END + 1);

        // Settle: attacker wins
        address[] memory winners = new address[](1);
        uint256[] memory amounts = new uint256[](1);
        winners[0] = address(attacker);
        // totalDeposits=2 ether, fee=0.02 ether, distributable=1.98 ether
        amounts[0] = 1.98 ether;

        vm.prank(oracle);
        pool.submitResult(winners, amounts, keccak256("atk"));

        // Attacker tries reentrant claim - should fail
        vm.expectRevert(); // ReentrancyGuardReentrantCall
        attacker.attack();
    }

    // ═══════════════════ Integration: full lifecycle ═══════════════════

    function test_full_lifecycle() public {
        // 1. Deposits
        vm.warp(START + 1);
        _depositAs(alice, 1 ether);
        _depositAs(bob, 2 ether);
        _depositAs(charlie, 1 ether);
        assertEq(pool.totalDeposits(), 4 ether);
        assertEq(pool.depositorCount(), 3);

        // 2. Dave deposits then withdraws early
        _depositAs(dave, 0.5 ether);
        assertEq(pool.totalDeposits(), 4.5 ether);

        vm.prank(dave);
        pool.withdrawEarly();
        assertEq(pool.totalDeposits(), 4 ether);

        // 3. Settlement
        vm.warp(END + 1);
        address[] memory winners = new address[](2);
        uint256[] memory amounts = new uint256[](2);
        winners[0] = alice;
        winners[1] = bob;
        // fee = 4 * 100 / 10000 = 0.04 ether, distributable = 3.96 ether
        amounts[0] = 2 ether;
        amounts[1] = 1.96 ether;

        vm.prank(oracle);
        pool.submitResult(winners, amounts, keccak256("final"));

        // 4. Winners claim
        vm.prank(alice);
        pool.claim();
        vm.prank(bob);
        pool.claim();

        // 5. Admin withdraws fees
        uint256 adminBalBefore = admin.balance;
        vm.prank(admin);
        pool.withdrawFees();
        assertEq(admin.balance, adminBalBefore + 0.04 ether);

        // 6. All funds distributed: winners got 2 + 1.96 = 3.96 ether, fees = 0.04 ether
        // Total out = 4 ether = totalDeposits. Contract is drained.
        assertEq(address(pool).balance, 0);
    }
}

/// @notice Helper contract to test reentrancy protection
contract ReentrancyAttacker {
    PrizePoolDemo public pool;
    bool public attacking;

    constructor(address _pool) {
        pool = PrizePoolDemo(_pool);
    }

    function doDeposit(uint256 amount) external {
        pool.deposit{value: amount}();
    }

    function attack() external {
        attacking = true;
        pool.claim();
    }

    receive() external payable {
        if (attacking) {
            attacking = false;
            pool.claim(); // reentrant call
        }
    }
}
