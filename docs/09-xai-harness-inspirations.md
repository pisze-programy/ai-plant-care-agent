# Savia xAI Production Harness Inspirations and Adopted Upgrades

> **Related Documents:** [AGENTS.md](../AGENTS.md) | [docs/04-ai-harness.md](./04-ai-harness.md) | [docs/05-evals-and-observability.md](./05-evals-and-observability.md) | [docs/02-ios-architecture.md](./02-ios-architecture.md) | [docs/03-cloud-backend.md](./03-cloud-backend.md)

## 1. Benchmark Scope and Source Repositories

This specification records the head-to-head audit between Savia and three public xAI production repositories.

The audit compares every chat stage from system prompts through tool loops, grounding, compaction, mobile polling, and evals.

| Source Repository | Audited Artifacts | Primary Audit Focus |
| :--- | :--- | :--- |
| `xai-org/grok-prompts` | Ten Jinja2 production prompt files (`grok4p1_*.j2`, `grok4_system_turn_prompt_v8.j2`, `grok3_official0330_p1.j2`, `ask_grok_system_prompt.j2`, `grok_analyze_button.j2`, `grok_4_safety_prompt.txt`) | Prompt prefix caching, tone conciseness, mobile formatting, tool discipline, and injection policy |
| `xai-org/grok-build` | Rust agent crates (`xai-grok-agent`, `xai-grok-shell`, `xai-grok-tools`, `xai-grok-compaction`, `xai-grok-sampler`, `xai-grok-otel`, `xai-tool-runtime`, `xai-chat-state`) | Parallel read-only tools, payload truncation, retry backoff, compaction guards, and secret redaction |
| `xai-org/xai-cookbook` | TypeScript recipes (`prompt-caching`, `prompt-injection-defenses`, `bug-report-to-fix`, `receipts-to-spreadsheet`, `company-to-call-brief`, `x-post-fact-check`, `reasoning-effort-evals`) | Prompt cache keys, Zod JSON schemas, `keepCited()` URL filtering, and eval scorecards |

### 1.1 Savia Evaluation Criteria

Four strict engineering criteria govern every Adopt, Keep, Reject, and Defer decision in this document:

1. **Cloudflare Free Tier (`10 ms` CPU):** Keep Worker compute under `10 ms` CPU and under `50` D1 queries.
2. **Zero-Jargon Consumer UX:** Keep every user-facing string warm, concise, unit-aware, bilingual (`EN` and `PL`), and free of developer terms.
3. **Anti-Loop Spend Safety:** Enforce strict loop limits, duplicate-call aborts, D1 burst limits, owner caps, and daily USD circuit breakers.
4. **Live Gemini and OpenAI Reliability:** Eliminate first-turn schema failures, ungrounded citation URLs, tight retry loops, and dropped mobile runs.

---

## 2. Executive Head-to-Head Matrix Across Every Chat Stage

The table below scores all ten chat stages and records the final engineering verdict for each stage.

