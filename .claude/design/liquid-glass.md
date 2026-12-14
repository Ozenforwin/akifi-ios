# Akifi 1.6 — Liquid Glass design rules

Source of truth for the 1.6.0 redesign. Every screen follows this file; if a
case is not covered, follow Apple's Human Interface Guidelines (iOS 26,
"Adopting Liquid Glass") and add the decision here.

Deployment target stays **iOS 18.0**. Liquid Glass exists only on **iOS 26+**,
so every glass-only API sits behind `if #available(iOS 26.0, *)` with a
classic system fallback (materials / bordered styles). Prefer the shared
helpers in `AkifiIOS/DesignSystem/Glass.swift` over sprinkling availability
checks in screens.

## 1. Principles (HIG)

1. **Two layers.** Liquid Glass is the *navigation and controls* layer that
   floats above content: tab bar, navigation/tool bars, floating buttons,
   menus, sheets, popovers, segmented controls. **Content is not glass**:
   lists, cards, charts, rows stay on standard system backgrounds.
   Never put glass on glass (no glass card inside a glass sheet).
2. **Let the system do it.** Standard `TabView`, `NavigationStack`,
   `.toolbar`, `.sheet`, `Menu`, `Picker`, `.searchable` adopt Liquid Glass
   automatically when built with the iOS 26 SDK. Remove anything that fights
   it: custom bar backgrounds, `UINavigationBarAppearance` overrides,
   `.toolbarBackground(...)`, `.presentationBackground(...)`, opaque custom tab
   bars, hand-made blur/shadow chrome.
3. **Content first.** Content scrolls *under* the glass bars (no opaque
   spacers, no fake headers). Use `.scrollEdgeEffectStyle(.soft, for: .top)`
   only where legibility needs it.
4. **Clarity over decoration.** Fewer gradients, shadows and borders. One
   accent colour. Colour carries meaning (income/expense/warning), not
   decoration.
5. **Accessibility.** Dynamic Type everywhere (text styles, not fixed point
   sizes), 44×44 pt hit targets, VoiceOver labels on icon-only buttons,
   respect Reduce Transparency / Increase Contrast / Reduce Motion (system
   glass already does; custom effects must too).

## 2. API cheat-sheet (iOS 26)

| Need | API |
|---|---|
| Glass on a custom control | `.glassEffect(.regular, in: .capsule)` · shapes: `.circle`, `.capsule`, `.rect(cornerRadius:)` |
| Tinted / tappable glass | `.glassEffect(.regular.tint(.accent).interactive(), in: .circle)` |
| Several glass elements that blend/morph | `GlassEffectContainer(spacing: 16) { … }` + `.glassEffectID(id, in: ns)` |
| Glass buttons | `.buttonStyle(.glass)` (secondary) · `.buttonStyle(.glassProminent)` (primary) |
| Tab bar minimises on scroll | `.tabBarMinimizeBehavior(.onScrollDown)` on `TabView` |
| Separate trailing tab (like Search) | `Tab(value:role: .search) { … } label: { … }` |
| Toolbar grouping | `ToolbarSpacer(.fixed)` / `ToolbarSpacer(.flexible)` between items |
| Item without shared glass capsule | `.sharedBackgroundVisibility(.hidden)` on `ToolbarItem` |
| Search in bottom toolbar | `.searchable(...)` (+ `.searchToolbarBehavior(.minimize)`) |
| Edge fade under bars | `.scrollEdgeEffectStyle(.soft, for: .top)` |
| Shapes concentric with the container | `ConcentricRectangle()` / `.containerShape(...)` |

Fallback mapping (iOS 18–25), provided by `Glass.swift`:
- `.glassEffect` → `.background(.regularMaterial, in: shape)`
- `.glassProminent` → `.borderedProminent`, `.glass` → `.bordered`
- `GlassEffectContainer` → plain `HStack/VStack`

## 3. Components

### Tab bar (decided with Vladimir)
- System `TabView` with the `Tab` API: **Главная · Операции · Аналитика ·
  Бюджеты**; **Ассистент** is a separate trailing round glass button via
  `Tab(value: .assistant, role: .search)` with `sparkles`.
