# Savia — Integration Swap Guide

> **Related Documents:** [docs/02-ios-architecture.md](./02-ios-architecture.md) | [docs/03-cloud-backend.md](./03-cloud-backend.md) | [docs/04-ai-harness.md](./04-ai-harness.md) | [docs/06-implementation-roadmap.md](./06-implementation-roadmap.md)

## 1. Purpose and Local-First Swap Contract

This guide explains how Savia replaces mock and stub adapters with live cloud credentials.

Savia ships deterministic mock adapters for local development, offline previews, and CI tests.

Every external dependency sits behind one narrow interface in the backend or iOS packages.

Swap any adapter by changing environment variables and uploading encrypted secrets with `wrangler secret put`.

Never commit `.dev.vars`, `.env`, `.p8` keys, or API tokens to git.

Run `./scripts/check-secrets.sh` before every commit to verify zero leaked credentials.

---

## 2. Adapter Swap Matrix

| Integration | Default Local Adapter | Live Production Adapter | Mode Variable | Required Secrets |
| :--- | :--- | :--- | :--- | :--- |
| LLM Provider | `MockBotanicalLLMGateway` | `LiveGeminiGateway` / `LiveOpenAIGateway` | `LLM_GATEWAY_MODE=live` | `GEMINI_API_KEY`, `OPENAI_API_KEY` |
| Sign in with Apple | `MockSIWAVerifier` | `LiveAppleSIWAVerifier` | `AUTH_VERIFIER_MODE=live` | `JWT_SIGNING_KEY`, `TOKEN_ENC_KEY`, `APPLE_PRIVATE_KEY_P8` |
| Direct APNs Push | `MockAPNsClient` | `LiveAPNsClient` | `APNS_MODE=live` | `APNS_KEY_P8` |
| StoreKit 2 JWS | `MockStoreKitVerifier` | `LiveStoreKitJWSVerifier` | `STOREKIT_VERIFIER_MODE=live` | None required for local JWS chain (optional Server API `.p8`) |
| iOS Cloud API | `MockAPIClient` (local mode) | `LiveAPIClient` (Worker URL) | `SAVIA_API_MODE=live` | None in iOS binary (JWT lives in Keychain via ~~`Valet`~~ -> `KeychainTokenStore` using Apple Security framework) |

---

## 3. Swap 1: LLM Gateway (`MockBotanicalLLMGateway` -> `LiveGeminiGateway` / `LiveOpenAIGateway`)

### 3.1 File Paths

- **Interface and Factory:** `backend/src/ai/gateway.ts`
- **Local Mock Adapter:** `backend/src/ai/mock-gateway.ts` (`MockBotanicalLLMGateway`)
- **Primary Live Adapter:** `backend/src/ai/gemini-gateway.ts` (`LiveGeminiGateway`)
- **Fallback Live Adapter:** `backend/src/ai/openai-gateway.ts` (`LiveOpenAIGateway`)
- **Runtime Bindings:** `backend/src/env.ts` and `backend/wrangler.toml`

### 3.2 Environment Variables and Secrets

Configure these non-secret values in `backend/wrangler.toml` under `[vars]`:

- `LLM_GATEWAY_MODE = "live"` (local default: `"mock"`)
- `AI_DAILY_BUDGET_USD = "5.00"` (drives the `80%` degrade and `100%` hard-stop circuit breaker)

Upload Paid Tier API keys via Wrangler:

```bash
cd backend
wrangler secret put GEMINI_API_KEY
wrangler secret put OPENAI_API_KEY
```

### 3.3 Swap Procedure

1. Link a Google Cloud billing account to Google AI Studio before creating `GEMINI_API_KEY`.
2. Never use a Gemini AI Studio Free Tier key for real user photos.
3. Run `wrangler secret put GEMINI_API_KEY` inside `backend/` with your Paid Tier key.
4. Run `wrangler secret put OPENAI_API_KEY` inside `backend/` to enable automatic fallback.
5. Set `LLM_GATEWAY_MODE = "live"` in `backend/wrangler.toml` for the target environment.
6. Set `ai_provider` in Workers KV `flags:global` to `"gemini"` or `"auto_failover"`.
7. Deploy the Worker with `pnpm --dir backend deploy`.
8. Run `pnpm eval:smoke` to verify live tool schemas, zero jargon leaks, and cost ceilings.

---

## 4. Swap 2: Sign in with Apple (`MockSIWAVerifier` -> `LiveAppleSIWAVerifier`)

### 4.1 File Paths

- **Interface and Factory:** `backend/src/auth/siwa-verifier.ts`
- **Local Mock Adapter:** `backend/src/auth/mock-siwa-verifier.ts` (`MockSIWAVerifier`)
- **Live Adapter:** `backend/src/auth/live-siwa-verifier.ts` (`LiveAppleSIWAVerifier`)
- **Auth Routes:** `backend/src/routes/auth.ts` (`/v1/auth/apple`, `/v1/auth/refresh`, `DELETE /v1/account`)

