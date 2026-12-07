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
| `mutedGrey` | `#65625D` | `#A6A098` | Secondary text, icons |
| `faintGrey` | `#6D6A65` | `#908B84` | Tertiary text |
| `hairline` | `#E3DDD2` | `#2E2C29` | Separators, card borders |
| `champagne` | `#7C6740` | `#C9AE7C` | Brand accent: progress, selection, focus, tint |
| `olive` | `#66704F` | `#9BA383` | Positive / completed / habits |
| `slateBlue` | `#4A6382` | `#8099B8` | Calendar, information, links |
| `amber` | `#8F602F` | `#D19A5E` | Warnings, overdue (never alarming red for productivity) |
| `clay` | `#A24A3F` | `#CC7468` | Destructive actions only |

Semantic aliases (`StandardColor`): `background`, `surface`, `surfaceElevated`,
`textPrimary`, `textSecondary`, `textTertiary`, `separator`, `accent`,
`positive`, `informative`, `warning`, `destructive`. Category colours for
events/lists are drawn from a muted 8-colour set (`StandardColor.categoryPalette`).

Appearance: system (default), light, dark — `AppearancePreference`, applied
with `.preferredColorScheme`. All colours are dynamic (`UIColor { traits in … }`).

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

Radii (`StandardRadius`): `small 8`, `medium 12`, `large 18`, `sheet 26`.
Continuous corner style everywhere.

## Components

| Component | Description |
|---|---|
| `StandardCard` | Surface container: cream fill, 1 px hairline, radius 18, padding 16 |
| `SectionHeader` | Uppercase caption label with optional trailing action |
| `StatTile` | Label + metric value + optional footnote ("recorded" / "estimate") |
| `ProgressRing` | Thin ring (3 pt) with champagne stroke, rounded caps, animates |
| `CompletionCheck` | Circular check with spring + success haptic |
| `PriorityMark` | 1–3 small bars, no loud colours |
| `TagChip` | Small capsule with hairline border |
| `EmptyStateView` | SF Symbol in light weight, one-line title, one-line hint, optional action |
| `LoadingStateView` | Quiet shimmer placeholder rows (respects Reduce Motion) |
| `PrimaryButtonStyle` / `SecondaryButtonStyle` | Charcoal filled / hairline outline |
| `QuickActionButton` | Icon + label tile for Home quick actions |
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
Goals `flag`, Focus `timer`, Insights `chart.xyaxis.line`, Assistant
`sparkle`, Settings `gearshape`.

## Accessibility

Dynamic Type through text styles, VoiceOver labels on every icon-only control,
minimum 44 pt hit targets, contrast ≥ 4.5:1 for text tokens on their surfaces,
charts expose `accessibilityChartDescriptor`-style summaries via labels.