- `.tabBarMinimizeBehavior(.onScrollDown)` on iOS 26.
- No custom tab bar, no centre bump button, no gradients in the bar.
- Tab icons: SF Symbols, outline in the label (`house`, `arrow.left.arrow.right`,
  `chart.bar`, `wallet.bifold`); the system fills the selected one.

### Add button («+»)
- One floating round glass button above the tab bar, trailing side
  (`.glassEffect(.regular.tint(.accent).interactive(), in: .circle)`, white
  `plus` symbol, 56 pt), opening the existing quick-add menu (expense, income,
  transfer, receipt; later debt actions). Hidden while the keyboard is up and
  on the Assistant tab.
- Morph into the menu with `GlassEffectContainer` + `glassEffectID` where it
  stays simple; otherwise a standard `Menu`.

### Navigation and toolbars
- `NavigationStack` per tab, large titles on tab roots, inline on pushed
  screens. Title = screen name (no custom header views pretending to be bars).
- Top-trailing actions as `ToolbarItem`s with SF Symbols (profile/settings,
  filter, share). Group related actions; separate unrelated ones with
  `ToolbarSpacer(.fixed)`.
- Delete the global `UINavigationBarAppearance` in `AkifiApp`.

### Sheets and forms
- `.sheet` with `.presentationDetents` where content is short
  (`.medium`, `.large`); no `.presentationBackground`, no custom drag
  indicators. Toolbar `Cancel`/`Done` (`.confirmationAction` /
  `.cancellationAction`, the confirm one may use `.glassProminent` look via the
  system default).
- Forms: `Form`/`List` with `.insetGrouped` look; no custom card stacks inside
  sheets.

### Content: cards, lists, charts
- Cards stay **content**: `Color(.secondarySystemGroupedBackground)` on
  `Color(.systemGroupedBackground)`, continuous corners **20 pt** (small rows
  12 pt), **no shadows**, no borders. Use `CardStyle` from the design system.
- Prefer `List` for row collections (swipe actions, accessibility) over
  hand-made stacks.
- Amount typography: `.title`/`.largeTitle` with `.monospacedDigit()` and
  `.fontWeight(.semibold)`; secondary info `.secondary` foreground.
- Charts: Swift Charts with semantic colours; no glass.

### Buttons
- Primary call to action: `AkifiButtonStyle.primary` (= `.glassProminent` on
  26, `.borderedProminent` before), full width only in forms/empty states.
- Secondary: `.glass` / `.bordered`. Destructive: `role: .destructive`.
- Icon buttons: SF Symbol, `.buttonBorderShape(.circle)`, accessibility label.

### Menus, pickers, segmented controls
- System `Menu`, `Picker(.segmented)`, `Picker(.menu)` — they are glass on 26.
  Replace hand-made segmented controls and pop-ups with them.

### Banners, toasts, overlays
- Floating transient UI (offline/data banners, toasts) = small glass capsule
  near the top (`.glassEffect(.regular, in: .capsule)`), not full-width
  opaque bars.
- Full-screen celebration overlays stay content (no glass), dimmed backdrop.

### Achievement badges (2026-12-07)
- Badges are illustration, so they are the one place with crafted
  gradients and a contact shadow. Everything is drawn in SwiftUI
  (`AchievementBadgeArt`); the mapping is pure and tested (`AchievementArt`).
- Shape = tier (bronze round medal, silver rounded hexagon, gold scalloped
  rosette, diamond faceted octagon), rim = tier metal, face = category
  colour, white SF Symbol per key (category fallback), a series shows its
  number («7», «1K», «25%»). Sparkle on gold and diamond only.
- Not earned: the same silhouette and glyph in system greys (no lock),
  progress as a thin bar with «3/7» under the name. Secret: «?».
- Badges sit free on the grouped background (no card per cell). No looping
  animation in the grid; the detail sheet tilts and shines once (none under
  Reduce Motion); Increase Contrast drops the gloss and darkens the edge.

