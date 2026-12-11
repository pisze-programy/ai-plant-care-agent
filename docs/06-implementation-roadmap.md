# Savia — Implementation Roadmap

## 1. Purpose and Delivery Strategy

This document defines the phased build plan for **Savia** from repository setup through App Store v1.0 launch and scaling.

Savia applies the Golden Separation Principle: keep advanced AI engineering invisible while presenting a calm, warm consumer experience. Each phase ends with a testable verification gate. Teams do not start a dependent phase until the upstream gate passes.

---

## 2. Phase Dependency Graph

```mermaid
flowchart TD
    P0["Phase 0: Repo, Governance, Copy Lint, Design Tokens"]
    P1["Phase 1: Local-First Consumer Shell and Care Journal"]
    P2["Phase 2: Cloudflare Free Backend, Preferences, Silent Ingest"]
    P3["Phase 3: Invisible AI Harness, Room Chat, Batch Camera Add"]
    P4["Phase 4: Calm Morning Reminders, Expert Help, Citations"]
    P5["Phase 5: Zero-Jargon Evals, Chaos Tests, Beta Usability"]
    P6["Phase 6: StoreKit 2 Upgrade Sheet and App Store v1.0"]
    P7["Phase 7: Post-Launch Scaling and Language Expansion"]

    P0 --> P1
    P0 --> P2
    P1 --> P3
    P2 --> P3
    P3 --> P4
    P4 --> P5
    P5 --> P6
    P6 --> P7
```

After Phase 0 locks `CoreDomain` and the 12-table contract, engineers run Phase 1 and Phase 2 in parallel.

---

## 3. MVP vs Full-Release Decision Matrix

Use this matrix to separate internal milestones from public App Store v1.0 scope.

| Capability | Internal Alpha (End of Phase 3) | TestFlight Beta (End of Phase 5) | App Store v1.0 (End of Phase 6) | Post-Launch (Phase 7) |
| :--- | :--- | :--- | :--- | :--- |
| First-Run Empty State and No Forced Login Wall | Included | Included | Included | Included |
| Single and Batch Camera Add (`Save & add another`) | Included | Included | Included | Included |
| Unified Plant and Room Chat with Quick Care Sheet | Included | Included | Included | Included |
| Gentle Inline Confirmations and Conversational Undo | Included | Included | Included | Included |
| Calm Room Care Journal and Offline Action Queue | Included | Included | Included | Included |
| Scalable Language Picker Sheet and Metric/Imperial Units | Included | Included | Included | 30+ Languages |
| Silent On-Device JPEG Compression and EXIF Stripping | Included | Included | Included | Included |
| Invisible Zero-Image-Replay and Progressive Tools | Included | Included | Included | Included |
| Sign in with Apple, Account Deletion, and Cloud Backup | Included | Included | Included | Included |
| Calm Morning Reminders and Quiet Hours | Excluded | Included | Included | Included |
| Invisible `gemini-4-hydrogen` Help and Source Citations | Excluded | Included | Included | Included |
| Zero-Jargon CI Grader, Golden Evals, and Chaos Suite | Excluded | Included | Included | Expanded |
| Flag-Gated StoreKit 2 Upgrade Sheet (`ai_paywall_enabled`) | Excluded | Sandbox Only | Included | Included |
| Direct APNs Server Push and Paid Workers Upgrade | Excluded | Excluded | Optional Flag | Threshold-Driven |

---

## 4. Phased Implementation Plan

### Phase 0: Foundation, Governance, Copy Lint, and Design System Skeleton

#### Goal
Establish repository structure, Swift 6 rules, Consumer Copy Lint, Clean White Liquid Glass tokens, and scalable localization scaffolding.

#### Dependencies
- **Prerequisite Phases:** None.
- **Reference Docs:** `AGENTS.md`, `docs/02-ios-architecture.md`, `docs/07-ui-mockups-and-design-system.md`.

