/**
 * AevumMeter — Deterministic State-Machine & Guardrail Unit Test Suite
 * Run with: node tests/verify_logic.js
 *
 * Mirrors the exact invariants of contracts/AevumMeter.sol to verify all
 * 10 core safety and settlement rules locally with zero external dependencies.
 */

const assert = require("assert");

class MockAevumMeter {
  constructor() {
    this.nextChannelId = 1;
    this.channels = new Map();
    this.allowlists = new Map();
    this.settledCalls = new Map();
    this.balances = new Map();
    this.now = 1_764_000_000;
  }

  mint(addr, amount) {
    this.balances.set(addr, (this.balances.get(addr) || 0) + amount);
  }

  balanceOf(addr) {
    return this.balances.get(addr) || 0;
  }

  createChannel(owner, operator, totalDeposit, maxPerCall, expiresAt, allowedPayees = []) {
    if (!operator) throw new Error("ZeroAddress");
    if (totalDeposit <= 0) throw new Error("InvalidAmount");
    if (maxPerCall <= 0 || maxPerCall > totalDeposit) throw new Error("InvalidCap");
    if (expiresAt <= this.now) throw new Error("InvalidExpiry");
    if (this.balanceOf(owner) < totalDeposit) throw new Error("TokenTransferFailed");

    this.balances.set(owner, this.balanceOf(owner) - totalDeposit);
    this.balances.set("VAULT", this.balanceOf("VAULT") + totalDeposit);

    const id = this.nextChannelId++;
    this.channels.set(id, {
      owner,
      operator,
      totalBudget: totalDeposit,
      spent: 0,
      maxPerCall,
      expiresAt,
      active: true,
      enforceAllowlist: allowedPayees.length > 0,
      callCount: 0,
    });
    this.allowlists.set(id, new Set(allowedPayees));
    this.settledCalls.set(id, new Set());
    return id;
  }

  charge(sender, channelId, payee, amount, callId) {
    const ch = this.channels.get(channelId);
    if (!ch || ch.operator !== sender) throw new Error("NotAuthorizedOperator");
    if (!ch.active) throw new Error("ChannelInactive");
    if (this.now > ch.expiresAt) throw new Error("ChannelExpired");
    if (!payee) throw new Error("ZeroAddress");
    if (amount <= 0) throw new Error("InvalidAmount");
    if (amount > ch.maxPerCall) throw new Error("ExceedsPerCallCap");
    const remaining = ch.totalBudget - ch.spent;
    if (amount > remaining) throw new Error("ExceedsRemainingBudget");
    if (ch.enforceAllowlist && !this.allowlists.get(channelId).has(payee)) {
      throw new Error("PayeeNotAllowed");
    }
    if (this.settledCalls.get(channelId).has(callId)) {
      throw new Error("DuplicateCallId");
    }

    this.settledCalls.get(channelId).add(callId);
    ch.spent += amount;
    ch.callCount += 1;
    this.balances.set("VAULT", this.balanceOf("VAULT") - amount);
    this.balances.set(payee, this.balanceOf(payee) + amount);
  }

  revokeAndRefund(sender, channelId) {
    const ch = this.channels.get(channelId);
    if (!ch || ch.owner !== sender) throw new Error("NotChannelOwner");
    if (!ch.active) throw new Error("ChannelInactive");
    ch.active = false;
    const refund = ch.totalBudget - ch.spent;
    if (refund > 0) {
      this.balances.set("VAULT", this.balanceOf("VAULT") - refund);
      this.balances.set(ch.owner, this.balanceOf(ch.owner) + refund);
    }
    return refund;
  }
}

let passed = 0;
function test(name, fn) {
  fn();
  passed++;
  console.log(`  [PASS] ${name}`);
}

console.log("Running AevumMeter Guardrail & Settlement Unit Tests...\n");

test("1. Escrows tUSD8 on channel creation with valid caps", () => {
  const m = new MockAevumMeter();
  m.mint("OWNER", 10_000_000); // 10.00 tUSD8
  const id = m.createChannel("OWNER", "AGENT", 10_000_000, 1_000_000, m.now + 3600, ["MERCHANT"]);
  assert.strictEqual(id, 1);
  assert.strictEqual(m.balanceOf("OWNER"), 0);
  assert.strictEqual(m.balanceOf("VAULT"), 10_000_000);
});