## 4. Colour and type tokens
- Accent: `Color.accent` (#3B82F6) — also the app `AccentColor`.
- Semantic: `income` #10B981, `expense` #F43F5E, `transfer` = accent,
  `warning` #F59E0B, `budget` #8B5CF6. Keep; use only for meaning.
- Backgrounds: system grouped colours only (dark mode correct by default).
- Remove decorative gradients (AI gradient stays only on the Assistant's
  own screen header/avatar, not on navigation chrome).
- Type: text styles (`.largeTitle … .caption2`). No `.system(size:)` except
  for numbers that must not wrap — then still `relativeTo:` a text style.

## 5. Don'ts
- No glass on content cards, list rows, charts or backgrounds.
- No `.ultraThinMaterial` chrome imitating bars.
- No nested glass, no stacked shadows, no custom blur views.
- No availability-unchecked iOS 26 API (deployment target is 18).
- Don't change behaviour, data flow or analytics events while restyling.

## 6. Verification
- Build for iOS 18 deployment target (compiler enforces availability).
- Screenshot every touched screen on the **iOS 26.5** simulator in light and
  dark mode (`xcrun simctl io <id> screenshot`), plus Dynamic Type XL for the
  main tabs.
- Full XCTest suite and all lints stay green.
- Signed-in screens without signing in: the DEBUG-only harness
  (`AkifiIOS/Debug/UIHarness.swift`, compiled out of Release). Launch with
  `xcrun simctl launch <id> ru.akifi.app -AkifiUIHarness -spotlight_completed YES`
  (+ `-AkifiUIHarnessTab budgets`, `-AkifiUIHarnessBanners`,
  `-AkifiUIHarnessGallery` for every `Glass.swift` component). Drive taps and
  swipes with `idb ui tap|swipe --udid <id>`; the tab bar minimises only on a
  real drag, not on a programmatic scroll.

## 7. Decisions made while building the foundation (phase A)
- **Shell:** `MainTabView` = system `TabView` with `Tab(value:)` bound to
  `AppTab`; the system keeps every visited tab alive (state, scroll, nav
  stack). Tab bar tint = `Color.accent`. Journal is not in the bar (it had no
  entry point before 1.6 either); a stray `.journal` selection falls back to
  Home.
- **«+»:** tap opens the quick-add menu (income, expense, transfer, receipt —
  glass capsules morphing out of the button on 26); long press opens the
  category quick-add (wheel / grid / list per Settings), the pre-1.6 tap flow.
  It floats 12 pt above the measured top of the tab bar, trailing edge aligned
  with the bar (21 pt on 26, 16 pt before). *Superseded in phase B — see
  §8.*
- **Banners** (offline, data issue, auto-match undo) float 50 pt below the top
  safe-area edge — over the title, never over toolbar buttons. *Superseded
  — see §13.*
- **Home toolbar:** large title «Главная»; top-trailing currency switcher
  (`Menu`), fixed spacer, profile avatar without the shared glass plate
  (`sharedBackgroundVisibility(.hidden)`). Other tab roots keep their own
  toolbar items.
- **Spotlight:** anchors report frames through the environment (preferences
  don't cross `TabView` / toolbar hosting). The Assistant step is gone (no
  public API for a tab item's frame); any step whose target isn't on screen
  after 1.2 s is skipped. The tour never starts over the Assistant tab.

## 8. Decisions made while building quick entry (phase B)
- **«+»:** tap opens the quick-entry sheet (expense). Long press (and the
  VoiceOver action «Другие операции») opens the glass capsule menu: Доход,
  Расход (both quick entry), Перевод, Чек, Дал в долг, Взял в долг. The
  category wheel and its Settings row («Вид категорий») are retired: the
  sheet's category chips + «Все» cover category-first entry, and the full
  form is one tap away («Подробнее»).
- **Quick-entry sheet:** system `.sheet`, detents `[.medium, .large]`; with
  the keyboard up the system lifts it to the large height, which keeps
  «Сохранить» right above the keyboard. Toolbar: close (`xmark`, leading),
  `Picker(.segmented)` Расход/Доход as the principal item, «Подробнее»
  trailing — all system toolbar glass. The save button is `.akifiPrimary`
  in a bottom `safeAreaInset`, no background (the sheet is the glass).
- **Chips are content, not glass** (category, account, date, «Повторить»):
  `tertiarySystemFill` capsules, selected = accent fill with white text,
  44 pt tall. A row of glass buttons inside the glass sheet would be glass
  on glass. Account and date chips are `Menu`s (their popups are system
  glass). The mic is an icon button with `.akifiSecondary` + circle shape.
- **Toast** «Записано: … · Отменить» = `.akifiGlassBanner` in the top banner
  stack (same place as the other banners), 5 s (12 s with VoiceOver).

## 9. Decisions from device testing (Vladimir, 2026-11-28)
- **Account cards keep their colour.** The plain white card lost which
  account is which. Home's account cards use `.akifiCard(tint: accountColor)`:
  a light diagonal wash (10 % → 22 %) and a 0.5 pt hairline in the account's
  colour, no shadow, still content (not glass). Other cards stay neutral.
- **«Насыщенность» and «Текстура» (1.6.1, `accounts.card_tint` /
  `card_texture`, shared like the colour).** 0 / null = the wash above
  (`.akifiCard(tint:)` draws it unchanged); 100 = the card filled with a
  diagonal gradient of the colour, darkened just enough for white text at
  4.5 : 1 with the cover scrim's margin (`AccountCardLook`, unit-tested:
  a light amber becomes a gold card). In between the text is black where
  black reaches 4.5 : 1, else white, with a shadow where white falls short
  (a narrow middle band). On a coloured card income, expense and the star
  use the one ink — red / green on a red / green card would not read.
  Textures (dots, lines, waves, grid, grain, weave) are drawn in the ink at
  low opacity, hidden under Increase Contrast; an unknown key draws none.
  A cover photo replaces colour and texture. The account form shows a live
  preview of the card above the fields.
- **Sliders have no `step:`.** On iOS 26 a stepped `Slider` draws a tick per
  step (101 ticks read as a dotted line under «Затемнение», device
  2026-11-28); bindings round to whole values instead. The composite
  `Slider(…label:minimumValueLabel:maximumValueLabel:)` initializer crashed
  the type checker inside the form — the icons sit next to a plain slider.
- **Home's account cards: «Лента» or «Колода»** (Settings → «Карты счетов»,
  `AccountCardsStyle`, this device only; default «Лента»). Лента: one card,
  swiped; the leaving card shrinks and turns away like a page, the arriving
  one turns in, the swipe lands on a spring (`AccountCarouselMotion`).
  Колода: the next two cards peek out above the front one, each a 40 pt
  strip with icon, name and balance, a little narrower per step back
  (`AccountDeckLayout`); swipe the front card sideways to send it to the
  back, tap a strip to bring that card forward, «Все счета» fans every
  card out (76 pt each). Reduce Motion: plain slide / short ease, no turn.
