// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

/// @title PrizePoolDemo
/// @notice Minimal demo: players deposit → oracle settles → top-N claim → refund fallback
contract PrizePoolDemo is ReentrancyGuard, Pausable, Ownable {
    // ── Errors ──────────────────────────────────────────────────────────
    error OutsideDepositWindow();
    error ZeroAmount();
    error AlreadySettled();
    error NotSettled();
    error NotOracle();
    error NoDeposit();
    error AlreadyClaimed();
    error NothingToClaim();
    error RefundTooEarly();
    error ArrayLengthMismatch();
    error WinnersTotalExceedsPool();
    error InvalidFeeBps();
    error NoFeesToWithdraw();
    error TransferFailed();

    // ── Events ──────────────────────────────────────────────────────────
    event Deposited(address indexed user, uint256 amount);
    event Withdrawn(address indexed user, uint256 amount);
    event ResultSubmitted(bytes32 resultHash, uint256 winnersCount);
    event Claimed(address indexed user, uint256 amount);
    event Refunded(address indexed user, uint256 amount);
    event OracleUpdated(address indexed oldOracle, address indexed newOracle);
    event FeesWithdrawn(address indexed to, uint256 amount);

    // ── Immutable config ────────────────────────────────────────────────
    uint256 public immutable poolStart;
    uint256 public immutable poolEnd;
    uint256 public immutable nWinners;
    uint256 public immutable feeBps; // basis points, max 100 (1%)
    uint256 public immutable gracePeriod; // seconds after poolEnd before refund unlocks

    // ── State ───────────────────────────────────────────────────────────
    address public oracle;
    bool public settled;
    uint256 public totalDeposits;
    uint256 public accumulatedFees;

    mapping(address => uint256) public balances;
    mapping(address => uint256) public claimable;
    mapping(address => bool) public claimed;
    address[] public depositors;
    mapping(address => bool) private isDepositor;

    // ── Modifiers ───────────────────────────────────────────────────────
    modifier onlyOracle() {
        if (msg.sender != oracle) revert NotOracle();
        _;
    }

    // ── Constructor ─────────────────────────────────────────────────────
    /// @param _oracle      Trusted backend address that submits results
    /// @param _poolStart   Timestamp when deposit window opens
    /// @param _poolEnd     Timestamp when deposit window closes
    /// @param _nWinners    Max number of winners
    /// @param _feeBps      Platform fee in basis points (max 100 = 1%)
    /// @param _gracePeriod Seconds after poolEnd before refund is allowed
    constructor(
        address _oracle,
        uint256 _poolStart,
        uint256 _poolEnd,
        uint256 _nWinners,
        uint256 _feeBps,
        uint256 _gracePeriod
    ) Ownable(msg.sender) {
        if (_feeBps > 100) revert InvalidFeeBps();
        oracle = _oracle;
        poolStart = _poolStart;
        poolEnd = _poolEnd;
        nWinners = _nWinners;
        feeBps = _feeBps;
        gracePeriod = _gracePeriod;
    }

    // ── Core functions ──────────────────────────────────────────────────

    /// @notice Deposit ETH into the pool during the active window
    function deposit() external payable whenNotPaused nonReentrant {
        if (block.timestamp < poolStart || block.timestamp > poolEnd) {
            revert OutsideDepositWindow();
        }
        if (msg.value == 0) revert ZeroAmount();

        if (!isDepositor[msg.sender]) {
            depositors.push(msg.sender);
            isDepositor[msg.sender] = true;
        }
        balances[msg.sender] += msg.value;
        totalDeposits += msg.value;

        emit Deposited(msg.sender, msg.value);
    }

    /// @notice Withdraw full deposit before settlement
    function withdrawEarly() external whenNotPaused nonReentrant {
        if (settled) revert AlreadySettled();
        uint256 amount = balances[msg.sender];
        if (amount == 0) revert NoDeposit();

        // CEI: update state before transfer
        balances[msg.sender] = 0;
        totalDeposits -= amount;

        (bool ok,) = msg.sender.call{value: amount}("");
        if (!ok) revert TransferFailed();

        emit Withdrawn(msg.sender, amount);
    }

    /// @notice Oracle submits winners and their prize amounts (one-shot)
    /// @param winners   Array of winner addresses (length <= nWinners)
    /// @param amounts   Array of prize amounts per winner
    /// @param resultHash Opaque hash for off-chain result verification
    function submitResult(
        address[] calldata winners,
        uint256[] calldata amounts,
        bytes32 resultHash
    ) external onlyOracle nonReentrant {
        if (settled) revert AlreadySettled();
        if (winners.length != amounts.length) revert ArrayLengthMismatch();

        uint256 fee = (totalDeposits * feeBps) / 10_000;
        uint256 distributable = totalDeposits - fee;

        uint256 totalPrize;
        for (uint256 i; i < winners.length; i++) {
            totalPrize += amounts[i];
        }
        if (totalPrize > distributable) revert WinnersTotalExceedsPool();

        // Mark settled before writing claimable
        settled = true;
        accumulatedFees = fee;

        for (uint256 i; i < winners.length; i++) {
            claimable[winners[i]] += amounts[i];
        }

        emit ResultSubmitted(resultHash, winners.length);
    }

    /// @notice Winner claims their prize (one-time)
    function claim() external nonReentrant {
        if (!settled) revert NotSettled();
        if (claimed[msg.sender]) revert AlreadyClaimed();
        uint256 amount = claimable[msg.sender];
        if (amount == 0) revert NothingToClaim();

        // CEI
        claimed[msg.sender] = true;

        (bool ok,) = msg.sender.call{value: amount}("");
        if (!ok) revert TransferFailed();

        emit Claimed(msg.sender, amount);
    }

    /// @notice Refund if oracle never settled after grace period
    function refund() external nonReentrant {
        if (settled) revert AlreadySettled();
        if (block.timestamp < poolEnd + gracePeriod) revert RefundTooEarly();
        uint256 amount = balances[msg.sender];
        if (amount == 0) revert NoDeposit();

        // CEI
        balances[msg.sender] = 0;
        totalDeposits -= amount;

        (bool ok,) = msg.sender.call{value: amount}("");
        if (!ok) revert TransferFailed();

        emit Refunded(msg.sender, amount);
    }

    // ── Admin functions ─────────────────────────────────────────────────

    /// @notice Pause deposit and withdrawEarly
    function pause() external onlyOwner {
        _pause();
    }

    /// @notice Unpause
    function unpause() external onlyOwner {
        _unpause();
    }

    /// @notice Replace oracle address
    function setOracle(address _newOracle) external onlyOwner {
        address old = oracle;
        oracle = _newOracle;
        emit OracleUpdated(old, _newOracle);
    }

    /// @notice Admin withdraws accumulated platform fees (only after settlement)
    function withdrawFees() external onlyOwner nonReentrant {
        if (!settled) revert NotSettled();
        uint256 amount = accumulatedFees;
        if (amount == 0) revert NoFeesToWithdraw();

        accumulatedFees = 0;

        (bool ok,) = msg.sender.call{value: amount}("");
        if (!ok) revert TransferFailed();

        emit FeesWithdrawn(msg.sender, amount);
    }

    // ── View helpers ────────────────────────────────────────────────────

    /// @notice Number of unique depositors
    function depositorCount() external view returns (uint256) {
        return depositors.length;
    }
}
