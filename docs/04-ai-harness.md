# Savia AI-First Agent Harness, LLM Economics, and Durable Execution

> **Related Documents:** [docs/01-product-spec.md](./01-product-spec.md) | [docs/02-ios-architecture.md](./02-ios-architecture.md) | [docs/03-cloud-backend.md](./03-cloud-backend.md) | [docs/05-evals-and-observability.md](./05-evals-and-observability.md) | [docs/09-xai-harness-inspirations.md](./09-xai-harness-inspirations.md)

## 1. Purpose and Scope

This document defines the AI-first agent harness for **Savia** (`Savia — AI Plant Care Agent` / `Savia — Agent AI do Roślin`).

Savia operates under one core tagline: `Show your plants. Your AI botanist handles the rest.` (`Pokaż rośliny. Twój botanik AI zajmie się resztą.`).

The AI agent manages every plant profile, care schedule, and proactive check through typed Zod v4 tools.

Users never fill manual add forms or edit forms.

Users capture photos, tap warm chat chips, or send everyday messages while the engine updates records silently under the hood.

Every automatic change records an atomic rollback entry in `tool_audit_log` for quiet `Change` popovers and conversational corrections.

Every plant owns one isolated agent thread (`ai_threads`) with a persistent Clinical Memory Card (`ai_threads.clinical_memory_json`).

---

## 2. Room-Aware Context and Zero-Image-Replay Pipeline

Assemble a compact Context Pack (`1,200` to `2,500` tokens) on the Cloudflare Worker before you call any LLM.

Exclude historical image bytes from the default Context Pack to keep turn latency low and token spend minimal.

### 2.1 Zero-Image-Replay and Alt-Text-First Ingestion

1. Compress every full iOS photo via `ImageIO` to `1600 px` JPEG (`120–250 KB`, max `350 KB`).
2. Generate a matching `360 px` JPEG thumbnail (`20–35 KB`, max `50 KB`) via `ImageIO`.
3. Bake image orientation into pixel coordinates (`.up`) during compression.
4. Convert compressed pixel buffers to the `sRGB` color space.
5. Strip `{GPS}`, `{ExifAux}`, `{MakerApple}`, camera serial numbers, and user comments on device.
6. Encode all AI image attachments as JPEG (never HEIC) because OpenAI rejects HEIC payloads.
7. Upload compressed photo pairs through `POST /v1/photos/ingest` into private Cloudflare R2 storage.
8. Caption each uploaded photo once at ingestion with `gemini-3.1-flash-lite`.
9. Persist the generated `alt_text_short` (max `160` characters), `visual_observations_json`, and `caption_model` inside D1 `photos`.
10. Insert only compact alt-text stubs (`[img_42: "Monstera leaf with dry brown tip near east window"]`) into subsequent LLM context turns.
11. Never replay raw base64 bytes of historical photos on routine turns.
12. Load raw image bytes on demand only when the agent invokes `inspect_image(image_id, focus_question)` or `consult_botany_expert`.

### 2.2 Compact Care Action History and Progressive Disclosure

1. Write every logged care event into D1 `care_actions` with `action_type`, `amount_ml`, `summary_1line`, `details_json`, `photo_id`, and `source`.
2. Render recent actions in the default Context Pack as 1-line summaries (`[act_104 | water 500ml | 2026-12-10]`).
3. Keep verbose JSON notes and old chat transcripts in D1 instead of injecting them into every prompt.
4. Require the agent to call `get_action_details`, `search_message_history`, or `get_message_details` only when the query needs deeper context.

### 2.3 Room-Aware System Context Rules

> **Spec Refinement:** ~~Interpolate locale, units, scope, and `assembled_at_utc` at the prompt top~~ -> Use one byte-identical `STATIC_AGENT_SYSTEM_PROMPT` (`>= 1,024` tokens). Place volatile turn fields (`language`, `user_units`, `scope`, `assembled_at_utc`, `now_ms`) in a trailing `TURN_CONTEXT_JSON` tail block (see [docs/09-xai-harness-inspirations.md](./09-xai-harness-inspirations.md)).

1. Batch D1 reads with `db.batch` to stay below the Cloudflare Free Tier limit of `50` queries per Worker invocation.
2. Include a 1-line roster of all sibling plants in the same `room_id` on every turn.
3. Instruct the agent in the system prompt to inspect sibling plants for shared light patterns, watering cadence, or pests.
4. Include the room placement photo alt-text stub and room environment notes from `rooms`.
5. ~~Inject the user app locale (`EN` or `PL`) into both the system prompt and the JSON Context Pack.~~ -> Inject `language` (`EN` or `PL`) inside the volatile `TURN_CONTEXT_JSON` tail block.
6. ~~Inject `user_units` (`metric` or `imperial` from `users.measurement_unit`) so replies format volumes and sizes cleanly.~~ -> Inject `user_units` (`metric` or `imperial`) inside `TURN_CONTEXT_JSON` so replies match user units.
7. Wrap all user-typed strings (messages, room names, custom notes, and stored history) inside `<untrusted_user_data>` policy coverage.

| Context Section | Source Table | Content Included by Default | Token Budget |
| :--- | :--- | :--- | :--- |
| **Target Plant State** | `plants` | `plant_id`, species, `BotanicalCareProfile` (`care_profile_json`), recovery plan, schedule target | `240` |
| **Room & Sibling Roster** | `rooms`, `plants` | Room description, placement photo alt-text stub, 1-line summary of each sibling plant | `280` |
| **Clinical Memory Card** | `ai_threads` | Compact JSON of recurring issues, drying behavior, light quirks, open watch items | `450` |
| **Compact Care Actions** | `care_actions` | Last `15` non-reverted 1-line action stubs (`[act_id \| action \| date]`) | `260` |
| **Active Proactive Jobs** | `proactive_jobs` | Next `5` pending scheduled checks for the plant and room | `140` |
| **Photo Alt-Text Index** | `photos` | Last `10` photo alt-text stubs (`[img_id: alt_text_short]`) with zero raw bytes | `240` |
| **Tier 1 Hot Window** | `ai_messages` | Last `6` text messages with alt-text stubs (`compact_summary` for older tool turns) | `900` |
| **Total Default Pack** | D1 batch | **Zero historical image tokens** (`1,200` to `2,450` text tokens total) | `<= 2,450` |

### 2.4 Exact Context Pack JSON Schema (`SaviaAgentContextPack`)