- **«Новый счёт» card** (`AddAccountCard`): a glass card in the account
  card's proportions after the last account — the carousel's last page, the
  deck's last card — and Home's empty state. Glass because it is a control;
  a 1 pt outline in the text colour (glass alone vanishes over the light
  grouped background). In the deck the card behind shows through it.
  Clipped to its own shape: the glass's shadow spilled past it and the
  carousel's rectangular clip showed it as square corners (device).
  A short arc of accent light runs round the outline every 3.2 s
  (`RunningGlowBorder`, DesignSystem) — the one sanctioned animated
  gradient, asked for by Vladimir; none under Reduce Motion, none on a
  card peeking behind the deck's front card. At most 30 fps, paused while
  the card is off screen (scrolled away, another tab, app in background).
- **«Вид категорий» is back** (Settings, `CategoryLayout`, key
  `categoryLayout`): «Кольцо» / «Сетка» / «Список» in the full form's
  «Категория» and in the «Все» picker of quick entry. «Кольцо»: up to 8
  categories around a circle per page (swiped), the close button in the
  centre; they fly out from the centre one after another on a spring, and
  again on each page swiped to. In «Кольцо» the form always opens the
  picker; accessibility text sizes get the list.
- **Tour as lessons** (Settings → «Обучение», `TutorialView`): the 10
  spotlight steps are cut into 8 `TutorialLesson`s (Счета и карты, Первая
  запись, Подсказки, Долги, История, Аналитика, Бюджеты и подписки,
  Профиль); «Пройдено уроков N из M» on a card in the accent colour, «Пройти
  обучение заново», each lesson runs alone (Settings pops first, then the
  tour runs on Home's tabs). A lesson counts once its last step is passed.
  A new user gets the «Знакомство с Akifi» card (Показать / Позже) instead
  of a tour that starts by itself. The spotlight cut-out has a 3 pt accent
  ring.
- **No sign on zero.** An amount that shows as zero has no «-» / «+»
  (`CurrencyManager.signed`, `formatBalance`, `WidgetMoney.format`): a
  −0,13 ₽ balance on a rouble card is «0 ₽» — `initial_balance` is whole
  roubles, so «set the balance to 0» can leave kopecks.
- **Haptics go through `HapticManager`** (Settings → «Вибрация» switches
  them all off): selection for value changes (segments via
  `Binding.withHaptic()`, account swipe, colour / icon / texture, a detent
  every quarter of «Насыщенность»), light for small toggles, medium for
  deletes, success / error for saves.
- **Quick entry keeps the keyboard up.** The window-wide tap-to-hide-keyboard
  gesture skips UIKit controls, never delays touch-ups, and is suspended
  while quick entry is on screen (`KeyboardTapDismiss`). The type control
  (Расход · Доход · Перевод) is full-width content, not a toolbar item.
- **No wrapping chip rows above a bottom bar.** Chip rows scroll sideways;
  bottom call-to-action bars use `akifiSafeAreaBar` so content never shows
  through them.
- **Currency is chosen next to the amount** (quick entry chip, debt forms).

## 10. Decisions from the screen sweep — Transactions / Assistant / Auth
- **Search inside a tab:** `.searchable` + `.akifiSearchToolbarMinimize()`
  — on iOS 26 a search button in the top toolbar that expands into the glass
  field. A bottom-bar field (`DefaultToolbarItem(kind: .search,
  placement: .bottomBar)`) is not shown inside a `TabView` tab, and the tab
  bar's search role belongs to the Assistant. Suggestions/history go in
  `.searchSuggestions`; the query narrows the list on top of the filters.
- **Bottom controls over scrolling content** (chat composer, confirm
  buttons of the consent/action sheets): `.akifiSafeAreaBar(edge: .bottom)`
  (`hardEdge: true` for the two-button consent bar).
- **Chat:** the composer is one glass capsule (22 pt corners = capsule at
  one line) with the send/voice button inside; follow-ups and message
  actions are `.akifiSecondary` capsules; answers are `.akifiCard()`; user
  bubbles solid accent. Tab root → large title.
- **Auth fields:** no coloured borders — error = red icon + message,
  valid = green check; buttons `.akifiPrimary`/`.akifiSecondary`,
  `.controlSize(.large)`. Sign in with Apple stays Apple's control (black in
  light, white in dark), clipped to a capsule like the others.
