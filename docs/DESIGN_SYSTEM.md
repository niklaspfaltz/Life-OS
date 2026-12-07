# STANDARD — Design System

Implemented in `ios/Packages/StandardKit/Sources/StandardDesign/`. Every screen
uses these tokens and components; no feature defines its own colours, fonts or
spacing.

## Principles

Calm, editorial, precise. Content first, chrome second. One accent at a time.
Hairlines instead of heavy shadows. Generous whitespace, strict alignment
(Swiss grid). Numbers are set in tabular figures. Nothing decorative that does
not carry information.

## Colour

Palette (light / dark):

| Token | Light | Dark | Use |
|---|---|---|---|
| `charcoal` | `#1F1E1C` | `#F2EFE9` | Primary text, primary buttons |
| `warmWhite` | `#FAF8F4` | `#121211` | App background |
| `cream` | `#F2EDE3` | `#1C1B19` | Grouped surfaces, cards |
| `elevated` | `#FFFFFF` | `#242320` | Sheets, popovers, selected cards |
| `mutedGrey` | `#55524D` | `#B4AEA6` | Secondary text, icons |
| `faintGrey` | `#5E5B56` | `#A29C94` | Tertiary text |
| `hairline` | `#E3DDD2` | `#2E2C29` | Separators, card borders |
| `champagne` | `#6E5B37` | `#C9AE7C` | Brand accent: progress, selection, focus, tint |
| `olive` | `#5A6345` | `#9BA383` | Positive / completed / habits |
| `slateBlue` | `#435B79` | `#8099B8` | Calendar, information, links |
| `amber` | `#7E5427` | `#D19A5E` | Warnings, overdue (never alarming red for productivity) |
| `clay` | `#96402F` | `#D88478` | Destructive actions only |

Semantic aliases (`StandardColor`): `background`, `surface`, `surfaceElevated`,
`textPrimary`, `textSecondary`, `textTertiary`, `separator`, `accent`,
`positive`, `informative`, `warning`, `destructive`. Category colours for
events/lists are drawn from a muted 8-colour set (`StandardColor.categoryPalette`).

Appearance: system (default), light, dark — `AppearancePreference`, applied
with `.preferredColorScheme`. All colours are dynamic (`UIColor { traits in … }`).