#### Scope and Deliverables
- Create monorepo directories: `ios/`, `Packages/`, `backend/`, `evals/`, and `docs/`.
- Configure the iOS 26 Xcode workspace and Swift 6 packages with `SWIFT_STRICT_CONCURRENCY = complete`.
- Add SwiftLint and ~~SwiftFormat~~ -> `xcrun swift-format` (bundled with Xcode 27.2 and Swift 6.4.2) rules. Reject `!`, `try!`, `as!`, stray `print`, and hardcoded secrets.
- Add a Consumer Copy Lint CI check that rejects developer jargon inside `Localizable.xcstrings` and SwiftUI string literals.
- Configure GitHub Actions CI for Swift 6 builds, `TestStore` tests, backend TypeScript checks, and Markdown lint checks.
- Build the `DesignSystem` package with `#F8F7F4` canvas, `#FFFFFF` cards, `#F2EFE9` pills, and `#E6E2DA` dividers.
- Define only four semantic colors: Cobalt (`#2568B0`), Sage (`#3F7354`), Terracotta (`#C2593F`), and Sun Ochre (`#B87D23`).
- Add `New York` headings, `SF Pro` tabular numerals, and native iOS 26 `.glassEffect` / `GlassEffectContainer` wrappers.
- Build the reusable searchable Language Picker Sheet component in `DesignSystem` for scalable multi-language selection.
- Implement `accessibilityReduceTransparency` fallbacks with opaque white cards and `1 px` `#E6E2DA` borders.
- Implement server-synced Feature Flag defaults (`ai_agent_enabled`, `ai_photo_onboarding_enabled`, `ai_proactive_crons_enabled`, `ai_expert_subagent_enabled`, `ai_web_search_enabled`, `ai_paywall_enabled`, `ai_provider`).
- Guard internal developer diagnostic views strictly inside `#if DEBUG` compiler flags.
- Bootstrap warm EN and PL `Localizable.xcstrings` catalogs with Polish plural forms (`one`, `few`, `many`, `other`).

#### Verification Gate (Definition of Done)
- CI passes a Swift 6 strict concurrency build on macOS runners with zero concurrency warnings.
- Lint checks fail on test commits containing `!`, `try!`, or banned developer jargon in `Localizable.xcstrings`.
- Preview screens render all tokens, Liquid Glass controls, Language Picker Sheet, and EN/PL copy with zero clipping.

#### Key Risks and Mitigations
| Risk | Mitigation |
| :--- | :--- |
| Engineering labels slip into early UI strings. | Run the Consumer Copy Lint script on every pull request in CI. |
| iOS 26 SDK beta API drift in Liquid Glass modifiers. | Isolate Liquid Glass wrappers inside the `DesignSystem` package module. |

---

### Phase 1: Local-First Consumer Shell and Care Journal

#### Goal
Deliver the offline-capable consumer app shell, batch camera flow, Care Journal, natural chat composer, and clean Settings.

#### Dependencies
- **Prerequisite Phases:** Phase 0.
- **Reference Docs:** `docs/01-product-spec.md`, `docs/02-ios-architecture.md`, `docs/07-ui-mockups-and-design-system.md`.

#### Scope and Deliverables
- Wire TCA (v1.25+), `swift-dependencies`, `swift-sharing`, and `swift-clocks` across `AppFeature` and feature packages.
- Build `CorePersistence` with `SQLiteData` and `GRDB.swift` 7 in WAL mode mirroring 12 D1 tables plus `users.measurement_unit`.
- Build the First-Run Empty State (`Show Savia your first plant`) allowing local browsing without a forced login wall.
- Build ~~`CoreMedia`~~ -> `SaviaMedia` `ImageIO` JPEG compression targeting `1600 px` full (`120–250 KB`, max `350 KB`). Enforce `360 px` thumbs (`20–35 KB`, max `50 KB`). Use `SaviaMedia` to avoid a Swift 6.4 explicit-module cycle with Apple `CoreMedia.framework`.
- Strip `{GPS}`, `{ExifAux}`, `{MakerApple}`, and camera serial numbers silently without showing KB or EXIF UI badges.
- Bake image orientation to `.up`. Convert output photos to `sRGB`.
- Compute `SHA-256` hashes for upload deduplication. Cache thumbnails with ~~Nuke 13.x for Xcode 26~~ -> Nuke 14.x or native `ImageIO` bounded actor cache for Xcode 27.2.
- Build `RoomsFeedFeature` (`My Plants`) with 1-tap drop buttons, photo-forward room cards, 3-tab glass bar (`Plants`/`Chat`/`Settings`), and camera orb.
- Build `CameraOnboardingFeature` supporting single add and batch room walks (`Save to <Room>`, `Save & add another`, `Not this plant?`).
- Build `RoomJournalFeature` showing room light notes, plant tiles, `What Savia remembers`, Recent Care, Upcoming reminders, and `Ask Savia`.
- Build `AgentChatFeature` with `QuickCareSheetFeature` (`+` sheet), quiet logged entries, gentle inline confirmations, and `QuietChangePopover` (tap-to-change/remove).
- Build offline action queueing that displays a calm `Will sync when back online` note during airplane mode.
- Build minimal `SettingsFeature` (`Account`, `Preferences` with `LanguagePickerFeature`, `Reminders`, `Quiet Hours`, `Measurement Units`, `Your Data`, `About`).
- Verify zero manual Add/Edit Plant forms and zero AI model, flag, or cron rows appear in Release UI.