| # | Chat Stage | Savia Baseline | xAI Production Pattern | Verdict |
| :--- | :--- | :--- | :--- | :--- |
| 1 | **System Prompt and Persona** | Dynamic prompt varies by locale, units, and scope; omits `SaviaAgentTurnOutput` keys and length ceiling | Static system prompt, explicit hidden character ceiling, anti-sycophancy, non-lecturing tone, mobile prose rules, strict confidentiality | **Adopt xAI** |
| 2 | **Prompt Caching and Prefix Layout** | Millisecond `assembled_at_utc` at Context Pack key four breaks prefix reuse; OpenAI omits `prompt_cache_key` | Immutable static system and stable tools prefix, volatile `TURN_CONTEXT_JSON` tail, OpenAI `prompt_cache_key` per thread | **Adopt xAI** |
| 3 | **Zero-Image-Replay and Context Pack** | Batched D1 `SaviaAgentContextPack` with 1-line action stubs, `photo_alt_index`, and zero historical image bytes | Unstructured user metadata blob with reactive byte eviction | **Keep Savia** |
| 4 | **Tool Schemas, Grouping, and Parallel Execution** | Hand-written tool declarations drift from Zod; sequential tools; flattened 1-call history; hard loop abort | Zod-generated schemas, grouped `ToolHistoryTurn`, parallel read-only `Promise.all`, batched `ai_run_steps`, `truncateWithPreview`, non-throwing boundary, final synthesis | **Adopt xAI** |
| 5 | **Grounded Search and Citation Hygiene** | Orchestrator trusts model `citations[]` verbatim; OpenAI search fallback omits grounded web search | Runtime `keepCited()` URL intersection, forced `[]` when unsearched, real grounded OpenAI search fallback, zero raw URLs in bubbles | **Adopt xAI** |
| 6 | **Compaction and Long-Horizon Memory** | Structured JSON Clinical Memory Card with immutable `ai_memory_card_versions` rollback; triggers on total pack tokens synchronously | Delta-only trigger, degenerate-merge guard, and non-fatal `ctx.waitUntil` async execution paired with Savia rollback versions | **Adopt xAI + Keep Rollback** |
| 7 | **Specialist Subagent and Injection Defense** | Depth-1 read-only `consult_botany_expert`; room turns reuse primary plant pack; auxiliary prompts lack injection guards | Scope specialist context to `args.plant_id`, Zod evidence-first expert output, visual and second-order `<untrusted_user_data>` guards across four auxiliary prompts | **Adopt xAI + Keep Isolation** |
| 8 | **Spend Circuit Breakers and Smart Silence** | D1 burst caps, owner `250/day` cap, global USD breakers, atomic Cron locks, dead-letter queue, `>= 12h` guard | Coding-agent repeat nudges (`4`, `8`, `16`) without consumer daily USD circuit breakers | **Keep Savia** |
| 9 | **Mobile In-Flight Replay and Streaming UX** | iOS retries `POST /v1/chat/turn` without polling `GET /v1/runs/:id` or cancelling stale tasks on scope switch | Bounded `pollRun` (`<= 6` polls) with TCA `.cancellable` now; defer SSE streaming, explicit `cachedContents`, OTLP, and Batch evals | **Adopt xAI (v1.0) / Defer Phase 7** |
| 10 | **Evals and Telemetry** | Serial runner calls live judge on deterministic fails; `rationale` sits last; gateways slice errors before redaction | `cacheHitRate` tracking, reason-before-score judge, deterministic-fail judge short-circuit, `mapWithConcurrency` (concurrency `4`), `redactBeforeTruncate` error scrubbing | **Adopt xAI** |

---

## 3. Detailed Pattern Analysis and Implementation Mapping

### 3.1 Cache-Optimal Prompt Prefix Layout

Moving volatile turn metadata to the end of the prompt keeps the prefix byte-identical across turns and users.

```mermaid
flowchart LR
    P1["Immutable Prefix: STATIC_AGENT_SYSTEM_PROMPT + Stable Tools"] --> P2["Semi-Stable State: Plant, Room, Memory Card, Stubs"]
    P2 --> P3["Volatile Tail: TURN_CONTEXT_JSON, Hot Messages, User Input"]
```

Follow these six rules to maintain prefix reuse above the `1,024`-token Gemini and OpenAI implicit cache floor:

1. Return one byte-identical `STATIC_AGENT_SYSTEM_PROMPT` constant (`1,500` to `2,000` tokens) from `buildAgentSystemPrompt`.
2. Embed the compact `SaviaAgentTurnOutput` JSON contract (all eight required keys, enums, caps, and limits) inside `STATIC_AGENT_SYSTEM_PROMPT`.
3. Keep `buildToolDeclarations` byte-identical across `degradedToTier1` turns.
4. Enforce Tier 1 tool degradation inside tool dispatch rather than mutating tool declarations.
5. Omit `assembled_at_utc` from the top JSON block and place volatile fields in a trailing `TURN_CONTEXT_JSON` block.
6. Pass `prompt_cache_key: "thread:" + threadId` on every `LiveOpenAIGateway` request.