test("2. Settles valid micro-payment within per-call cap and allowlist", () => {
  const m = new MockAevumMeter();
  m.mint("OWNER", 10_000_000);
  const id = m.createChannel("OWNER", "AGENT", 10_000_000, 1_000_000, m.now + 3600, ["MERCHANT"]);
  m.charge("AGENT", id, "MERCHANT", 250_000, "call-001");
  assert.strictEqual(m.balanceOf("MERCHANT"), 250_000);
  assert.strictEqual(m.balanceOf("VAULT"), 9_750_000);
});

test("3. Blocks prompt-injection over-cap drain (ExceedsPerCallCap)", () => {
  const m = new MockAevumMeter();
  m.mint("OWNER", 10_000_000);
  const id = m.createChannel("OWNER", "AGENT", 10_000_000, 1_000_000, m.now + 3600, ["MERCHANT"]);
  assert.throws(() => m.charge("AGENT", id, "MERCHANT", 5_000_000, "attack-1"), /ExceedsPerCallCap/);
});

test("4. Blocks unauthorized recipient / address-poisoning (PayeeNotAllowed)", () => {
  const m = new MockAevumMeter();
  m.mint("OWNER", 10_000_000);
  const id = m.createChannel("OWNER", "AGENT", 10_000_000, 1_000_000, m.now + 3600, ["MERCHANT"]);
  assert.throws(() => m.charge("AGENT", id, "ATTACKER", 500_000, "attack-2"), /PayeeNotAllowed/);
});

test("5. Blocks duplicate callId replay attacks (DuplicateCallId)", () => {
  const m = new MockAevumMeter();
  m.mint("OWNER", 10_000_000);
  const id = m.createChannel("OWNER", "AGENT", 10_000_000, 1_000_000, m.now + 3600, ["MERCHANT"]);
  m.charge("AGENT", id, "MERCHANT", 250_000, "call-001");
  assert.throws(() => m.charge("AGENT", id, "MERCHANT", 250_000, "call-001"), /DuplicateCallId/);
});

test("6. Blocks unauthorized caller trying to trigger charge (NotAuthorizedOperator)", () => {
  const m = new MockAevumMeter();
  m.mint("OWNER", 10_000_000);
  const id = m.createChannel("OWNER", "AGENT", 10_000_000, 1_000_000, m.now + 3600, ["MERCHANT"]);
  assert.throws(() => m.charge("STRANGER", id, "MERCHANT", 100_000, "call-002"), /NotAuthorizedOperator/);
});

test("7. Blocks spending beyond remaining budget (ExceedsRemainingBudget)", () => {
  const m = new MockAevumMeter();
  m.mint("OWNER", 1_500_000);
  const id = m.createChannel("OWNER", "AGENT", 1_500_000, 1_000_000, m.now + 3600, ["MERCHANT"]);
  m.charge("AGENT", id, "MERCHANT", 1_000_000, "call-1");
  assert.throws(() => m.charge("AGENT", id, "MERCHANT", 600_000, "call-2"), /ExceedsRemainingBudget/);
});

test("8. Blocks charges after channel expiry (ChannelExpired)", () => {
  const m = new MockAevumMeter();
  m.mint("OWNER", 10_000_000);
  const id = m.createChannel("OWNER", "AGENT", 10_000_000, 1_000_000, m.now + 60, ["MERCHANT"]);
  m.now += 120;
  assert.throws(() => m.charge("AGENT", id, "MERCHANT", 100_000, "call-late"), /ChannelExpired/);
});

test("9. Emergency kill-switch freezes channel and refunds exact unspent balance", () => {
  const m = new MockAevumMeter();
  m.mint("OWNER", 10_000_000);
  const id = m.createChannel("OWNER", "AGENT", 10_000_000, 1_000_000, m.now + 3600, ["MERCHANT"]);
  m.charge("AGENT", id, "MERCHANT", 1_000_000, "call-1");
  const refund = m.revokeAndRefund("OWNER", id);
  assert.strictEqual(refund, 9_000_000);
  assert.strictEqual(m.balanceOf("OWNER"), 9_000_000);
  assert.throws(() => m.charge("AGENT", id, "MERCHANT", 100_000, "call-after-kill"), /ChannelInactive/);
});

test("10. Non-owner cannot trigger kill-switch (NotChannelOwner)", () => {
  const m = new MockAevumMeter();
  m.mint("OWNER", 10_000_000);
  const id = m.createChannel("OWNER", "AGENT", 10_000_000, 1_000_000, m.now + 3600, ["MERCHANT"]);
  assert.throws(() => m.revokeAndRefund("AGENT", id), /NotChannelOwner/);
});

console.log(`\nAll ${passed}/10 AevumMeter invariant tests passed.`);
