# Savia Product Specification

## 1. Product Identity

**App Name:** Savia  
**App Store Title (EN):** Savia — AI Plant Care Agent  
**App Store Title (PL):** Savia — Agent AI do Roślin  
**Tagline (EN):** Show your plants. Your AI botanist handles the rest.  
**Tagline (PL):** Pokaż rośliny. Twój botanik AI zajmie się resztą.  
**Target Platform:** iOS 26 (iPhone, Home Screen widgets, Lock Screen widgets).

Savia helps everyday houseplant owners care for indoor plants without forms or schedules. The user shows plants through the camera and completes simple physical tasks. Savia remembers each plant, tracks care across rooms, and sends calm reminders. All AI orchestration and database tools stay completely invisible behind a warm consumer interface.

## 2. Golden Separation Principle (Invisible Engine vs Calm Consumer UI)

Savia enforces a strict boundary between backend engineering and consumer presentation.

- Keep models, schemas, prompts, compression stats, background jobs, audit logs, and flags invisible to users.
- Speak like a calm, practical plant friend across every screen, chip, notification, and reply.
- Ban all developer jargon from SwiftUI views, `Localizable.xcstrings`, notifications, and AI chat responses.

### 2.1 Approved Human Vocabulary vs Banned UI Jargon

| Internal Concept | Banned User-Facing Jargon | Approved Consumer Copy (EN) | Approved Consumer Copy (PL) |
| :--- | :--- | :--- | :--- |
| Home screen | Proactive Agent Feed, Cron Brief | `My Plants` | `Moje rośliny` |
| Room overview | Read-Only Dossier, Siblings | `Care Journal` / `Living Room · 3 plants` | `Historia pielęgnacji` / `Salon · 3 rośliny` |
| Long-term plant memory | Clinical Memory Card, V4 Compact | `What Savia remembers` | `Co Savia pamięta` |
| Scheduled check-in | Proactive Cron Check-In | `Morning check-in` | `Poranne przypomnienie` |
| Logged care entry | Tool Receipt, `act_104`, Auto-Applied | `Watered 500 ml · Today, 9:14 AM` | `Podlano 500 ml · Dziś, 9:14` |
| Inline adjustment | Undo Add, Revert Audit Log | `Reminder set · Dec 19 · Change` | `Przypomnienie: 19 gru · Zmień` |
| Camera add actions | Zod Auto-Parsed, `184 KB · EXIF stripped` | `Save to Living Room` / `Save & add another` | `Zapisz w Salonie` / `Zapisz i dodaj kolejną` |
| Photo comparison | `img_19 -> img_51`, Zero Replay, Alt-Text | `Your Ficus · Nov 28 -> Today` | `Twój Fikus · 28 lis -> Dziś` |
| Expert advice | Gemini 4 Hydrogen, Subagent, Thinking High | `Too much moisture & winter light` | `Zbyt wilgotna ziemia i zimowe światło` |
| Grounded source note | `web_search_botany` | `Care notes verified with RHS` | `Wskazówki potwierdzone przez RHS` |
| Language setting | Segmented `[EN \| PL]` toggle | `Language -> English` (searchable sheet) | `Język -> Polski` (lista z wyszukiwarką) |
| Cloud sync status | Cloudflare D1/R2, KV Flags, StoreKit | `Cloud backup on` | `Kopia w chmurze włączona` |

### 2.2 Visual Identity and Brand Tokens

Savia uses a clean white iOS 26 Liquid Glass design system. Refer to [07-ui-mockups-and-design-system.md](./07-ui-mockups-and-design-system.md) for layout rules and consumer mockups.

| Token | Hex / Value | Usage |
| :--- | :--- | :--- |
| Canvas Warm Ceramic | `#F8F7F4` | Main screen background |
| Surface Pure White | `#FFFFFF` | Primary plant cards, journals, and chat cards |
| Surface Recessed Pill | `#F2EFE9` | Quiet care entries, quick chips, and secondary buttons |
| Hairline Divider | `#E6E2DA` | Subtle list and section dividers |
| Liquid Glass Chrome | `rgba(255, 255, 255, 0.72)` | Floating bottom bar, camera orb, composer, and sheets |
| Liquid Glass Clear Overlay | `rgba(255, 255, 255, 0.56)` | Light captions floating over plant photos |
| Ink Primary | `#1C1B19` | Headings and primary body copy |
| Ink Secondary | `#5E5A53` | Subtitles, room counts, and timestamps |
| Cobalt | `#2568B0` | Primary water drop buttons and watering chips |
| Botanical Sage | `#3F7354` | Healthy states, completed checkmarks, and calm notes |
| Terracotta | `#C2593F` | Attention badges, care alerts, and account deletion |
| Sun Ochre | `#B87D23` | Soil check reminders and light observations |

