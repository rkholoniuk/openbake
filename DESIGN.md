---
name: OpenBake
description: A local workspace manager drawn as a contact sheet of numbered frames, with one red grease-pencil mark on whatever needs you.
colors:
  ink: "#121212"
  ink-soft: "#3d3d39"
  mute: "#6b6b65"
  line: "#e1e1da"
  line-strong: "#cfcfc7"
  sheet: "#f6f6f2"
  paper: "#ffffff"
  rebate: "#121212"
  rebate-raised: "#232321"
  amber: "#f2a900"
  amber-ink: "#8a5f00"
  amber-wash: "#fff8e6"
  pencil: "#d7261e"
  fix-green: "#2f7d4f"
  idle: "#9a9a93"
typography:
  display:
    fontFamily: "Archivo, system-ui, sans-serif"
    fontSize: "30px"
    fontWeight: 700
    lineHeight: 1.15
    letterSpacing: "-0.02em"
  headline:
    fontFamily: "Archivo, system-ui, sans-serif"
    fontSize: "17px"
    fontWeight: 700
    letterSpacing: "-0.01em"
  title:
    fontFamily: "Archivo, system-ui, sans-serif"
    fontSize: "15px"
    fontWeight: 650
  nav:
    fontFamily: "Archivo, system-ui, sans-serif"
    fontSize: "15px"
    fontWeight: 600
    fontVariation: "'wdth' 80"
  body:
    fontFamily: "Archivo, system-ui, sans-serif"
    fontSize: "14px"
    fontWeight: 400
    lineHeight: 1.45
    fontFeature: "'tnum'"
  label:
    fontFamily: "Archivo, system-ui, sans-serif"
    fontSize: "12px"
    fontWeight: 600
    letterSpacing: "0.06em"
    fontVariation: "'wdth' 85"
  group-label:
    fontFamily: "Archivo, system-ui, sans-serif"
    fontSize: "11px"
    fontWeight: 600
    letterSpacing: "0.08em"
    fontVariation: "'wdth' 85"
  code:
    fontFamily: "JetBrains Mono, ui-monospace, monospace"
    fontSize: "12.5px"
    fontWeight: 400
  edge-code:
    fontFamily: "JetBrains Mono, ui-monospace, monospace"
    fontSize: "12px"
    fontWeight: 500
rounded:
  hair: "1px"
  rail: "2px"
  inner: "4px"
  base: "6px"
  pill: "50%"
spacing:
  xs: "6px"
  sm: "10px"
  md: "16px"
  lg: "24px"
  xl: "32px"
  page-x: "48px"
components:
  button-primary:
    backgroundColor: "{colors.ink}"
    textColor: "{colors.paper}"
    rounded: "{rounded.base}"
    padding: "0 16px"
    height: "38px"
  button-primary-hover:
    backgroundColor: "#2b2b29"
  button-ghost:
    backgroundColor: "transparent"
    textColor: "{colors.ink}"
    rounded: "{rounded.base}"
    padding: "0 16px"
    height: "38px"
  button-ghost-hover:
    backgroundColor: "{colors.paper}"
  button-small:
    padding: "0 12px"
    height: "32px"
  button-danger:
    backgroundColor: "{colors.pencil}"
    textColor: "{colors.paper}"
    rounded: "{rounded.base}"
    height: "38px"
  button-danger-hover:
    backgroundColor: "#b81f18"
  button-amber-on-rebate:
    backgroundColor: "{colors.amber}"
    textColor: "{colors.ink}"
    rounded: "{rounded.base}"
  button-amber-on-rebate-hover:
    backgroundColor: "#ffbd1f"
  input:
    backgroundColor: "{colors.paper}"
    textColor: "{colors.ink}"
    rounded: "{rounded.base}"
    padding: "0 12px"
    height: "40px"
  panel:
    backgroundColor: "{colors.paper}"
    rounded: "{rounded.base}"
    padding: "22px 24px"
  rail:
    backgroundColor: "{colors.rebate}"
    textColor: "#e9e9e4"
    width: "232px"
  rail-nav-active:
    backgroundColor: "{colors.rebate-raised}"
    textColor: "{colors.paper}"
  tag:
    backgroundColor: "{colors.sheet}"
    textColor: "{colors.ink-soft}"
    typography: "{typography.edge-code}"
    rounded: "{rounded.inner}"
    padding: "2px 8px"
  tag-kind:
    backgroundColor: "{colors.sheet}"
    textColor: "{colors.ink-soft}"
    rounded: "{rounded.inner}"
    padding: "2px 8px"
  planned-label:
    backgroundColor: "transparent"
    textColor: "{colors.mute}"
    rounded: "{rounded.inner}"
    padding: "1px 6px"
  nav-group-label:
    textColor: "#77776f"
    typography: "{typography.group-label}"
    padding: "18px 30px 6px"
  approval-gate:
    backgroundColor: "{colors.sheet}"
    rounded: "{rounded.base}"
    padding: "16px 18px"
  diff:
    backgroundColor: "{colors.paper}"
    textColor: "{colors.ink}"
    rounded: "{rounded.base}"
    padding: "10px 12px"
  timing-bar:
    backgroundColor: "{colors.line}"
    rounded: "{rounded.hair}"
    height: "6px"
    width: "150px"
  log:
    backgroundColor: "{colors.rebate}"
    textColor: "#d9d9d2"
    rounded: "{rounded.base}"
    padding: "14px 16px"
