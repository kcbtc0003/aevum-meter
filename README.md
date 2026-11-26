# AevumMeter — Scoped Pay-Per-Call tUSD8 Vault for AI Agents

Built for **[Aevum Builder Challenge #1](https://dorahacks.io/hackathon/qday)** on **QDay Aevum Testnet (Chain ID `44005`)**.

## Problem Statement

Autonomous AI agents and high-frequency API workflows increasingly need to pay for compute, data, or tool calls programmatically. Standard ERC-20 `approve()` allowances expose users to catastrophic risk: a single runaway loop, compromised operator key, or prompt-injection attack can drain an entire wallet.

**AevumMeter** solves this with a non-custodial, scoped stablecoin metering vault (`tUSD8`) engineered for QDay's low-cost, machine-driven commerce model.

## Architecture & Security Controls

```
Owner Wallet ──(approve + createChannel)──▶ AevumMeter.sol (Escrow Vault)
                                                  │
   ┌──────────────────────────────────────────────┴──────────────────────────────────┐
   │ On-Chain Guardrails Enforced on Every charge()                                  │
   │ 1. Authorized Operator Only (NotAuthorizedOperator)                             │
   │ 2. Per-Call Spend Cap (ExceedsPerCallCap)                                       │
   │ 3. Total Budget Ceiling (ExceedsRemainingBudget)                                │
   │ 4. Payee Allowlist Verification (PayeeNotAllowed)                               │
   │ 5. Idempotency / Replay Protection via callId (DuplicateCallId)                 │
   │ 6. Session Expiration (ChannelExpired) + Instant Kill-Switch (revokeAndRefund)  │
   └─────────────────────────────────────────────────────────────────────────────────┘
                                                  │
                                      (tUSD8 micro-payment)
                                                  ▼
                                      Whitelisted Merchant / API
```

## QDay Aevum Testnet Parameters

| Parameter | Value |
| :--- | :--- |
| **Network Name** | QDay Aevum ([Setup Guide](https://qday.io/news/aevum-testnet-getting-started)) |
| **Chain ID** | `44005` (`0xABE5`) |
| **RPC URL** | `https://rpc-test.qday.info` |
| **Block Explorer** | `https://explorer-test.qday.info` |
| **Official `tUSD8` Token** | `0x456569838f1d43009A91ebA4263147Afd7233483` (6 decimals) |
| **Deployed `AevumMeter`** | `[PASTE_YOUR_DEPLOYED_CONTRACT_ADDRESS_HERE]` |
| **Sample Settlement Tx** | `[PASTE_YOUR_EXPLORER_TX_URL_HERE]` |

## Quickstart (1. Deploy Contract, 2. Run dApp)

### 1. Deploy `contracts/AevumMeter.sol` on QDay Aevum Testnet (Remix IDE)
1. Open [Remix IDE](https://remix.ethereum.org/) and upload `contracts/AevumMeter.sol`.
2. Compile with Solidity **`0.8.24`** (no external imports required).
3. Switch your wallet (OKX Wallet / MetaMask) to **QDay Aevum Testnet (`Chain ID 44005`)** and claim free `tQDAY` + `tUSD8` via [qday.io/build](https://qday.io/build).
4. In Remix **Deploy & Run Transactions**, choose **Injected Provider**, pass the official `tUSD8` address `0x456569838f1d43009A91ebA4263147Afd7233483` to the constructor, and click **Deploy**.
5. Copy the deployed contract address into `README.md` and into the web dApp.

### 2. Run the Interactive Frontend
- **Direct browser**: Open `web/index.html` in any browser with OKX Wallet or MetaMask installed.
- **Docker**:
  ```bash
  docker build -t aevum-meter .
  docker run -p 8080:8080 aevum-meter
  # Open http://localhost:8080
  ```

### 3. Run Local Guardrail Unit Tests
```bash
node tests/verify_logic.js
```

## License

MIT
