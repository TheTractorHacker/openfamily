# Orbitly app design system

Small, code-first. Everything lives in `app/lib/theme` and
`app/lib/widgets/ds`. Import `theme/app_theme.dart` (tokens are re-exported)
and `widgets/ds/ds.dart`.

## Identity

The look is the approved phone mockups (dark, 390 dp wide, Inter), copied one to one. Dark:
page `#0a0a0a`, cards `#171717`, controls on a card `#222224`, outlines of 10% white. Light has
the same roles, derived. Lime is the default accent; the person can choose another, so every
lime comes from `DsColors` and is never written as a hex value. One primary (accent) button per
screen.

Colours: `final DsColors c = DsColors.of(context);` then `c.page`, `c.card`, `c.raised`,
`c.nested` (card in a sheet), `c.inset`, `c.selected`, `c.border`, `c.borderStrong`,
`c.divider`, `c.text`, `c.textSecondary`, `c.muted`, `c.faint`, `c.accent` (fills),
`c.accentInk` (glyphs, links), `c.onAccent`, `c.accentSoft`, and `danger*`, `warning*`, `info*`.
People without a photo: `DsColors.person(id)`. `BrandTheme` and `AppColors` stay for older code.

## Tokens (`theme/tokens.dart`)

| Group | Values |
|---|---|
| `AppSpace` | xxs 2, xs 4, sm 8, s10, md 12 (gap between blocks), s14, lg 16 (gutter), xl 20, xxl 24, xxxl 32, pageTop 52, pageBottom 28 |
| `AppRadius` | sm 8, segment 9, tile 10, md 12 (fields, 44 dp buttons), button 14, lg 16 (cards), card 20 (hero, dialog), xl 24, sheet, pill |
| `AppType` | rootTitle 28/700, pageTitle 24/700, title 20/700, heading 18/700, headline 16/700, body 15/600, text 14/400/1.5, secondary 13/400, label 13/600, helper 12/400, caption 11, mono |
| `AppMotion` | fast 150ms, normal 250ms; `AppMotion.of(context, d)` returns zero when the OS disables animations |
| `kMinTarget` | 48dp minimum interactive size |

Rules: no fixed-height boxes around text (text scales to 200%); colour never carries meaning
alone; controls drawn at 44 dp keep a 48 dp target through `DsTapTarget`; every icon-only
control has a tooltip/semantic label. Inter (SIL OFL 1.1, listed on the licences page) and the
icon font are bundled; nothing is downloaded.

## Icons (`theme/orb_icons.dart`)

`OrbIcons.*` are the mockups' own SVG paths as a font, used with a normal `Icon`. The Dart file and
`assets/fonts/OrbitlyIcons.ttf` are generated: add the path to `app/tool/icons/icons.json` and run
`python3 app/tool/icons/build_icons.py` (needs fonttools and skia-pathops).
`python3 app/tool/icons/mockup_icons.py <mockup.html>` prints a mockup with every SVG replaced by
its icon name.

## Widgets (`widgets/ds`)

| Widget | Use |
|---|---|
| `DsScreen` | A whole page: header 52 dp from the top, children on the 16 dp gutter with 12 dp gaps, pinned actions, optional steps, refresh, own `body`. `root: true` for a tab. |
| `DsPageHeader` | The header alone (square back button, title, trailing buttons). |
| `DsGap`, `dsSpaced` | One exact gap instead of the automatic one. |
| `DsPage` | The older form page, a `DsScreen` whose children bring their own spacing. |
| `DsButton` (= `DsPillButton`) | `filled`, `tonal`, `danger`, `softDanger`, `dangerOutline`, `warning`, `amber`, `text`; `.secondary`, `.small` (44 dp), `.text`. |
| `DsBusyButton` | A button that swaps to "Please wait" while busy. |
| `DsIconButton`, `DsMapButton` | Square 44 dp icon button; the map one floats. |
| `DsCard`, `DsWell` | Card (tones, radius, tappable); dark well for keys and codes. |
| `DsRowGroup` | List card of rows with hairlines. `metrics:` picks the row size, `nested:` for sheets, `danger:` for the red card. |
| `DsListRow`, `DsToggleRow`, `DsRadioRow`, `DsCheckRow` | Rows. `DsIconTile` is their leading square. |
| `DsChoiceCard`, `DsOptionCard` | Radio option as a card; big create / join choice. |
| `DsToggle`, `DsSegmented`, `DsSegmentedTabs`, `DsChoiceSetting` | Toggle; segmented control; a titled setting with one. |
| `DsTextField`, `DsSearchField`, `DsSelectField`, `DsSelectButton`, `showDsPicker`, `DsSliderField` | Fields with the label above. |
| `DsNotice`, `DsStrip`, `DsMessage` | Tinted notice; one-line strip over the map; result of an action (announced). |
| `DsBadge`, `DsStatusChip`, `DsChoiceChip`, `DsChipRow` | 24 dp badge by tone or colour; 44 dp selectable chip; their row. |
| `showDsSheet` + `DsSheet` / `DsSheetScaffold` | Bottom sheet; the scaffold is for bodies with their own scroll view. |
| `showDsDialog` + `DsDialog`, `showDsConfirm` | Dialog; yes / no question (`destructive: true` for what cannot be undone). |
| `DsTabBar` | The bottom bar of the root tabs. |
| `DsAvatar`, `StatusAvatar(plain: true)` | Flat avatar; the second takes a `Member` and shows the photo. |
| `DsSectionHeader`, `DsFootnote`, `DsBullets`, `DsFact`, `DsHeading` | Text blocks. |
| `DsEmptyState`, `DsErrorState`, `DsOfflineBanner`, `DsHeroIcon`, `DsSkeleton`, `DsSkeletonList` | States. |
| `DsStatStrip` | Equal-column figures. |
| `OnboardingStepIndicator`, `DsPageDots` | Steps; swipe dots. |