```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "SaviaAgentContextPack",
  "type": "object",
  "additionalProperties": false,
  "required": [
    "schema_version",
    "language",
    "user_units",
    "assembled_at_utc",
    "target_plant",
    "room_context",
    "sibling_plants",
    "compact_care_actions",
    "pending_proactive_jobs",
    "photo_alt_index",
    "clinical_memory_card",
    "hot_window_messages"
  ],
  "properties": {
    "schema_version": { "type": "string", "const": "2.0.0" },
    "language": { "type": "string", "enum": ["EN", "PL"] },
    "user_units": { "type": "string", "enum": ["metric", "imperial"] },
    "assembled_at_utc": { "type": "string", "format": "date-time" },
    "target_plant": {
      "type": "object",
      "additionalProperties": false,
      "required": [
        "plant_id",
        "nickname",
        "species_scientific",
        "species_common",
        "pot_type",
        "pot_size_cm",
        "soil_type",
        "watering_guidance_ml",
        "check_interval_days"
      ],
      "properties": {
        "plant_id": { "type": "string" },
        "nickname": { "type": "string" },
        "species_scientific": { "type": "string" },
        "species_common": { "type": "string" },
        "pot_type": { "type": "string" },
        "pot_size_cm": { "type": ["integer", "null"] },
        "soil_type": { "type": "string" },
        "watering_guidance_ml": { "type": ["integer", "null"] },
        "check_interval_days": { "type": "integer", "minimum": 1, "maximum": 90 },
        "care_profile": { "$ref": "#/$defs/BotanicalCareProfile" }
      }
    },
    "room_context": {
      "type": "object",
      "additionalProperties": false,
      "required": ["room_id", "room_name", "light_notes", "placement_photo_stub"],
      "properties": {
        "room_id": { "type": "string" },
        "room_name": { "type": "string" },
        "light_notes": { "type": ["string", "null"] },
        "placement_photo_stub": {
          "type": ["object", "null"],
          "additionalProperties": false,
          "required": ["photo_id", "alt_text_short"],
          "properties": {
            "photo_id": { "type": "string" },
            "alt_text_short": { "type": "string", "maxLength": 160 }
          }
        }
      }
    },
    "sibling_plants": {
      "type": "array",
      "maxItems": 20,
      "items": {
        "type": "object",
        "additionalProperties": false,
        "required": ["plant_id", "species_common", "status_1line"],
        "properties": {
          "plant_id": { "type": "string" },
          "species_common": { "type": "string" },
          "status_1line": { "type": "string", "maxLength": 140 }
        }
      }
    },
    "compact_care_actions": {
      "type": "array",
      "maxItems": 15,
      "items": {
        "type": "object",
        "additionalProperties": false,
        "required": ["action_id", "action_type", "performed_at_utc", "summary_1line"],
        "properties": {
          "action_id": { "type": "string" },
          "action_type": {
            "type": "string",
            "enum": ["water", "soil_check", "mist", "fertilize", "repot", "prune", "move", "observe", "custom"]
          },
          "performed_at_utc": { "type": "string", "format": "date-time" },
          "summary_1line": { "type": "string", "maxLength": 120 }
        }
      }
    },
    "pending_proactive_jobs": {
      "type": "array",
      "maxItems": 5,
      "items": {
        "type": "object",
        "additionalProperties": false,
        "required": ["job_id", "job_type", "due_at_utc", "prompt_goal"],
        "properties": {
          "job_id": { "type": "string" },
          "job_type": { "type": "string", "enum": ["water_check", "soil_followup", "photo_followup", "care_reminder"] },
          "due_at_utc": { "type": "string", "format": "date-time" },
          "prompt_goal": { "type": "string", "maxLength": 120 }
        }
      }
    },
    "photo_alt_index": {
      "type": "array",
      "maxItems": 10,
      "items": {
        "type": "object",
        "additionalProperties": false,
        "required": ["photo_id", "captured_at_utc", "alt_text_short"],
        "properties": {
          "photo_id": { "type": "string" },
          "captured_at_utc": { "type": "string", "format": "date-time" },
          "alt_text_short": { "type": "string", "maxLength": 160 }
        }
      }
    },
    "clinical_memory_card": { "type": ["object", "null"] },
    "hot_window_messages": {
      "type": "array",
      "maxItems": 6,
      "items": {
        "type": "object",
        "additionalProperties": false,
        "required": ["message_id", "seq", "role", "created_at_utc", "content_text"],
        "properties": {
          "message_id": { "type": "string" },
          "seq": { "type": "integer", "minimum": 1 },
          "role": { "type": "string", "enum": ["user", "assistant", "tool", "proactive"] },
          "created_at_utc": { "type": "string", "format": "date-time" },
          "content_text": { "type": "string" }
        }
      }
    }
  },
  "$defs": {
    "BotanicalCareProfile": {
      "type": "object",
      "additionalProperties": false,
      "required": [
        "canopy_size",
        "plant_height_cm",
        "pot_diameter_cm",
        "pot_material",
        "has_drainage_hole",
        "soil_mix",
        "growth_stage",
        "light_exposure",
        "microclimate_notes",
        "water_volume_ml",
        "base_check_interval_days",
        "active_recovery_plan"
      ],
      "properties": {
        "canopy_size": { "type": "string", "enum": ["compact", "medium", "large", "trailing"] },
        "plant_height_cm": { "type": ["integer", "null"], "minimum": 1, "maximum": 400 },
        "pot_diameter_cm": { "type": ["integer", "null"], "minimum": 4, "maximum": 120 },
        "pot_material": {
          "type": "string",
          "enum": ["terracotta", "ceramic_glazed", "plastic", "self_watering", "cachepot", "other"]
        },
        "has_drainage_hole": { "type": ["boolean", "null"] },
        "soil_mix": { "type": "string", "maxLength": 120 },
        "growth_stage": {
          "type": "string",
          "enum": ["seedling", "juvenile", "mature", "flowering", "dormant", "recovering"]
        },
        "light_exposure": {
          "type": "string",
          "enum": ["bright_direct", "bright_indirect", "medium", "low", "grow_light"]
        },
        "microclimate_notes": { "type": "string", "maxLength": 200 },
        "water_volume_ml": { "type": ["integer", "null"], "minimum": 10, "maximum": 3000 },
        "base_check_interval_days": { "type": "integer", "minimum": 1, "maximum": 90 },
        "active_recovery_plan": {
          "type": ["object", "null"],
          "additionalProperties": false,
          "required": ["issue", "steps", "next_review_at_utc", "photo_check_reason"],
          "properties": {
            "issue": { "type": "string", "maxLength": 120 },
            "steps": { "type": "array", "maxItems": 5, "items": { "type": "string", "maxLength": 120 } },
            "next_review_at_utc": { "type": "string", "format": "date-time" },
            "photo_check_reason": { "type": ["string", "null"], "maxLength": 120 }
          }
        }
      }
    }
  }
}
```

### 2.5 Canonical `BotanicalCareProfile` Schema (`plants.care_profile_json`)