---

# Design System: OpenBake

## Overview

**Creative North Star: "The Contact Sheet"**

Every workspace, server and run is a numbered frame on one photographer's contact sheet. The sheet is warm-neutral and quiet; frames sit in a strict table with their edge code (`01A`, `S01`, `148`) printed in amber mono at the left, the way a film's rebate numbers each exposure. The only expressive mark in the whole system is a hand-looped red grease-pencil ring, drawn around the one row, alert or approval gate that needs a human. Everything else is ink on paper.

The left edge is a black film-rebate rail with sprocket holes running down both sides, nav items grouped under small uppercase group labels, and amber edge-code counts beside each item. It is the world's material, not decoration: the rail is where the strip lives, the sheet is where the prints are laid out. Density is operational: rows carry name, path, profile, digest, state, step timing and a split-button action without crowding, because type does the hierarchy and color is held back for state. Runs read as a step log grouped by tool, and a run that needs a person stops at an approval gate drawn inside that log.

The system refuses the white-canvas, purple-accent card grid of DevPod and Docker Desktop. Depth is almost absent; panels are paper on a slightly darker sheet with a hairline, and only floating layers (menus, toasts) lift.

**Key Characteristics:**
- Black sprocket rail (232px) against a warm sheet; nav grouped (unlabeled daily group, then Setup, Admin); amber edge-code numerals for frame IDs and counts.
- Ink is the primary action color; amber means in progress; pencil red means it needs you; green means healthy; waiting for a person is drawn in ink, not a new hue.
- The grease-pencil ring is the single signature mark, used only on rows, alerts and live approval gates that need attention.
- Step-timing bars are measured data: segment width is real seconds on one shared scale per surface.
- Archivo across its width axis (narrow for nav, tabs, group labels and table headers); JetBrains Mono only for machine strings.
- Anything shown that is not built yet carries a dashed "planned" label; the prototype never implies a command exists when it does not.

## Colors

A near-monochrome ink-and-paper palette with three state colors that each mean exactly one thing.

### Primary
- **Print Ink** (`ink`): primary buttons, headings, body text, active tab underline, focus outline, completed step dots and timing segments, checkbox and switch accent. Ink, not a hue, is the action color. Ink also draws "waiting for a person": the hollow ink ring of a waiting run and the hatched ink cap on its timing bar.

### Secondary
- **Edge-Code Amber** (`amber`): in-progress state only (creating/starting/stopping dots, the live striped timing segment, the spinning step ring), the rail's edge-code counts, the IDE "Open" button on the black connect strip, and text selection. On light grounds amber text uses **Darkroom Amber** (`amber-ink`) for legibility: frame, server and run IDs, tab counts, plan step numbers, profile meta.
- **Amber Wash** (`amber-wash`, border `#f3dfa6`): the informational banner when a form is prefilled from a clone or template.

