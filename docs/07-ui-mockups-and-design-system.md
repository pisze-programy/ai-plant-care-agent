# Savia — UI Mockups and Design System

## 1. Purpose and Brand Identity

This document defines the consumer visual design system for **Savia**.
Every SwiftUI screen and HTML mockup applies these tokens and human copy rules.

- **App Name:** Savia
- **App Store Title (EN / PL):** `Savia — AI Plant Care Agent` / `Savia — Agent AI do Roślin`
- **Tagline (EN):** `Show your plants. Your AI botanist handles the rest.`
- **Tagline (PL):** `Pokaż rośliny. Twój botanik AI zajmie się resztą.`
- **Visual Direction:** Clean White iOS 26 Liquid Glass on warm ceramic paper with calm botanical tones.
- **Navigation Chrome:** Split floating Liquid Glass bar with 3 tabs (`Plants`, `Chat`, `Settings`) beside a circular Camera button.
- **Consumer Experience:** Warm, effortless daily plant care with zero manual plant forms and zero technical jargon.

---

## 2. Color Tokens

Apply only the tokens in this table.
Do not invent custom colors inside feature views.

| Token Name | Hex / Value | Role |
| :--- | :--- | :--- |
| `canvas.ceramic` | `#F8F7F4` | Primary screen background on all root views. |
| `surface.card` | `#FFFFFF` | Elevated content cards, chat bubbles, and grouped settings lists. |
| `surface.recessed` | `#F2EFE9` | Secondary pills, search tracks, and recessed buttons. |
| `surface.warmTint` | `#F6F2EC` | Inset hero container inside the Today card and care plan box. |
| `border.divider` | `#E6E2DA` | Hairline separators between list rows and sections. |
| `glass.chrome` | `rgba(255, 255, 255, 0.72)` | Floating tab bar, headers, composer bar, and modal sheets. |
| `glass.clearOverlay` | `rgba(255, 255, 255, 0.62)` | Translucent labels over sunlit room photos. |
| `glass.specular` | `rgba(255, 255, 255, 0.85)` | Top specular highlight border on glass chrome. |
| `glass.hairline` | `rgba(28, 27, 25, 0.08)` | Outer hairline rim around floating glass elements. |
| `ink.primary` | `#1C1B19` | Headlines, plant names, chat text, and primary labels. |
| `ink.secondary` | `#5E5A53` | Subtitles, care dates, quiet notes, and inactive tabs. |
| `ink.tertiary` | ~~`#8A857C`~~ `#736E66` | Captions, dates, and footer links meeting WCAG AA contrast. |
| `ochre.text` | `#8F6115` | WCAG AA text color for recovering plant status labels. |
| `terracotta.text` | `#A94A33` | WCAG AA text color for destructive actions and error alerts. |
| `sage.text` | `#325E44` | WCAG AA text color for confidence labels and inline links. |
| `water.primary` | `#2568B0` | Primary watering buttons, active water chips, and inline links. |
| `water.pressed` | `#1E5693` | Pressed state for primary cobalt controls. |
| `water.tint` | `#EAF2FB` | Soft fill for quick water buttons and damp-soil chips. |
| `sage.primary` | `#3F7354` | Camera button, completed steps, healthy badges, and active checkmarks. |
| `sage.tint` | `#EBF4EE` | Soft fill for happy badges, logged whispers, and room memory cards. |
| `terracotta.primary` | `#C2593F` | Check-soil prompts and account deletion text. |
| `terracotta.tint` | `#FBECE8` | Soft fill for check-soil pills and delete icon badges. |
| `ochre.primary` | `#B87D23` | Sunlight captions, unit icons, and upcoming photo-check tags. |
| `ochre.tint` | `#FDF5E6` | Soft fill for upcoming check badges and unit icon containers. |

### 2.1 Contrast and Accessibility Rules