- **Signed-out screens** have no tab view setting the tint (and the app has
  no AccentColor asset), so their roots set `.tint(Color.accent)`.

## 11. Widgets — «Счёт» and «Быстрая запись» (1.6.0)
- **Widgets are content, not glass.** No `glassEffect` inside a widget: on
  iOS 26 the system draws its own glass around a tinted / clear widget.
  Background via `containerBackground(for: .widget)` only.
- **Full colour:** the «Счёт» widget is washed in the account's colour like
  its Home card (`secondarySystemGroupedBackground` + 10 % → 22 % diagonal
  wash); «Быстрая запись» stays neutral with meaning-coloured buttons
  (expense red, income green, mic accent, 14 % fills). Buttons and
  «Повторить» rows are chips (`tertiarySystemFill`, ≥ 44 pt tall where the
  family allows).
- **Tinted / clear (`widgetRenderingMode != .fullColor`):** no wash, no
  colour; semantics carried by symbols and signs (↗ +, ↙ −, «+», «−»).
  `.widgetAccentable()` on the balance, the button symbols and amounts.
- **Lock Screen:** `.accessoryRectangular` / `.accessoryInline` («Счёт»),
  `.accessoryCircular` «+» («Быстрая запись»); money texts are
  `.privacySensitive()` (redacted while the iPhone is locked).