#### Verification Gate (Definition of Done)
- TCA `TestStore` suites verify 100% of batch camera state, `QuickCareSheetFeature`, `QuietChangePopover`, `LanguagePickerFeature`, and offline queues.
- `SaviaMedia` tests verify JPEG output, zero GPS EXIF tags, `.up` orientation, and byte caps on 12 MP fixtures.
- `SnapshotTesting` checks pass for all Phase 1 screens in English and Polish (`metric` and `imperial`) with zero truncation.
- Airplane-mode tests confirm read-only Care Journal browsing and queued action persistence across cold restarts.

#### Key Risks and Mitigations
| Risk | Mitigation |
| :--- | :--- |
| Large photo histories spike RAM during chat scrolling. | Decode thumbnails via `ImageIO` without full `UIImage` loading. Bound Nuke caches. |
| Polish chip labels overflow compact chat rows. | Run snapshot tests at Dynamic Type XXL in Polish before gate sign-off. |

---

### Phase 2: Cloudflare Free Backend, Preferences, and Silent Ingestion

#### Goal
Deploy the Cloudflare Free Tier API, 12-table D1 schema with user units, SIWA auth, Account Deletion, and silent photo ingestion.

#### Dependencies
- **Prerequisite Phases:** Phase 0 (`CoreDomain` contract freeze).
- **Reference Docs:** `docs/01-product-spec.md`, `docs/02-ios-architecture.md`, `docs/03-cloud-backend.md`.

#### Scope and Deliverables
- Build the Cloudflare Workers TypeScript API with `Hono` v5, `Zod` v4 validation, and `jose` v6 JWT signing.
- Provision Cloudflare D1. Apply `INTEGER` UTC epoch ms migrations for all 12 tables including `users.measurement_unit` (`metric` or `imperial`).
- Build `/v1/me/preferences` to persist user `locale`, `measurement_unit`, `quiet_hours_json`, and `reminder_time`.
- Provision private Cloudflare R2 storage with authenticated Worker proxy routes and immutable cache headers.
- Provision Workers KV for read-only global flags (`flags:global`) and Apple JWKS (`apple:jwks`). Count daily AI quotas in D1.
- Verify Sign in with Apple tokens against cached Apple JWKS keys. Encrypt Apple refresh tokens with AES-256-GCM.
- Issue 15-minute access JWTs and 30-day refresh tokens. Store tokens inside iOS Keychain via `Valet`.
- Implement `DELETE /v1/account` with fresh SIWA verification, Apple `/auth/revoke`, D1 cascades, and batched R2 purging.
- Run an hourly Cron Trigger for overflow `deletion_jobs`. Delete each `deletion_jobs` row after R2 purge completes.
- Build `POST /v1/photos/ingest` to store compressed JPEGs in R2. Generate silent `photos.alt_text_short` and `visual_observations_json` via `gemini-3.1-flash-lite`.
- Build `/v1/actions/log`, `/v1/tools/:auditId/undo` (supporting single and room-wide multi-plant rollback), `/v1/flags`, and delta sync routes.

#### Verification Gate (Definition of Done)
- Integration tests pass for SIWA login, `/v1/me/preferences`, silent `/v1/photos/ingest`, action logging, and multi-plant `/v1/tools/:auditId/undo`.
- Account Deletion audit confirms zero orphaned D1 rows, zero orphaned R2 objects, and a `200` Apple `/auth/revoke` response.
- Capacity math keeps usage below Free caps (100k req/day, 10 ms CPU, 500 MB D1, 10 GB R2). Daily KV writes stay under 1,000.
- Flipping a KV flag updates backend behavior immediately without shipping an iOS binary update.