- Maintain a minimum 4.5:1 contrast ratio for all body copy and pill text.
- Maintain a minimum 3:1 contrast ratio for display titles and interactive icons.
- Detect `accessibilityReduceTransparency` in SwiftUI.
- Replace translucent glass fills with opaque `#FFFFFF` and a `1 pt` `#E6E2DA` border when Reduce Transparency is active.

---

## 3. Typography Scale

Pair Apple `New York` serif headings with `SF Pro` body text.
Enable tabular numerals (`.monospacedDigit()`) for watering amounts (`500 ml`), day counts, dates, and reminder times.

| Style Role | Font Family | Size / Weight | Line Height | Usage |
| :--- | :--- | :--- | :--- | :--- |
| `display.pageTitle` | New York (`ui-serif`) | `32 pt` / Semibold | `1.06` | Root screen titles (`My Plants`, `Settings`). |
| `display.speciesTitle` | New York (`ui-serif`) | `27 pt` / Semibold | `1.10` | Identified plant name in Camera Add sheet. |
| `display.sheetTitle` | New York (`ui-serif`) | `21–23 pt` / Semibold | `1.15` | Language Picker sheet and Room Journal headers. |
| `display.cardTitle` | New York (`ui-serif`) | `16–19 pt` / Semibold | `1.22` | Today summary title, diagnosis heading, and plant row names. |
| `ui.sectionHead` | SF Pro (`-apple-system`) | `13–14.5 pt` / Bold | `1.25` | Room titles, Recent Care, and Upcoming headings. |
| `ui.body` | SF Pro (`-apple-system`) | `13.5–14.5 pt` / Regular | `1.42` | Chat messages, care steps, and room memories. |
| `ui.button` | SF Pro (`-apple-system`) | `12.5–15 pt` / Semibold | `1.20` | Primary pills, quick reply chips, and step buttons. |
| `ui.caption` | SF Pro (`-apple-system`) | `11–12.5 pt` / Medium | `1.35` | Timestamps, logged whispers, and helper notes. |
| `ui.pill` | SF Pro (`-apple-system`) | `10–11.5 pt` / Semibold | `1.25` | Status badges, upcoming dates, and tab labels. |

### 3.1 Dynamic Type Rules

- Scale every SwiftUI font with Apple Dynamic Type text styles.
- Wrap plant names, chat text, and care steps cleanly at accessibility sizes.
- Flow chat quick chips onto additional lines when text size grows.

---

## 4. Spacing, Elevation, and Radius Grid

Use a `4 pt` base spacing grid across every screen and component.

| Token | Value | Application |
| :--- | :--- | :--- |
| `space.xs` | `4 pt` | Tight label gaps and inline icon spacing. |
| `space.sm` | `8 pt` | Gap between chips, plant tiles, and list items. |
| `space.md` | `12 pt` | Gap between cards and internal list padding. |
| `space.lg` | `16 pt` | Standard card padding and compact screen margins. |
| `space.xl` | `18–20 pt` | Horizontal safe margin on root screens and bottom sheets. |
| `radius.sm` | `10–14 pt` | Plant thumbnails, photo comparison tiles, and icon badges. |
| `radius.md` | `16–18 pt` | Care plan callouts, memory cards, and timeline containers. |
| `radius.lg` | `20–24 pt` | Primary white cards, room lists, and chat bubbles. |
| `radius.xl` | `26–34 pt` | Today summary card, floating chrome, and modal sheets. |
| `radius.pill` | `9999 pt` | Split tab bar, Camera orb, composer bar, and chips. |

### 4.1 Elevation and Safe Area Rules

- Apply soft warm shadows (`0 4px 18px rgba(28, 27, 25, 0.05)`) to standard white cards.
- Apply deeper warm shadows (`0 12px 32px rgba(28, 27, 25, 0.08)`) to floating glass chrome and hero cards.
- Reserve `102 pt` of bottom scroll inset on screens with the split Liquid Glass bar.
- Reserve `84 pt` of bottom scroll inset on chat and journal screens with floating composers or bottom buttons.

