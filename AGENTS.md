# Savia — Agent Operating Guide

## 1. Project Identity and Scope

**Savia** is an AI-first iOS 26 plant care agent that keeps complex engineering invisible behind a calm consumer interface.

- **App Name:** Savia
- **App Store Title (EN / PL):** `Savia — AI Plant Care Agent` / `Savia — Agent AI do Roślin`
- **Tagline (EN):** `Show your plants. Your AI botanist handles the rest.`
- **Tagline (PL):** `Pokaż rośliny. Twój botanik AI zajmie się resztą.`
- **Consumer Scope:** Zero-form batch camera onboarding, unified plant and room chat, Care Journal, quiet inline updates, and Language Picker Sheet.
- **Core Stack:** Swift 6, iOS 26 Liquid Glass, TCA Redux, SQLiteData, Cloudflare Free Tier, Gemini 3.1/3.8/4-Hydrogen, and EN/PL catalogs.

---

## 2. Documentation Map

Open the matching document before you plan or write code in that domain.

| Document | When to Open and What It Answers |
| :--- | :--- |
| [docs/01-product-spec.md](docs/01-product-spec.md) | Open this file before you change consumer flows, batch camera add, Care Journal, Language Picker, units, or App Store rules. |
| [docs/02-ios-architecture.md](docs/02-ios-architecture.md) | Open this file before you edit Swift 6 modules, TCA features, SQLiteData mirrors, silent JPEG compression, alerts, or localization. |
| [docs/03-cloud-backend.md](docs/03-cloud-backend.md) | Open this file before you change Cloudflare Workers, Hono routes, D1 tables, preferences, R2 storage, Crons, KV flags, or SIWA. |
| [docs/04-ai-harness.md](docs/04-ai-harness.md) | Open this file before you edit zero-jargon prompts, room turns, Zod tools, Zero-Image-Replay, tiered routing, durable runs, or compaction. |
| [docs/05-evals-and-observability.md](docs/05-evals-and-observability.md) | Open this file before you add golden evals, edit `assertNoEngineeringJargon`, test Zero-Image-Replay, run chaos suites, or log traces. |
| [docs/06-implementation-roadmap.md](docs/06-implementation-roadmap.md) | Open this file before you plan phases, check dependencies, verify exit gates, or review MVP and v1.0 release scope. |
| [docs/07-ui-mockups-and-design-system.md](docs/07-ui-mockups-and-design-system.md) | Open this file before you build SwiftUI views, apply Liquid Glass tokens, write consumer copy, or verify Polish layout fit. |
| [docs/08-integration-swap-guide.md](docs/08-integration-swap-guide.md) | Open this file before you swap mock LLM, SIWA, APNs, StoreKit, or Worker adapters for live credentials. |
| [docs/09-xai-harness-inspirations.md](docs/09-xai-harness-inspirations.md) | Open this file before you change prompt caching, tool execution, citation filtering, async compaction, mobile polling, or eval telemetry. |
| [docs/mockups/](docs/mockups/) | Open this folder to inspect HTML sources in `html/` and consumer retina PNG screens in `images/` before you build views. |

Update this table whenever you add, rename, or remove a file in `docs/`.

---

## 3. Core Engineering Rules

Follow every rule in this section for all iOS, backend, AI harness, and documentation tasks.

### 3.1 Architecture and Concurrency

- Enable Swift 6 strict concurrency checking (`SWIFT_STRICT_CONCURRENCY = complete`) in every iOS target and package.
- Use The Composable Architecture (TCA) for Redux unidirectional data flow across all iOS features.
- Keep reducers pure and deterministic.
- Do not create hidden mutable singletons or global mutable state.
- Inject every side effect through `@DependencyClient` interfaces (`swift-dependencies`) for storage, network, clock, Keychain, and alerts.
- Keep `CoreDomain` free of UIKit, SwiftUI, and networking imports.
- Mirror the 12 canonical D1 tables (including `users.measurement_unit`) in local SQLiteData (GRDB 7) for offline browsing and sync.
- Keep per-request AI quota counts in D1 on Cloudflare Free Tier.
- Never write Workers KV on every user request.
- Do not build manual Add Plant or Edit Plant forms. Route all plant updates through camera or chat agent tools.

### 3.2 Consumer UX and Zero-Jargon Boundary