### Tertiary
- **Grease-Pencil Red** (`pencil`): attention and destruction only. Failed and drift states, the plain-language "why" line under them, the pencil ring stroke, the approval-gate heading, invalid inputs, the danger button, the delete panel heading, failed-result cells ("lose") in schedules, secrets and variable checks, removed lines in a diff, secret-looking env warnings. Panels that hold an error (an unreachable repository, a broken inventory) swap their hairline for a pale red border (`#f0c8c4`, shared with the danger panel). On the rebate the red lifts to `#ff8a80`: raw-log error lines and the rail's "N need you" count.
- **Fix Green** (`fix-green`): healthy only. The running dot, "Home kept" in survival tables, passed checks and check icons, added lines and add counts in a diff; `#6fc08f` / `#8fd1a6` on the black rail and log.

### Neutral
- **Contact Sheet** (`sheet`): the page ground behind everything, table header bands, copy-field and tag fills.
- **Paper** (`paper`): panels, inputs, list tables, menus, alerts; one step lighter than the sheet.
- **Film Rebate** (`rebate`) and **Raised Rebate** (`rebate-raised`): the rail, the dark connect strip, raw logs, toasts; the active nav row. Rail text runs `#e9e9e4` (primary), `#bdbdb6` (nav), `#8d8d86` (foot), `#77776f` (nav group labels).
- **Soft Ink** (`ink-soft`): secondary strong text (owners, copy-button labels, alert body, diff summaries); the darker border of server and OpenTofu kind tags.
- **Mute** (`mute`): ledes, sub-lines, table headers, step-log group labels, durations, "planned" labels.
- **Hairline** (`line`) and **Rule** (`line-strong`): row dividers and panel borders; input, ghost button, tab-bar, approval-gate and dashed "planned" borders.
- **Idle** (`idle`): stopped and rejected dots, disabled menu items. Never text that must be read.

### Named Rules
**The Three Signals Rule.** Amber means in progress, pencil red means it needs you, green means healthy. Waiting for a person is drawn in ink, never a fourth state hue. No state color is used decoratively, and no fourth hue enters the palette.

**The One Mark Rule.** Pencil red is the only expressive color. If a screen has nothing failing, drifting or destructive, it has no red at all.

## Typography

**Display Font:** Archivo (variable, weight 100-900, width 62-125%; self-hosted woff2) with system-ui fallback
**Body Font:** Archivo
**Label/Mono Font:** JetBrains Mono (400-600, self-hosted) with ui-monospace fallback

**Character:** A sturdy grotesque that narrows for navigation and labels the way film-stock lettering does, paired with a mono that only ever carries what a machine would print. Tabular numerals are on globally.

### Hierarchy
- **Display** (700, 30px, 1.15, -0.02em): page titles, followed inline by a 14px mute meta ("8 on local") or a 14px amber-ink mono edge code ("02A").
- **Headline** (700, 17px): panel titles; 24px for the empty-state invitation.
- **Title** (650, 15px): workspace names in frame rows; 15px semibold narrow (width 80-85%) for rail nav and tabs.
- **Body** (400, 14px, 1.45): everything else; ledes capped at 68ch, alert copy at 72ch. Sub-lines 13px mute.
- **Label** (600, 12px, uppercase, 0.06em, width 85%): table column headers (frame, list and mini tables) only.
- **Group Label** (600, 11px, uppercase, 0.08em, width 85%): the rail's nav group names (Setup, Admin) and the tool groups in a run's step log (OpenTofu, Inventory, Ansible). They name a group of rows below them; they never sit above a headline.
- **Code** (JetBrains Mono 12.5px; 12px inside sub-lines, edge codes and diffs): commands, paths, digests, image refs, ports, sizes, durations, frame IDs, counts. Summary numbers are mono 600: 15px in a diff summary ("+1 to add"), 18px in a repository's counts row.

### Named Rules
**The Machine Strings Rule.** Mono is for strings a machine produced or will consume: code, IDs, paths, digests, sizes, durations, counts, scope chips. Human sentences, state names, buttons and word-tags (template kinds, agent names, "planned") are always Archivo.

**The Width Axis Rule.** Hierarchy in chrome comes from Archivo's width axis and weight, not from size jumps: narrow semibold for nav, tabs, crumbs and headers; normal width for content.

## Layout