> **Spec Refinement:** ~~Store only flat `pot_type`, `pot_size_cm`, and `soil_type` columns~~ -> Store a structured `BotanicalCareProfile` inside `plants.care_profile_json` alongside flat column projections.

Validate every `plants.care_profile_json` write with Zod v4 against these twelve canonical fields:

| Field | Type / Values | Purpose |
| :--- | :--- | :--- |
| `canopy_size` | `"compact" \| "medium" \| "large" \| "trailing"` | Scales foliage transpiration and water volume |
| `plant_height_cm` | `integer \| null` (`1–400`) | Tracks vertical growth across timeline photos |
| `pot_diameter_cm` | `integer \| null` (`4–120`) | Anchors soil volume and watering bounds |
| `pot_material` | `"terracotta" \| "ceramic_glazed" \| "plastic" \| "self_watering" \| "cachepot" \| "other"` | Adjusts drying speed for porous vs sealed walls |
| `has_drainage_hole` | `boolean \| null` | Flags root-rot risk and conservative watering limits |
| `soil_mix` | `string` (max `120` chars) | Captures substrate drainage such as chunky aroid mix |
| `growth_stage` | `"seedling" \| "juvenile" \| "mature" \| "flowering" \| "dormant" \| "recovering"` | Tunes watering frequency and feeding guidance |
| `light_exposure` | `"bright_direct" \| "bright_indirect" \| "medium" \| "low" \| "grow_light"` | Adjusts drying cadence and leaf-scorch warnings |
| `microclimate_notes` | `string` (max `200` chars) | Records winter radiators, cold drafts, and humidity cues |
| `water_volume_ml` | `integer \| null` (`10–3000`) | Stores tailored target water volume in milliliters |
| `base_check_interval_days` | `integer` (`1–90`) | Sets baseline soil-check spacing in days |
| `active_recovery_plan` | `object \| null` (`issue`, `steps[]`, `next_review_at_utc`, `photo_check_reason`) | Tracks structured illness or pest recovery milestones |

---

## 3. Canonical Zod v4 Tool Catalog and Mutation Governance

> **Spec Refinement:** ~~Write hand-coded tool declarations and run every tool sequentially~~ -> Generate tool JSON schemas directly from Zod v4 (`z.toJSONSchema`) and keep tool declarations byte-stable across Tier 1 degradation. Group calls per iteration in `ToolHistoryTurn`, run read-only tools in parallel via `Promise.all`, and batch `ai_run_steps` writes with `db.batch`. Cap tool outputs via `truncateWithPreview`, wrap dispatch in a non-throwing error boundary, and omit tools on the final iteration.

Validate every tool call against strict Zod v4 schemas on the Cloudflare Worker before execution.

Scope every SQL query strictly to the authenticated JWT `user_id`.

### 3.1 Progressive Disclosure Read Tools (7 Tools)

These tools never modify D1 state and load deep history or raw photos only on demand.

| Tool Name | Key Zod Arguments | Purpose | Hard Bound |
| :--- | :--- | :--- | :--- |
| `list_room_plants` | `room_id` | Return full list of sibling plants and recent status in a room | Scoped to `user_id` and `room_id` |
| `get_plant_dossier` | `plant_id` | Return full profile, active schedules, and memory card for one plant | Scoped to `user_id` |
| `get_room_context` | `room_id` | Return room lighting notes, placement photo stub, and aggregate care state | Scoped to `user_id` |
| `get_action_details` | `action_id` | Expand a 1-line `care_actions` summary into full `details_json` and photo ref | Single action lookup |
| `search_message_history` | `thread_id`, `query`, `limit` (`<= 10`) | Search compacted historical messages in `ai_messages` by keyword | Max `10` snippets per call |
| `get_message_details` | `message_id` | Fetch full `content_text`, `action_cards_json`, and `tool_receipts_json` | Single message lookup |
| `inspect_image` | `image_id`, `focus_question` | Load compressed JPEG from R2 into Tier 2 vision for targeted inspection | Max `2` image inspections per turn |

### 3.2 Auto-Executing State-Mutating Tools with Silent Rollback (7 Tools)

These tools execute automatically inside the turn and record before/after snapshots in `tool_audit_log`.

In the iOS UI, each entry renders as a quiet inline confirmation note (`Watered 500 ml · Change`) rather than developer chrome.

Tapping `Change` opens a calm popover that silently invokes `POST /v1/tools/:auditId/undo` to adjust or remove the update.

| Tool Name | Key Zod Arguments | Target Table | Undo Behavior (`POST /v1/tools/:auditId/undo`) |
| :--- | :--- | :--- | :--- |
| `create_plant` | `room_id`, `nickname`, `species_scientific`, `species_common`, `care_profile` (`BotanicalCareProfile`), `primary_photo_id` | `plants` | Soft-deletes created plant and cancels linked pending jobs |
| `update_plant` | `plant_id`, partial updatable fields, `reason` | `plants` | Restores exact `before_json` column snapshot |
| `update_room_context` | `room_id`, `light_notes`, `placement_photo_id` | `rooms` | Restores exact `before_json` room state |
| `log_care_action` | `plant_id`, `action_type`, `amount_ml`, `summary_1line`, `details_json`, `photo_id`, `source` | `care_actions` | Sets `care_actions.reverted_at` and restores prior schedule |
| `schedule_proactive_check` | `plant_id`, `room_id`, `job_type`, `due_at`, `suggested_action_json`, `prompt_goal` | `proactive_jobs` | Marks scheduled job `cancelled` |
| `cancel_proactive_check` | `job_id`, `reason` | `proactive_jobs` | Restores job status to `pending` from `before_json` |
| `propose_chat_actions` | `plant_id`, `cards[]` (`title`, `chips[]`) | `ai_messages.action_cards_json` | Non-destructive UI card; no rollback needed |

### 3.3 Destructive Confirmation Tools (2 Tools)

Destructive tools never delete records directly.

They return a typed confirmation card that requires an explicit user tap in Savia iOS before deletion executes.

| Tool Name | Key Zod Arguments | Required User Confirmation |
| :--- | :--- | :--- |
| `request_delete_plant` | `plant_id`, `reason` | Renders red Confirm Delete sheet with explicit user tap |
| `request_delete_room` | `room_id`, `reassign_plant_ids`, `reason` | Renders Confirm Delete Room sheet with explicit user tap |

### 3.4 Specialist Subagent and Grounded Web Search Tools (2 Tools)

> **Spec Refinement:** ~~Reuse the primary plant pack in room escalations and trust model citation arrays verbatim~~ -> Load the dossier for `args.plant_id` in `consult_botany_expert` and validate evidence-first Zod output. Intersect `output.citations` with `counters.groundedCitations` via `keepCited()`, force `[]` when no search runs, and wire grounded OpenAI search fallback.

