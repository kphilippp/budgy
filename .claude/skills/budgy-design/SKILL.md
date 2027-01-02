---
name: budgy-design
description: Budgy's "Streams" design language and craft rules for its SwiftUI iOS app — income pouring into bills, spending and saving; Figtree type; plain paper and deep stream colors; the stream engine, lists, custom tab icons, motion tokens, gestures, haptics, Dynamic Type, copy, and accessibility. Use whenever building, restyling, polishing, animating, or reviewing any SwiftUI view in Budgy, adding a screen or component, or when the user asks to make something look or feel nicer. This is the primary design skill for this repo; it routes to narrower skills (gestures, choreograph, break-ui, write-swift, learn-taste, budgy-finance) when a task needs depth.
---

# Budgy design: Streams

Income pours in at the top and splits into where it goes. That one picture runs through the whole
app: the same streams re-route from page to page. The look is **clean, professional, information
rich, and very smooth**. The user rejected childish (pebbles, sea scenes, cartoon coins) and sparse;
they care most about motion that never steps, jumps, or shows a gap.

Approved reference: `build/motion-study/app/index.html` (local only, not in git). When a
web-flavored skill conflicts with this file, this file wins.

Status: every screen is on Streams. Small forms (add a bill, add a purchase, paycheck settings) are still
system lists on the canvas color; that's fine. Don't add screens in the old panel style.

Platform: iOS 27.2+, SwiftUI. Check every screen in light **and** dark.

## Where things live

| Thing | File |
|---|---|
| Month totals behind every stream (`StreamPlan`), marking bills paid | `budgy/Engine/StreamPlan.swift` |
| `Ribbon`, `StreamSource`, `StreamScene`, `StreamMath` (widths, paging, spring, lanes) | `budgy/Views/Streams/StreamScene.swift` |
| `StreamField` (view) and `StreamSimulation` (movement and drawing) | `budgy/Views/Streams/StreamField.swift` |
| `StreamRow`, `StreamList` (rows or two columns), `ColumnsButton` | `budgy/Views/Streams/StreamList.swift` |
| `StreamTabBar`, `StreamIcon` | `budgy/Views/Streams/StreamTabBar.swift` |
| `StreamPage`, `StreamHeader`, `StreamListHeader`, `FactStrip`, `PageSection`, `FigureRow`, `LinkRow`, `ListNote` | `budgy/Views/Streams/StreamPage.swift` |
| Full-screen moments: `StreamStage`, `StageTitle`, `StageButtonStyle`, `StageLinkStyle`, `StreamGrip` | `budgy/Views/Streams/StreamStage.swift` |
| Detail screens: `DetailHeader`, `NoticeLabel`, `TextTabs`, `LedgerRow`, `ControlRow`, `LedgerHeading`, `HistoryStreams` | `budgy/Views/Streams/DetailParts.swift` |
| A stream that changes width as it runs down (months, 90 days, debt): `River`, `RiverField` | `budgy/Views/Streams/River.swift` |
| Budget's river: numbers and shape (`BudgetRiver`), pinch, drag and settling (`RiverLens`), making it taller (`RiverHeight`), drawing (`BudgetRiverField`) | `budgy/Views/Budget/` |
| Dragging sideways inside a scrolling page | `budgy/Views/Streams/SidewaysPan.swift` |
| Ask Budgy: the conversation, and the picture drawn from the same numbers as the answer (`AdvisorTopic`, `AnswerPicture`) | `budgy/Advisor/` |
| The logo opening: `BudgyMark`, `OpeningView`, `Opening` (its launch-screen twin is `LaunchMark` in the assets) | `budgy/Views/Streams/Opening.swift` |
| How a page describes its streams (the pattern to copy) | `TodayStreams`, `AccountStreams`, each beside its page |
| Goals' blocks: amounts and how they pack (`GoalBlocks`, `BlockArrangement`), drawing and dragging (`GoalBlocksField`) | `budgy/Views/Goals/` |
| Colors | `budgy/Views/Components/Palette.swift` |
| Figtree text styles, `MoneyText`, `Motion`, `Radius`, `.budgyCanvas()`, `Haptics`, `.pressable` | `budgy/Views/Components/DesignSystem.swift` |
| `.card()`, `SectionHeader`, `BudgetBar`, `ProgressBar` | `budgy/Views/Components/Theme.swift` |