## App shell

`AppShell` (`screens/app_shell.dart`) hosts four lazily-built, state-keeping
tabs in an `IndexedStack` under a `DsTabBar` (a navigation rail on wide screens):

1. **Map** - `MapScreen` rendering `LocationTabView`: full-bleed map,
   settings button, circle pill (switcher), invite button, Check in / SOS
   pills, layers and locate buttons, and a draggable People / Places sheet.
   The map widget is a black box passed to `LocationTabView`, so the tile
   layer can change without touching the layout.
2. **Driving** - who is driving now; each row opens `TripsScreen`.
3. **Safety** - SOS, check in, help alert, alert history, emergency contacts.
4. **Circle** - profile, circles, invite, places, security, settings.

Back on any tab other than the Map returns to the Map; back on the Map
leaves the app. Routes pushed on the root navigator (alert screens, SOS) cover
the bar. `AppShell.requestTab(AppTab.safety)` switches tabs from non-widget
code (works before the shell mounts). There is deliberately no chat button;
`LocationTabView` has a marked slot top-right for it.

## Testing

* `test/widgets/ds_widgets_test.dart`, `location_tab_view_test.dart`,
  `test/screens/app_shell_test.dart` use `test/support/location_fixtures.dart`
  (fake members, circles, places, a drawn stand-in map).
* Golden renders: `OF_GOLDENS=1 flutter test --update-goldens
  test/goldens` writes `test/goldens/*.png` (Roboto loaded from the SDK).
  They are skipped unless `OF_GOLDENS=1`, so a normal `flutter test` does not
  compare pixels.

* Redesign screenshots: `OF_SHOTS=/tmp/shots flutter test test/redesign` draws screens at 390 x 844
  with the real fonts (`test/redesign/harness.dart`) to lay next to the reference images. Skipped
  without `OF_SHOTS`; never commit the PNGs.

## Second wave (onboarding, auth, family, security)

Welcome (three value-prop pages), sign up, sign in (with the two-factor /
recovery-code step), reset password, create-or-join, create family, join,
invite, permissions (location Always, notifications, motion, Android battery
optimization), family, profile, circles, circle detail / create and the
security screens all use `DsPage`, themed inputs (`inputDecorationTheme`) and the shared states.
`security_widgets.dart` keeps its names (`BusyButton`, `ErrorText`,
`LoadStateView`, `Callout`) but renders with the design system.

The invite screen leaves a keyed empty slot (`invite-qr-slot`) between the code
and the actions for the QR code / join link of issue #40.

Goldens for these screens live in `test/goldens/r2_*.png` (light, dark, and
200% text for welcome, sign in and permissions).

## Third wave (safety, alerts, trips, places)

SOS, check in, help alert, alert status / received / history, safety
(emergency contacts), trips, trip detail, driving report, day detail, places
and the place picker use the same tokens, `DsPillButton`, `DsListRow`,
`DsStatusChip` and the shared states.

SOS rules that every change must keep:

* Honest wording: "Your family was notified. Emergency services were NOT
  contacted." (`kFamilyNotifiedLine`) is shown on every sent alert, and the SOS
  screen says up front that SOS does not call emergency services.
* Delivery states are an icon plus words (`deliveryStateStyle`), never colour
  alone. `AlertTile` shows Active / Resolved as a `DsStatusChip` with an icon.
* The regional emergency dial button (`EmergencyCallButton`) opens the phone's
  dialler with the local number; it never places the call by itself.
* No coordinates in notification text. (The place picker shows the pin's
  coordinates on screen only, as a pin-drop aid.)
* Slide-to-cancel always has a plain Cancel button next to it.
* Screens scroll instead of squeezing at large text; the SOS disc is 200dp.

Trips and the driving report keep the "GPS speed" labelling and the mph / km/h
conversion (`UnitSystem`). `PlacesScreen` takes an optional `loader` for tests
and goldens.

Location tab: the circle pill shows "Location sharing: on / paused" and opens
the circle sheet. Every circle row has an info button ("Open details for X")
and, for the selected circle, the sheet header has "Open circle details" and a
sharing chip. Selecting a row still only selects it.

Goldens: `test/goldens/m3_*.png` (SOS, alert status, trips, report, places in
light, dark and 200% text).

## Third wave (account, people, settings)

Change password, delete account, sessions, two-factor, issue reset code,
member edit / profile, people, profile, server, privacy, add locations,
settings and the circles screens now share the same page, row-group, confirm
and state widgets. `SecurityPage` is a `DsPage`; `BusyButton` renders
`DsBusyButton` (`danger` = the system's danger pill).

The Material 3 FAB is flat (`floatingActionButtonTheme` elevation 0): its
default black shadow showed as a black ring around the lime button on Night.

Goldens: `test/goldens/acct_*.png` (light, dark and 200% text), from
`test/goldens/account_golden_test.dart`.

## UI polish 2

Gutter, inset, type scale, icon tile, row rhythm, stat and chip rules, and the per-screen changes are in
`docs/ux/UI_POLISH_2.md`. Goldens: `test/goldens/p2/` (`polish2_golden_test.dart`).