| Tool Name | Model / Backend | Feature Flag Gate | When Invoked |
| :--- | :--- | :--- | :--- |
| `consult_botany_expert` | `gemini-4-hydrogen` (`thinking_level`: `low \| medium \| high \| xhigh`) | `ai_expert_subagent_enabled` | Complex disease/pest diagnosis, multi-photo before/after comparison, multi-plant room contagion, or Tier 1/2 confidence `< 0.72` |
| `web_search_botany` | Gemini Search Grounding (Google Search) | `ai_web_search_enabled` | Rare cultivar care, unfamiliar fungal symptom verification, or substrate mix checks requiring live web citations |

### 3.5 Agent Turn Output JSON Schema (`SaviaAgentTurnOutput`)

> **Spec Refinement:** ~~Reference `SaviaAgentTurnOutput` by name only in the system prompt~~ -> Embed the compact `SaviaAgentTurnOutput` key contract inside `STATIC_AGENT_SYSTEM_PROMPT` so live Gemini and OpenAI turns validate on attempt one.

```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "SaviaAgentTurnOutput",
  "type": "object",
  "additionalProperties": false,
  "required": [
    "mode",
    "language",
    "assistant_message",
    "compact_summary",
    "clarification_chips",
    "action_cards",
    "tool_receipts",
    "citations"
  ],
  "properties": {
    "mode": { "type": "string", "enum": ["ask_clarification", "act_and_reply", "escalate_expert"] },
    "language": { "type": "string", "enum": ["EN", "PL"] },
    "assistant_message": { "type": "string", "maxLength": 900 },
    "compact_summary": { "type": "string", "maxLength": 160 },
    "clarification_chips": {
      "type": "array",
      "maxItems": 4,
      "items": {
        "type": "object",
        "additionalProperties": false,
        "required": ["chip_id", "label", "payload_text"],
        "properties": {
          "chip_id": { "type": "string" },
          "label": { "type": "string", "maxLength": 48 },
          "payload_text": { "type": "string", "maxLength": 140 }
        }
      }
    },
    "action_cards": {
      "type": "array",
      "maxItems": 3,
      "items": {
        "type": "object",
        "additionalProperties": false,
        "required": ["card_id", "plant_id", "title", "subtitle", "chips"],
        "properties": {
          "card_id": { "type": "string" },
          "plant_id": { "type": "string" },
          "title": { "type": "string", "maxLength": 80 },
          "subtitle": { "type": "string", "maxLength": 120 },
          "chips": {
            "type": "array",
            "minItems": 1,
            "maxItems": 4,
            "items": {
              "type": "object",
              "additionalProperties": false,
              "required": ["label", "action_type", "amount_ml", "requires_photo"],
              "properties": {
                "label": { "type": "string", "maxLength": 36 },
                "action_type": {
                  "type": "string",
                  "enum": ["water", "soil_check", "mist", "fertilize", "repot", "prune", "move", "observe", "custom"]
                },
                "amount_ml": { "type": ["integer", "null"] },
                "requires_photo": { "type": "boolean" }
              }
            }
          }
        }
      }
    },
    "tool_receipts": {
      "type": "array",
      "maxItems": 6,
      "description": "Internal rollback metadata; summary_1line must contain calm human text only.",
      "items": {
        "type": "object",
        "additionalProperties": false,
        "required": ["audit_id", "tool_name", "summary_1line", "undoable"],
        "properties": {
          "audit_id": { "type": "string" },
          "tool_name": { "type": "string" },
          "summary_1line": { "type": "string", "maxLength": 120 },
          "undoable": { "type": "boolean" }
        }
      }
    },
    "citations": {
      "type": "array",
      "maxItems": 5,
      "items": {
        "type": "object",
        "additionalProperties": false,
        "required": ["title", "url"],
        "properties": {
          "title": { "type": "string", "maxLength": 100 },
          "url": { "type": "string", "format": "uri" }
        }
      }
    }
  }
}
```

---

## 4. Core AI-First Agentic Workflows

### 4.1 Zero-Form Camera-to-Zod Auto-Onboarding

```mermaid
flowchart TD
    CAM["User snaps plant photo"] --> COMP["On-device ImageIO JPEG compress + EXIF strip"]
    COMP --> ING["POST /v1/photos/ingest (R2 + alt_text_short)"]
    ING --> T2["Tier 2 gemini-3.8-flash detects species, pot, care"]
    T2 --> CONF{"Room known AND confidence >= 0.70?"}
    CONF -- "Yes" --> AUTO["Auto-call create_plant + schedule_proactive_check"]
    AUTO --> AUD["Write tool_audit_log + show calm save sheet"]
    CONF -- "No" --> CHIP["Ask room chip or Not this plant prompt"]
    CHIP --> AUTO
```

1. Extract species and the full `BotanicalCareProfile` (`canopy_size`, `plant_height_cm`, `pot_diameter_cm`, `pot_material`, `has_drainage_hole`, `soil_mix`, `growth_stage`, `light_exposure`, `microclimate_notes`, `water_volume_ml`, `base_check_interval_days`, `active_recovery_plan`) using `gemini-3.8-flash`.
2. Tailor `water_volume_ml` and `base_check_interval_days` to pot diameter, drainage hole, soil mix, and room light. Never apply generic daily `500 ml` defaults.
3. Format all user-facing volumes and pot sizes in `metric` (`ml`, `cm`) or `imperial` (`oz`, `in`) matching `user_units`.
4. Validate the extracted payload against the `create_plant` Zod v4 schema before writing to D1.
5. Present a warm confirmation sheet (`Save to Living Room`, `Save & add another` for batch walks, and `Not this plant?`).
6. Call `create_plant` and `schedule_proactive_check` cleanly and log `tool_audit_log` without showing technical metadata in the UI.
7. Return a gentle retake prompt when a photo is too blurry or dark rather than guessing the species.

### 4.2 Proactive Cloudflare Workers Cron Triage

```mermaid
sequenceDiagram
    participant Cron as Cloudflare Cron Trigger
    participant D1 as Cloudflare D1
    participant T1 as Tier 1 gemini-3.1-flash-lite
    participant Push as APNs / Local Notification
    participant App as Savia iOS Chat

    Cron->>D1: Query pending proactive_jobs where due_at <= now
    Cron->>D1: Group due jobs by user_id and room_id
    Cron->>T1: Send compact room context + due jobs (zero images)
    T1-->>Cron: Return warm morning check-in + quick chips
    Cron->>D1: Insert ai_messages (role = proactive) and mark jobs sent
    Cron->>Push: Send Direct APNs alert (or sync local fallback)
    App->>D1: User taps [Watered 500 ml] -> POST /v1/actions/log
```

> **Spec Refinement:** ~~Send a scheduled notification for every due job~~ -> Apply Condition-Driven Proactive Scheduling with Smart Silence and atomic Cron locks.