## Routing

| Task | Also load |
|---|---|
| A drag, swipe, sheet, fling, hold-to-confirm | `gestures` (then translate with §6) |
| Several things animating together; onboarding and payday | `choreograph` |
| SwiftUI animation APIs | `swiftui-animation`, `swiftui-motion`, `animation-patterns` |
| General SwiftUI review | `swiftui-pro` |
| Stress-testing a screen | `break-ui` |
| Copy or logic for savings, credit, investing, subscriptions | `budgy-finance` |
| Concurrency, models, tests, logging | `write-swift` |

## 1. Streams

- A page builds a `StreamScene` from data; `StreamField` carries the picture there. Never animate a
  ribbon by hand. Same `id` = the stream glides; new `id` = the old one drains and a new one pours. Splits never pour on their own beside
  their stream: they run on out of it once it has landed (`StreamPour`).
- **Totals come only from `StreamPlan`.** Widths at the top are true proportions. Landings use
  `StreamMath.roomy` so every name fits.
- **Too many to fit:** the biggest few get a stream and the rest share "N more"; tapping it shows the
  next set (`StreamMath.page`).
- A split hangs from its parent with `branch`, so lines run through the join unbroken.
- **Opening a stream:** its own amount and name fade away, then the splits come apart from the bottom
  (`StreamMath.zip`), their color rising with them. An open stream never shows its name or total: the splits and the
  list below say it. The streams beside it keep about 58 points, never a sliver.
- **Words on a stream** sit on a soft fade of that stream's own color (`calm` in `StreamField`), clipped to
  the stream. Never a box.
- Today's streams carry names and icons, never amounts (the user asked): the list below has them, and VoiceOver still says them.
- White lines are few, faint and slow (`WaterLine`, one place for every page; the user found more "too fast and too much"). They keep fixed lanes and only fade in or out. Movement is a critically damped spring that is
  identical at 60 and 120 Hz. No bounce, ever.
- **What each page's streams mean:** Today, income into bills, spending and saving. Budget, one
  river across the month, as wide as you were spending; the banks are an even day. Past them the river gets a red edge, never a red fill: the streams keep their colors and carry their own amounts. A wider stretch is always drawn wider, and inside the river small groups get extra room beside big ones (`BudgetRiver.sharing`), more so when it is stretched taller. Stretching makes it take up more of the page and pushes the list down until it fills what's on screen; from there the page holds still and only the river inside thickens. Nothing is ever cut off: `RiverHeight.thickness` draws thin stretches 1.6 times thicker and eases thick ones off near the edges, the same for the banks. Zoomed out, each week is one level width; days show only zoomed in. A pinch
  stretches it into days under the fingers and only settles when they lift or reach the end; tapping a week and the "Day by
  day" button do the same. Opening a group leaves only its water between its own banks. Sort has no
  streams: see below. Goals has no
  streams either: see Blocks below. Accounts, everything you have pouring into one bar, then
  into yours and owed.
- **Walkthrough:** stops live in `Tour.stops` (`Views/Tour.swift`). Mark anything new it should light with `.tourSpot(_:)`,
  and give a stop `emptyText` when its page can be empty. The light goes to where a thing *will* be after scrolling, so
  it moves once. A stop on another page lights that page's tab first. `action` makes a stop hands-on: taps reach what's lit.
- **Flows (setup, payday):** one `StreamStage` for the whole flow, never a new field per step. Keep a
  stream's id when it means the same thing on the next step, so it bends instead of draining. White
  button on a stream, ink button on the page. Changing the logo means changing `BudgyMark` and both
  `LaunchMark` files, or the launch jumps.
- **Dragging a stream:** set `isHeld` so its top edge is exactly under the finger, and raise `stiffness`
  so the rest keeps up. Show the result live in the list, save once on release, and put everything back
  if the system cancels the touch. Every drag also needs buttons that do the same thing.