---

## 5. iOS 26 Liquid Glass Surface Rules

Apply native iOS 26 Liquid Glass APIs to floating navigation chrome, composers, and modal sheets.
Keep primary reading cards opaque white so botanical photos and care notes remain crisp.

| Element Type | Surface Treatment | SwiftUI API |
| :--- | :--- | :--- |
| Split 3-tab bar + Camera orb | Liquid Glass chrome (`blur 24pt`, `saturate 180%`) | `GlassEffectContainer` + `.glassEffect(.regular)` |
| Floating chat composer (`+`, input, Send) | Liquid Glass capsule with specular top edge | `.glassEffect(.regular, in: .capsule)` |
| Top navigation circles and headers | Liquid Glass capsule with outer hairline rim | `.glassEffect(.regular, in: .capsule)` |
| Camera Add and Language Picker sheets | Translucent Liquid Glass sheet at medium/large detents | `.presentationDetents([.medium, .large])` + `.glassEffect` |
| Room light tag over wide photo | Clear translucent overlay (`0.62` white fill) | `.glassEffect(.clear, in: .capsule)` |
| Content cards, chat bubbles, and lists | Opaque `#FFFFFF` with subtle hairline border | `.background(Color.white)` (no glass blur) |

- Group the floating 3-tab pill and circular Camera button inside one `GlassEffectContainer`.
- Assign unique `.glassEffectID` identifiers to morphing transitions between `My Plants` and Camera Add.

---

## 6. Consumer UX and Zero-Jargon Rules

Keep all backend automation invisible to the user.
Write every screen label, button, notification, and chat reply in warm everyday language.

### 6.1 Visual and Copy Guardrails

1. Do not use neon colors, dark gradients, or glowing borders.
2. Do not stack custom `UIBlurEffect` views over native Liquid Glass.
3. Do not place decorative AI sparkle icons anywhere in the interface.
4. Do not add manual Add Plant or Edit Plant text forms.
5. Do not display internal model names, backend service names, database identifiers, or developer toggles in consumer views.
6. Do not display file sizes, image metadata captions, or developer receipt boxes in chat or camera views.
7. Do not use a segmented control for language selection; present the scalable native Language Picker Sheet instead.
8. Compile any internal owner diagnostics strictly inside `#if DEBUG` builds.

### 6.2 Approved Warm Human Vocabulary (EN / PL)

| UI Surface | English (`en`) | Polish (`pl`) |
| :--- | :--- | :--- |
| Home header | `My Plants` | `Moje rośliny` |
| Bottom tabs | `Plants`, `Chat`, `Settings` | `Rośliny`, `Czat`, `Ustawienia` |
| Room care view | `Living Room` (`Journal`) | `Salon` (`Dziennik`) |
| Room memory card | `What Savia remembers` | `Co Savia pamięta` |
| Quiet inline link | `Reminder set · Dec 19 · Change` | `Przypomnienie: 19 gru · Zmień` |
| Camera save primary | `Save to Living Room` | `Zapisz w Salonie` |
| Batch camera button | `Save & add another` | `Zapisz i dodaj kolejną` |
| Low-confidence link | `Not this plant?` | `To inna roślina?` |
| Plant help comparison | `Your Ficus · Nov 28 → Today` | `Twój Fikus · 28 lis → Dziś` |
| Journal bottom CTA | `Ask Savia to update anything` | `Poproś Savię o zmianę` |
| Settings language row | `Language → English` | `Język → Polski` |
| Settings sheet title | `App Language` | `Język aplikacji` |

---

## 7. Scalable Language Picker and EN / PL Layout Rules

Savia opens in English (`en`) by default.
Users tap `Language` in Settings to open the searchable native iOS 26 Liquid Glass Language Picker Sheet.
This sheet scales cleanly from two languages (`English`, `Polski`) to thirty or more languages without redesigning Settings.