A two-column grid: fixed 232px rail, then the sheet with 36px top / 48px side padding and a 1320px max width. Detail and form pages split the sheet into a fluid main column and a 380px side column (32px gap); the form's plan column is sticky at 24px. Form sections are a 200px header column beside fields, divided by a rule with 24px above.

Rhythm runs in small, even steps (6, 10, 12, 16, 24, 28, 32, 48px); panel-to-panel gaps are 16px, a panel directly under the page title starts 26px down, frame rows pad 15px vertically. The frame table is the primary layout: frame / name / profile or template / state / step timing / actions, right-aligned actions. Workspaces, servers and runs all use it. Setup pages (templates, secrets, runners, agents, schedules) use the bordered list table; repositories and inventories stack one panel per item. Server and run detail reuse the main-plus-380px split: hosts and runs (or the step log) on the left, key-value details on the right.

Responsive: below 1100px the side column stacks and the profile and timing columns drop. Below 780px the rail becomes a top bar with horizontally scrolling nav, no sprocket edges and no group labels; the frame ID moves inline before the name, frame rows become a two-column grid with actions spanning the right, list tables scroll sideways instead of wrapping, and every two-column form, survival and inventory grid collapses to one column (repository headers stack too).

## Elevation & Depth

Flat by tone. Depth is the step from sheet (`#f6f6f2`) to paper (`#ffffff`) plus a 1px hairline; panels, tables and alerts never cast shadows. Inside a panel the step runs the other way: the approval gate and copy fields sink to sheet, and the diff inside a gate rises back to paper. Only layers that float above the sheet lift.

### Shadow Vocabulary
- **Menu** (`box-shadow: 0 12px 32px -8px rgba(18,18,18,.25), 0 2px 6px rgba(18,18,18,.08)`): split-button dropdown menus.
- **Toast** (`box-shadow: 0 10px 30px -10px rgba(0,0,0,.4)`): ink toasts, bottom right.
- **Focus halo** (`box-shadow: 0 0 0 3px rgba(18,18,18,.08)`; red variant `rgba(215,38,30,.1)` for invalid): inputs only.

### Named Rules
**The Flat Sheet Rule.** Anything that sits on the sheet is flat. A shadow means the element floats over the sheet and will go away (menu, toast).

## Shapes

Gently squared: one base radius (6px) for buttons, inputs, panels, alerts, copy fields, approval gates, diffs, the connect strip and the log; 4px for items inside a container (menu rows, segmented-control buttons, tags, "planned" labels); 2px for rail details (sprocket strips, brand mark); 1px for timing bars; circles only for status dots, avatars and machine step icons. A gate step's icon is squared (3px) so a person's decision reads differently from a machine step. Split buttons square off their joined edges. Borders are 1px hairlines; dashes mean "not yet": a 1.5px dashed rule marks the empty state and waiting steps, a 1px dashed rule the "planned" label.

The pencil ring is the one free-hand shape: an open, slightly irregular loop that overshoots its start with a short tail, stroked 2.6px round-capped, stretched non-uniformly to wrap the full row or alert, and drawn on with a left-to-right clip reveal (0.8s).

## Components

### Buttons
Ink-solid and decisive; every action names exactly what it does.
- **Shape:** gently squared (6px), 38px tall, 16px side padding; small variant 32px / 12px / 13px text. Icon + label with an 8px gap.
- **Primary:** ink fill, white text; hover lifts to `#2b2b29`; active nudges down 1px.
- **Ghost:** transparent with a `line-strong` border; hover turns the border ink and the fill paper.
- **Danger:** pencil fill, hover `#b81f18`; stays disabled until the workspace name is typed.
- **On the rebate:** amber fill with ink text, hover `#ffbd1f` (the IDE Open button on the black connect strip).
- **Focus:** 2px ink outline, 2px offset, on every interactive element.

### Split Button (row actions)
The state-dependent action on each frame row: the default action as the left half, a chevron half opening a menu of the rest. Running rows show solid ink "Open IDE"; every other state shows the ghost (paper) variant with its own default (Fix & retry, Follow progress, Start, Repair). Templates use the same pattern ("Use"). The menu is a paper sheet with the Menu shadow, 6px padding, 4px item radius, mono key hints at the right, a hairline separator, and destructive items in pencil red; it fades and drops 4px in (0.16s).