Accent: the user (or Claude, with the user's approval) picks one of six presets
(`AccentPreset`, Settings → Look). `StandardColor.accent` reads the choice from
`StandardTheme.shared`, so every screen, widget and the Live Activity follow it.
Each preset reaches at least 5:1 against background, surface and elevated
surface in both modes (tested in `AccentPresetTests`).

| Preset | Light | Dark | Character |
|---|---|---|---|
| `champagne` (default) | `#6E5B37` | `#C9AE7C` | warm, muted gold |
| `sage` | `#4C6650` | `#93B39A` | soft grey-green |
| `ocean` | `#3A5878` | `#8DA9CB` | calm, muted blue |
| `plum` | `#6A4C70` | `#B99BC0` | dusky purple |
| `rose` | `#8A4A5E` | `#D69DAE` | dusty rose |
| `graphite` | `#4D4A46` | `#B9B3AB` | neutral, almost monochrome |

## Typography (SF Pro)

| Style | Font | Use |
|---|---|---|
| `display` | 34 pt, semibold, tracking −0.4 | Screen titles on Home |
| `title` | 28 pt, semibold | Section screens |
| `headline` | 17 pt, semibold | Card titles |
| `body` | 17 pt, regular | Content |
| `callout` | 15 pt, regular | Secondary content |
| `caption` | 12 pt, medium, uppercase, tracking +0.8 | Section labels ("TODAY") |
| `metric` | SF Rounded 28 pt, semibold, monospaced digits | Stat values, timers |
| `metricLarge` | SF Rounded 64 pt, light, monospaced digits | Focus timer |
| `journal` | 18 pt body, line spacing 6 (optional serif via preference) | Journal writing |

All styles are built on text styles so Dynamic Type scales them
(`Font.custom`-free; `Font.system(.body)` with weight/design modifiers).

## Spacing & shape

Spacing scale (`StandardSpacing`): `xxs 4`, `xs 8`, `s 12`, `m 16`, `l 20`,
`xl 24`, `xxl 32`, `xxxl 48`. Screen horizontal margin: 20.

Density (`LayoutDensity`, environment value `standardDensity`): `comfortable`
(default) or `compact`. Compact tightens card padding (16 → 12), the space
between Home sections (24 → 16) and list section spacing. Touch targets stay at
least 44 pt either way.

Radii (`StandardRadius`): `small 8`, `medium 12`, `large 18`, `sheet 26`.
Continuous corner style everywhere.

## Components

| Component | Description |
|---|---|
| `StandardCard` | Surface container: cream fill, 1 px hairline, radius 18, padding 16 |
| `SectionHeader` | Uppercase caption label with optional trailing action (44 pt hit area) |
| `StatTile` | Label + metric value + optional footnote ("recorded" / "estimate"); the value wraps instead of being truncated |
| `StatRow` | Stat tiles side by side; stacked at accessibility text sizes so labels are not broken mid-word |
| `ProgressRing` | Thin ring (3 pt) with champagne stroke, rounded caps, animates |
| `CompletionCheck` | Circular check with spring + success haptic |
| `PriorityMark` | 1–3 small bars, no loud colours |
| `TagChip` | Small capsule with hairline border |
| `EmptyStateView` | SF Symbol in light weight, one-line title, one-line hint, optional action |
| `LoadingStateView` | Quiet shimmer placeholder rows (respects Reduce Motion) |
| `PrimaryButtonStyle` / `SecondaryButtonStyle` | Charcoal filled / cream filled (44 pt tall) |
| `QuickActionButton` | Icon + label tile for Home quick actions (four across, two across at large text sizes) |
| `InfoRow` | Read-only label + value row for lists; value in secondary text, stacked at accessibility sizes |
| `FilterChip` + `FlowLayout` | 44 pt capsule filter chips that wrap onto new rows instead of scrolling off screen |
| `ColumnsLayout` | Small equal-width grids (Home quick actions, Insights tiles; fewer columns at large text sizes); keeps item identity when the column count changes |
| `.sectionText()` | Section header and footer text in lists and forms (the system grey is too light on the warm backgrounds) |
| `TimelineGrid` | Hour grid used by Day/Week planner views |
| `MetricChartStyle` | Swift Charts styling: no gridline noise, champagne series, muted axis labels |

## Motion & haptics

* Default animation: `.spring(response: 0.35, dampingFraction: 0.86)`.
* Honour `accessibilityReduceMotion` — fall back to opacity transitions.
* Haptics (`Haptics`): `.selection` for toggles and pickers, `.success` for
  completing a task/habit/focus session, `.warning` for destructive confirms.

## Iconography

SF Symbols only, weight `.light` or `.regular`, never filled and outline mixed
within one list. Module symbols: Home `square.grid.2x2`, Planner `calendar`,
Tasks `checklist`, Journal `book.closed`, More `ellipsis`, Health `heart`,
Habits `circle.dashed`, Collector `archivebox`, Knowledge `books.vertical`,
Goals `flag`, Focus `timer`, Insights `chart.xyaxis.line`, Settings
`gearshape`.

## Accessibility

Dynamic Type through text styles, VoiceOver labels on every icon-only control,
minimum 44 pt hit targets, contrast ≥ 4.5:1 for text tokens on their surfaces
(with margin: secondary text ≥ 6:1, tertiary text and accents ≥ 5:1 in light
mode), charts expose `accessibilityChartDescriptor`-style summaries via labels.
Text is never truncated or shrunk below its Dynamic Type size: labels wrap, rows
stack, grids drop to fewer columns. Decorative symbols are hidden from VoiceOver.

The UI test `AccessibilityAuditTests` runs Xcode's accessibility audit on every
main screen in CI: contrast, hit regions, descriptions and traits at the default
text size; clipped text and Dynamic Type with the app at the largest
accessibility text size, where they are observed rather than predicted. Any
finding fails the build, except contrast / clipping / Dynamic Type findings on
content that iOS itself draws or fades under or next to the status bar,
navigation bar, tab bar, toolbars and search fields (iOS 26 scroll-edge fade,
glass shadows), which are listed but not failing. Failing screens print a small
screenshot to the CI log.