**Design Rules:**
- Use Apple `New York` serif for display titles and room headers.
- Use Apple `SF Pro` with tabular numerals for water volumes, dates, and plant counts.
- Place content cards on flat `#FFFFFF` surfaces.
- Apply native iOS 26 Liquid Glass strictly to floating chrome, pills, composers, and modal sheets.
- Never use neon colors, dark cyber gradients, glowing borders, or decorative sparkle icons.

### 2.3 Navigation Structure and Core Screens

Savia presents a three-tab floating Liquid Glass bar alongside a floating Camera (`+`) orb:

| Destination (EN) | Destination (PL) | Primary Purpose |
| :--- | :--- | :--- |
| Plants | Rośliny | `My Plants` home, calm Today card, and photo-forward rooms |
| Chat | Czat | Plant and room care conversations with quick action chips |
| Settings | Ustawienia | Minimal consumer account, language, reminders, units, and data controls |
| Camera (`+` orb) | Aparat (`+`) | Instant single or batch photo capture to add plants |

Savia defines eight consumer screens documented in `docs/mockups/images/00` through `08`:
1. Home and My Plants (`01-home-rooms`)
2. Plant Care Chat (`02-chat-care`)
3. Camera Add Plant (`03-camera-add-plant`)
4. Plant Help and Photo Comparison (`04-plant-help`)
5. Room Care Journal (`05-room-journal`)
6. Consumer Settings (`06-settings`)
7. Scalable Language Picker Sheet (`07-language-sheet`)
8. Polish Care Chat (`08-polish-chat`)

## 3. Everyday User Flows

Every workflow optimizes for a busy plant owner holding a watering can in one hand.

### 3.1 First-Run Empty State and Zero-Wall Start

- Open directly into a warm empty state (`"Show Savia your first plant"`) with a prominent camera button.
- Never block app launch with a mandatory sign-in wall.
- Allow offline local browsing of saved rooms, plants, and care journals without an account.
- Invite Sign in with Apple gently when the user enables cloud backup or live chat advice.

### 3.2 Single and Batch Camera Onboarding (`Save & add another`)

Users add every plant through the camera with zero manual text forms.

```mermaid
flowchart LR
    A["Snap Plant Photo"] --> B["Silent On-Device Compression"]
    B --> C["Private Cloud Identification"]
    C --> D["Warm Confirmation Sheet"]
    D -->|"Single Plant"| E["Save to Living Room"]
    D -->|"Room Walk"| F["Save and Add Another"]
    D -->|"Wrong Match"| G["Not This Plant Flow"]
```

**Onboarding Rules:**
1. Capture or pick a plant photo with a clean viewfinder showing only a `Retake` action.
2. Compress the JPEG and strip location metadata silently on the device without showing file sizes.
3. Display a calm bottom sheet with common and scientific name (for example, `Fiddle Leaf Fig`, *Ficus lyrata*).
4. Present selectable `Where does it live?` chips (`Living Room`, `Bedroom`, `Kitchen`, `+ New`).
5. Display a plain two-line care plan (for example, `"Check soil every 8 days · About 400 ml"`).
6. Provide primary `Save to Living Room` and secondary `Save & add another` buttons for batch room walks.
7. Provide a gentle `Not this plant?` link so the user corrects species through a photo or short reply.
8. Save the plant and schedule the first reminder automatically through validated backend tools.
9. Exclude manual Add Plant and Edit Plant forms from the entire application.

### 3.3 Unified Plant and Room Conversations

Users can message Savia about one plant or an entire room in natural language.

- Open each plant into a dedicated conversation thread with quiet access to its room context.
- Allow whole-room messages (for example, `"I watered everything in the living room"`) to update every matching plant in one turn.
- Inspect other plants in the same room silently to notice shared light patterns or spreading pests.
- Reassure the user in plain language when nearby room plants remain healthy.

### 3.4 Damp-Hands Quick Care (`+` Composer and 1-Tap Drop)

- Show a calm Today card on `My Plants` (`"2 plants want a quick look today"`).
- Place a one-tap water drop button beside each due plant on the Today card.
- Attach tactile quick chips to morning check-in messages (`Watered 500 ml`, `Still damp`, `Send photo`).
- Provide a clean `+` button in the chat composer that opens a Quick Care Sheet.
- Include five clear actions inside the Quick Care Sheet: `Take photo`, `Photo library`, `Log watering`, `Soil check`, and `Other care`.
- Render user photos in chat as clean photography with optional user text and zero technical captions.