### 7.1 Polish Layout Expansion Rules

Polish interface copy averages 20% longer than English copy.
Screen `08-polish-chat.png` verifies warm natural Polish phrasing with zero text clipping.

- Allow `0.9` minimum scale factor on primary action buttons such as `Zapisz i dodaj kolejną`.
- Wrap chat quick chips (`Podlano 500 ml`, `Ziemia wilgotna`, `Zdjęcie`) cleanly inside a multi-line `FlowLayout`.
- Define all four Polish CLDR plural forms (`one`, `few`, `many`, `other`) inside `Localizable.xcstrings`.
- Use exact Polish forms for days: `1 dzień`, `2 dni`, `5 dni`, and `1,5 dnia`.
- Use exact Polish forms for plants: `1 roślina`, `2 rośliny`, `5 roślin`, and `0 roślin`.
- Format `Metric (ml, cm)` and `Imperial (oz, in)` amounts through locale-aware Swift `Measurement` formatters.
- Verify every SwiftUI screen in Polish snapshot tests before merging UI changes.

---

## 8. Screen-to-Mockup Reference Map

Store all HTML mockup sources in `docs/mockups/html/`.
Store all rendered 2x Retina PNG images in `docs/mockups/images/`.

| ID | Screen Name | HTML Source | Rendered PNG | Resolution (2x) |
| :--- | :--- | :--- | :--- | :--- |
| `00` | All Screens Overview Gallery (4×2) | [00-all-screens-overview.html](mockups/html/00-all-screens-overview.html) | [00-all-screens-overview.png](mockups/images/00-all-screens-overview.png) | `2880 × 2560 px` |
| `01` | My Plants Home | [01-home-rooms.html](mockups/html/01-home-rooms.html) | [01-home-rooms.png](mockups/images/01-home-rooms.png) | `786 × 1704 px` |
| `02` | Monstera Care Chat (EN) | [02-chat-care.html](mockups/html/02-chat-care.html) | [02-chat-care.png](mockups/images/02-chat-care.png) | `786 × 1704 px` |
| `03` | Camera Add Plant | [03-camera-add-plant.html](mockups/html/03-camera-add-plant.html) | [03-camera-add-plant.png](mockups/images/03-camera-add-plant.png) | `786 × 1704 px` |
| `04` | Plant Help and Photo Comparison | [04-plant-help.html](mockups/html/04-plant-help.html) | [04-plant-help.png](mockups/images/04-plant-help.png) | `786 × 1704 px` |
| `05` | Living Room Care Journal | [05-room-journal.html](mockups/html/05-room-journal.html) | [05-room-journal.png](mockups/images/05-room-journal.png) | `786 × 1704 px` |
| `06` | Consumer Settings | [06-settings.html](mockups/html/06-settings.html) | [06-settings.png](mockups/images/06-settings.png) | `786 × 1704 px` |
| `07` | Language Picker Sheet | [07-language-sheet.html](mockups/html/07-language-sheet.html) | [07-language-sheet.png](mockups/images/07-language-sheet.png) | `786 × 1704 px` |
| `08` | Monstera Care Chat (PL) | [08-polish-chat.html](mockups/html/08-polish-chat.html) | [08-polish-chat.png](mockups/images/08-polish-chat.png) | `786 × 1704 px` |

### 8.1 Shared Mockup Assets and Reproducible Rendering

- Shared design tokens: [tokens.css](mockups/html/shared/tokens.css)
- Shared iPhone 16 Pro Liquid Glass chrome: [ios-chrome.css](mockups/html/shared/ios-chrome.css)
- Deterministic inline botanical SVG art: [botanical-art.js](mockups/html/shared/botanical-art.js)
- Automated headless Chrome renderer: [render.mjs](mockups/html/render.mjs)

Run this command from the repository root to regenerate all 9 PNG files:

```bash
node docs/mockups/html/render.mjs
```

---