- **Taps are deep links** (`Link` / `widgetURL` → `akifi://quick-add?…`
  built by `QuickEntryLaunchLink`): a widget only opens the quick-entry
  sheet, never saves. A small widget also carries a `widgetURL` fallback
  («Расход») for systems that don't route a `Link` there.
- **Dynamic Type:** text styles, capped at `.xxLarge` (small) / `.xLarge`
  (medium, large, buttons) so layouts never clip; numbers scale down
  (`minimumScaleFactor`) instead of wrapping.
- **«Счёт» arrows (Vladimir, 2026-11-28):** «‹ ›» on small / medium only
  (Lock Screen keeps its layout), hidden with one account. Interactive
  `Button(intent: AccountWidgetStepIntent)` — runs in the extension, never
  opens the app — stores the shown account in the App Group defaults under
  «configured account @ family»; two widgets of one family with the same
  configured account move together (no per-instance id in WidgetKit).
  Steps of removed / re-configured widgets are pruned via
  `WidgetCenter.currentConfigurations()`. Arrows: 26 pt `tertiarySystemFill`
  circles, tap area 32 × 32 (small) / 40 × 32 (medium) — the header row
  can't grow without crowding the balance or the quick buttons. Small: top
  right, the badges move next to the name. Medium: header row, right. Page
  indicator between the arrows: dots (shown one wide, in the account
  colour) up to 7 accounts when they fit, else «3/9».