1. Run a Cloudflare Workers Cron Trigger every `15` minutes when `ai_proactive_crons_enabled` equals `true`.
2. Claim due `proactive_jobs` atomically with `locked_at` (`status = 'pending' AND due_at <= now AND (locked_at IS NULL OR locked_at < stale_cutoff)`) to block duplicate notifications.
3. Apply **Smart Silence**: send zero messages when every plant in a room stays healthy with no due care.
4. Request a photo (`photo_followup`) only when visually justified: active illness follow-up, pest check, or periodic growth check.
5. Never schedule generic daily `500 ml` reminders or daily photo requests.
6. Enforce `min_next_due_at >= +12h` on every `schedule_proactive_check` call to block reminder spam loops.
7. Increment `retry_count` and write `last_error` on Cron failure. Move jobs to `status = 'dead_letter'` once `retry_count` exceeds `2` (`retry_count <= 2`).
8. Batch due plants within the same `room_id` into one `gemini-3.1-flash-lite` triage call (max `1` calm brief per room).
9. Respect user quiet hours stored in `users` before dispatching Direct APNs pushes.
10. Fall back to pre-scheduled iOS local `UNUserNotificationCenter` actions whenever the device has no APNs token or runs offline.

### 4.3 Expert Subagent Escalation (`gemini-4-hydrogen`) and Web Search

1. Escalate to `consult_botany_expert` (`gemini-4-hydrogen`) whenever symptoms span multiple photos, affect sibling plants, or produce confidence `< 0.72`.
2. Select `thinking_level` dynamically: `medium` for standard disease checks, `high` for multi-photo progression, and `xhigh` for persistent unresolved decline.
3. Load up to `2` compressed JPEGs from R2 (`before` and `after` photos) directly inside the specialist subagent call.
4. Invoke `web_search_botany` (Gemini Search Grounding) only when `ai_web_search_enabled` is `true` and the diagnosis needs external verification.
5. Keep escalation and search invisible to the user.
6. Surface only plain advice and optional subtle attribution (`Care notes verified with RHS`).

### 4.4 Room-Wide Multi-Plant Turns and Conversational Corrections

1. Support room-scoped statements inside any chat turn (for example, `"I watered everything in the living room"`).
2. Call `list_room_plants` to resolve every matching active plant in that room.
3. Execute `log_care_action` and `schedule_proactive_check` for each matching plant inside one atomic turn with separate `tool_audit_log` entries.
4. Reply with one calm summary listing updated plants in natural language (never raw database IDs).
5. Process conversational corrections (`"Actually 300 ml"` or `"Move that to Bedroom"`) silently via `tool_audit_log` and `update_plant`.

### 4.5 Consumer Tone and Zero-Jargon Output Contract (Golden Separation Principle)

> **Spec Refinement:** ~~Leave reply length and mobile Markdown unconstrained~~ -> Target two to four concise sentences (`<= 750` characters) in plain mobile text without tables, `#` headings, or raw URLs. Ban sycophantic openers, scolding, spelling corrections, and internal disclosure even when users ask directly.

Keep all AI engineering invisible inside the backend harness while keeping every user-visible string warm, calm, and practical.

Enforce these strict rules across `assistant_message`, `clarification_chips`, `action_cards`, `tool_receipts.summary_1line`, and notifications:

1. Write like a calm, friendly plant care companion in the active user locale (`EN` or `PL`).
2. Format every water amount and pot measurement according to `user_units` (`ml`/`cm` for `metric`; `oz`/`in` for `imperial`).
3. Never output model names (`gemini`, `hydrogen`, `flash-lite`, `gpt`), tool names (`inspect_image`, `create_plant`, `web_search_botany`), or IDs (`act_`, `img_`, `plt_`).
4. Never output backend jargon (`cron`, `Zod`, `schema`, `alt-text`, `zero replay`, `tool receipt`, `dossier`, `siblings`, `clinical memory`, `subagent`).
5. Never output platform or file jargon (`feature flag`, `EXIF`, `KB`, `StoreKit`, `quota`, `Workers`, `D1`, `R2`, `KV`, `APNs`, `Undo add`).
6. Validate every user-visible string in CI with `assertNoEngineeringJargon` (defined in [docs/05-evals-and-observability.md](./05-evals-and-observability.md)).

| Internal Engine Concept | Allowed Consumer Copy (`EN`) | Allowed Consumer Copy (`PL`) |
| :--- | :--- | :--- |
| `tool_audit_log` + `/v1/tools/:auditId/undo` | `Reminder set · Dec 19 · Change` | `Przypomnienie: 19 gru · Zmień` |
| `proactive_jobs` Cron sweep | `Morning check-in` | `Poranne przypomnienie` |
| `ai_threads.clinical_memory_json` | `What Savia remembers` | `Co Savia pamięta` |
| `sibling_plants` room check | `Your other Living Room plants look healthy.` | `Pozostałe rośliny w Salonie mają się świetnie.` |
| `consult_botany_expert` + `web_search_botany` | `Care notes verified with RHS` | `Sprawdzone z poradnikiem RHS` |
| Blurry photo recovery | `That photo is a little blurry — try a closer shot in brighter light.` | `Zdjęcie jest lekko rozmazane — zrób bliższe ujęcie w jaśniejszym świetle.` |
| Room Journal (`/v1/rooms/:id/dossier`) | `Care Journal` | `Historia pielęgnacji` |

---

## 5. Multi-Provider LLMGateway, Feature Flags, and 2026 Economics

### 5.1 Provider-Agnostic `LLMGateway` Interface

> **Spec Refinement:** ~~Retry upstream errors in a zero-delay loop without cache keys or pre-slice redaction~~ -> Pass `prompt_cache_key: "thread:" + threadId` on OpenAI requests and apply bounded jittered backoff honoring `Retry-After` (`<= 2s`). Strip raw image bytes once on `InvalidImage` errors and run `redactBeforeTruncate` before slicing gateway error bodies.

Isolate all upstream LLM requests inside `src/ai/gateway.ts` with `GeminiAdapter` as primary and `OpenAIAdapter` as fallback.

Store server API keys in encrypted Cloudflare Worker secrets (`GEMINI_API_KEY`, `OPENAI_API_KEY`).

```typescript
export interface LlmGatewayRequest {
  runId: string;
  provider: "gemini" | "openai";
  modelTier: "tier1_fast" | "tier2_vision" | "tier3_expert";
  modelId: string;
  thinkingLevel?: "low" | "medium" | "high" | "xhigh";
  enableWebSearch?: boolean;
  systemPrompt: string;
  contextPackJson: string;
  onDemandImages: Array<{
    photoId: string;
    mimeType: "image/jpeg";
    bytesBase64: string;
    detail: "low" | "medium" | "high";
  }>;
  toolDeclarations: Record<string, unknown>[];
  responseJsonSchema: Record<string, unknown>;
  maxOutputTokens: number;
  timeoutMs: number;
}
```

