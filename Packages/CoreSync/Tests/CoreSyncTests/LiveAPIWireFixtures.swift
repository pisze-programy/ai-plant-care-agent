import Foundation

enum WireFixtures {
    static let chatTurn = """
    {
      "run_id": "run_1",
      "thread_id": "thr_1",
      "state": "completed",
      "replayed": false,
      "degraded_to_tier1": false,
      "assistant_message_id": "msg_99",
      "response": {
        "mode": "act_and_reply",
        "language": "EN",
        "assistant_message": "Your Monstera is ready for 500 ml today.",
        "compact_summary": "Suggested 500 ml for Monstera.",
        "clarification_chips": [
          { "chip_id": "c1", "label": "Still damp", "payload_text": "Soil is still damp" }
        ],
        "action_cards": [
          {
            "card_id": "card_1",
            "plant_id": "plt_monstera",
            "title": "Water Monstera",
            "subtitle": "Top 3 cm is dry",
            "chips": [
              { "label": "Watered 500 ml", "action_type": "water", "amount_ml": 500, "requires_photo": false }
            ]
          }
        ],
        "tool_receipts": [
          {
            "audit_id": "aud_7",
            "tool_name": "schedule_proactive_check",
            "summary_1line": "Reminder set · Dec 19",
            "undoable": true
          }
        ],
        "citations": [
          { "title": "RHS", "url": "https://www.rhs.org.uk" }
        ]
      }
    }
    """

    static let photoRetake = """
    {
      "photo_id": "img_10",
      "kind": "onboarding",
      "width": 1600,
      "height": 1200,
      "captured_at": 1765483200000,
      "plant_id": null,
      "room_id": null,
      "deduplicated": false,
      "onboarding": {
        "status": "needs_retake",
        "confidence": 0.2,
        "plantId": null,
        "threadId": null,
        "auditId": null,
        "proactiveJobId": null,
        "suggestedNickname": null,
        "speciesCommon": null,
        "speciesScientific": null,
        "careProfile": null,
        "consumerMessage": "Please retake in brighter light.",
        "clarificationChips": []
      }
    }
    """

    static let authResponse = """
    {
      "access_token": "jwt_1",
      "expires_in": 900,
      "refresh_token": "ref_1",
      "device_id": "dev_1",
      "user": {
        "id": "usr_1",
        "preferred_language": "pl",
        "measurement_unit": "metric",
        "reminder_time": "08:30",
        "quiet_hours_start": "22:00",
        "quiet_hours_end": "08:00",
        "timezone": "Europe/Warsaw",
        "has_active_subscription": false,
        "ai_daily_quota": -1,
        "created_at": 1765483200000,
        "updated_at": 1765483200000
      }
    }
    """

    static let prefsResponse = """
    {
      "user": {
        "id": "usr_1",
        "preferred_language": "en",
        "measurement_unit": "imperial",
        "reminder_time": "09:00",
        "quiet_hours_start": "22:00",
        "quiet_hours_end": "08:00",
        "timezone": "UTC",
        "has_active_subscription": true,
        "ai_daily_quota": 200,
        "created_at": 1765483200000,
        "updated_at": 1765483300000
      }
    }
    """

    static let flagsResponse = """
    {
      "flags": {
        "ai_agent_enabled": true,
        "ai_photo_onboarding_enabled": true,
        "ai_proactive_crons_enabled": true,
        "ai_expert_subagent_enabled": true,
        "ai_web_search_enabled": true,
        "ai_paywall_enabled": false,
        "ai_provider": "gemini"
      },
      "entitlements": {
        "has_active_subscription": false,
        "is_unlimited_beta": true,
        "daily_limit": 250
      }
    }
    """

    static let deleteResponse = """
    {
      "deleted": true,
      "deleted_at_utc": "2026-12-11T21:00:00.000Z",
      "r2_objects_purged": 4,
      "cleanup_queued": false
    }
    """