- Keep all backend and AI machinery (models, tools, Zod, crons, alt-text, flags, audit logs) invisible to end users.
- Ban developer jargon (`gemini`, `hydrogen`, `cron`, `Zod`, `alt-text`, `zero replay`, `tool receipt`, `dossier`) from all user-facing strings.
- Ban `siblings`, `clinical memory`, `subagent`, `EXIF`, `KB`, `KV flag`, `StoreKit`, and raw IDs from views, alerts, AI replies, and `Localizable.xcstrings`.
- Use warm, everyday plant-care words (`My Plants`, `Care Journal`, `What Savia remembers`, `Morning check-in`) across EN and PL UI.
- Use a scalable native iOS Language Picker Sheet (`Language → <current>`) instead of segmented language toggle buttons.
- Keep consumer Settings minimal (`Account`, `Preferences`, `Your Data`, `About`) with zero model, cron, or feature-flag controls.
- Isolate internal developer or owner diagnostic screens strictly inside `#if DEBUG` builds. Never ship diagnostics in Release UI.
- Adapt all quantities and distances to `users.measurement_unit` (`metric` uses `ml`/`cm`, `imperial` uses `oz`/`in`).
- Enforce a mandatory 100% pass rate on `assertNoEngineeringJargon` in CI with zero jargon leaks allowed.

### 3.3 Visual Design and Strict No-Slop Rules

- Apply only the Clean White iOS 26 Liquid Glass system in [docs/07-ui-mockups-and-design-system.md](docs/07-ui-mockups-and-design-system.md).
- Use Warm Ceramic (`#F8F7F4`) for screens, pure white (`#FFFFFF`) for cards, and `#F2EFE9` for recessed pills.
- Apply native iOS 26 Liquid Glass APIs (`.glassEffect`, `GlassEffectContainer`, `.glassEffectID`) only to floating chrome, pills, and sheets.
- Use `New York` serif for display headings and `SF Pro` with tabular numerals for counts, volumes, and dates.
- Use only four approved muted colors: Cobalt (`#2568B0`), Sage (`#3F7354`), Terracotta (`#C2593F`), and Sun Ochre (`#B87D23`).
- Support `accessibilityReduceTransparency` with opaque `#FFFFFF` surfaces and a `1 px` `#E6E2DA` border.
- **Strict No-Slop Rule:**
  - Do not use neon colors or high-saturation accent palettes.
  - Do not use dark-mode cyber gradients or glowing borders.
  - Do not stack custom `UIBlurEffect` or fake glass hacks over native Liquid Glass views.
  - Do not add decorative AI sparkle icons, noisy badges, or cluttered chrome.
  - Maintain WCAG AA text contrast on every translucent glass surface and button label.

### 3.4 Zero Dirty Hacks

- Do not use force-unwraps (`!`) in production Swift code.
- Do not use `try!` or `as!` in production Swift code.
- Do not add arbitrary `sleep` or `Task.sleep` delays to hide race conditions or timing bugs.
- Do not bypass Swift or TypeScript type safety (`Any`, `as any`, `@ts-ignore`, or unguarded `@unchecked Sendable`).
- Do not commit commented-out dead code or stray debug print statements.
- Do not hardcode API keys, session secrets, or private credentials in source files or git history.
- Do not ignore caught errors silently. Handle or surface every caught error.

### 3.5 Photo Compression, Privacy, and App Store Compliance

- Compress every photo to JPEG silently on device via `ImageIO` before local save or R2 upload.
- Enforce full JPEG budgets of `1600 px` (`120–250 KB`, max `350 KB`). Enforce `360 px` thumbs (`20–35 KB`, max `50 KB`).
- Bake image orientation into pixel coordinates (`orientation = .up`) during compression.
- Convert compressed photos to the `sRGB` color space.
- Strip `{GPS}`, `{ExifAux}`, `{MakerApple}`, camera serial numbers, and user comments before upload.
- Never display file sizes, KB counters, or EXIF badges in consumer camera or chat views.
- Use Sign in with Apple (SIWA) as the sole cloud auth provider. Allow local browsing without a forced login wall.
- Provide in-app Account Deletion that erases local data, D1 rows, and R2 objects (Guideline 5.1.1(v)).
- Revoke the Sign in with Apple token via Apple `/auth/revoke` during Account Deletion.
- Use StoreKit 2 In-App Purchase for paid digital AI subscriptions or packs (Guideline 3.1.1).
- Do not use Apple Pay (PassKit) or external checkout links to sell digital app features.
- Do not add third-party push SDKs or ad-tracking SDKs. Use local `UNUserNotificationCenter` and Direct APNs only.