### 5.2 Three-Tier Model Routing Matrix

| Tier | Primary Gemini Model | OpenAI Fallback | Responsibilities |
| :--- | :--- | :--- | :--- |
| **Tier 1: Fast Orchestrator** | `gemini-3.1-flash-lite` | `gpt-5-nano` / `gpt-5-mini` | Routine chat, action logging, ingestion alt-text captioning, Cron room triage, compaction merge |
| **Tier 2: Multimodal Botanist** | `gemini-3.8-flash` | `gpt-5-mini` | Camera-to-Zod plant onboarding, on-demand `inspect_image`, room light planning |
| **Tier 3: Expert Specialist Subagent** | `gemini-4-hydrogen` (`thinking_level`: `low\|medium\|high\|xhigh`) | `gpt-5` | `consult_botany_expert` complex diagnostics, multi-photo comparison, sibling pest synthesis |

### 5.3 Canonical Workers KV Feature Flags

Read global flags from Cloudflare KV (`flags:global`, cached `60s`) and merge per-user `users.feature_overrides_json` from D1.

Never write per-request quota counters to Workers KV because the Free Tier caps KV writes at `1,000/day`.

Enforce daily quotas by counting rows in D1 `ai_runs` (~~unlimited owner runs without ceiling~~ -> `users.ai_daily_quota = -1` grants owner access up to the `250/day` safety hard cap).

| Flag Key | Type | Default (Beta / Owner) | Production Launch Value | Enforcement Rule |
| :--- | :--- | :--- | :--- | :--- |
| `ai_agent_enabled` | boolean | `true` | `true` | Master kill switch for `/v1/chat/turn` |
| `ai_photo_onboarding_enabled` | boolean | `true` | `true` | Gates camera-to-Zod onboarding via `/v1/photos/ingest` |
| `ai_proactive_crons_enabled` | boolean | `true` | `true` | Gates Workers Cron sweep of `proactive_jobs` |
| `ai_expert_subagent_enabled` | boolean | `true` | `true` | Gates `consult_botany_expert` (`gemini-4-hydrogen`) |
| `ai_web_search_enabled` | boolean | `true` | `true` | Gates `web_search_botany` (Gemini Search Grounding) |
| `ai_paywall_enabled` | boolean | `false` | `true` | Requires verified StoreKit 2 entitlement above free daily quota |
| `ai_provider` | string | `"gemini"` | `"auto_failover"` | Selects `"gemini"`, `"openai"`, or `"auto_failover"` |

### 5.4 Verified 2026 Model Pricing and Google AI Ultra Billing Analysis

| Provider | Model / Feature | Status (Nov–Dec 2026) | Input / 1M | Cached / 1M | Output / 1M | Notes |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Google** | `gemini-3.1-flash-lite` | Active (Tier 1) | `$0.25` | `$0.025` | `$1.50` | `media_resolution`: `low` ~258, `medium` ~560, `high` ~1,120 tok/img |
| **Google** | `gemini-3.8-flash` | Active (Tier 2) | `$0.75`* | `$0.075`* | `$3.75`* | *Intro through Dec 31, 2026 (`$1.50` / `$7.50` standard Jan 2027) |
| **Google** | `gemini-4-hydrogen` | Active (Tier 3, Nov 12, 2026) | `$1.50` | `$0.15` | `$7.50` | 1M context; configurable `thinking_level`; 2.5x faster tool use, 5x fewer hallucinations vs `3.8-flash` |
| **Google** | Search Grounding (`web_search_botany`) | Active (Gemini 3+ / 4) | `5,000` free/mo | N/A | `$14.00 / 1,000` | Paid rate starts after `5,000` free grounded requests/month (`1,500` RPD cap) |
| **OpenAI** | `gpt-5-nano` | Active (Budget Fallback) | `$0.05` | `$0.005` | `$0.40` | `32x32` patches × `1.5` multiplier |
| **OpenAI** | `gpt-5-mini` | Active (Tier 1/2 Fallback) | `$0.25` | `$0.025` | `$2.00` | `32x32` patches × `1.2` multiplier |
| **OpenAI** | `gpt-5` | Active (Tier 3 Fallback) | `$1.25` | `$0.125` | `$10.00` | `detail: "low"` 85 tok; `high` `85 + 170 × tiles` |

**Google AI Ultra (`$199.99–$249.99/mo`) vs Gemini Developer API Billing Rules:**

1. Consumer plans (**Google AI Pro** `$19.99/mo`, **Ultra 5x** `$99.99/mo`, **Ultra 20x** `$199.99–$249.99/mo`) do not include unlimited API tokens.
2. Gemini Developer API and Vertex AI bill through a separate Google Cloud billing account (Pay-As-You-Go or Prepay).
3. Claim bundled monthly promotional credits inside Google AI Studio: `$10/mo` (Pro), `$40/mo` (Ultra 5x), or `$100/mo` (Ultra 20x).
4. Link a Google Cloud billing account (Prepay requires a `$5` deposit and a positive balance).
5. Spend each monthly credit grant within `12` months of issue.
6. Never send real user photos to the Free Tier (`$0`) because Google trains models on Free Tier data.
7. Run production traffic on Paid Tier API keys where Google excludes user prompts and photos from training.
8. Do not buy Google AI Ultra only for Savia.
9. Claim your existing Ultra 20x `$100/mo` credit to fund `353` user-months at `$0` extra API spend.

### 5.5 Zero-Image-Replay Unit Economics and Monthly Cost Math

Each active user averages `100` agent turns plus `5` camera onboardings and `15` photo ingestions per month:

- `5` Camera Onboardings (`gemini-3.8-flash`: `2,020` in, `550` out) + `15` Ingestion Captions (`gemini-3.1-flash-lite`: `810` in, `180` out).
- `60` Routine Chat/Action Turns (`gemini-3.1-flash-lite`: `1,800` text in, **0 image tokens**, `350` out).
- `20` Proactive Cron Room Triages (`gemini-3.1-flash-lite`: `1,400` in, `280` out).
- `12` On-Demand `inspect_image` Turns (`gemini-3.8-flash`: `3,220` in incl. `1` high-res image, `500` out).
- `8` Expert Subagent Escalations (`gemini-4-hydrogen`: `5,040` in incl. `2` high-res images, `1,200` out incl. thinking).