- **Switch animation:** the account content (`.id(account.id)`) slides in
  from the arrow's side, the old one fades in place
  (`.asymmetric(insertion: .move(edge:) + .opacity, removal: .opacity)`).
  Verified on the 26.5 Home Screen: a symmetric `.push` moves the outgoing
  view the wrong way after a change of direction (it keeps the previous
  render's edge), and `.push` inside `.asymmetric` is played mirrored.
- **«Все счета»:** neutral background; medium = 2 × 2 grid, large = «Всего
  на счетах» + 8 rows; «+N ещё» opens Home. Rows are content, each a `Link`
  to `akifi://account?id=` (Home selects that account). Balances in each
  account's own currency, the total is the snapshot's base-currency total
  (the «Баланс» widget's number); any hidden balance hides the total too.

## 11a. Аки widgets (1.6.1, design «Akifi — виджеты iOS»)
- **Аки** is the app icon as a character (`AkiMascotView`, a Canvas port of
  the design's SVG; `mono` for the Lock Screen). Ten moods; the mood is the
  first match of the design's rule list (`AkiMoodResolver`) and changes
  with the clock — the timeline has entries at 06:00, 19:00, each evening
  hour and midnight.
- **Colour**: a mood with something to say colours the widget (the design's
  palettes, `AkiPalette`); on a calm day each small widget keeps its own —
  limit blue, streak peach, balance periwinkle, day mint. «Счёт», «Все
  счета», «Быстрая запись» are pastels too (`AkiPlainWidgetStyle`). Pastels
  are the same in both appearances; full-colour content reads in the light
  scheme (`akiPastelContent`). Tinted / clear modes keep system colours and
  the mono mascot.
- **Layout** (the mockups overlapped): small — text owns the top, Аки the
  bottom-trailing corner, the bar and footnote only the width left of him;
  every text has a line limit and may shrink; amounts use non-breaking
  spaces; Lock Screen lines are single lines.
- Type: system rounded (the design's Nunito is not shipped).
- Strings `aki.*` live in the app catalog AND the widget bundle.

## 12. Account covers (Vladimir, 2026-11-28)
- **Who:** the account's OWNER (`accounts.user_id`) sets, re-crops or removes
  the cover; every member of a shared account sees the same cover and no
  edit controls (footer says who can change it). Debt accounts have none.
  Server: `20261128100000_account_covers.sql` (private bucket
  `account-covers`, `<account_id>/<uuid>.jpg`, owner-only writes, members
  read; `guard_account_cover`).
- **Card:** with a cover the Home card's background is the photo
  (`scaledToFill`, clipped, 20 pt continuous corners — same frame as
  `.akifiCard`), still content: no glass, no shadow, no hairline. Without
  one (or until it has loaded / offline with nothing cached) the tinted card
  of §9. The account colour keeps marking the page dot.
- **Legibility is computed, not eyeballed:** the photo's brightest spot is
  measured in the header band and the balance band (`AccountCoverTone`), and
  the dark scrim gets just enough opacity there for WCAG AA 4.5 : 1 (7 : 1
  with Increase Contrast) for every colour drawn on it (`AccountCoverScrim`,
  unit-tested for any brightness). Text and symbols turn white; income /
  expense use lighter tints of the same hues (#10B981 → #6EE7B7,
  #F43F5E → #FDA4AF) — the semantic ones fail on a dark scrim. Accessibility text sizes and
  layouts other than the Home card (shared account header) use one even
  scrim strong enough for the brightest spot anywhere.
- **«Затемнение» (owner, `accounts.cover_dim`, shared):** «Авто» = the
  computed scrim above. The slider spans the whole range — 0 = the photo
  untouched, 100 = 85 % black, «Авто» sits where the computed scrim is.
  Lighter than «Авто» the text gets a soft dark shadow in proportion to the
  darkening that is missing (`AccountCoverTextShadow`). (Device 2026-11-28:
  the light end used to stop at a 3 : 1 floor measured on the brightest
  spot — ~60 % black on a bright photo — so «светлее» stayed dark.)
  Increase Contrast never goes lighter than «Авто».
- **Picker and crop:** «Обложка» section in «Настройки счёта»
  (`AccountFormView`, existing accounts only): preview, «Выбрать фото»
  (`PhotosPicker`, images, out of process — no library permission),
  «Изменить область», «Убрать обложку» (destructive, confirmed). Each applies
  at once (like «Участники» next to it). The crop screen is a dark
  full-screen cover with system toolbar Cancel / Done; the photo moves under
  a card-shaped window (card aspect 1.9 : 1), outside dimmed, the card's text
  live in the window; pinch + drag, clamped so the window is always filled;
  VoiceOver: adjustable zoom and four move actions.
- **Upload:** ≈1200 px wide JPEG (quality 0.8), a new bitmap encoded with no
  metadata (no EXIF / GPS / camera). Downloads go through the authenticated
  Storage API — no public or signed URLs anywhere.

## 13. UX audit fixes — Home (2026-11-29)
- **Banners above the «+».** Offline, data issue, auto-match undo and the
  quick-entry toast stack just above the floating «+»
  (`AkifiChrome.bannerBottomInset`; on the Assistant tab above where it
  would be — over the composer), 72 pt above the keyboard while one is up.
  At the top they covered the large title. They slide up from below; Reduce
  Motion: fade. Signed-out screens keep `bannerTopInset`.
- **«Доступно сегодня»** in the empty middle of a card WITHOUT a cover
  (Vladimir): Analytics' number (`BudgetMath.minDailySafeToSpend`, same
  resolved metrics), scoped to the budgets that cover the account — the
  ones listing it and the ones on every account (`AccountAvailableToday`).
  Nothing without such a budget, nothing with the balance hidden, nothing
  on a cover card; red once today's allowance is 0.
- **Accessibility text sizes:** the account card drops the bank-card
  proportion and grows with its content; the name wraps to two lines under
  the icon row; the eye goes under the balance. Deck strips grow with
  Dynamic Type. The month card stacks income over expense; insight cards put
  the tile and ✕ above the text; the pinned account bar stops at xxxLarge.
- **Card swipes** (carousel, deck, insight cards) are a UIKit pan attached
  as a gesture (`HorizontalPanGesture`, iOS 18
  `UIGestureRecognizerRepresentable`): it starts only on a sideways
  movement, never covers the buttons in the card, and a cancelled drag
  springs back.
- **Zero is neutral.** An amount that shows as zero is never green / red
  (`AmountTone`) — the month card, the account card, the pinned bar.
- **Insight tones** (`InsightTone`): facts («Крупная трата») on the plain
  card with an accent tile; red only for going over (month dearer than the
  last), amber for warnings, green for good news.
- **Аки in empty states:** `EmptyStateView` shows the mascot (mood from the
  subject's symbol, or passed in), rising in once; Reduce Motion: a fade.
  Decorative — VoiceOver reads the title.
- **Motion tokens** (`AkifiMotion`): `commit` (a user's action lands),
  `settle` (spring back, rolling numbers), `reveal` (appear / expand),
  `fade`. Reduce Motion is built in: short un-bouncy curves, slides become
  fades (`akifiAnimation`, `akifiTransition`, `withAkifiMotion`). New code
  uses them instead of ad-hoc springs.
- **Home header:** `.scrollEdgeEffectStyle(.hard, for: .top)` (iOS 26) — the
  month card's sums no longer show through the collapsed title; the
  currency menu reads «₽ ▾», «Валюта отображения» for VoiceOver.
- **Account form:** icon and colour choices are buttons (colours named,
  selected trait, 44 pt); title «Изменить счёт»; the balance shows grouped
  digits until edited; with unsaved edits a swipe down is off and «Отмена»
  asks «Отменить изменения?».

## 14. Moving the accounts (Vladimir, 2026-12-11)
- **Like the Home Screen's widgets:** hold an account card 0.4 s — the cards
  turn into a list that jiggles (`AccountReorderView`), the held account is
  already under the finger and the same touch drags on. In the list a swipe
  scrolls (with nine accounts there is nothing on screen but rows); the grip
  «≡» drags from the first touch, the rest of a row after 0.2 s. Both styles («Лента»,
  «Колода»); in the deck a strip that is held is the one picked up.
- **The hold alone reorders nothing** — rows give way only after the finger
  has moved 10 pt. A hold beats the buttons on the card (eye, «…», a deck
  strip); a tap still goes to them.
- **Out:** «Готово» (it replaces the top bar's buttons), a tap on the rest
  of Home (dimmed to 30 %), another tab, the app going to the background.
  All of them save; nothing is saved while the list is open. The selected
  account stays selected.
- **Also from the card's «…» → «Изменить порядок»;** VoiceOver moves a row
  with «Переместить выше» / «ниже». Reduce Motion: no jiggle.
- **Rows** are 60 pt in the account's own colour, texture or cover (one even
  scrim), icon, name, balance (not when hidden, not at accessibility sizes).
  The one in hand is 4 % larger with an outline, the others at 60 % — no
  shadow, like every card.
  The floating «+» steps aside — it lay over the last row.
- **The order is each user's own** (`account_members.sort_order`, also on a
  shared account) and is the order everywhere accounts are listed, widgets
  included. Until somebody arranges theirs: primary first, then the oldest.
  Afterwards «Сделать основным» only moves the star; a new account goes last.

## 15. Icon sets (Vladimir, 2026-12-11)
- **Settings → «Оформление» → «Иконки»:** «Эмодзи» (default), «Контур»
  (Phosphor duotone in the category's colour on its wash), «Заливка» (white
  Phosphor fill on the category's colour), «Объёмные» (Microsoft Fluent 3D).
  Each choice is shown on the user's own categories.
- **Only a way to draw.** What is stored stays an emoji, so a shared account
  or an older app sees the same category. An emoji the sets don't know is
  drawn as itself in all of them. The choice is per device and reaches the
  widgets (App Group).
- **Never `Text(x.icon)`:** `EntityIconTile` (on a circle or a rounded tile),
  `EntityIcon` (next to text), `EntityLabel` (a row of a menu or picker),
  `iconSet.title(icon, name)` where only a string fits — there the drawn sets
  show the name alone. `IconSetTests` scans the sources. Emoji that are
  nobody's category, account or goal (moods, badges, samples) stay emoji.
- **On a card with its own ink** (a cover, a full colour) the outline takes
  the card's ink and «Заливка» turns white — `AccountCardPalette.iconInk`.
- **Contrast:** outline ≥ 3:1 on its tile; white on «Заливка» ≥ 2:1 (more
  would turn yellow brown). Tinted Home Screen and Lock Screen: one ink.
- **Adding an icon:** a line in `Scripts/icon-sets/icons.txt`, then
  `Scripts/icon-sets/build.py`. Both packs are MIT (`IconSets-LICENSE.txt`).