### 4.2 Environment Variables and Secrets

Configure these non-secret values in `backend/wrangler.toml` under `[vars]`:

- `AUTH_VERIFIER_MODE = "live"` (local default: `"mock"`)
- `APPLE_BUNDLE_ID = "com.piszeprogramy.savia"`
- `APPLE_TEAM_ID = "<10-character Apple Team ID>"`
- `APPLE_KEY_ID = "<10-character SIWA Key ID>"`

Upload encrypted auth secrets via Wrangler:

```bash
cd backend
wrangler secret put JWT_SIGNING_KEY
wrangler secret put TOKEN_ENC_KEY
wrangler secret put APPLE_PRIVATE_KEY_P8
```

### 4.3 Swap Procedure

1. Enable Sign in with Apple for your App ID inside the Apple Developer portal.
2. Enable `com.apple.developer.applesignin` inside `ios/SaviaApp/Savia.entitlements`.
3. Create a Sign in with Apple `.p8` key and record its Key ID and Team ID.
4. Generate a 32-byte random base64 secret for `JWT_SIGNING_KEY`.
5. Generate a 32-byte random base64 AES-256-GCM key for `TOKEN_ENC_KEY`.
6. Upload `JWT_SIGNING_KEY`, `TOKEN_ENC_KEY`, and `APPLE_PRIVATE_KEY_P8` with `wrangler secret put`.
7. Set `AUTH_VERIFIER_MODE = "live"`, `APPLE_BUNDLE_ID`, `APPLE_TEAM_ID`, and `APPLE_KEY_ID` in `backend/wrangler.toml`.
8. Deploy the Worker and sign in on a physical iOS device via Sign in with Apple.
9. Verify `POST /v1/auth/apple` caches `apple:jwks` in Workers KV and stores an encrypted refresh token.
10. Test `DELETE /v1/account` on a throwaway account to confirm HTTP `200` from Apple `/auth/revoke`.

---

## 5. Swap 3: Direct APNs Push (`MockAPNsClient` -> `LiveAPNsClient`)

### 5.1 File Paths

- **Interface and Factory:** `backend/src/push/apns-client.ts`
- **Local Mock Adapter:** `backend/src/push/mock-apns-client.ts` (`MockAPNsClient`)
- **Live Adapter:** `backend/src/push/live-apns-client.ts` (`LiveAPNsClient`)
- **Cron Dispatch:** `backend/src/cron/proactive-sweep.ts`

### 5.2 Environment Variables and Secrets

Configure these non-secret values in `backend/wrangler.toml` under `[vars]`:

- `APNS_MODE = "live"` (local default: `"mock"`)
- `APNS_ENVIRONMENT = "sandbox"` for TestFlight debug builds or `"production"` for App Store release
- `APNS_KEY_ID = "<10-character APNs Key ID>"`
- `APPLE_TEAM_ID = "<10-character Apple Team ID>"`
- `APPLE_BUNDLE_ID = "com.piszeprogramy.savia"`

Upload the Apple Push `.p8` private key via Wrangler:

```bash
cd backend
wrangler secret put APNS_KEY_P8
```

### 5.3 Swap Procedure

1. Create an Apple Push Notifications service (APNs) `.p8` key inside the Apple Developer portal.
2. Enable the Push Notifications capability inside `ios/project.yml` and your provisioning profile.
3. Run `wrangler secret put APNS_KEY_P8` inside `backend/` with the PEM file contents.
4. Set `APNS_MODE = "live"`, `APNS_KEY_ID`, and `APNS_ENVIRONMENT` in `backend/wrangler.toml`.
5. Deploy the Worker and register a physical device token through `POST /v1/devices/push-token`.
6. Trigger one due `proactive_jobs` row outside Quiet Hours and verify grouped alert delivery on device.
7. Confirm Smart Silence sends zero push alerts when all room plants stay healthy.

---

## 6. Swap 4: StoreKit 2 Verification (`MockStoreKitVerifier` -> `LiveStoreKitJWSVerifier`)

### 6.1 File Paths

- **Interface and Factory:** `backend/src/billing/storekit-verifier.ts`
- **Local Mock Adapter:** `backend/src/billing/mock-storekit-verifier.ts` (`MockStoreKitVerifier`)
- **Live Adapter:** `backend/src/billing/live-storekit-verifier.ts` (`LiveStoreKitJWSVerifier`)
- **Apple Root CA Bundle:** `backend/src/billing/apple-root-ca-g3.ts`
- **Entitlement Route:** `backend/src/routes/billing.ts`

### 6.2 Environment Variables and Secrets

Configure these non-secret values in `backend/wrangler.toml` under `[vars]`:

- `STOREKIT_VERIFIER_MODE = "live"` (local default: `"mock"`)
- `APPLE_BUNDLE_ID = "com.piszeprogramy.savia"`
- `STOREKIT_ENVIRONMENT = "Sandbox"` for TestFlight or `"Production"` for App Store release

`LiveStoreKitJWSVerifier` validates Apple-signed JWS transaction chains locally against Apple Root CA G3.

Upload optional App Store Server API credentials only when enabling server-to-server subscription polling:

```bash
cd backend
wrangler secret put APPLE_APP_STORE_ISSUER_ID
wrangler secret put APPLE_APP_STORE_KEY_ID
wrangler secret put APPLE_APP_STORE_PRIVATE_KEY_P8
```

### 6.3 Swap Procedure

1. Create Savia subscription products inside App Store Connect and match product IDs in `CoreDomain`.
2. Verify `backend/src/billing/apple-root-ca-g3.ts` contains the official Apple Root CA G3 certificate.
3. Set `STOREKIT_VERIFIER_MODE = "live"` and `STOREKIT_ENVIRONMENT` in `backend/wrangler.toml`.
4. Deploy the Worker and keep KV flag `ai_paywall_enabled` set to `false` during early beta.
5. Run a StoreKit 2 sandbox purchase and Restore Purchases test on a physical iOS device.
6. Confirm `users.storekit_original_tx_id` updates cleanly and owner `ai_daily_quota = -1` remains intact.
7. Flip `ai_paywall_enabled` to `true` in Workers KV `flags:global` when launching paid tiers.

---

## 7. Swap 5: iOS Local Mock Mode -> Live Cloudflare Worker URL

### 7.1 File Paths

- **Dependency Interface:** `Packages/CoreSync/Sources/CoreSync/APIClient.swift`
- **Local Mock Client:** `Packages/CoreSync/Sources/CoreSync/MockAPIClient.swift`
- **Live HTTP Client:** `Packages/CoreSync/Sources/CoreSync/LiveAPIClient.swift`
- **Environment Loader:** `Packages/CoreSync/Sources/CoreSync/AppEnvironment.swift`
- **Build Configurations:** `ios/project.yml`, `ios/Config/Debug.xcconfig`, `ios/Config/Release.xcconfig`

### 7.2 Environment Variables

Configure these keys in `ios/Config/Debug.xcconfig` and `ios/Config/Release.xcconfig`:

- `SAVIA_API_MODE = mock` (default in Debug) or `live` (required in Release)
- `SAVIA_API_BASE_URL = https:/$()/api.savia.app` (~~`https://api.savia.app`~~ -> `https:/$()/api.savia.app` or your `*.workers.dev` staging URL)

Escape `//` as `/$()/` in Xcode `.xcconfig` files so Xcode does not parse `//` as a comment.

Never embed LLM API keys, Cloudflare tokens, or `.p8` keys inside the iOS app bundle.

### 7.3 Swap Procedure

1. Provision Cloudflare D1, private R2 bucket, and Workers KV namespace with `wrangler`.
2. Apply all SQL migrations to remote D1 with `wrangler d1 migrations apply savia-db --remote` (~~`savia-prod`~~ -> `savia-db`).
3. Upload `TRACE_HASH_SALT` with `wrangler secret put TRACE_HASH_SALT` for anonymized trace hashing.
4. Deploy the Worker and verify `GET https://<worker-host>/v1/flags` returns HTTP `200`.
5. Set `SAVIA_API_MODE = live` and `SAVIA_API_BASE_URL = https:/$()/<worker-host>` (~~`https://<worker-host>`~~ -> `https:/$()/<worker-host>`) in `ios/Config/Release.xcconfig`.
6. Regenerate the Xcode project with `cd ios && xcodegen generate`.
7. Build the Release configuration and verify `AppEnvironment` resolves `LiveAPIClient`.
8. Test camera onboarding, room chat, offline queue replay, and silent undo against the live Worker.

---

## 8. Pre-Production Cutover Verification Checklist

Complete every check before opening TestFlight or App Store release builds:

1. Run `./scripts/check-secrets.sh` and confirm zero credential leaks in git.
2. Run `./scripts/check-ui-jargon.sh` and confirm zero banned terms in SwiftUI or `Localizable.xcstrings`.
3. Confirm `wrangler secret list` includes `GEMINI_API_KEY`, `OPENAI_API_KEY`, `JWT_SIGNING_KEY`, `TOKEN_ENC_KEY`, `APPLE_PRIVATE_KEY_P8`, `APNS_KEY_P8`, and `TRACE_HASH_SALT`.
4. Set `AI_DAILY_BUDGET_USD` to a positive dollar limit and test the `80%` degrade and `100%` hard-stop breakers in staging.
5. Run `pnpm eval:unit`, `pnpm eval:chaos`, and `pnpm eval:smoke` with `100%` pass on `assertNoEngineeringJargon`.
6. Verify Release iOS builds strip all `#if DEBUG` screens and target the HTTPS Worker endpoint.