- **Doesn't fit:** when the plan is over income, the income bar stops short and a dashed clay outline
  marks the gap. An overspent group is never marked on its stream (the user found
  that useless). Today's list turns the amount red, with no words
  (`isOverQuiet`); Budget's says "$333 over". In both, its bar keeps the group's color up to the budget and turns clay past it (`overBy`).
- **Empty:** a zero stream is a quiet `.hairline` ribbon with no moving lines. With no splits the field
  gets shorter. Say what to do next in the list below.
- Streams pause off screen. Read `isPaused` in `body`, never inside a `GeometryReader`, and give the
  `TimelineView` `.id(isPaused)`: otherwise a stream can miss its start and stay blank.
- A pushed page never owns a `@Query` itself: put it in a private inner page (see `FoundView`), or the app
  can freeze redrawing.
- Do the month's math once per data change, never on a tap (`TodayData`): it causes a hitch.
- Words in a stream are fixed size, so the list below must repeat them at the person's text size, and
  each ribbon needs an `accessibilityLabel`.

## 2. Page layout

`StreamPage` on every page: the key number, its line of context and one attention line stay pinned at the
top, up to three facts stay pinned at the bottom, and **everything between them scrolls together: the
streams, the list heading and the list**. The user asked for this; never pin the streams. At accessibility text sizes and in
landscape the whole page scrolls. Lists use `StreamList`; the columns choice is shared by every page
(`@AppStorage("streamColumns")`). Groups on Today and Budget have their own choice (`SettingsKeys.groupColumns`, two columns at first):
icon, name and amount over its bar. Names are the same size in one column and two (the user asked): a long one
ends in an ellipsis, and never wraps or shrinks. From `.xxLarge` text up, lists keep to one column (`fitsColumns`). Both pages list them biggest first
(`StreamPlan.spendingBySize`), so they never rearrange between pages.

**Credit on Today** (`TodayCredit`): one compact tile (the user asked): each card is one line, fullest first: its `CardIcon`, its abbreviation, a small bar with a mark at 30%, and the percent. Then a vertical line and the score. No total and no "Credit" title. Abbreviations and card colors live in `CardCatalog.swift`; people can change both in the account editor. A `CardIcon` is flat, two colors from the real card and one shape, never a logo.
More than four cards show three and a line about the rest. A card with no limit is always named, never silently left out of the total.

**Today → Budget** (`BudgetFlow`, `FlowWater`): the first time each time the app is opened, Spending pours
into Budget's river over 1.6 seconds. It builds speed, then holds it, and never runs backward. Every later switch between the two, either way, is a 0.6 second wash (`FlowWash`): the new page's streams run in and take the old picture with them, and tapping back partway turns it around. Other tabs switch at once, and so do these two with Reduce Motion on. The pour is one body of water that leaves
gently, its lines drift at one speed, and it runs straight into each week's known width. Keep moves long
and overlapping; never fade something in where it could flow in. Splits are one solid color from the
line where they leave their parent, never a blend.

**Sort** (`SortView`, `SortParts`, `SortStores`): by store, never one row per group, so 87 purchases in one group still fill the page.
Two small icons at the top right switch between two styles, and the choice is kept (`sortStyle`). *Pick and move*: a row per store;
tap the wrong ones and the groups come up at the bottom, tap one and all of them move, then approve the rest. "Only some" opens a
store's purchases. *One store at a time*: a card per store above the groups, filed with one tap, and the card flies into its group.
Everything to tap stays at the bottom, Undo included, because the top is hard to reach; a short list rests at the bottom too. What just
happened shows in the line above the buttons, not in a floating notice. A place is remembered on approval only when everything from
it went to one group, and never for payment apps.

**Goals** (`GoalsView`, `GoalBlocks`): every goal is a flat block, as big as what it gets each month, and the page fits one
screen. The user picked this over tanks, which were "too childish": never jars, tanks or other containers. Drag from one
block to another to move $50 a month, or from "Not assigned"; tap one and it grows over the others with its controls.
The arrangement is kept while amounts change (`BlockArrangement.updated`), so edges slide and blocks never shuffle; it
starts over only for a new goal or a block under 64 by 44 points. A block's words are laid out at their final size so nothing wraps
mid-motion. Every move and added amount has Undo. At accessibility text sizes the blocks become a list. Keep words few.