#### Key Risks and Mitigations
| Risk | Mitigation |
| :--- | :--- |
| Exceeding Workers KV 1,000 writes/day Free limit. | Reserve KV for config and JWKS only. Count daily AI quotas in D1 `ai_runs`. |
| Deletion times out on accounts with 1,000+ R2 photos. | Purge up to 40 subrequests inline. Finish remaining prefixes via hourly `deletion_jobs`. |

---

### Phase 3: Invisible AI Harness, Room Chat, and Batch Camera Add

#### Goal
Deliver the zero-jargon room-aware agent, invisible Zero-Image-Replay context pipeline, room-wide actions, conversational undo, and batch onboarding.

#### Dependencies
- **Prerequisite Phases:** Phase 1 and Phase 2.
- **Reference Docs:** `docs/01-product-spec.md`, `docs/03-cloud-backend.md`, `docs/04-ai-harness.md`, `docs/07-ui-mockups-and-design-system.md`.

#### Scope and Deliverables
- Build `LLMGateway` supporting `gemini-3.1-flash-lite` (Tier 1), `gemini-3.8-flash` (Tier 2), and OpenAI fallback (`gpt-5-nano`, `gpt-5-mini`, `gpt-5`) on Paid keys.
- Model rich botanical state inside `plants.care_profile_json` (plant height, canopy size, pot diameter, pot material, drainage hole, soil mix, growth stage).
- Track room light exposure, winter heating, drafts, microclimate notes, tailored watering volume, check intervals, and active illness recovery plans.
- Enforce anti-loop run caps: `MAX_TOOL_ITERATIONS_PER_RUN = 5`, `MAX_EXPERT_ESCALATIONS_PER_RUN = 1`, and `MAX_IMAGE_INSPECTIONS_PER_RUN = 2`.
- Abort duplicate tool calls inside one run immediately.
- Enforce per-user burst caps (`6/min` and `40/hr`) and an owner safety hard cap (`250/day`).
- Enforce the global daily USD budget breaker (`80%` degrade to Tier 1; `100%` hard stop).
- Build the invisible Zero-Image-Replay context assembler (`SaviaAgentContextPack`) injecting `user_units`, room plant 1-liners, memory card, compact actions, and alt-text stubs.
- Enforce the Consumer Tone and Zero-Jargon Output Contract across system prompts so Savia speaks naturally in EN or PL.
- Implement Progressive Disclosure read tools: `list_room_plants`, `get_plant_dossier`, `get_room_context`, `get_action_details`, `search_message_history`, `get_message_details`, and `inspect_image`.
- Implement auto-executing Zod v4 mutating tools (`create_plant`, `update_plant`, `update_room_context`, `log_care_action`, `schedule_proactive_check`, `cancel_proactive_check`, `propose_chat_actions`).
- Support room-wide multi-plant turns (`I watered everything in the living room`) writing individual `tool_audit_log` rows per updated plant.
- Power both `QuietChangePopover` removal and conversational corrections (`Actually 300 ml`, `Oops, Bedroom`) silently through `tool_audit_log`.
- Implement destructive tools (`request_delete_plant`, `request_delete_room`) requiring explicit user tap confirmation before execution.
- Wire batch camera onboarding (`Save & add another`) via `gemini-3.8-flash` with friendly retake prompts for blurry photos.
- Build the D1 durable `ai_runs` state machine (`queued`, `context_loaded`, `executing_tools`, `escalated_expert`, `completed`, `failed`) with `Idempotency-Key` deduplication.
- Build 3-tier Context Compaction updating `ai_threads.clinical_memory_json`, incrementing `active_card_version`, and preserving immutable audit history.
- Wrap every user-typed note and photo OCR string inside `<untrusted_user_data>` delimiters to block prompt injection.

#### Verification Gate (Definition of Done)
- Default chat turns send zero historical raw image bytes and stay within the `1.2k–2.5k` token budget.
- Room-wide watering commands update every matching plant atomically and support individual rollback via popover or follow-up chat.
- Blurry camera photos return a calm retake request instead of saving low-confidence guesses silently.
- Calling `request_delete_plant` never deletes records until the client submits a signed tap confirmation.
- Five concurrent requests with identical `Idempotency-Key` headers trigger exactly one LLM call and one saved turn.
- Onboarding populates rich `BotanicalCareProfile` fields inside `plants.care_profile_json` instead of generic watering defaults.
- Circuit breaker tests verify duplicate abort, loop caps, burst caps (`6/min`, `40/hr`), owner cap (`250/day`), and `80%`/`100%` USD stops.