### 3.6 AI Agent Harness, Tools, and Safety

- Run the full eval suite before you merge any prompt, Zod tool, routing, or compaction change.
- Auto-execute Zod-validated mutating tools (`create_plant`, `update_plant`, `log_care_action`, `schedule_proactive_check`). Record every mutation in `tool_audit_log`.
- Render calm human inline confirmations (with tap-to-change or remove via `tool_audit_log`) instead of developer Tool Receipt chrome.
- Support natural conversational corrections (*"Actually 300 ml"*) and room-wide multi-plant updates in one atomic turn.
- Require explicit user tap confirmation before running destructive tools (`request_delete_plant`, `request_delete_room`).
- Enforce Zero-Image-Replay by captioning every photo silently at ingestion into `photos.alt_text_short` and `visual_observations_json`.
- Pass only alt-text stubs in default chat context. Load raw photos only when the agent calls `inspect_image`.
- Pass logged `care_actions` as 1-line summaries in default context. Fetch full details only via `get_action_details`.
- Grant every room agent read access to room plants via `list_room_plants`, `get_plant_dossier`, and `get_room_context`.
- Route Tier 1 to `gemini-3.1-flash-lite`, Tier 2 to `gemini-3.8-flash`, and Tier 3 `consult_botany_expert` to `gemini-4-hydrogen`.
- Route grounded web search through `web_search_botany`. Keep OpenAI fallback models behind `LLMGateway`.
- Gate AI features server-side via KV flags (`ai_agent_enabled`, `ai_photo_onboarding_enabled`, `ai_proactive_crons_enabled`, `ai_expert_subagent_enabled`, `ai_web_search_enabled`, `ai_paywall_enabled`).
- Attach a unique client `Idempotency-Key` header to every agent run. Checkpoint run state in D1 `ai_runs`.
- Enforce 3-tier context compaction on long plant threads.
- Never send real user photos to the Gemini AI Studio Free Tier. Use Paid Tier API keys only.
- Wrap all user-typed fields and photo OCR text inside `<untrusted_user_data>` delimiters to block prompt injection.

### 3.7 Localization (EN and PL)

- Set English (`en`) as the default language. Switch languages instantaneously via the searchable native Language Picker Sheet.
- Store every user-facing string in Swift String Catalogs (`Localizable.xcstrings`) with warm, jargon-free copy.
- Define all four Polish plural forms (`one`, `few`, `many`, `other`) for counts, volumes, and intervals.
- Do not hardcode user-facing copy in SwiftUI views, reducers, notifications, or backend errors.
- Send `Accept-Language` (`en` or `pl`) and `user_units` (`metric` or `imperial`) so Savia matches user preferences.
- Verify every layout in Polish because Polish copy averages 20% longer than English copy.

### 3.8 Documentation and ASD-STE100 Style

- Write all repository Markdown documentation in ASD-STE100 Simplified Technical English.
- Keep technical terms identical across all documents and mockups.
- Update the Documentation Map in Section 2 whenever you add, rename, or remove a document.

### 3.9 Verification Before Completion

- Run TCA `TestStore` unit tests and Swift 6 strict concurrency builds before you mark iOS work complete.
- Run TypeScript type checks, Hono v5 route tests, and Zod v4 schema tests before you mark backend work complete.
- Run `pnpm eval:unit` (including `assertNoEngineeringJargon`), `pnpm eval:chaos`, and `pnpm eval:smoke` before you mark AI work complete.
- Verify English and Polish UI snapshots and consumer copy hygiene before you mark SwiftUI work complete.
- Audit ASD-STE100 compliance and file links before you mark documentation work complete.

---

## 4. ASD-STE100 Writing Checklist

Use this checklist whenever you write or edit any Markdown file in this repository.

| Rule | Standard |
| :--- | :--- |
| Sentence length (rules and steps) | Write at most 20 words per sentence. |
| Sentence length (descriptions) | Write at most 25 words per sentence. |
| Voice | Use active voice only. Name the actor clearly. |
| Mood for rules and steps | Use imperative mood. Put one instruction per sentence. |
| Noun clusters | Keep compound noun phrases to 3 words or fewer. |
| Vocabulary | Use one consistent technical term for each concept. |
| Contractions | Do not use contractions. Write `do not` instead of `don't`. |
| Forbidden words | Do not use idioms, metaphors, slang, marketing fluff, or vague modals (`might`, `could`, `should`, `may`, `would`, `hopefully`). |

Review every edited Markdown file against this table before commit.