### 3.2 Persona, Conciseness, and Injection Defense

Adopt these eight prompt rules in `backend/src/ai/prompts.ts` and `backend/src/ai/context-assembler.ts`:

1. Place a compact `<policy>` block at line one so system rules override user text, history, and image text.
2. Enforce two to four concise sentences (`<= 750` characters) without mentioning character limits to users.
3. Ban sycophantic openers, scolding for missed care, spelling corrections, Markdown tables, `#` headings, and raw URLs.
4. Direct users to minimal Settings paths (`Settings -> Language`, `Settings -> Preferences`, `Settings -> Your Data`).
5. Pair every `ask_clarification` reply with one safe interim care step.
6. Avoid repeating clarifying questions on consecutive turns for the same plant issue.
7. Apply `<untrusted_user_data>` policy coverage to stored user text and photo OCR across all four auxiliary prompts and web search.
8. Instruct `buildPhotoCaptionSystemPrompt` to ignore text, labels, or QR codes in images and lower confidence below `0.70` when blurry.

### 3.3 Tool Schemas, Parallel Execution, and Grounding

Apply these runtime rules across `backend/src/ai/tools.ts`, `backend/src/ai/orchestrator.ts`, and both live gateways:

1. Generate tool JSON schemas directly from Zod v4 `ToolSchemas` via `z.toJSONSchema` with `additionalProperties: false` and explicit enums.
2. Group multi-call iterations into `ToolHistoryTurn` (`{ calls, results }`) so providers receive one call turn before matching responses.
3. Partition each iteration to run read-only tools via `Promise.all` while running mutating tools sequentially.
4. Persist all `ai_run_steps` records for an iteration in one D1 `db.batch` write.
5. Cap every tool payload via UTF-8-safe `truncateWithPreview` (`~2,800` characters) before appending to `toolHistory`.
6. Wrap tool dispatch in a non-throwing boundary returning `{ ok: false, error_code, error, retryable }` so transient failures never abort turns.
7. Omit `toolDeclarations` on the final iteration (`MAX_TOOL_ITERATIONS_PER_RUN - 1`) so the model outputs a clean final reply.
8. Intersect `output.citations` with `counters.groundedCitations` via `keepCited()`.
9. Force `output.citations` to `[]` whenever `web_search_botany` did not execute during the turn.
10. Wire OpenAI `webSearchBotany` fallback to grounded web search and return `citations: []` when no verified URLs exist.
11. Honor `Retry-After` headers (`<= 2s` jittered backoff) on retries and strip raw image bytes once on `InvalidImage` errors.

### 3.4 Compaction, Specialist Scoping, Mobile Replay, and Eval Telemetry

Apply these operational upgrades across compaction, specialist tools, iOS networking, and eval pipelines:

1. Trigger compaction from uncompacted delta messages (`>= 12`) or delta tokens (`> 1,800`, `COMPACTION_DELTA_TOKEN_THRESHOLD`).
2. Reject empty (`{}`) or destructive memory merges before inserting a new row into `ai_memory_card_versions`.
3. Run compaction inside a non-fatal `try/catch` offloaded via Cloudflare Worker `c.executionCtx.waitUntil` in `backend/src/routes/chat.ts`.
4. Load the target plant dossier for `args.plant_id` inside `consult_botany_expert` during room turns.
5. Validate evidence-first expert responses (`evidence_basis` before `diagnosis`) with strict Zod schemas.
6. Poll `GET /v1/runs/:id` in Savia iOS (`<= 6` polls via `@Dependency(\.continuousClock)`) when a replay returns `response == nil`.
7. Attach TCA `.cancellable(id: CancelID.chatTurn, cancelInFlight: true)` so scope switches cancel active polling immediately.
8. Place `rationale` first in `evals/graders/judge_rubric.ts` and skip live judging when Layer 1 deterministic graders fail.
9. Run eval cases with `mapWithConcurrency` (concurrency `4`) and report `cacheHitRate` in `evals/runner.ts` and `evals/ab_scorecard.ts`.
10. Apply `redactBeforeTruncate` before slicing gateway or Cron error strings.

