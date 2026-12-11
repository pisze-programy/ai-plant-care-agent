# Savia iOS Architecture

## 1. Platform Baseline and Engineering Rules

- Target **iOS 26** as the deployment SDK to adopt native Liquid Glass controls.
- Compile every target with **Swift 6** language mode and strict concurrency (`SWIFT_STRICT_CONCURRENCY = complete`).
- Build all screens with **SwiftUI** and WidgetKit (`AppIntents` for one-tap watering actions).
- Eliminate force unwraps (`!`), `try!`, `as!`, arbitrary `Task.sleep` delays, and global mutable singletons.
- Enforce unidirectional Redux data flow across every feature module.
- Exclude all third-party push SDKs, advertising SDKs, and manual plant data-entry forms.
- Isolate any internal owner diagnostics strictly inside `#if DEBUG` blocks so Release builds stay pure consumer UI.

## 2. iOS 26 Liquid Glass UI Architecture

WWDC 2025 introduced native Liquid Glass APIs in SwiftUI for iOS 26: `.glassEffect(_:in:)`, `GlassEffectContainer`, and `.glassEffectID(_:in:)`.

### 2.1 Navigation Layer Rule

Apple restricts Liquid Glass strictly to floating chrome above primary content.

- Apply `.glassEffect(.regular, in: .capsule)` to the three-tab bottom bar, floating Camera orb, chat composer, and quick care chips.
- Apply `.glassEffect(.clear, in: .rect(cornerRadius: 16))` to light captions floating over room photography.
- Wrap adjacent glass buttons inside `GlassEffectContainer(spacing: 12)` so shapes blend in one render pass.
- Pair expanding `QuietChangePopover` controls and `QuickCareSheetFeature` transitions with `.glassEffectID(_:in:)` inside a shared `@Namespace`.
- Keep room feeds, chat bubbles, care journals, and Settings groups on flat pure white (`#FFFFFF`) over warm ceramic (`#F8F7F4`).
- Rely on native iOS 26 system adoption for `NavigationStack` and `.sheet` chrome (`LanguagePickerFeature`, `QuickCareSheetFeature`).
- Respect `accessibilityReduceTransparency` by falling back to opaque `#FFFFFF` fills with a `1 px` `#E6E2DA` border.

### 2.2 Anti-Slop Enforcement

- Use only four approved brand accents: Cobalt (`#2568B0`), Sage (`#3F7354`), Terracotta (`#C2593F`), and Sun Ochre (`#B87D23`).
- Never add neon colors, glowing borders, dark cyber gradients, fake `UIBlurEffect` stacks, or decorative sparkle icons.

## 3. Redux State Architecture in Swift

Savia coordinates streaming replies, batch camera saves, room-wide care updates, silent rollbacks, and offline action queuing.

### 3.1 Architecture Comparison

| Criterion | The Composable Architecture (TCA) | Lightweight Custom Redux Store |
| :--- | :--- | :--- |
| State Mutations | Pure `@Reducer` structs with value types | Custom `@MainActor @Observable` store |
| Swift 6 Concurrency | Native `@ObservableState` and `Sendable` effects | Manual actor isolation and task cancellation |
| Feature Composition | Built-in `Scope`, `ifLet`, `forEach`, and navigation tools | Manual boilerplate for child store wiring |
| Dependency Injection | Native `swift-dependencies` (`@DependencyClient`) | Custom protocol registry or `Factory` |
| Deterministic Testing | Exhaustive `TestStore` asserts actions, state, and effects | Manual mocks and ad-hoc expectations |
| Maintenance Risk | Low drift across chat, batch camera, and offline sync | High drift as server sync contracts grow |

### 3.2 Recommended Architecture: TCA + SQLiteData

Adopt **The Composable Architecture (TCA v1.25+)** paired with **`swift-dependencies`** and **`sqlite-data` (GRDB 7)**.

TCA guarantees deterministic `TestStore` verification for batch camera onboarding, `QuickCareSheetFeature` actions, `QuietChangePopover` rollbacks, and offline queue replay.

### 3.3 Module Boundaries (Local Swift Packages)

Organize the Xcode workspace into focused local Swift packages under `Packages/`:

```mermaid
flowchart TD
    App["AppFeature (Root Reducer & 3 Tabs + Camera Orb)"]
    App --> Rooms["RoomsFeedFeature"]
    App --> Chat["AgentChatFeature (+ QuickCareSheetFeature)"]
    App --> Cam["CameraOnboardingFeature"]
    App --> Journal["RoomJournalFeature"]
    App --> Settings["SettingsFeature (+ LanguagePickerFeature)"]
    Rooms --> Domain["CoreDomain"]
    Chat --> Domain
    Cam --> Domain
    Journal --> Domain
    Settings --> Domain
    App --> DB["CorePersistence (SQLiteData / GRDB 7)"]
    App --> Media["SaviaMedia (Silent ImageIO JPEG & Cache)"]
    App --> Sync["CoreSync (Cloudflare API & UndoReceiptClient)"]
    App --> Notif["CoreNotifications (ActionNotificationHandler)"]
    App --> DS["DesignSystem (Liquid Glass Tokens)"]
```

**Module Rules:**
- Keep `CoreDomain` free of UIKit, SwiftUI, and networking imports.
- Place every side effect behind a `@DependencyClient` struct (`apiClient`, `undoReceiptClient`, `databaseClient`, `mediaClient`, `flagClient`, `notificationClient`, `clock`).
- Prevent feature modules from importing sibling feature modules directly.
- Coordinate cross-feature routing inside `AppFeature`.
- Rename ~~`CoreMedia`~~ -> `SaviaMedia` to avoid a Swift 6.4 explicit-module cycle against Apple `CoreMedia.framework` imported by `SwiftUI`.

### 3.4 Consumer-Aligned Feature Modules and Clients

| Module / Client | Primary Responsibility |
| :--- | :--- |
| `RoomsFeedFeature` | Renders `My Plants`, First-Run Empty State, calm Today card, 1-tap drop button, and room cards |
| `AgentChatFeature` | Drives unified plant and room chat, quick chips, clean photo bubbles, photo comparisons, and `QuietChangePopover` |
| `QuickCareSheetFeature` | Presents the composer `+` sheet (`Take photo`, `Photo library`, `Log watering`, `Soil check`, `Other care`) |
| `CameraOnboardingFeature` | Runs single and batch (`Save & add another`) camera capture, silent compression, and blurry-photo retake prompts |
| `RoomJournalFeature` | Displays room photo, light caption, plant tiles, `What Savia remembers`, `Recent Care`, `Upcoming`, and chat CTA |
| `SettingsFeature` | Renders clean consumer Settings (`Account`, `Language`, `Reminders`, `Quiet Hours`, `Units`, `Export`, `Delete`) |
| `LanguagePickerFeature` | Presents a native searchable iOS 26 Liquid Glass language sheet scaling to 30+ languages |
| `UndoReceiptClient` | Calls `POST /v1/tools/:auditId/undo` silently when the user taps `Remove entry` in `QuietChangePopover` |
| `ActionNotificationHandler` | Executes grouped morning notification actions via `POST /v1/actions/log` or queues them offline in SQLite |

```swift
@Reducer
struct AppFeature {
    @ObservableState
    struct State: Equatable {
        var selectedTab: Tab = .plants
        @Shared(.appStorage("app_language", store: .appGroup)) var language: AppLanguage = .en
        @Shared(.appStorage("measurement_unit", store: .appGroup)) var unit: MeasurementUnit = .metric
        var flags: FeatureFlagSet = .localDefaults
        var roomsFeed = RoomsFeedFeature.State()
        var agentChat = AgentChatFeature.State()
        var settings = SettingsFeature.State()
        @Presents var cameraOnboarding: CameraOnboardingFeature.State?
        @Presents var roomJournal: RoomJournalFeature.State?
    }

    enum Action {
        case task
        case tabSelected(Tab)
        case flagsLoaded(FeatureFlagSet)
        case cameraOrbTapped
        case roomsFeed(RoomsFeedFeature.Action)
        case agentChat(AgentChatFeature.Action)
        case settings(SettingsFeature.Action)
        case cameraOnboarding(PresentationAction<CameraOnboardingFeature.Action>)
        case roomJournal(PresentationAction<RoomJournalFeature.Action>)
    }

    @Dependency(\.flagClient) var flagClient
    @Dependency(\.undoReceiptClient) var undoReceiptClient
    @Dependency(\.continuousClock) var clock
}
```

## 4. Curated Swift Package Dependencies

Use only actively maintained, Swift 6 compatible packages with clear roles:

| Package | Repository | Version | Role in Savia | Selection Rationale |
| :--- | :--- | :--- | :--- | :--- |
| TCA | `pointfreeco/swift-composable-architecture` | `1.25+` | Redux state, reducers, navigation, `TestStore` | Native Swift 6 concurrency and deterministic reducer testing |
| Swift Dependencies | `pointfreeco/swift-dependencies` | `1.17+` | Compile-time DI for all side-effect clients | Integrates directly with TCA, previews, and tests |
| SQLiteData | `pointfreeco/sqlite-data` | `1.13+` | Reactive `@Table` / `@FetchAll` SQLite layer | Type-safe SQLite without SwiftData migration bugs |
| GRDB.swift | `groue/GRDB.swift` | `7.x` | SQLite WAL storage engine and raw queries | Fast indexed queries across 12 mirrored tables and App Groups |
| Swift Sharing | `pointfreeco/swift-sharing` | `2.3+` | Shared reactive state (`@Shared`) across targets | Syncs language and measurement units to WidgetKit |
| Nuke (`NukeUI`) | `kean/Nuke` | `13.x (Xcode 26) / 14.x (Xcode 27+)` | Async image pipeline, memory and disk LRU cache | Keeps 60–120 fps scrolling across 1,000+ thumbnails |
| Valet | `square/Valet` | `5.x` | Secure iOS Keychain storage | Protects access JWTs and refresh tokens safely |
| Swift Clocks | `pointfreeco/swift-clocks` | `1.x` | Controllable `TestClock` and `ImmediateClock` | Tests polling backoff and timers with zero real wait |
| SnapshotTesting | `pointfreeco/swift-snapshot-testing` | `1.17+` | UI layout regression tests (test target only) | Verifies EN/PL string expansion and Liquid Glass cards |

**Native Apple Frameworks Used Directly:**
- `SwiftUI`, `WidgetKit`, `AppIntents` (UI and one-tap Home/Lock Screen widgets)
- `AuthenticationServices` (Sign in with Apple)
- `StoreKit` (StoreKit 2 In-App Purchase when `ai_paywall_enabled = true`)
- `UserNotifications` (local morning check-in alerts and Direct APNs registration)
- `ImageIO`, `PhotosUI`, `AVFoundation` (silent low-memory JPEG compression and camera capture)

## 5. Local Persistence Mirror (12 Canonical Tables)

`CorePersistence` mirrors the 12 canonical D1 tables defined in [03-cloud-backend.md](./03-cloud-backend.md) inside a local GRDB 7 SQLite WAL database:

1. `users` (represented by `UserRecord`, including `preferred_language`, `measurement_unit`, `reminder_time`, `quiet_hours_start`, `quiet_hours_end`, `timezone`)
2. `rooms`
3. `plants`
4. `photos`
5. `care_actions`
6. `ai_threads`
7. `ai_messages`
8. `ai_runs`
9. `proactive_jobs`
10. `tool_audit_log`
11. `device_push_tokens`
12. `deletion_jobs`

**Persistence and Offline Rules:**
- Store every timestamp column as `INTEGER` Unix epoch milliseconds in UTC to match D1 verbatim.
- Read cached rooms, care journals, and chat threads directly from local SQLite for instant offline browsing.
- Queue offline care taps and photo uploads in SQLite with a calm caption (`"Saved offline · Syncs when back online"`).
- Flush queued changes via `POST /v1/sync/push` automatically when connectivity returns.
- Run daily local SQLite backups (`VACUUM INTO`) inside the app container, keeping the latest seven snapshots.
- Export JSON and RFC 4180 CSV directly from local SQLite via `Export Plant Journal` in `SettingsFeature`.

## 6. Silent On-Device Photo Compression Pipeline (JPEG-Only)

On-device compression runs 100% silently in ~~`CoreMedia`~~ -> `SaviaMedia`. Never display file sizes, byte counts, or metadata stripping badges in consumer screens.

### 6.1 Derivative Targets and Byte Budgets

| Derivative | Max Long Edge | Format | Initial Quality | Target Size | Hard Ceiling |
| :--- | :--- | :--- | :--- | :--- | :--- |
| Full Photo | `1600 px` | JPEG (`image/jpeg`) | `0.78` | `120–250 KB` | `350 KB` |
| Thumbnail | `360 px` | JPEG (`image/jpeg`) | `0.68` | `20–35 KB` | `50 KB` |

### 6.2 Low-Memory `ImageIO` Procedure

1. Open captured bytes with `CGImageSourceCreateWithData` without decoding a full 48 MP `UIImage`.
2. Downsample directly to `1600 px` and `360 px` using `CGImageSourceCreateThumbnailAtIndex` with `kCGImageSourceCreateThumbnailWithTransform = true`.
3. Bake orientation into pixel coordinates (`orientation = .up`).
4. Convert pixel data to the standard `sRGB` color space.
5. Strip all privacy metadata keys: remove `{GPS}`, `{ExifAux}`, `{MakerApple}`, camera serial numbers, and user comments.
6. Encode both derivatives as `image/jpeg` via `CGImageDestination` for full vision provider compatibility.
7. Reduce quality by `0.08` per pass when output exceeds `350 KB` (full) or `50 KB` (thumb).
8. Enforce a minimum quality floor of `0.50`.
9. Compute the `SHA-256` hash of the full JPEG to skip duplicate uploads.