### 3.5 Gentle Inline Change and Conversational Correction

All state updates execute automatically with silent server-side rollback protection.

- Render each logged care event as a quiet inline pill (for example, `Watered 500 ml · Today, 9:14 AM`).
- Render each scheduled follow-up as a muted line beneath Savia's message (`Reminder set · Dec 19 · Change`).
- Open a quiet change popover when the user taps `Change` or long-presses a logged entry.
- Offer two calm choices inside the popover: `Adjust in chat` or `Remove entry`.
- Back every removal silently through atomic server-side rollback so no developer undo banner appears.
- Support natural conversational corrections (for example, `"Actually 300 ml"` or `"Move that to Bedroom"`).
- Require an explicit confirmation dialog before deleting any plant or room permanently.

### 3.6 Plant Help and Calm Room Care Journal

- Display side-by-side photo comparisons inside chat when diagnosing changes (for example, `Your Ficus · Nov 28 -> Today`).
- Present plain-language diagnosis, a reassuring note about other plants in the room, and three tap-off care steps.
- Add at most one quiet optional attribution line (`"Care notes verified with RHS"`) when grounded botanical advice helps.
- Present the Room Care Journal (`05-room-journal`) with the room photo, a plain light caption, and plant tiles.
- Include three calm sections inside the journal: `What Savia remembers`, `Recent Care`, and `Upcoming` reminders.
- Place a calm bottom button (`"Ask Savia to update anything"`) on the journal instead of edit forms.
- Refer to [04-ai-harness.md](./04-ai-harness.md) for the invisible routing, photo-caption memory, and compaction architecture.
- Refer to [05-evals-and-observability.md](./05-evals-and-observability.md) for automated zero-jargon and quality evaluations.

### 3.7 Graceful Offline, Blurry Photo, and Low-Confidence Recovery

- Allow full read access to cached rooms, journals, and past chats without network connectivity.
- Queue offline one-tap waterings silently and show a calm caption (`"Saved offline · Syncs when back online"`).
- Reply to blurry, dark, or distant photos with a friendly retake request instead of guessing a diagnosis.
- Present two or three plain plant candidates with `Not this plant?` whenever photo identification confidence is low.

### 3.8 Calm Grouped Notifications, Quiet Hours, and Widgets

- Send at most one grouped morning check-in per room to prevent notification fatigue.
- Respect user-configured `Reminders` time and `Quiet Hours` strictly.
- Provide Home Screen and Lock Screen widgets displaying due plants with one-tap `AppIntents` watering completion.
- Allow vacation pauses simply by telling Savia in chat (for example, `"Pause reminders until Jan 5"`).

## 4. Clean Consumer Settings, Units, and Scalable Localization

The Settings screen (`06-settings`) contains only clear consumer controls. Never display AI model names, feature flags, background job controls, or internal quotas in Settings.

### 4.1 Consumer Settings Structure

| Section | Row Label (EN) | Row Label (PL) | Consumer Behavior |
| :--- | :--- | :--- | :--- |
| Account | Sign in with Apple (`Cloud backup on`) | Zaloguj przez Apple (`Kopia w chmurze`) | Shows account status and backup state |
| Preferences | `Language -> English` | `Język -> Polski` | Opens native searchable Language Picker Sheet (`07-language-sheet`) |
| Preferences | `Reminders -> Daily · 8:30 AM` | `Przypomnienia -> Codziennie · 8:30` | Sets preferred morning check-in time |
| Preferences | `Quiet Hours -> 10:00 PM – 8:00 AM` | `Cisza nocna -> 22:00 – 8:00` | Blocks notifications during sleeping hours |
| Preferences | `Measurement Units -> Metric (ml, cm)` | `Jednostki -> Metryczne (ml, cm)` | Switches between `Metric (ml, cm)` and `Imperial (oz, in)` |
| Your Data | `Export Plant Journal` | `Eksportuj dziennik roślin` | Exports local rooms, plants, and care history to JSON or CSV |
| Your Data | `Delete Account & Data` | `Usuń konto i dane` | Starts permanent in-app account deletion |
| About | `Savia 1.0 · Privacy · Terms` | `Savia 1.0 · Prywatność · Regulamin` | Shows version and legal links |

### 4.2 Scalable Language Picker Sheet

- Set English (`EN`) as the default language and ship natural Polish (`PL`) at launch.
- Open a native iOS 26 Liquid Glass searchable sheet (`07-language-sheet`) when tapping `Language`.
- Never use a fixed segmented `[EN | PL]` switcher because the list must scale to 30 or more languages.
- Apply language changes immediately across menus, widgets, notifications, and Savia's replies without restarting the app.
- Verify every button, chip, and card in Polish (`08-polish-chat`) to accommodate 20% longer copy.