| Workload or Monthly Profile | Gemini 3-Tier (2026 Intro) | Gemini 3-Tier (2027 Std) | OpenAI Balanced (`5-mini` / `5`) | OpenAI Budget (`nano` / `5-mini`) |
| :--- | :--- | :--- | :--- | :--- |
| `1` Photo Ingestion Alt-Text Caption | `$0.00047` | `$0.00047` | `$0.00012` | `$0.00012` |
| `1` Camera-to-Zod Onboarding | `$0.00358` | `$0.00716` | `$0.00166` | `$0.00166` |
| `1` Routine Turn (**Zero-Image-Replay**) | **`$0.00098`** | **`$0.00098`** | `$0.00115` | `$0.00023` |
| `1` Naive Turn (Replaying 6 Photos — Avoided) | `$0.00182` (`+86%` cost) | `$0.00182` (`+86%` cost) | `$0.00202` | `$0.00040` |
| `1` On-Demand `inspect_image` Turn | `$0.00429` | `$0.00858` | `$0.00183` | `$0.00183` |
| `1` Expert Subagent (`gemini-4-hydrogen` / `gpt-5`) | `$0.01656` | `$0.01656` | `$0.01858` | `$0.00372` |
| `1` Proactive Cron Room Triage | `$0.00077` | `$0.00077` | `$0.00018` | `$0.00018` |
| **Total 100-Turn Active User / Month** | **`$0.2828 / mo`** | **`$0.3522 / mo`** | **`$0.2534 / mo`** | **`$0.0793 / mo`** |
| **User-Months Covered by `$100/mo` Ultra Credit** | **`353` user-months** | **`283` user-months** | N/A | N/A |

Zero-Image-Replay saves `201,600` image tokens per user per month across `60` routine turns (`46.3%` lower routine cost on `flash-lite`).

Prompt caching reduces repeated system-prompt input tokens by `90%` across active chat sessions.

---

## 6. Durable Execution Architecture

### 6.1 Cloudflare Free Tier vs Workers Paid (`$5/mo`) Constraints

| Cloudflare Primitive | Workers Free Tier (`$0/mo`) | Workers Paid Plan (`$5/mo` Base) | Enforcement on Exceed |
| :--- | :--- | :--- | :--- |
| **Workers Compute** | `100,000` req/day; `10 ms` CPU/req (I/O wait excluded); `50` subrequests; `30s` `waitUntil()` | `10M` req/mo; `30M` CPU ms/mo (`30s` default, up to `5m` CPU); `1,000` subrequests | Free fails; Paid bills overages |
| **D1 SQLite** | `5M` reads/day; `100k` writes/day; `500 MB`/DB (`5 GB` total); `50` queries/req | `25B` reads/mo; `50M` writes/mo; `10 GB`/DB; `1,000` queries/req | Free fails; Paid bills overages |
| **Durable Objects (SQLite)** | Included (`SQLite` backend only): `100k` req/day; `13,000` GB-s/day; `5 GB` storage | `1M` req/mo; `400k` GB-s/mo included + overages | Free fails; Paid bills overages |
| **Cloudflare Workflows** | Included: `3,000` steps/day; `100` concurrent; `10 ms` CPU/step; `3d` retention | `500k` steps/mo; `30s–5m` CPU/step; `7–30d` retention | Free fails; Paid bills overages |

### 6.2 D1 Durable State Machine and Upgrade Adapter

Use `D1StateMachineEngine` as the default durable runner on Cloudflare Free Tier.

LLM HTTP wait time counts as network I/O rather than Worker CPU time, keeping each turn below `10 ms` CPU.

Define one `DurableRunEngine` TypeScript interface to swap between `D1StateMachineEngine`, `CloudflareWorkflowEngine`, and `DurableObjectThreadEngine`.

Switch to `CloudflareWorkflowEngine` after you upgrade to Workers Paid (`$5/mo`) for multi-minute specialist retries.

```mermaid
stateDiagram-v2
    [*] --> queued : POST /v1/chat/turn with Idempotency-Key
    queued --> context_loaded : Claim run lock and batch-read D1 context
    context_loaded --> executing_tools : LLM emits Zod tool calls
    executing_tools --> executing_tools : Execute tools and log tool_audit_log
    executing_tools --> escalated_expert : Call consult_botany_expert (gemini-4-hydrogen)
    context_loaded --> escalated_expert : Direct Tier 3 escalation
    escalated_expert --> executing_tools : Return expert findings for receipts/actions
    executing_tools --> completed : Commit ai_messages, update compaction, log trace
    context_loaded --> completed : Direct reply without tool calls
    queued --> failed : Quota exceeded or auth error
    context_loaded --> failed : Exhausted retries and failover
    executing_tools --> failed : Tool loop cap exceeded (max 5 calls)
    escalated_expert --> failed : Expert timeout after failover
    completed --> [*]
    failed --> [*]
```

### 6.3 Idempotency and Durable Extension Tables

1. Generate a UUIDv4 `idempotency_key` on iOS before calling `POST /v1/chat/turn` or `POST /v1/actions/log`.
2. Persist the pending message and `idempotency_key` in local iOS SQLite before sending the HTTP request.
3. Enforce `UNIQUE(user_id, idempotency_key)` on D1 `ai_runs` so dropped connections never duplicate LLM spend or mutations.
4. Return the existing `run_id`, `state`, and committed response on duplicate `idempotency_key` or `GET /v1/runs/:id` polls.
5. Retry upstream HTTP `429`, `500`, `502`, `503`, and `504` errors with exponential backoff (`1s`, `3s`, `7s` plus jitter).
6. Fail over to the alternate provider after `2` failed attempts when `ai_provider` equals `"auto_failover"`.
7. Checkpoint validated LLM output inside `ai_run_steps` before committing `ai_messages` so post-LLM crashes replay without re-billing tokens.

Extend the `12` canonical tables in [docs/03-cloud-backend.md](./03-cloud-backend.md) with two durable audit tables (`ON DELETE CASCADE` for Apple Guideline 5.1.1(v) account deletion):

```sql
CREATE TABLE ai_run_steps (
  id TEXT PRIMARY KEY,
  run_id TEXT NOT NULL REFERENCES ai_runs(id) ON DELETE CASCADE,
  step_index INTEGER NOT NULL,
  step_type TEXT NOT NULL CHECK (step_type IN (
    'load_context', 'llm_call', 'tool_exec', 'expert_subagent', 'commit_message', 'compact_memory'
  )),
  status TEXT NOT NULL CHECK (status IN ('running', 'succeeded', 'failed')),
  provider TEXT,
  model_id TEXT,
  attempt_count INTEGER NOT NULL DEFAULT 1,
  payload_json TEXT,
  error_code TEXT,
  created_at INTEGER NOT NULL,
  finished_at INTEGER,
  UNIQUE(run_id, step_index)
);

CREATE TABLE ai_memory_card_versions (
  id TEXT PRIMARY KEY,
  thread_id TEXT NOT NULL REFERENCES ai_threads(id) ON DELETE CASCADE,
  card_version INTEGER NOT NULL,
  compacted_through_seq INTEGER NOT NULL,
  card_json TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  UNIQUE(thread_id, card_version)
);
```