    static let dossierResponse = """
    {
      "room": {
        "id": "rm_1",
        "name": "Living Room",
        "light_notes": "East window",
        "placement_photo_id": null,
        "updated_at": 1765483200000
      },
      "placement_photo": null,
      "plants": [
        {
          "id": "plt_1",
          "nickname": "Monstera",
          "species_common": "Monstera",
          "species_scientific": "Monstera deliciosa",
          "health_status": "healthy",
          "primary_photo_id": null,
          "last_watered_at": null,
          "next_check_at": null,
          "paused_until": null,
          "care_profile": { "water_volume_ml": 500 },
          "updated_at": 1765483200000
        }
      ],
      "recent_care": [],
      "memory_summary": {
        "room_notes": { "light": "Bright east light" },
        "highlights": []
      },
      "upcoming_checks": []
    }
    """

    static let actionLogResponse = """
    {
      "action": {
        "id": "act_1",
        "plant_id": "plt_1",
        "room_id": "rm_1",
        "action_type": "water",
        "amount_ml": 400,
        "summary_1line": "Watered 400 ml",
        "source": "chat_chip",
        "performed_at": 1765483200000
      },
      "audit_id": "aud_55"
    }
    """

    static let actionLogReplayNullAudit = """
    {
      "action": {
        "id": "act_1",
        "plant_id": "plt_1",
        "room_id": "rm_1",
        "action_type": "water",
        "amount_ml": 400,
        "summary_1line": "Watered 400 ml",
        "source": "chat_chip",
        "performed_at": 1765483200000
      },
      "audit_id": null
    }
    """

    static let chatTurnPolish = """
    {
      "run_id": "run_pl",
      "thread_id": "thr_pl",
      "state": "completed",
      "replayed": false,
      "degraded_to_tier1": false,
      "assistant_message_id": "msg_pl",
      "response": {
        "mode": "escalate_expert",
        "language": "PL",
        "assistant_message": "Ziemia jest zbyt wilgotna.",
        "compact_summary": "Wstrzymaj podlewanie.",
        "clarification_chips": [],
        "action_cards": [
          {
            "card_id": "card_pl",
            "plant_id": "plt_ficus",
            "title": "Plan ratunkowy",
            "subtitle": "Przesusz podłoże",
            "chips": [
              { "label": "Ziemia wilgotna", "action_type": "soil_check", "amount_ml": null, "requires_photo": false }
            ]
          }
        ],
        "tool_receipts": [],
        "citations": [
          { "title": "RHS", "url": "https://www.rhs.org.uk" }
        ]
      }
    }
    """

    static let undoResponse = """
    {
      "audit_id": "aud_55",
      "undone": true,
      "already_undone": false,
      "entity_type": "care_action",
      "entity_id": "act_1",
      "restored_entity": { "plant_last_watered_at": null }
    }
    """

    static let runPollResponse = """
    {
      "run_id": "run_88",
      "thread_id": "thr_1",
      "state": "completed",
      "created_at": 1765483200000,
      "completed_at": 1765483205000,
      "response": null,
      "assistant_message_id": null
    }
    """

    static let billingVerifyResponse = """
    {
      "active": true,
      "product_id": "com.piszeprogramy.savia.pro.monthly",
      "original_transaction_id": "1000001",
      "expires_at_utc": "2027-01-11T00:00:00.000Z",
      "daily_quota": 200
    }
    """

    static let syncPushResponse = """
    {
      "preferences_updated": true,
      "applied_rooms": 0,
      "applied_actions": 1,
      "skipped_action_ids": [],
      "applied_jobs": 0,
      "server_time_ms": 1765483500000
    }
    """

    static let syncPullResponse = """
    {
      "cursor": 1765483600000,
      "has_more": false,
      "changes": {
        "user": null,
        "rooms": [],
        "plants": [],
        "care_actions": [],
        "proactive_jobs": []
      }
    }
    """
}