### Tabs
Narrow semibold 15px mute labels on a `line-strong` baseline; the selected tab turns ink with a 2px ink underline. Each carries an amber-ink mono count ("Yours 05"). Tabs render the same whether they switch in place (buttons) or filter by URL (links, as on Templates: All / Workspaces / Servers / Images).

### Frame Table
The contact sheet itself. Uppercase narrow column headers, rows divided by hairlines, a faint paper wash on hover. Left cell is the amber-ink mono frame ID (`01A` for workspaces, `S01` for servers, the run number for runs); then name (15px/650) with a mono sub-line; profile or template with a short digest; state; step timing; split button. Team rows mute their text and show a ghost "View". Rows that need the user get the pencil ring.

### State Indicator
An 8px dot plus a semibold state name: green running (and succeeded runs), amber pulsing (1.4s) for creating/starting/stopping and running runs, grey stopped (and rejected runs), solid red failed, hollow red ring for drift, hollow ink ring for "Waiting for approval". Failed and drift add a 13px pencil-red "why" line in plain language.

### Step Timing Bar
A 150 x 6px hairline-grey track; each step is a segment whose width is its real duration on one shared seconds scale, so rows compare at a glance (runs: two minutes fill the bar, and the label says when it is capped). Done segments ink, the failing step red, the live step an amber stripe that crawls; a run waiting at a gate ends in a 14px ink hatch (2px ink, 3px gap). Label beneath: "last run · 23s".

### Step Log
The run detail's ordered list of steps inside a "Steps" panel. Steps are grouped by tool under Group Labels (OpenTofu, Inventory, Ansible). Each row: a 22px icon column, the step name in semibold with a 13px mute detail line, and mono duration with its own segment at the right. Machine step icons are circles (ink check, amber spinning ring, dashed waiting, red cross). Gate steps use the same states with a squared icon: approved shows "Approved by …", rejected "Rejected by …. Nothing was changed.", a not-yet-reached gate "A person approves here". A collapsible "Raw log" sits under the list.

### Approval Gate (signature)
When a run reaches a gate it stops and the step expands into a live gate, ringed in grease pencil: a sheet-toned inset (1px `line-strong`, 6px radius, 16px 18px padding) whose heading ("Approve the OpenTofu plan") and gate icon are pencil red. Beneath: a diff summary, the diff itself, a 13px mute note (who asked, expiry, who may approve), then actions: ink "Approve and apply/run", ghost "Reject", ghost "Copy command" with a "planned" label when no make target exists yet. Agents may request a run; only the gate's ink button, pressed by a person, continues it.

### Diff
- **Summary:** a row of counts with 24px gaps, each a mono 600 15px number then words ("+1 to add · 0 to change · 0 to destroy"); added counts green, zero counts ink.
- **Body:** a paper block with a hairline border, 6px radius, 10px 12px padding, mono 12px at 1.7 line height, wrapping. Removed lines pencil red, added lines green, context ink. Used inside gates and in the drift panel, where it is followed by the two honest choices (restore, or keep it via pull request).

### Grease-Pencil Ring (signature)
A red hand-drawn loop around the whole frame row, attention alert or live approval gate that needs the user, and nowhere else. The alert inside it keeps a paper ground and hairline border; only its heading and icon turn pencil red. The ring never marks success, selection of ordinary options, or decoration.

### Tags
- **Chip** (default): sheet fill, hairline border, 4px radius, 2px 8px, mono 12px in soft ink; for machine words such as scopes and profile names.
- **Kind tag:** the same chip set in Archivo 600 12px at 85% width, no wrapping; names what a template or inventory is (Workspace, Server, Image; Docker host, Static, From OpenTofu, File in repository). Server and OpenTofu kinds take a soft-ink border; image and file kinds drop the fill.
- **Agent tag:** Archivo 600 with a 13px bot icon, marking a run or credential that belongs to an agent rather than a person.

### Planned Label
A small inline marker for anything the UI shows that is not built yet: 11px Archivo 600 at 85% width, mute, 1px dashed `line-strong` border, 4px radius, 1px 6px padding. It follows the label of a "Copy command" button, or sits at the right end of a copy field whose command has no make target yet.