## 9. Screen Implementation Notes

### 9.1 My Plants Home (`01`)

- Display the date kicker, New York `My Plants` title, and subtle `Savia` badge at top.
- Show the warm Today summary card with mascot, 1-tap water drop button, and quick check prompt.
- Group photo-forward plant rows under each room (`Living Room · 3`, `Bedroom · 1`) with calm statuses.
- Float the 3-tab Liquid Glass capsule (`Plants`, `Chat`, `Settings`) beside the circular Camera button.

### 9.2 Monstera Care Chat (`02` and `08`)

- Display the plant photo, name, room subtitle, and Care Journal shortcut inside the top Liquid Glass bar.
- Present morning reminders as natural chat bubbles with quick chips (`Watered 500 ml`, `Still damp`, `Send photo`).
- Render logged care events as quiet single-line whisper pills (`Watered 500 ml · Today, 9:14 AM`).
- Render user photo messages cleanly with zero technical captions underneath.
- Attach a subtle inline note (`Reminder set · Dec 19 · Change`) below Savia replies for easy adjustments.
- Pin the minimal Liquid Glass composer (`+`, text input, Send) above the Home Indicator.

### 9.3 Camera Add Plant (`03`)

- Show the full-bleed plant photo with clean framing guides, `Close`, and `Retake` Liquid Glass controls.
- Present the plant common name, botanical name, selectable `Where does it live?` chips, and plain care summary.
- Provide `Save to Living Room`, `Save & add another` for multi-plant walks, and `Not this plant?`.

### 9.4 Plant Help (`04`)

- Show the side-by-side comparison card (`Your Ficus · Nov 28 → Today`) with one plain visual observation.
- Display the diagnosis heading, reassuring room status note, and three tap-off care steps.
- Place a subtle `Care notes verified with RHS` line at the bottom of the diagnosis card.

### 9.5 Living Room Care Journal (`05`)

- Show the room wide photo with a clean `Bright indirect light` translucent overlay.
- Display the 3-plant horizontal grid, `What Savia remembers` card, `Recent Care` timeline, and `Upcoming` list.
- Pin `Ask Savia to update anything` at the bottom instead of manual edit buttons.

### 9.6 Settings and Language Picker Sheet (`06` and `07`)

- Organize Settings into `Account`, `Preferences` (`Language`, `Reminders`, `Quiet Hours`, `Measurement Units`), and `Your Data`.
- Show `Export Plant Journal`, `Delete Account & Data`, and the minimal `Savia 1.0 · Privacy · Terms` footer.
- Open the translucent Liquid Glass `App Language` sheet with a search field and checkmark selection when tapping `Language`.

---

## 10. iOS 26 Editorial Refinements

This section records final SwiftUI refinements verified against iOS 26.5 Simulator builds.

- Replace all procedural SwiftUI `Canvas` plant illustrations with 14 bundled editorial photographs in `SaviaPhoto`.
- Apply `tightCrop: true` on plant thumbnails of `56 pt` or smaller so leaves fill the frame.
- Split Home alerts into a water-due card and a separate `Keeping an eye on` card for recovering plants.
- Show each plant once on Home and add an inline `shown above` note inside its room card.
- Omit `Everything else is happy.` when the `Keeping an eye on` card appears below the water card.
- Add a push-navigated full-bleed Plant Detail view with a three-column facts row and a Swift Charts Rhythm graph.
- Annotate each Rhythm bar with tabular day labels and highlight the latest watering interval in Cobalt (`#2568B0`).
- Use `ochre.text` (`#8F6115`), `terracotta.text` (`#A94A33`), `sage.text` (`#325E44`), and `ink.tertiary` (`#736E66`) for WCAG AA legibility.
- Render Savia chat replies uncarded on `#F8F7F4` and suppress redundant post-watering or photo chips.
- Present `Export Care Journal` and `Delete All Data` (when signed out) inside native inset-grouped Settings.