## 3. Color

- Never system colors. Neutrals: `.canvas` (white / green-black), `.surface`, `.hairline`, `.ink`,
  `.inkSecondary`, `.inkTertiary`.
- Streams: `.streamBills`, `.streamSpending` (also the accent), `.streamSaving`, `.streamFree` (pale,
  dark labels), `.streamMore`, and `Color.stream(named:)` for groups and goals. All but `streamFree`
  carry `.onStream` labels.
- Meaning: `.positive`, `.caution`, `.negative`. These never change.
- **Themes.** Settings > Theme (`ColorTheme.swift`) changes surfaces, ink, streams and all twelve group colors. A theme is a
  short recipe; `ThemePalette` works out dark mode and nudges any stream until its labels read. Bright and pastel themes carry
  dark labels, so text on a stream is always `.onStream`, never `.white`. Use `.accentInk` for links, `.control` for switches and
  tints. Never name a stream by its color in copy, and never store these colors: read them in `body`. `-colorTheme miami`
  opens the app in a theme. New themes must look nothing like the others: the user asked for drastic, not a turned hue.
- **App icon** is a separate choice (`LogoStyle.swift`, 18 color ways). After changing a logo color, run `scripts/make-icons.sh`.
- `BudgyColor.named(_:)` hues are pastel in dark mode: never put white text on them. Stored color names
  never change.
- Flat by default: no gradients, no shadows, no glass on pages. The icons at the top are ours (`BarIcon.swift`, `.budgyToolbar`): one plain solid shape in ink, one color each, never layered or multicolored. No glass behind them.
- **Liquid Glass mode** (Settings > Liquid Glass, `Glass.swift`, `-liquidGlass YES`) is a second look for the whole app. Never write
  `.background(Color.surface, in:)`, `.buttonStyle(.glass)` or `.glassEffect` in a page: use `.panel()`, `.glassPanel()` for lists, `.floatingGlass()`
  for bars over scrolling content, and `.buttonStyle(.action)` / `.actionProminent`, which draw both looks. Pages keep the same scroll view in both.
  The pour and the wash between Today and Budget are skipped in it. Check both looks.

## 4. Type

- **Figtree everywhere.** The built-in styles (`.headline`, `.subheadline`…) are overridden to Figtree
  and scale with text size. Never `.font(.system(…))`; use `.scaledFont(size:weight:)` for one-offs.
  `IconBadge` is the one exception.
- Money headlines use `MoneyText`; amounts in rows add `.monospacedDigit()`.
- Sentence case. No tracked capitals, no emoji.

## 5. Icons

Tab icons are small streams drawn in `StreamIcon` that pour in when their page opens. SF Symbols are for
standard controls (plus, chevron, checkmark). No new icon tiles.

## 6. Motion

### Tokens — use these, never inline curves

```swift
Motion.standard   // .spring(response: 0.35, dampingFraction: 1.0) — default for state changes
Motion.quick      // .spring(response: 0.25, dampingFraction: 1.0) — toggles, chips, press
Motion.gentle     // .spring(response: 0.5,  dampingFraction: 1.0) — large surfaces, numbers
Motion.momentum   // .spring(response: 0.35, dampingFraction: 0.8) — ONLY after a drag/flick release
Motion.animation(_:reduceMotion:)  // a short fade under Reduce Motion
```

1. **Should it animate at all?** Motion must explain a change. Never animate scrolling, data
   appearing on load, or high-frequency actions.
2. Springs, critically damped, by default. Never `.easeIn` for entering or finger-following motion;
   `.linear` only to show time passing.
3. Bounce only when the user applied force (a flicked card). A celebration is not force.
4. `withAnimation` in the synchronous handler; a `Task` only for slow work after.
5. Sequence with `withAnimation(_, completionCriteria:) { } completion: { }`, never `Task.sleep`.
6. Enter and exit along the same path; sheets and zooms originate from their trigger.
7. Money rolls (`MoneyText` does it); amounts animate with `Motion.gentle`.
8. One timing family per component.