### 4.3 Measurement Units (`Metric` and `Imperial`)

- Default new users to `Metric (ml, cm)` or match the device region measurement system on first launch.
- Store `measurement_unit` (`metric` or `imperial`) on the user profile and sync it across devices.
- Format all Home cards, quick chips, journals, and Savia replies consistently in `ml / cm` or `oz / in`.

## 5. Server-Side Feature Flags, Monetization, and App Store Compliance

### 5.1 Invisible Server-Side Feature Flags

All Feature Flags live strictly server-side in Workers KV and never appear in consumer Settings UI. Compile any optional owner diagnostics strictly inside `#if DEBUG` builds.

| Server-Side Flag Key | Launch Beta Default | Owner Override | Backend Purpose |
| :--- | :--- | :--- | :--- |
| `ai_agent_enabled` | `true` | `true` | Enables live AI chat and room assistant |
| `ai_photo_onboarding_enabled` | `true` | `true` | Enables camera plant identification |
| `ai_proactive_crons_enabled` | `true` | `true` | Enables scheduled morning check-in generation |
| `ai_expert_subagent_enabled` | `true` | `true` | Enables deeper diagnostic escalation |
| `ai_web_search_enabled` | `true` | `true` | Enables verified botanical reference lookup |
| `ai_paywall_enabled` | `false` | `false` | Shows consumer upgrade sheet at quota limit |
| `ai_provider` | `"gemini"` | `"gemini"` | Routes provider traffic (`"gemini"`, `"openai"`, `"auto_failover"`) |

- Allow unlimited plants and unlimited compressed photos for every user.
- Set `users.ai_daily_quota = -1` in D1 for the owner and beta testers.
- Keep `ai_paywall_enabled = false` until paid tiers launch.

### 5.2 Sign in with Apple (Guideline 4.8)

- Use Sign in with Apple (SIWA) as the sole cloud sign-in provider.
- Support Apple Hide My Email relay addresses without restricting features.
- Exclude all advertising SDKs, third-party push SDKs, and tracking permissions (`NSUserTrackingUsageDescription` omitted).

### 5.3 Mandatory In-App Account Deletion (Guideline 5.1.1(v))

- Place `Delete Account & Data` directly inside `Settings -> Your Data`.
- Never require email support tickets or web forms to complete deletion.
- Require fresh Sign in with Apple confirmation before deleting data.
- Erase all user rows in D1 and all stored photos in R2 permanently.
- Revoke the Sign in with Apple token via Apple's `/auth/revoke` endpoint.
- Never replace permanent deletion with temporary deactivation.
- Display a clear notice when active StoreKit subscriptions exist.
- Direct the user to Apple Account subscription settings to stop future renewals.

### 5.4 StoreKit 2 In-App Purchase vs Apple Pay (Guideline 3.1.1)

| Payment Method | Apple Framework | Allowed Use Under Guideline 3.1.1 | Savia Usage |
| :--- | :--- | :--- | :--- |
| In-App Purchase (IAP) | StoreKit 2 | Digital AI subscriptions and care assistant packs | **Mandatory** when `ai_paywall_enabled = true` |
| Apple Pay | PassKit | Physical goods and offline services only | **Forbidden** for digital app features |

- Implement future paid AI tiers exclusively with StoreKit 2 when `ai_paywall_enabled` turns on.
- Never embed PassKit, Stripe webviews, or external checkout links for digital app features.
- Note that StoreKit 2 natively supports Apple Pay cards saved to the user's Apple Account.
- Expose `Restore Purchases` and `Manage Subscription` in Settings only when `ai_paywall_enabled = true`.

## 6. Non-Functional Requirements

| Dimension | Target Requirement |
| :--- | :--- |
| Zero Jargon Leak | 0 engineering or AI terms in UI copy, notifications, or chat replies |
| Offline Resilience | Cached rooms, journals, and chat threads open offline; care taps sync on reconnect |
| Silent Compression | Full JPEG `120–250 KB` (`<= 350 KB`) and thumb `20–35 KB` (`<= 50 KB`) on device |
| Privacy | Strip `{GPS}`, `{ExifAux}`, and `{MakerApple}` metadata silently before upload |
| Scale | Maintain 60–120 fps across 300+ plants and 1,000+ thumbnails |
| Accessibility | Support Dynamic Type, VoiceOver labels, and Reduce Transparency fallbacks |