### Mini Table
The table used inside panels (hosts, a server's runs, variables): no outer border, 13.5px text, 8px 10px 8px 0 cells divided by hairlines, Label-style headers when present. The variables variant fixes its column widths (22 / 22 / 34%).

### Switch
A native checkbox in the ink accent followed by an On/Off word in 13px semibold; used for enabling schedules in their row, beside a ghost "Run now".

### Cards / Containers
- **Corner Style:** 6px.
- **Background:** paper on sheet.
- **Shadow Strategy:** none (Flat Sheet Rule).
- **Border:** 1px `line`; the danger panel and panels holding an error (unreachable repository, broken inventory) use `#f0c8c4`.
- **Internal Padding:** 22px 24px; panel titles 17px with a mute aside at the right.
Panels stack with 16px gaps and are never nested; within a panel, structure comes from key-value grids, mini tables, hairline-divided lists and copy fields. A repository panel ends in a counts row (hairline above, 32px gaps, mono 18px numbers over mute words). An inventory panel is a disclosure: its summary line holds a kind tag, the name, a mute format and a right-aligned aside; open, it splits into two columns (resolved hosts, source) under a hairline.

### Inputs / Fields
- **Style:** 40px, paper fill, `line-strong` border, 6px radius, 12px padding; labels 13px semibold above, help 12.5px mute below. Multiline env fields are mono.
- **Focus:** ink border plus a soft ink halo.
- **Error:** pencil border plus a soft red halo.
- **Copy field:** sheet-filled mono command with a bordered "Copy" button joined on the right.
- **Segmented control and profile cards:** paper with `line-strong` borders; selected is ink (filled segment, or ink double border with a round ink check badge).

### Navigation (rail)
Black rebate with sprocket strips 7px in from each edge. Brand: amber outlined frame mark plus "OpenBake" 20px bold, an amber status line beneath ("local · 5 of 8 yours"). Nav is grouped: the daily group (Workspaces, Servers, Runs, Schedules) has no label; Setup and Admin groups open with a Group Label in `#77776f` (18px above, 6px below). Nav rows (8px 30px): icon, narrow semibold label, amber mono zero-padded count right; when something needs the user, the count becomes "N need you" in Archivo 600 `#ff8a80`. Hover `#1c1c1b`, current `rebate-raised` with white text. The foot holds the host picker, Docker health in green, disk usage and a prototype notice. On mobile the group labels drop and the nav scrolls sideways with the current item centred.

### Raw Log
Rebate-black block, `#d9d9d2` mono 12px at 1.7 line height, max 240px with scroll; the command line in amber, errors in `#ff8a80`, success in `#8fd1a6`.

## Do's and Don'ts

### Do:
- **Do** print every frame ID and count as an edge code: JetBrains Mono, amber on the rail, amber-ink (`#8a5f00`) on the sheet, zero-padded ("05", "02A").
- **Do** reserve the grease-pencil ring for rows and alerts that need the user to act, and pair it with a plain-language "why" line and a fix action.
- **Do** draw step timing to a shared seconds scale so bars are comparable across rows.
- **Do** make the row's default action depend on its state and put the rest behind the split button's chevron.
- **Do** set commands as copy fields (sheet-filled mono with a joined Copy button) wherever an action has a terminal equivalent.
- **Do** keep depth tonal: paper on sheet with a 1px hairline (Flat Sheet Rule).
- **Do** stop a run at its gate inside the step log, ring the live gate, and show the diff before the approve button.
- **Do** mark every command, button or field that has no built make target with the dashed "planned" label; never present an unbuilt command as runnable.

### Don't:
- **Don't** use pencil red for anything that isn't attention or destruction; no red accents, red links or red selection.
- **Don't** use amber for anything but in-progress state and edge codes; no amber decoration on the sheet.
- **Don't** set human sentences, state names or button labels in mono.
- **Don't** nest panels inside panels, or shadow anything that sits on the sheet.
- **Don't** bring back the white-canvas, purple-accent card grid; workspaces are table rows on the sheet, not cards.
- **Don't** add a second expressive mark (glows, colored badges, gradient fills) beside the pencil ring; the sprocket strips, the live amber stripe and the ink gate hatch are the only patterned elements, and all three are the world's film material.
- **Don't** give "waiting for approval" its own hue; it is ink (hollow ring, hatch) so the three signals keep one meaning each.