Reduce Motion (`\.accessibilityReduceMotion`): no slides, rotation, scale, or bounce — a short
crossfade or nothing. Direct manipulation stays. Also respect `\.accessibilityReduceTransparency`
and `\.colorSchemeContrast == .increased` (`.card()` already strengthens its edge).

## 7. Gestures

| Concept | SwiftUI |
|---|---|
| Track 1:1 while the finger is down | write `value.translation` straight into `@State`, no animation in `.onChanged` |
| Commit by where the flick is going | `value.predictedEndTranslation` |
| Velocity handoff | `.interpolatingSpring(duration:bounce:initialVelocity: v / remainingDistance)` |
| Rubber-band | `rubberBand(offset, dimension:)` |
| Snap-back | `Motion.momentum` |
| Any drag inside a scrolling page | `SidewaysPan`, never `DragGesture`, which blocks the scroll |
| Hysteresis | `DragGesture(minimumDistance: 10)` |
| Crossing the commit line | `.sensoryFeedback(.selection, trigger: zone)` while dragging |
| Feedback on the surface | a wash of the destination's color that deepens with drag progress |

## 8. Haptics

`.sensoryFeedback` by default. When the view that owns the action disappears in the same update (a
card dismissed by its own button), call `Haptics.success()` in the action instead.

| Moment | Feedback |
|---|---|
| Money moved, goal funded, bill matched, payday finished | success |
| Swipe crosses a commit line, include/exclude, picking from a set or in Sort | selection |
| Card committed after a swipe | impact medium · Undo: impact light |
| Water reaches Budget, a pinch hits its end | impact soft |
| Purchase lands in its group | impact solid |
| Each check in Approve all | impact light, then one success |
| Dragging across days, month arrows, columns button | selection |
| Each step of the walkthrough | rigid impact, 0.8 |
| Every other tap, scroll, keystroke | nothing |

## 9. Copy

A level-headed friend who's good with money: plain, specific, short. Say the fact ("$17 a day
for 14 days · payday Nov 27"). Ban: seamless, effortless, unlock, empower, supercharge, journey,
robust, powerful, "at your fingertips", "not just X, it's Y", "The result? …". No exclamation marks
in body copy. Correct plurals at 0, 1, and many. Empty states say what will appear and how to make
it appear. Keep the user's own voice where they wrote it (e.g. "Ayy, you just got paid!").

## 10. Design review

Debug builds accept launch arguments for screenshots without tapping through onboarding:

```bash
xcrun simctl launch booted com.kevinphilip.budgy -BudgyDemo YES -BudgyNoPayday YES -BudgyTab goals -appearance light
```

`-BudgyDemo YES` signs into the test account with the Demo Bank (first run only),
`-BudgyNoPayday YES` keeps the payday flow closed, `-BudgyTab` is `home|budget|sort|goals|accounts`,
`-appearance` is `dark|light`, `-hasCompletedOnboarding NO` shows onboarding (`-BudgyOnboardingStep card` opens one step),
`-BudgyTour 0` starts the walkthrough at that stop, `-BudgyCard YES` fills in the demo card's dates and a payment, `-BudgyScore YES` types in five credit scores and adds two cards, `-BudgyTwice YES` adds a double charge to flag.
`-BudgyOpen bills|bill|found|transactions|purchase|group|months|days|debt|settings|ask|paycheck|themes|icons|costs|credit` opens a screen
directly, `-BudgyAsk "Can I spend $400?|What bills are due?"` asks each question in Ask Budgy,
`-BudgyGoals YES` adds two goals to an account with none, and `-BudgyManyGoals YES` adds seven more.

## Before you call it done

- [ ] No system colors, no `.font(.system(…))`, no gradients or shadows.
- [ ] Only `Motion.*` curves or the stream spring, each with a Reduce Motion path.
- [ ] Haptics only on the moments in §8.
- [ ] Checked in light, dark, and at an accessibility text size.
- [ ] Tried empty, no income, over-planned, overspent, and many groups.
- [ ] Measured a tap: no hitch before the streams move.
- [ ] Tests pass: `xcodebuild test -project budgy.xcodeproj -scheme budgy -destination 'platform=iOS Simulator,name=iPhone 18 Pro'`