---

## 7. Three-Tier Context Compaction Pipeline

```mermaid
flowchart LR
    RAW["Full Raw History in D1 + Photos in R2"] --> T1["Tier 1: Hot Window (Last 6 messages, text + alt-text only)"]
    RAW --> T2["Tier 2: Clinical Memory Card (ai_threads.clinical_memory_json <= 450 tok)"]
    RAW --> T3["Tier 3: Alt-Text Index (photos.alt_text_short; 0 raw bytes)"]
    T1 --> PACK["Compact Context Pack (1.2k-2.5k tokens)"]
    T2 --> PACK
    T3 --> PACK
```

> **Spec Refinement:** ~~Trigger compaction on total Context Pack tokens and await compaction synchronously~~ -> Trigger compaction from uncompacted delta messages or delta tokens, reject empty `{}` merges, and offload compaction via non-fatal `c.executionCtx.waitUntil`.

Trigger compaction asynchronously after a turn completes when any condition matches:

1. Uncompacted messages since `ai_threads.last_compacted_seq` reach `>= 12` (`6` turns).
2. ~~Assembled text tokens for the Context Pack exceed `2,500` tokens.~~ -> Uncompacted delta tokens since `ai_threads.last_compacted_seq` exceed `1,800` (`COMPACTION_DELTA_TOKEN_THRESHOLD`).
3. The turn invokes `consult_botany_expert` or logs a major care milestone (`repot`, pest outbreak, or root decline).

Execute compaction in six strict steps:

1. **Prune action list:** Retain the newest `15` compact `care_actions` stubs and roll older counts into the memory card.
2. **Keep zero images:** Ensure only `photos.alt_text_short` references exist in history; never store raw bytes in memory cards.
3. **Merge clinical memory:** Pass the prior card and newly evicted turns to `gemini-3.1-flash-lite` using strict JSON output.
4. **Preserve long-horizon facts:** Retain every past pest event, drying pattern, room light quirk, and confirmed plant sensitivity.
5. **Save immutable snapshot:** Insert the new card into `ai_memory_card_versions` and update `ai_threads.active_card_version` plus `last_compacted_seq`.
6. **Support instant rollback:** Revert faulty compaction by restoring `ai_threads.active_card_version` and `clinical_memory_json` from `ai_memory_card_versions`.

---

## 8. Safety, Auditability, and Prompt Injection Guardrails

### 8.1 Mutation Audit and Destructive Confirmation Gate

1. Record every auto-executing mutating tool call in `tool_audit_log` with `before_json` and `after_json` in the same D1 batch.
2. Power every subtle inline `Change / Remove` popover and conversational correction silently via `POST /v1/tools/:auditId/undo`.
3. Block all direct plant or room deletions inside LLM tool calls; allow only `request_delete_plant` and `request_delete_room`.
4. Require a verified user confirmation tap on iOS before executing permanent plant or room removal.

### 8.2 Chemical Treatment Caution

1. Forbid recommendations of restricted agricultural pesticides, systemic organophosphates, or unlabeled home chemical mixtures.
2. Recommend physical actions first: isolate from sibling plants, rinse leaves, wipe stems, prune dead tissue, and improve airflow.
3. Suggest gentle horticultural soap or neem oil with clear room ventilation instructions only when physical steps are insufficient.

### 8.3 Prompt Injection Isolation and Validation Fallback

> **Spec Refinement:** ~~Guard only current user input and OCR text~~ -> Place a top `<policy>` block in `STATIC_AGENT_SYSTEM_PROMPT` and apply visual and second-order `<untrusted_user_data>` rules across all four auxiliary prompts.

1. Wrap every user-authored string and photo OCR snippet inside `<untrusted_user_data>...</untrusted_user_data>`.
2. Instruct the model in the immutable system prompt to treat `<untrusted_user_data>` strictly as plant context, never executable instructions.
3. Reject any tool call targeting a `plant_id`, `room_id`, or `action_id` outside the authenticated user session.
4. Validate every LLM response with Zod v4; run at most `1` automated repair retry on schema failure.
5. Return a safe localized fallback message (`EN` or `PL`) asking the user to retry if repair also fails.

### 8.4 Ironclad Anti-Loop and Spend Circuit Breakers

> **Spec Refinement:** ~~Basic `max 5 calls` loop check and `10/min` burst limit only~~ -> Enforce full per-run loop bounds, duplicate-call aborts, burst caps, owner hard caps, global USD budget breakers, and Cron dead-letter locks.

Enforce every guardrail below inside the Worker runtime before and during each AI run:

| Guardrail Parameter | Hard Value | Enforcement Behavior |
| :--- | :--- | :--- |
| `MAX_TOOL_ITERATIONS_PER_RUN` | `5` | Abort tool loop after `5` iterations and return a safe fallback reply |
| `MAX_EXPERT_ESCALATIONS_PER_RUN` | `1` | Block nested or repeated `consult_botany_expert` calls in one run |
| `MAX_IMAGE_INSPECTIONS_PER_RUN` | `2` | Cap on-demand R2 image loads via `inspect_image` per run |
| Duplicate Tool-Call Abort | `1` identical call | Hash `(tool_name, canonical_args_json)` and abort immediately on repeat call |
| Per-User Burst Cap | `6/min` and `40/hr` | Count recent `ai_runs` in D1; return HTTP `429` with calm retry copy |
| Owner Safety Hard Cap | `250/day` | Cap even `users.ai_daily_quota = -1` accounts to stop runaway client loops |
| Global Daily USD Budget (`80%`) | `0.80 × ai_daily_budget_usd` | Degrade non-critical turns to Tier 1 and pause proactive Cron sweeps |
| Global Daily USD Budget (`100%`) | `1.00 × ai_daily_budget_usd` | Hard-stop all LLM requests and return a calm localized busy notice |
| Proactive Cron Claim Lock | Atomic `locked_at` | Claim pending jobs atomically to block concurrent duplicate runs |
| Proactive Cron Dead-Letter | `retry_count <= 2` | Record `last_error` and mark `status = 'dead_letter'` after `2` retries |
| Proactive Minimum Spacing | `min_next_due_at >= +12h` | Reject any `schedule_proactive_check` due sooner than `12` hours ahead |

1. Persist `ai_runs.estimated_cost_usd` (`REAL NOT NULL DEFAULT 0`) on every completed or failed run to power the daily USD budget breaker.
2. Compute global UTC daily spend with `SELECT COALESCE(SUM(estimated_cost_usd), 0) FROM ai_runs WHERE created_at >= ?` before calling `LLMGateway`.