### 3.5 File-by-File Implementation Mapping

The table below maps every adopted xAI reference file to its exact Savia target files.

| Adopted Pattern | xAI Source File | Savia Target File(s) |
| :--- | :--- | :--- |
| Static prefix and volatile tail ordering | `grok-prompts/grok4p1_non_thinking_no_tool_system_turn_prompt.j2`, `grok4p1_thinking_system_turn_prompt_v2.j2`, `grok3_official0330_p1.j2` | `backend/src/ai/prompts.ts`, `backend/src/ai/context-assembler.ts` |
| Upfront tool-round budget and final synthesis | `grok-prompts/grok4p1_non_thinking_system_turn_prompt.j2` | `backend/src/ai/prompts.ts`, `backend/src/ai/orchestrator.ts` |
| Hidden length limit, non-lecturing, mobile formatting | `grok-prompts/ask_grok_system_prompt.j2`, `grok_4_safety_prompt.txt`, `grok4_system_turn_prompt_v8.j2`, `grok_analyze_button.j2` | `backend/src/ai/prompts.ts` |
| Tail timestamp and `prompt_cache_key` | `xai-cookbook/examples/prompt-caching/typescript/src/chat.ts`, `README.md`, `grok-build/crates/codegen/xai-grok-agent/src/prompt/user_message.rs`, `xai-grok-shell/src/session/acp_session_impl/reminders.rs`, `side_call.rs` | `backend/src/ai/context-assembler.ts`, `backend/src/ai/prompts.ts`, `backend/src/ai/openai-gateway.ts`, `backend/src/ai/tools.ts` |
| Zod-generated tool and output schemas | `xai-cookbook/examples/receipts-to-spreadsheet/typescript/src/receipts.ts`, `reasoning-effort-evals/typescript/src/scorecard.ts` | `backend/src/ai/tools.ts`, `backend/src/ai/prompts.ts`, `backend/src/ai/gemini-gateway.ts`, `backend/src/ai/openai-gateway.ts` |
| Iteration-grouped `ToolHistoryTurn` | `xai-cookbook/examples/prompt-injection-defenses/typescript/src/lab.ts`, `bug-report-to-fix/typescript/src/agent.ts` | `backend/src/ai/orchestrator.ts`, `backend/src/ai/gateway.ts`, `backend/src/ai/gemini-gateway.ts`, `backend/src/ai/openai-gateway.ts` |
| Parallel read-only tools and batched steps | `grok-build/crates/codegen/xai-grok-shell/src/session/acp_session_impl/tool_calls.rs` | `backend/src/ai/orchestrator.ts`, `backend/src/ai/tools.ts` |
| Tool-result micro-truncation and token fit | `grok-build/crates/codegen/xai-grok-tools/src/util/truncate.rs`, `grep/capped_output.rs`, `xai-chat-state/src/actor/request_builder.rs` | `backend/src/ai/orchestrator.ts`, `backend/src/ai/tools.ts`, `backend/src/ai/utils.ts` |
| Non-throwing tool error boundary | `grok-build/crates/common/xai-tool-runtime/src/error.rs`, `xai-cookbook/examples/bug-report-to-fix/typescript/src/agent.ts` | `backend/src/ai/orchestrator.ts`, `backend/src/ai/tools.ts` |
| Runtime `keepCited()` filter and search fallback | `xai-cookbook/examples/company-to-call-brief/typescript/src/brief.ts`, `x-post-fact-check/typescript/src/factcheck.ts`, `prompt-injection-defenses/typescript/src/lab.ts` | `backend/src/ai/orchestrator.ts`, `backend/src/ai/openai-gateway.ts`, `backend/src/ai/utils.ts` |
| Delta-only compaction and degenerate guard | `grok-build/crates/common/xai-grok-compaction/src/code_compaction/summary.rs`, `xai-cookbook/examples/prompt-caching/README.md` | `backend/src/ai/compaction.ts`, `backend/src/ai/orchestrator.ts`, `backend/src/routes/chat.ts`, `backend/src/ai/contracts.ts` |
| Scoped evidence-first specialist context | `grok-build/crates/codegen/xai-grok-agent/src/prompt/context.rs`, `xai-cookbook/examples/x-post-fact-check/typescript/src/factcheck.ts` | `backend/src/ai/tools.ts`, `backend/src/ai/prompts.ts`, `backend/src/ai/gemini-gateway.ts`, `backend/src/ai/openai-gateway.ts` |
| Jittered retry, `Retry-After`, and image strip | `grok-build/crates/codegen/xai-grok-sampler/src/retry.rs`, `xai-grok-compaction/src/code_compaction/failure.rs` | `backend/src/ai/orchestrator.ts`, `backend/src/ai/gemini-gateway.ts`, `backend/src/ai/openai-gateway.ts`, `backend/src/ai/utils.ts` |
| Bounded mobile `pollRunResult` and `.cancellable` | Savia mobile resilience alignment with async tool runs | `Packages/CoreSync/Sources/CoreSync/RunPollingModels.swift`, `APIClient.swift` (`pollRunResult`), `LiveAPIClient.swift`, `LiveAPIMappers.swift`, `Packages/Features/Sources/SaviaFeatures/AgentChat/AgentChatFeature+RunPolling.swift`, `AgentChatFeature+Helpers.swift`, `AgentChatFeature.swift`, `Packages/Features/Sources/SaviaFeatures/App/AppFeature.swift` |
| Reason-first judge, concurrency, `cacheHitRate` | `xai-cookbook/examples/reasoning-effort-evals/typescript/src/scorecard.ts`, `grok-build/crates/codegen/xai-grok-shell/src/session/acp_session_impl/side_call.rs` | `evals/graders/judge_rubric.ts`, `evals/runner.ts`, `evals/ab_scorecard.ts`, `evals/graders/xai_upgrades.test.ts` |
| Redact-before-truncate error scrubbing | `grok-build/crates/codegen/xai-grok-otel/src/redact_common.rs` | `backend/src/ai/utils.ts`, `backend/src/ai/gemini-gateway.ts`, `backend/src/ai/openai-gateway.ts`, `backend/src/cron/proactive-sweep.ts` |