extension WireFixtures {
    static let richChatResponse = """
    {
      "run_id": "run_rich",
      "thread_id": "thr_1",
      "state": "completed",
      "assistant_message_id": "msg_r",
      "response": {
        "mode": "escalate_expert",
        "language": "EN",
        "assistant_message": "Confirm deletion or follow steps.",
        "compact_summary": "Rich card",
        "clarification_chips": [],
        "action_cards": [
          {
            "card_id": "c_diag",
            "plant_id": "plt_1",
            "kind": "diagnosis_plan",
            "title": "Root recovery",
            "subtitle": "Pause watering",
            "room_reassurance": "Neighbors look happy",
            "steps": [{ "id": "s1", "title": "Empty saucer", "is_completed": false }],
            "comparison": {
              "title": "Ficus · Earlier -> Today",
              "earlier_photo_id": "p_old",
              "recent_photo_id": "p_new",
              "earlier_label": "Earlier",
              "recent_label": "Today",
              "observation_note": "Soft spots"
            },
            "chips": []
          },
          {
            "card_id": "c_del",
            "plant_id": "plt_1",
            "kind": "confirmation_required",
            "title": "Remove plant?",
            "subtitle": "This cannot be undone",
            "confirmation_action_id": "del_123",
            "chips": []
          }
        ],
        "tool_receipts": [],
        "citations": []
      }
    }
    """

    static let chatPhotoBlurry = """
    {
      "photo_id": "img_chat_1",
      "kind": "chat_attachment",
      "width": 1600,
      "height": 1200,
      "captured_at": 1765483200000,
      "plant_id": "plt_1",
      "room_id": "rm_1",
      "deduplicated": false,
      "photo_quality": "blurry",
      "retake_guidance": "Hold steady in bright light.",
      "onboarding": null
    }
    """

    static let dossierWithGoal = """
    {
      "room": { "id": "rm_1", "name": "Living Room", "light_notes": null, "placement_photo_id": null, "updated_at": 1 },
      "plants": [],
      "recent_care": [],
      "memory_summary": { "room_notes": {}, "highlights": [] },
      "upcoming_checks": [
        {
          "id": "j1",
          "plant_id": "plt_1",
          "plant_name": "Monstera",
          "job_type": "water_check",
          "due_at": 2,
          "prompt_goal": "Check top 3 cm",
          "status": "pending"
        }
      ]
    }
    """

    static let chatTurnPendingReplay = """
    {
      "run_id": "run_replay_42",
      "thread_id": "thr_1",
      "state": "executing_tools",
      "replayed": true,
      "degraded_to_tier1": false,
      "response": null,
      "assistant_message_id": null
    }
    """

    static let chatTurnPendingQueued = """
    {
      "run_id": "run_queued_43",
      "thread_id": "thr_1",
      "state": "queued",
      "replayed": true,
      "response": null,
      "assistant_message_id": null
    }
    """

    static let chatTurnFailedReplay = """
    {
      "run_id": "run_failed_44",
      "thread_id": "thr_1",
      "state": "failed",
      "replayed": true,
      "response": null,
      "assistant_message_id": null
    }
    """

    static let runPollInProgress = """
    {
      "run_id": "run_replay_42",
      "thread_id": "thr_1",
      "state": "executing_tools",
      "created_at": 1765483200000,
      "completed_at": null,
      "response": null,
      "assistant_message_id": null
    }
    """

    static let runPollCompletedHydrated = """
    {
      "run_id": "run_replay_42",
      "thread_id": "thr_1",
      "state": "completed",
      "created_at": 1765483200000,
      "completed_at": 1765483205000,
      "assistant_message_id": "msg_hydrated_42",
      "response": {
        "mode": "act_and_reply",
        "language": "EN",
        "assistant_message": "Your Monstera is ready for 450 ml once the top feels dry.",
        "compact_summary": "Suggested 450 ml for Monstera.",
        "clarification_chips": [
          { "chip_id": "c_poll_1", "label": "Still damp", "payload_text": "Soil is still damp" }
        ],
        "action_cards": [
          {
            "card_id": "card_poll_1",
            "plant_id": "plt_monstera",
            "title": "Water Monstera",
            "subtitle": "Top 3 cm is dry",
            "chips": [
              { "label": "Watered 450 ml", "action_type": "water", "amount_ml": 450, "requires_photo": false }
            ]
          }
        ],
        "tool_receipts": [
          {
            "audit_id": "aud_poll_9",
            "tool_name": "schedule_proactive_check",
            "summary_1line": "Reminder set · Dec 20",
            "undoable": true
          }
        ],
        "citations": [
          { "title": "RHS", "url": "https://www.rhs.org.uk" }
        ]
      }
    }
    """
}