#### Key Risks and Mitigations
| Risk | Mitigation |
| :--- | :--- |
| Accidental agent edits frustrate users without edit forms. | Back every edit with `tool_audit_log`, `QuietChangePopover`, and natural conversational corrections. |
| Repeated image attachments inflate vision token bills. | Caption photos silently at ingestion. Require explicit `inspect_image` tool calls. |

---

### Phase 4: Calm Morning Reminders, Invisible Expert Help, and Citations

#### Goal
Add grouped morning notifications, Quiet Hours, invisible `gemini-4-hydrogen` plant help, and plain-language botanical source citations.

#### Dependencies
- **Prerequisite Phases:** Phase 3.
- **Reference Docs:** `docs/02-ios-architecture.md`, `docs/03-cloud-backend.md`, `docs/04-ai-harness.md`.

#### Scope and Deliverables
- Build the Cloudflare Workers Cron Trigger sweeping due `proactive_jobs` via `gemini-3.1-flash-lite` gated server-side by `ai_proactive_crons_enabled`.
- Apply Condition-Driven Proactive Scheduling and Smart Silence. Send zero reminders when all room plants stay healthy with no due care.
- Request follow-up photos only for illness follow-up, pest checks, or periodic growth checks. Never send daily `500 ml` or daily photo nags.
- Claim `proactive_jobs` atomically with `locked_at`, cap failures at `retry_count <= 2` (`dead_letter` after), and enforce `min_next_due_at >= +12h`.
- Group due reminders into at most one calm morning brief per room using warm human copy (zero cron wording).
- Respect user Quiet Hours and preferred morning time from `/v1/me/preferences` before dispatching any notification.
- Build `ActionNotificationHandler` using local `UNUserNotificationCenter` quick actions (`Watered`, `Still damp`, `Later`) synced to `/v1/actions/log`.
- Add Direct APNs HTTP/2 delivery from Workers via `device_push_tokens` and Apple `.p8` ES256 keys (zero third-party push SDKs).
- Implement invisible `consult_botany_expert` escalation (`gemini-4-hydrogen`, `thinking_level`: `low | medium | high | xhigh`) gated by `ai_expert_subagent_enabled`.
- Render clean side-by-side photo comparisons (`Your Ficus · Nov 28 → Today`) and reassuring room-health notes in `AgentChatFeature`.
- Implement `web_search_botany` via Gemini Search Grounding gated by `ai_web_search_enabled`. Render subtle plain-language source notes (such as `Care notes verified with RHS`).

#### Verification Gate (Definition of Done)
- Scheduled Cron runs process due `proactive_jobs` idempotently without posting duplicate morning briefs.
- Tapping a notification quick action logs a compact `care_actions` row and updates chat within 2 seconds.
- Complex multi-photo diagnoses escalate silently to `gemini-4-hydrogen`, record `escalated_expert` in `ai_runs`, and emit zero model jargon.
- Toggling `ai_web_search_enabled` or `ai_expert_subagent_enabled` in KV changes server behavior without an app update.
- Cron tests verify Smart Silence on healthy rooms, atomic `locked_at` claim locks, `retry_count <= 2` dead-letter handling, and `min_next_due_at >= +12h`.

#### Key Risks and Mitigations
| Risk | Mitigation |
| :--- | :--- |
| Over-escalation to `gemini-4-hydrogen` raises unit costs. | Gate escalation behind strict complexity triggers and cap daily expert turns per user. |
| Frequent reminders annoy casual houseplant owners. | Cap notifications at one calm brief per room per morning. Honor Quiet Hours strictly. |

---

### Phase 5: Zero-Jargon Evals Suite, Chaos Testing, and Beta Usability

#### Goal
Verify zero jargon leaks, onboarding accuracy, room-wide undo, compaction memory, and everyday usability before monetization.

#### Dependencies
- **Prerequisite Phases:** Phase 4.
- **Reference Docs:** `docs/04-ai-harness.md`, `docs/05-evals-and-observability.md`.