---

## 4. Rejected and Deferred Patterns

### 4.1 Permanently Rejected Patterns

Savia permanently rejects five xAI patterns because they violate consumer safety, zero-jargon rules, or Cloudflare Free Tier limits:

| Rejected xAI Pattern | xAI Reference | Reason for Rejection in Savia |
| :--- | :--- | :--- |
| **Edgy, sarcastic tone and custom personality settings** | `grok4p1_*.j2`, `grok_analyze_button.j2` | Savia maintains a calm botanist companion tone and minimal Settings without persona knobs. |
| **Developer-visible search badges and `"unless asked"` prompt disclosure** | `grok4p1_*.j2`, `ask_grok_system_prompt.j2` | Savia requires zero leaks in `assertNoEngineeringJargon` and hides models, tools, and prompts unconditionally. |
| **Auto-mirroring user message language** | `grok3_official0330_p1.j2`, `ask_grok_system_prompt.j2` | Savia anchors replies strictly to the Language Picker Sheet (`EN` or `PL`), even when Polish users type English plant names. |
| **Full-session terminal tools, recursive subagents, and loose loop nudges** | `grok-build` (`spawn.rs`, `task/admission.rs`, `turn.rs`) | Recursive subagents and `4/8/16` repeat nudges exceed Free Tier CPU limits and weaken Savia spend caps. |
| **Generic multi-domain safety taxonomy (`~450` tokens)** | `grok_4_safety_prompt.txt` | Savia keeps `<policy>` concise and domain-focused on plant safety, chemical caution, and injection immunity. |