### 6.3 Caching and Silent Ingestion Upload

- Save both JPEGs inside the App Group `Library/Application Support/SaviaMedia/` folder so WidgetKit loads thumbnails locally.
- Register both files in Nuke's disk cache immediately for zero-flicker chat and journal display.
- Upload the pair to `POST /v1/photos/ingest` with a unique `Idempotency-Key` so backend storage and captioning finish silently.

## 7. Calm Grouped Notifications (Local + Direct APNs)

### 7.1 Transport Comparison

| Option | Infra Cost | Offline Support | Interactive Actions | Privacy and Binary Impact |
| :--- | :--- | :--- | :--- | :--- |
| Local `UNUserNotificationCenter` | `$0` | 100% offline | Native (`Watered`, `Still damp`, `Open`) | Zero third-party SDKs |
| Direct APNs from Cloudflare Workers | `$0` (Workers Free) | Requires network | Native | Zero third-party SDKs (Apple `.p8` ES256 JWT) |
| Third-party push SDKs | Varies | Requires network | Native | **Banned:** adds binary bloat and tracking disclosures |

### 7.2 Grouped Delivery Plan

- **Local Fallback (`UNUserNotificationCenter`):** Mirror upcoming `proactive_jobs` into rolling seven-day local morning check-ins so alerts fire offline.
- **Direct APNs Push:** Register device tokens via `POST /v1/devices/push-token` (stored in `device_push_tokens`).
- Deliver at most one grouped morning notification per room to keep notifications calm.
- Honor `users.reminder_time`, `users.quiet_hours_start`, `users.quiet_hours_end`, and `users.timezone` strictly.
- Handle notification taps (`WATER_DONE`, `SOIL_DAMP`, `OPEN_CHAT`) inside `ActionNotificationHandler` via `POST /v1/actions/log` or offline SQLite queue.

## 8. UI Copy Hygiene, Localization, and Accessibility

### 8.1 Zero-Jargon Enforcement in `Localizable.xcstrings`

- Store every user-facing string in Xcode String Catalogs (`Localizable.xcstrings`) across each Swift package (`Bundle.module`).
- Ban model, tool, and backend names (`gemini`, `hydrogen`, `gpt`, `cron`, `Zod`, `KV`, `StoreKit`, `EXIF`, `KB`) from UI copy.
- Ban internal UI terms (`alt-text`, `zero replay`, `tool receipt`, `dossier`, `siblings`, `clinical memory`, `subagent`, raw IDs) from `.xcstrings` files.
- Run an automated CI copy lint over `Localizable.xcstrings` and all SwiftUI views to block jargon leaks before merge.
- Keep developer or owner inspection panels compiled strictly inside `#if DEBUG` blocks, never reachable in Release Settings.

### 8.2 Scalable Language Picker Sheet and Units

Savia defaults to English (`EN`), ships Polish (`PL`) at launch, and scales to 30 or more languages through `LanguagePickerFeature`.

1. Store `AppLanguage` in `@Shared(.appStorage("app_language", store: .appGroup))`.
2. Store `MeasurementUnit` (`metric` or `imperial`) in `@Shared(.appStorage("measurement_unit", store: .appGroup))`.
3. Open `LanguagePickerFeature` as a native iOS 26 Liquid Glass sheet with a `.searchable` field from `Settings -> Language`.
4. Never build a segmented `[EN | PL]` toggle for language selection.
5. Inject `.environment(\.locale, Locale(identifier: store.language.rawValue))` on the root `AppView` for instant switching.
6. Define all four Polish plural forms (`one`, `few`, `many`, `other`) for counts and water volumes.
7. Verify Polish count strings (`1 roślina`, `2 rośliny`, `5 roślin`) in SnapshotTesting.
8. Format water amounts (`ml` vs `fl oz`) and pot sizes (`cm` vs `in`) using `MeasurementUnit` helpers.
9. Reload WidgetKit timelines (`WidgetCenter.shared.reloadAllTimelines()`) after any language or unit change.
10. Reschedule local notifications immediately in the active language and measurement unit.
11. Send `Accept-Language` on every API request.
12. Sync language and unit updates via `PATCH /v1/me/preferences`.
