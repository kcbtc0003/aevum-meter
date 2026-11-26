// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title IERC20
 * @notice Minimal ERC-20 interface for interacting with QDay Aevum Testnet tUSD8
 *         (0x456569838f1d43009A91ebA4263147Afd7233483, 6 decimals).
 */
interface IERC20 {
    function balanceOf(address account) external view returns (uint256);
    function allowance(address owner, address spender) external view returns (uint256);
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
}

/**
 * @title AevumMeter
 * @notice Non-custodial, scoped pay-per-call tUSD8 metering vault for AI agents and
 *         automated API commerce on QDay Aevum Testnet (Chain ID 44005).
 *
 *         Owners lock a capped tUSD8 budget with strict per-call limits, expiration
 *         timestamps, optional payee allowlists, replay-safe call IDs, and an instant
 *         kill-switch (revokeAndRefund) to prevent runaway agent spending or prompt-
 *         injection drains.
 */
contract AevumMeter {
    // -------------------------------------------------------------------------
    // Custom Errors
    // -------------------------------------------------------------------------
    error ZeroAddress();
    error InvalidAmount();
    error InvalidCap();
    error InvalidExpiry();
    error NotChannelOwner();
    error NotAuthorizedOperator();
    error ChannelInactive();
    error ChannelExpired();
    error ChannelNotExpired();
    error ExceedsPerCallCap(uint256 requested, uint256 cap);
    error ExceedsRemainingBudget(uint256 requested, uint256 remaining);
    error PayeeNotAllowed(address payee);
    error DuplicateCallId(bytes32 callId);
    error TokenTransferFailed();
    error ReentrancyBlocked();

    // -------------------------------------------------------------------------
    // Data Structures
    // -------------------------------------------------------------------------
    struct Channel {
        address owner;
        address operator;
        uint256 totalBudget;
        uint256 spent;
        uint256 maxPerCall;
        uint64 expiresAt;
        bool active;
        bool enforceAllowlist;
        uint32 callCount;
    }

    // -------------------------------------------------------------------------
    // State Variables
    // -------------------------------------------------------------------------
    IERC20 public immutable tUSD8;
    uint256 public nextChannelId = 1;

    uint256 private _locked = 1;

    mapping(uint256 => Channel) private _channels;
    mapping(uint256 => mapping(address => bool)) private _allowedPayees;
    mapping(uint256 => mapping(bytes32 => bool)) private _settledCalls;

    // -------------------------------------------------------------------------
    // Events (Verifiable On-Chain Audit Trail)
    // -------------------------------------------------------------------------
    event ChannelCreated(
        uint256 indexed channelId,
        address indexed owner,
        address indexed operator,
        uint256 totalBudget,
        uint256 maxPerCall,
        uint64 expiresAt,
        bool enforceAllowlist
    );

    event PayeeAllowlistUpdated(
        uint256 indexed channelId,
        address indexed payee,
        bool allowed
    );

    event ChannelToppedUp(
        uint256 indexed channelId,
        uint256 addedAmount,
        uint256 newTotalBudget
    );

    event MicroPaymentSettled(
        uint256 indexed channelId,
        bytes32 indexed callId,
        address indexed payee,
        address operator,
        uint256 amount,
        uint256 remainingBudget,
        string memo
    );

    event ChannelRevokedAndRefunded(
        uint256 indexed channelId,
        address indexed owner,
        uint256 refundedAmount
    );

    event ExpiredFundsReclaimed(
        uint256 indexed channelId,
        address indexed owner,
        uint256 refundedAmount
    );

    // -------------------------------------------------------------------------
    // Modifiers
    // -------------------------------------------------------------------------
    modifier nonReentrant() {
        if (_locked != 1) revert ReentrancyBlocked();
        _locked = 2;
        _;
        _locked = 1;
    }

    // -------------------------------------------------------------------------
    // Constructor
    // -------------------------------------------------------------------------
    /**
     * @param tUSD8Address Official Aevum Testnet tUSD8 token address:
     *        0x456569838f1d43009A91ebA4263147Afd7233483
     */
    constructor(address tUSD8Address) {
        if (tUSD8Address == address(0)) revert ZeroAddress();
        tUSD8 = IERC20(tUSD8Address);
    }

    // -------------------------------------------------------------------------
    // External Functions — Owner Controls
    // -------------------------------------------------------------------------

    /**
     * @notice Creates a new scoped tUSD8 metering channel and escrows the initial deposit.
     * @param operator Address authorized to trigger pay-per-call charges (e.g., AI agent key).
     * @param totalDeposit Total tUSD8 (6 decimals) escrowed into the channel.
     * @param maxPerCall Maximum tUSD8 (6 decimals) permitted in a single charge().
     * @param expiresAt Unix timestamp after which charges are rejected.
     * @param allowedPayees Optional list of approved payee addresses. If non-empty,
     *        charges to any address outside this list revert with PayeeNotAllowed.
     */
    function createChannel(
        address operator,
        uint256 totalDeposit,
        uint256 maxPerCall,
        uint64 expiresAt,
        address[] calldata allowedPayees
    ) external nonReentrant returns (uint256 channelId) {
        if (operator == address(0)) revert ZeroAddress();
        if (totalDeposit == 0) revert InvalidAmount();
        if (maxPerCall == 0 || maxPerCall > totalDeposit) revert InvalidCap();
        if (expiresAt <= block.timestamp) revert InvalidExpiry();

        _safeTransferFrom(address(tUSD8), msg.sender, address(this), totalDeposit);

        channelId = nextChannelId++;
        bool useAllowlist = allowedPayees.length > 0;

        _channels[channelId] = Channel({
            owner: msg.sender,
            operator: operator,
            totalBudget: totalDeposit,
            spent: 0,
            maxPerCall: maxPerCall,
            expiresAt: expiresAt,
            active: true,
            enforceAllowlist: useAllowlist,
            callCount: 0
        });

        for (uint256 i = 0; i < allowedPayees.length; i++) {
            address payee = allowedPayees[i];
            if (payee == address(0)) revert ZeroAddress();
            _allowedPayees[channelId][payee] = true;
            emit PayeeAllowlistUpdated(channelId, payee, true);
        }

        emit ChannelCreated(
            channelId,
            msg.sender,
            operator,
            totalDeposit,
            maxPerCall,
            expiresAt,
            useAllowlist
        );
    }

    /**
     * @notice Adds more tUSD8 budget to an active, non-expired channel.
     */
    function topUp(uint256 channelId, uint256 additionalAmount) external nonReentrant {
        Channel storage ch = _channels[channelId];
        if (ch.owner != msg.sender) revert NotChannelOwner();
        if (!ch.active) revert ChannelInactive();
        if (block.timestamp > ch.expiresAt) revert ChannelExpired();
        if (additionalAmount == 0) revert InvalidAmount();

        _safeTransferFrom(address(tUSD8), msg.sender, address(this), additionalAmount);
        ch.totalBudget += additionalAmount;

        emit ChannelToppedUp(channelId, additionalAmount, ch.totalBudget);
    }

    /**
     * @notice Updates an address on the channel's payee allowlist.
     */
    function updatePayee(
        uint256 channelId,
        address payee,
        bool allowed
    ) external {
        Channel storage ch = _channels[channelId];
        if (ch.owner != msg.sender) revert NotChannelOwner();
        if (!ch.active) revert ChannelInactive();
        if (payee == address(0)) revert ZeroAddress();

        _allowedPayees[channelId][payee] = allowed;
        if (allowed) {
            ch.enforceAllowlist = true;
        }
        emit PayeeAllowlistUpdated(channelId, payee, allowed);
    }

    /**
     * @notice Instant Kill-Switch: deactivates the channel immediately and refunds
     *         100% of unspent tUSD8 back to the channel owner.
     */
    function revokeAndRefund(uint256 channelId) external nonReentrant returns (uint256 refund) {
        Channel storage ch = _channels[channelId];
        if (ch.owner != msg.sender) revert NotChannelOwner();
        if (!ch.active) revert ChannelInactive();

        ch.active = false;
        refund = ch.totalBudget - ch.spent;

        if (refund > 0) {
            _safeTransfer(address(tUSD8), ch.owner, refund);
        }

        emit ChannelRevokedAndRefunded(channelId, ch.owner, refund);
    }

    /**
     * @notice Reclaims any unspent tUSD8 after the channel's expiry timestamp.
     */
    function reclaimExpired(uint256 channelId) external nonReentrant returns (uint256 refund) {
        Channel storage ch = _channels[channelId];
        if (ch.owner != msg.sender) revert NotChannelOwner();
        if (!ch.active) revert ChannelInactive();
        if (block.timestamp <= ch.expiresAt) revert ChannelNotExpired();

        ch.active = false;
        refund = ch.totalBudget - ch.spent;

        if (refund > 0) {
            _safeTransfer(address(tUSD8), ch.owner, refund);
        }

        emit ExpiredFundsReclaimed(channelId, ch.owner, refund);
    }

    // -------------------------------------------------------------------------
    // External Functions — Metered Settlement (AI Agent / Operator)
    // -------------------------------------------------------------------------

    /**
     * @notice Settles a single metered micro-payment in tUSD8 within strict guardrails.
     * @param channelId Target channel ID.
     * @param payee Merchant or API provider receiving tUSD8.
     * @param amount Exact micro-payment in tUSD8 base units (6 decimals).
     * @param callId Unique idempotency key (e.g., keccak256 of request ID) preventing replay.
     * @param memo Short human-readable receipt label (e.g., "api:summarize#001").
     */
    function charge(
        uint256 channelId,
        address payee,
        uint256 amount,
        bytes32 callId,
        string calldata memo
    ) external nonReentrant {
        Channel storage ch = _channels[channelId];
        if (ch.operator != msg.sender) revert NotAuthorizedOperator();
        if (!ch.active) revert ChannelInactive();
        if (block.timestamp > ch.expiresAt) revert ChannelExpired();
        if (payee == address(0)) revert ZeroAddress();
        if (amount == 0) revert InvalidAmount();
        if (amount > ch.maxPerCall) revert ExceedsPerCallCap(amount, ch.maxPerCall);

        uint256 remaining = ch.totalBudget - ch.spent;
        if (amount > remaining) revert ExceedsRemainingBudget(amount, remaining);

        if (ch.enforceAllowlist && !_allowedPayees[channelId][payee]) {
            revert PayeeNotAllowed(payee);
        }

        if (_settledCalls[channelId][callId]) {
            revert DuplicateCallId(callId);
        }

        // Effects before interaction
        _settledCalls[channelId][callId] = true;
        ch.spent += amount;
        ch.callCount += 1;

        uint256 newRemaining = ch.totalBudget - ch.spent;

        // Interaction
        _safeTransfer(address(tUSD8), payee, amount);

        emit MicroPaymentSettled(
            channelId,
            callId,
            payee,
            msg.sender,
            amount,
            newRemaining,
            memo
        );
    }

    // -------------------------------------------------------------------------
    // View Helpers
    // -------------------------------------------------------------------------

    function getChannel(uint256 channelId) external view returns (Channel memory) {
        return _channels[channelId];
    }

    function remainingBudget(uint256 channelId) external view returns (uint256) {
        Channel storage ch = _channels[channelId];
        if (!ch.active) return 0;
        return ch.totalBudget - ch.spent;
    }

    function isPayeeAllowed(uint256 channelId, address payee) external view returns (bool) {
        Channel storage ch = _channels[channelId];
        if (!ch.enforceAllowlist) return true;
        return _allowedPayees[channelId][payee];
    }

    function isCallSettled(uint256 channelId, bytes32 callId) external view returns (bool) {
        return _settledCalls[channelId][callId];
    }

    // -------------------------------------------------------------------------
    // Internal Safe ERC-20 Helpers
    // -------------------------------------------------------------------------
    function _safeTransfer(address token, address to, uint256 value) internal {
        (bool ok, bytes memory data) = token.call(
            abi.encodeWithSelector(IERC20.transfer.selector, to, value)
        );
        if (!ok || (data.length > 0 && !abi.decode(data, (bool)))) {
            revert TokenTransferFailed();
        }
    }

    function _safeTransferFrom(
        address token,
        address from,
        address to,
        uint256 value
    ) internal {
        (bool ok, bytes memory data) = token.call(
            abi.encodeWithSelector(IERC20.transferFrom.selector, from, to, value)
        );
        if (!ok || (data.length > 0 && !abi.decode(data, (bool)))) {
            revert TokenTransferFailed();
        }
    }
}