#### Scope and Deliverables
- Author `evals/datasets/golden_v1.jsonl` (80+ cases, 50% EN / 50% PL) across all 8 AI-first categories plus `smoke_pr.jsonl` (24 cases).
- Include test cases for room-wide commands, conversational undo, `metric` vs `imperial` units, blurry photos, and warm Polish copy.
- Implement mandatory Layer 1 `assertNoEngineeringJargon` in `evals/graders/deterministic.ts` scanning every chat reply, card, and notification string.
- Build remaining Layer 1 Vitest graders verifying Zod schemas, Zero-Image-Replay compliance, destructive gating, and audit integrity.
- Build Layer 2 cross-family LLM-as-judge rubrics (`evals/graders/judge_rubric.ts`) in Promptfoo for botanical clarity, grounding, and tone.
- Build Layer 3 22-turn compaction and Zero-Image-Replay evals (`compaction_threads_v1.jsonl`) verifying long-horizon recall and image-token savings.
- Build Layer 4 Miniflare chaos tests (`evals/chaos/durable_chaos.test.ts`) via `@cloudflare/vitest-pool-workers` testing timeouts, duplicate crons, retries, and undo races.
- Wire `.github/workflows/ai-evals.yml` with PR gates (`eval:unit`, `eval:chaos`, `eval:smoke`) and nightly gates (`eval:golden`, `eval:ab`).
- Run the blind A/B scorecard comparing `gemini-3.1-flash-lite`, `gemini-3.8-flash`, `gemini-4-hydrogen`, and OpenAI fallbacks.
- Deploy anonymized `ai_traces` in D1 (`image_tokens_saved`, `expert_escalated`, `web_search_used`, `tools_called_json`, 30-day Cron prune).
- Run TestFlight Beta usability sessions with non-technical houseplant owners in EN and PL (`ai_daily_quota = -1`, capped at `250/day`).
- Execute the **User-Persona Review Gate** with three independent non-technical houseplant owner reviewers before starting Phase 6.
- Test onboarding biology, illness recovery plans, everyday Polish and English UX, and anti-loop and zero-jargon safety during the review gate.
- Profile scrolling frame rate and RAM on 300+ plants and 1,000+ thumbnails.

#### Verification Gate (Definition of Done)
- `assertNoEngineeringJargon` passes 100% (0 leaks) across all golden, smoke, and compaction outputs in EN and PL.
- Deterministic graders pass 100% on Zod schemas, destructive confirmation gating, Zero-Image-Replay compliance, and language/unit match.
- Cross-family LLM-as-judge mean score reaches `>= 4.0 / 5.0` with zero score `1` ratings and zero safety violations.
- Compaction evals achieve `>= 95%` recall and `>= 55%` token reduction. All 5 chaos tests pass 100%.
- Non-technical TestFlight testers complete batch camera onboarding and room watering without confusion or P0/P1 crashes.
- All three User-Persona Review Gate reviewers approve onboarding biology, illness recovery, everyday EN/PL UX, and anti-loop and zero-jargon safety.

#### Key Risks and Mitigations
| Risk | Mitigation |
| :--- | :--- |
| Prompt edits leak model or tool jargon into chat. | Block every AI PR in CI unless `assertNoEngineeringJargon` scores 100%. |
| Beta testing triggers unexpected LLM API spend. | Enforce D1 daily per-user quotas and automated `ai_daily_budget_usd` downgrade alerts. |

---

### Phase 6: Flag-Gated Monetization and App Store Release (v1.0)

#### Goal
Integrate the calm StoreKit 2 upgrade sheet, pass App Store Review, and launch Savia v1.0 in EN and PL.

#### Dependencies
- **Prerequisite Phases:** Phase 5.
- **Reference Docs:** `docs/01-product-spec.md`, `docs/03-cloud-backend.md`, `docs/07-ui-mockups-and-design-system.md`.

#### Scope and Deliverables
- Implement StoreKit 2 In-App Purchase plans gated server-side by `ai_paywall_enabled` (Guideline 3.1.1). Never use PassKit for digital plans.
- Build a calm Clean White Liquid Glass upgrade sheet with everyday consumer copy, `Restore Purchases`, and `Manage Subscription`.
- Verify StoreKit 2 signed JWS transactions on the Worker. Sync user entitlements without overriding owner `ai_daily_quota = -1`.
- Complete App Store Connect Privacy Nutrition Labels for SIWA, compressed photos, and anonymized telemetry (zero location claims).
- Prepare localized EN and PL App Store metadata and 6.9-inch / 6.7-inch consumer screenshots matching `docs/mockups/images/` (`01`–`08`).
- Execute the App Store Review checklist: local browse without login, SIWA, in-app Account Deletion, StoreKit sandbox, and reviewer notes.
- Submit Savia v1.0 for review. Launch via Apple 7-day phased release with live crash and cost alerts.

