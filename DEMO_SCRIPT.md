# AevumMeter — 3-Minute Demo Video Checklist

1. **0:00 – 0:30 | Problem & Intro**
   - Show the AevumMeter dashboard (`web/index.html`) connected to **QDay Aevum Testnet (Chain ID 44005)** with live `tUSD8` balance.
   - Explain: "Giving an AI agent unlimited ERC-20 approval is unsafe. AevumMeter escrows tUSD8 with a hard per-call cap, total budget, expiry, allowlist, and instant kill-switch."

2. **0:30 – 1:15 | Create Scoped Channel**
   - Click **1. Approve tUSD8** -> confirm in wallet.
   - Click **2. Create Channel** (e.g., `10 tUSD8` budget, `1.0 tUSD8` max per call, 24h expiry, whitelisted merchant address).
   - Point out the live budget gauge (`0.00 / 10.00 tUSD8`, status `ACTIVE`).

3. **1:15 – 1:55 | Live AI Micro-Payment Settlement**
   - Click **Settle Micro-Payment** (`0.25 tUSD8`, memo `ai-agent:inference#01`).
   - Show the budget gauge updating to `0.25 / 10.00 tUSD8` and click the **Aevum Explorer** tx hash link in the Audit Trail to prove live on-chain execution.

4. **1:55 – 2:30 | Prompt-Injection Attack Blocked On-Chain**
   - Click **Simulate Over-Cap Attack** (attempts a `999 tUSD8` drain).
   - Highlight the green banner & red audit log entry proving `AevumMeter.sol` deterministically reverted the transaction before any funds moved.

5. **2:30 – 3:00 | Emergency Kill-Switch & Refund**
   - Click **Kill-Switch: Revoke & Refund** -> confirm in wallet.
   - Show status flipping to `REVOKED`, remaining `9.75 tUSD8` returned to owner's wallet balance, and Explorer tx link verified.