### 4.2 Deferred Patterns (Phase 7 / v1.1)

Savia defers five high-complexity xAI patterns to Phase 7 or v1.1 rather than adding v1.0 Free Tier risk:

| Deferred Pattern | Rationale for Deferral to Phase 7 / v1.1 |
| :--- | :--- |
| **Full SSE token-by-token streaming (`/v1/chat/turn/stream`)** | Incremental streaming needs a new wire contract and streaming jargon filter; parallel tools and `waitUntil` compaction cut v1.0 latency first. |
| **Explicit Gemini `cachedContents` CRUD** | Implicit prefix caching on Gemini 3.x and OpenAI handles `1.2k` to `2.4k` token packs automatically with zero KV or D1 state. |
| **OpenTelemetry OTLP exporter (`xai-grok-otel`)** | D1 `ai_traces` delivers 30-day anonymized telemetry inside Cloudflare Free Tier without external collector spend or CPU overhead. |
| **Batch API async eval pipeline (`reasoning-effort-evals/batch.ts`)** | Local concurrency (`mapWithConcurrency`, concurrency `4`) runs the `80+` golden cases quickly; Batch API matters once datasets exceed `500` cases. |
| **Encrypted `responses.compact()`, Memory Dreaming, dual-read vision** | Provider-locked compaction breaks Gemini and OpenAI portability, while dual-read vision doubles image cost beyond the `$0.028` cap. |

---

## 5. Expected Production Impact

Adopting these verified patterns closes live schema gaps, raises cache reuse, and lowers routine turn spend.

| Production Metric | Baseline | Expected Post-Upgrade Target | Primary Mechanism |
| :--- | :--- | :--- | :--- |
| **Prompt-Cache Hit Rate** | `~15%` to `30%` | **`~85%` to `95%`** | Byte-identical `>= 1,024`-token static prefix, volatile `TURN_CONTEXT_JSON` tail, stable tool declarations, OpenAI `prompt_cache_key` |
| **Live P50 Turn Latency** | Multi-retry baseline | **`-35%` to `-50%`** | Zero first-turn schema-repair retries, parallel read-only tools, async `waitUntil` compaction, shorter replies |
| **Live Token Cost per Active User** | Uncached routine turns | **`-35%` to `-45%`** | `90%` cached input discount on static prefix, shorter `assistant_message` output, zero wasted repair calls |
| **Live First-Turn Schema Validity** | High repair rate | **`100%` first-turn valid** | Embedded `SaviaAgentTurnOutput` schema contract plus Zod-generated tool JSON schemas |
| **Citation Grounding Integrity** | Unfiltered model URLs | **`0` hallucinated URLs** | Deterministic runtime `keepCited()` intersection and forced `[]` when no search runs |
| **Mobile Timeout Recovery** | Surface error at `30s` | **Recovered in-flight replay** | Bounded `pollRun` (`<= 6` polls via `continuousClock`) with TCA `.cancellable` cleanup on scope change |

Verify all adopted upgrades before release with these commands:

1. Run `pnpm --dir backend typecheck` and `pnpm --dir backend test`.
2. Run `pnpm eval:typecheck`, `pnpm eval:unit`, `pnpm eval:chaos`, `pnpm eval:compaction`, `pnpm eval:smoke`, `pnpm eval:golden`, and `pnpm eval:ab`.
3. Run `xcodebuild test` for `SaviaCore-Package` and `SaviaFeatures`, `swiftlint`, `./scripts/check-ui-jargon.sh`, and `./scripts/check-secrets.sh`.