#### Verification Gate (Definition of Done)
- StoreKit 2 sandbox purchase, renewal, expiration, and Restore Purchases flows succeed on physical iOS devices.
- Pre-submission audit confirms compliance with Guidelines 3.1.1 (IAP), 4.8 (SIWA), and 5.1.1(v) (Account Deletion).
- Flag tests confirm owner accounts keep unlimited AI while standard users see the upgrade sheet when `ai_paywall_enabled = true`.
- App Store Connect approves Savia v1.0 with zero privacy or metadata rejections.

#### Key Risks and Mitigations
| Risk | Mitigation |
| :--- | :--- |
| App Store rejects subscription copy or account deletion flow. | Follow Guidelines 3.1.1 and 5.1.1(v) strictly. Supply clear reviewer steps. |
| Launch traffic nears Cloudflare Free Tier ceilings. | Monitor Workers, D1, and R2 dashboards hourly. Keep Paid plan ready. |

---

### Phase 7: Post-Launch Scaling and Language Expansion (v1.1+)

#### Goal
Scale cloud durability, Direct APNs push delivery, and additional catalog languages as active usage grows.

#### Dependencies
- **Prerequisite Phases:** Phase 6 (v1.0 live in production).
- **Reference Docs:** `docs/03-cloud-backend.md`, `docs/04-ai-harness.md`, `docs/05-evals-and-observability.md`.

#### Scope and Deliverables
- Upgrade to Workers Paid (`$5/month`) when daily requests pass `70k` or P95 CPU passes `7 ms`. Trigger the upgrade also at `400 MB` D1 or `9.5 GB` R2.
- Swap `D1StateMachineEngine` to `CloudflareWorkflowEngine` (or `DurableObjectThreadEngine`) behind `DurableRunEngine` when multi-step load grows.
- Scale Direct APNs HTTP/2 delivery for grouped morning reminders and completed async plant-help comparisons.
- Add new languages (such as German, Spanish, and French) inside `Localizable.xcstrings` using the existing scalable Language Picker Sheet.
- Expand `golden_v1.jsonl` monthly using anonymized failure traces and newly reported indoor houseplant species.
- Re-benchmark new Gemini and OpenAI snapshots quarterly through the blind A/B scorecard before flipping `ai_provider`.

#### Verification Gate (Definition of Done)
- Cloud and LLM unit costs remain within target margins per active subscriber.
- The Workflows or Durable Objects adapter passes all 5 chaos tests built in Phase 5.
- Monthly `pnpm eval:golden` pass rates (including 100% `assertNoEngineeringJargon`) stay at or above v1.0 baselines.

#### Key Risks and Mitigations
| Risk | Mitigation |
| :--- | :--- |
| Durable adapter migration introduces duplicate AI calls. | Keep one shared `DurableRunEngine` contract across D1 and Workflows adapters. |
| Model updates shift cost or jargon leak rates. | Complete the blind A/B scorecard before promoting any new model via KV canary. |

---

## 5. Cross-Phase Engineering Gates Summary

Every phase must pass its automated checks and manual sign-off before the team starts the next phase.

| Phase | Required Automated Checks | Required Manual Sign-Off |
| :--- | :--- | :--- |
| Phase 0 | Swift 6 build, SwiftLint, Consumer Copy Lint, TS check | Design tokens and Language Picker preview in EN/PL |
| Phase 1 | TCA `TestStore`, `SaviaMedia` JPEG/EXIF tests, snapshots | Airplane-mode browse, batch add, Polish XXL check |
| Phase 2 | Hono v5 / Zod v4 API tests, ingest, preferences, deletion | Zero-orphan D1/R2 and `/auth/revoke` audit |
| Phase 3 | Zero-Image-Replay, room undo, circuit breakers, compaction | End-to-end batch onboarding, botanical state, natural correction |
| Phase 4 | Cron locks, Smart Silence, notifications, expert routing | Quiet Hours, justified photo checks, calm plant-help check |
| Phase 5 | `assertNoEngineeringJargon`, `eval:unit/chaos/golden/ab` | Three-reviewer User-Persona Review Gate, 300-plant check |
| Phase 6 | StoreKit 2 JWS entitlement sync tests | App Store Review checklist, calm EN/PL screenshots |
| Phase 7 | Chaos suite on upgraded adapter, monthly golden evals | Unit economics and Cloudflare capacity review |
