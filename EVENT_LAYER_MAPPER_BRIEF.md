# Event Layer Mapper — Full Project Brief
> AutoCAD 2026 HTML Palette Tool  
> For handoff to Cursor agent

---

## 1. Project Overview

This tool automates the post-export DWG cleanup and semantic layer assignment workflow for a federated BIM model of a live events venue. The model is a full federated BIM file combining architectural, structural, MEP, and events-specific disciplines. The output DWG is not a documentation drawing — it is an operational document used by events production staff to plan audio, lighting, rigging, power, seating, and staging.

The core problem is: Revit exports a DWG where all geometry is flat, all linked models are wrapped as blocks, and all layer assignment is lost or generic. This tool takes that raw export and transforms it into a correctly layered, clean, operational drawing — with minimal steps for the end user.

The tool must be operable by a non-technical user (the user's manager) with no AutoCAD scripting knowledge. The interface must be a docked HTML Palette inside AutoCAD 2026.

---

## 2. Tech Stack

| Layer | Technology |
|---|---|
| AutoCAD interface | HTML Palette (AutoCAD 2026) |
| UI | HTML / CSS / JavaScript (single palette) |
| AutoCAD bridge | AutoLISP — registers and drives the palette, executes drawing operations |
| Config persistence | JSON (ruleset save/load) |
| Ruleset export | JSON + CSV |
| Entry point | `load.lsp` — dragged into AutoCAD once, then auto-loads on startup |

---

## 3. File Structure

```
EventLayerMapper/
├── load.lsp                  ← Entry point. Registers palette, sets up autoload.
├── bridge.lsp                ← All LISP functions called by the HTML UI via invokeAction
├── ui/
│   ├── palette.html          ← Main palette UI
│   ├── palette.js            ← UI logic, state management, bridge calls
│   └── palette.css           ← Styling
└── config/
    ├── default_rules.json    ← Shipped default ruleset based on layer schema
    └── layer_schema.json     ← Full layer definitions (colour, lineweight, linetype)
```

### Loading Mechanism
- `load.lsp` is dragged into AutoCAD once by the user
- It registers the HTML palette using `acet-ui-html-palette` or equivalent AutoCAD 2026 palette API
- It loads `bridge.lsp` which exposes all LISP command functions
- After first load, the palette is saved to the workspace and persists on restart
- **The end user never needs to load anything again after initial setup**

---

## 4. Workflow & UI Specification

The palette has three zones:
1. **Persistent Pre-Process Bar** (always visible, top)
2. **Main Tabbed Workspace** — Tab 1: Blocks, Tab 2: Rules
3. **Persistent Footer** — Run Engine, Apply to Drawing, Status Log

---

### 4.1 Pre-Process Bar

This is the first step in every session. It must be completed before the main workspace is usable. Controls are always visible above the tabs.

#### Linked Block List
- Displays a list of block definition names that are identified as top-level linked Revit model blocks
- These are the only blocks that get exploded — one level deep only
- Linked model blocks follow a consistent naming convention matching the source Revit filenames (e.g. `ARC-Architectural_v3.rvt`, `STR-Structure_Issue4.rvt`)
- The list is editable: items can be added, removed, and multi-selected

#### Controls
- **`[+ Pick from Drawing]`** — suspends the palette, prompts user to click a block in the drawing, reads its block definition name, adds it to the list
- **`[- Remove Selected]`** — removes selected items from the list (multi-select supported)
- List supports multi-select via shift-click and ctrl-click

#### Run Pre-Process Button
Single `[▶ RUN PRE-PROCESS]` button executes the following sequence via LISP, in order:

1. **Explode linked model blocks** — finds all block references in modelspace whose definition name matches an entry in the linked block list. Explodes each one exactly one level deep. Does NOT recurse. Does NOT touch paper space / layouts.

2. **Normalise all entities** — iterates every entity in modelspace (block references, lines, polylines, arcs, circles, solids, meshes, 3D faces, hatches, text, etc.) and sets:
   - Layer → `0`
   - Colour → `BYLAYER`
   - Linetype → `BYLAYER`
   - Lineweight → `BYLAYER`
   - This includes geometry nested inside block definitions (walk all block defs, normalise their contents)

3. **Purge** — runs a full purge of all purgeable block definitions, layers, linetypes, styles. Removes residual bloat left by the explosion step.

A status summary is written to the log after each step completes.

---

### 4.2 Tab 1 — Blocks

This is the primary workspace. It has two states: **pre-engine** (browsing) and **post-engine** (results review).

#### Block List Display

- Displays all block definitions present in modelspace after pre-processing
- **Default view: Grouped** — blocks are grouped by name similarity
  - Similarity grouping uses prefix/stem matching (e.g. `system_panel_2893` and `system_panel_8389` → group `system_panel`)
  - Each group shows: group name, instance count, assigned layer (post-engine)
  - Groups are collapsible/expandable
- **Toggle: Flat list** — shows every block individually, unsorted
- **Search bar** — filters list by name in real time
- **Filter dropdown** (post-engine only) — filter by assigned layer, unmatched, overridden

#### Selection
- Click to select a group or individual block
- Shift-click for range select
- Ctrl-click for non-contiguous multi-select
- Drag-box select mode (button to activate)
- Select all button

#### Pre-Engine State
- No layer column shown
- Groups display name and count only
- An `[UNMATCHED]` group is not shown yet

#### Post-Engine State
- Each group/block shows its assigned target layer
- `[UNMATCHED ⚠]` group surfaced at top in warning colour for any blocks with no rule match
- **`[Override Layer ▾]`** dropdown — assigns a manual layer to all selected blocks, bypassing rules
- Manual overrides are visually flagged (e.g. italic or badge)

---

### 4.3 Tab 2 — Rules

The semantic filtering engine configuration. Rules map block name wildcard patterns to target output layers.

#### Rule List
Each rule is a row with:
- `⠿` drag handle — drag to reorder priority (top = highest priority)
- Pattern field — wildcard string, case-insensitive (e.g. `*truss*`, `*motor*`)
- Target layer — dropdown populated from the layer schema
- Delete button `✕`
- The catch-all rule `*` → `ARCH - CONTEXT` is always locked at the bottom and cannot be deleted or moved

#### Rule Weighting
- Default mode: **Specificity-auto** — longer/more specific patterns automatically win over shorter ones when two rules match the same block name
- Override mode: **Manual priority** — rule order in the list determines priority, drag to reorder
- Toggle between modes via a segmented control

#### Reference Block Finder
- `[🔍 Find reference block]` — suspends palette, user clicks a block in the drawing
- Reads the block definition name
- Opens a suggestion dialog: "Block name is `chain_motor_1T_4823` — suggested pattern: `*chain_motor*` → assign to layer: [dropdown]"
- User confirms or edits, rule is added to the list

#### Ruleset Persistence
- `[💾 Save ruleset]` — saves current rules to a named `.json` file (file picker)
- `[📂 Load ruleset]` — loads a `.json` ruleset file
- `[Export CSV]` — exports rules as CSV (pattern, layer columns)
- On palette load, the last used ruleset is auto-loaded

---

### 4.4 Footer — Engine & Apply

#### Run Engine
- `[▶ RUN ENGINE]` button
- Executes the matching logic against all blocks in modelspace
- Applies wildcard rules to block definition names
- Results are written to internal state — **nothing is changed in the drawing yet**
- Switches Blocks tab to post-engine state
- Status log shows match summary: X blocks matched, Y unmatched, Z layers assigned

#### Apply to Drawing
- `[✔ APPLY TO DRAWING]` button — only enabled after engine has run
- Commits all layer assignments (and manual overrides) to the actual DWG
- Creates any layers that don't yet exist, using properties from the layer schema
- Sets layer colour, linetype, lineweight per schema definition
- Status log confirms completion

#### Status Log
- Collapsed by default, expandable
- Timestamped per-operation entries
- Colour coded: grey = info, green = success, orange = warning, red = error
- Clearable

---

## 5. Layer Schema

The following layers constitute the full output schema. The tool must create any missing layers with the exact properties defined here when Apply to Drawing is run.

| Layer Name | Colour | Linetype | Lineweight | Transparency | Plot |
|---|---|---|---|---|---|
| `0` | 8 | Continuous | 0.05mm | 0 | Yes |
| `ARCH - CONTEXT` | 8 | Continuous | 0.05mm | 0 | Yes |
| `AV - AUDIO` | Red | Continuous | 0.13mm | 0 | Yes |
| `AV - FLOORPIT` | Red | Continuous | 0.18mm | 0 | Yes |
| `AV - VISION` | Red | Continuous | 0.13mm | 0 | Yes |
| `AV - VISION_DIVIDED` | Red | Continuous | 0.13mm | 0 | Yes |
| `EVT - SEATS_TPP_DIVIDED` | White | Continuous | Default | 0 | Yes |
| `EVT - SEATS_TPP_FULL` | White | Continuous | 0.05mm | 0 | Yes |
| `EVT - SEATS_TPP_PERMA` | White | Continuous | 0.13mm | 0 | Yes |
| `EVT - STAGE` | White | Continuous | 0.13mm | 0 | Yes |
| `EVT- SEATS_TPP_RISER` | White | Continuous | 0.13mm | 0 | Yes |
| `FIRE - SERVICES` | 80 | Continuous | 0.09mm | 50 | Yes |
| `LX - BARS` | Cyan | Continuous | 0.09mm | 0 | Yes |
| `LX - HOUSE` | Cyan | Continuous | 0.09mm | 0 | Yes |
| `OPWALL - ALL` | White | Continuous | 0.18mm | 0 | Yes |
| `OPWALL - STORAGE` | White | Continuous | 0.18mm | 0 | Yes |
| `PWR - GENERAL` | Magenta | Continuous | 0.05mm | 0 | Yes |
| `RIG - ACCESSHATCH` | Yellow | Continuous | 0.09mm | 0 | Yes |
| `RIG - DRAPETRUSS` | Yellow | Continuous | 0.09mm | 0 | Yes |
| `RIG - GENERAL` | Yellow | Continuous | 0.09mm | 0 | Yes |
| `RIG - POINTS` | Yellow | Continuous | 0.09mm | 0 | Yes |
| `RIG - TRUSS` | Yellow | Continuous | 0.09mm | 0 | Yes |
| `ANNO - ANNOTATION` | 153 | Continuous | Default | 0 | Yes |
| `ANNO - 00_GUIDES` | 80 | Beca DASHED | Default | 0 | No |
| `ANNO - BREAKLINE_HATCH` | White | Continuous | 0.18mm | 0 | Yes |
| `ANNO - BREAKLINES` | Red | Beca HIDDEN2 | 0.18mm | 0 | Yes |
| `ANNO - Defpoints` | Magenta | Continuous | Default | 0 | No |
| `ANNO - DIMS` | 153 | Continuous | 0.13mm | 0 | Yes |
| `ANNO - GRID HEADS` | 9 | Continuous | 0.13mm | 0 | Yes |
| `ANNO - GRIDS` | 9 | Grid Line | 0.25mm | 0 | Yes |
| `ANNO - LEVEL_HEADS` | 9 | Continuous | Default | 0 | Yes |
| `ANNO - LEVELS` | 9 | Continuous | Default | 0 | Yes |
| `ANNO - TITLEBLOCK_BORDERLINES` | 1 | Continuous | Default | 0 | Yes |
| `ANNO - TITLEBLOCK_DRAWINGTITLE_TEXT` | 250 | Continuous | Default | 0 | Yes |
| `FP - CONTEXT` | 8 | Continuous | 0.05mm | 0 | Yes |
| `RCP - CONTEXT` | 8 | Continuous | 0.05mm | 0 | Yes |
| `SECTION - BACKGROUND` | 9 | Continuous | 0.05mm | 50 | Yes |
| `SECTION - FOREGROUND` | 8 | Continuous | 0.05mm | 0 | Yes |

> **Note on custom linetypes:** `Beca DASHED` and `Beca HIDDEN2` are custom linetypes. The tool should attempt to load them if present in the drawing; if not found, fall back to `DASHED` and `HIDDEN2` respectively and log a warning.

### Discipline Colour Coding Summary
| Prefix | Discipline | Colour |
|---|---|---|
| `ARCH` | Architecture / Context | 8 (dark grey) |
| `AV` | Audio Visual | Red |
| `EVT` | Events / Seating | White |
| `FIRE` | Fire Services | 80 (grey, 50% transparent) |
| `LX` | Lighting | Cyan |
| `OPWALL` | Operable Walls | White |
| `PWR` | Power | Magenta |
| `RIG` | Rigging | Yellow |
| `ANNO` | Annotation | Various |
| `FP` | Floor Plan Context | 8 |
| `RCP` | Reflected Ceiling Plan | 8 |
| `SECTION` | Section Views | 8/9 |

---

## 6. Default Ruleset

This is the shipped `default_rules.json` — a starting point based on known family naming conventions in the federated model. Users can modify, save, and load their own rulesets. Rules are evaluated top-to-bottom, first match wins (in specificity-auto mode, longer patterns win ties).

```json
[
  { "pattern": "*truss*",           "layer": "RIG - TRUSS" },
  { "pattern": "*drape*truss*",     "layer": "RIG - DRAPETRUSS" },
  { "pattern": "*chain*motor*",     "layer": "RIG - GENERAL" },
  { "pattern": "*hoist*",           "layer": "RIG - GENERAL" },
  { "pattern": "*rigging*point*",   "layer": "RIG - POINTS" },
  { "pattern": "*access*hatch*",    "layer": "RIG - ACCESSHATCH" },
  { "pattern": "*speaker*",         "layer": "AV - AUDIO" },
  { "pattern": "*subwoofer*",       "layer": "AV - AUDIO" },
  { "pattern": "*array*",           "layer": "AV - AUDIO" },
  { "pattern": "*amplifier*",       "layer": "AV - AUDIO" },
  { "pattern": "*screen*",          "layer": "AV - VISION" },
  { "pattern": "*projection*",      "layer": "AV - VISION" },
  { "pattern": "*led*wall*",        "layer": "AV - VISION" },
  { "pattern": "*floor*pit*",       "layer": "AV - FLOORPIT" },
  { "pattern": "*luminaire*",       "layer": "LX - BARS" },
  { "pattern": "*light*fixture*",   "layer": "LX - BARS" },
  { "pattern": "*lx*bar*",          "layer": "LX - BARS" },
  { "pattern": "*house*light*",     "layer": "LX - HOUSE" },
  { "pattern": "*outlet*",          "layer": "PWR - GENERAL" },
  { "pattern": "*distro*",          "layer": "PWR - GENERAL" },
  { "pattern": "*powerlock*",       "layer": "PWR - GENERAL" },
  { "pattern": "*socapex*",         "layer": "PWR - GENERAL" },
  { "pattern": "*operable*wall*",   "layer": "OPWALL - ALL" },
  { "pattern": "*partition*",       "layer": "OPWALL - ALL" },
  { "pattern": "*opwall*storage*",  "layer": "OPWALL - STORAGE" },
  { "pattern": "*stage*",           "layer": "EVT - STAGE" },
  { "pattern": "*riser*",           "layer": "EVT- SEATS_TPP_RISER" },
  { "pattern": "*seat*perma*",      "layer": "EVT - SEATS_TPP_PERMA" },
  { "pattern": "*seat*",            "layer": "EVT - SEATS_TPP_FULL" },
  { "pattern": "*sprinkler*",       "layer": "FIRE - SERVICES" },
  { "pattern": "*fire*",            "layer": "FIRE - SERVICES" },
  { "pattern": "*",                 "layer": "ARCH - CONTEXT" }
]
```

---

## 7. LISP Functions Required (bridge.lsp)

The following LISP functions must be exposed and callable from the HTML palette via `invokeAction` or equivalent AutoCAD 2026 palette bridge mechanism:

| Function | Description |
|---|---|
| `elm-pick-block` | Suspends palette, prompts user to select a block in drawing, returns block definition name |
| `elm-run-preprocess` | Executes explode → normalise → purge sequence. Accepts linked block name list as argument. Returns status log entries. |
| `elm-get-all-blocks` | Returns list of all block definition names and instance counts from modelspace |
| `elm-run-engine` | Accepts ruleset JSON, runs matching against all blocks, returns results map (block name → layer) |
| `elm-apply-layers` | Accepts final assignments map (including manual overrides), creates layers per schema, assigns block refs to layers |
| `elm-ensure-layers` | Creates all layers from schema if not present (used as a pre-flight step) |

---

## 8. Key Constraints & Edge Cases

- **Modelspace only** — all operations are strictly confined to modelspace (`*Model_Space`). Paper space layouts, viewports, and title blocks must not be touched under any circumstances.
- **One-level explode only** — linked model blocks are exploded exactly one level. Nested family blocks inside them are NOT exploded and must retain their block definition name and structure.
- **No geometry destruction** — the normalise step changes entity properties only. It does not delete, move, or modify geometry.
- **Layer creation** — if a target layer does not exist when Apply is run, it must be created with the exact properties from the layer schema before assignment.
- **Custom linetypes** — `Beca DASHED` and `Beca HIDDEN2` may not exist. Fall back gracefully, log the warning, do not crash.
- **2D and 3D** — the tool must work on both 2D plan/section exports and 3D model exports without any mode switching.
- **Undo safety** — the Apply to Drawing step should be wrapped in a single undo group so the entire operation can be undone with one `Ctrl+Z`.
- **Block name case** — all wildcard matching must be case-insensitive.
- **Performance** — federated models can produce DWGs with thousands of block instances. The LISP engine and block list UI must handle 5000+ block references without hanging. Consider chunked processing with progress feedback.

---

## 9. UI Design Notes

- Dark theme to match AutoCAD's default dark UI
- Accent colour: `#00AEEF` (AutoCAD cyan)
- Warning colour: `#FFA500`
- Error colour: `#FF4444`
- Success colour: `#44CC44`
- Font: system-ui / sans-serif, small (11-12px) to fit palette width
- Palette minimum width: 280px, designed for ~320px docked
- All interactive elements must have clear hover/active states
- The Run Pre-Process and Apply to Drawing buttons should be visually distinct and prominent — these are destructive/committing actions
- The Rules tab drag-to-reorder should use a standard sortable list interaction
- Grouped block list expand/collapse should be smooth and fast even with large lists (virtualised list rendering recommended)

---

## 10. Out of Scope

- Revit-side automation (export is manual, export settings are already configured by the user)
- Batch processing of multiple DWG files
- Xref handling (linked models are exported as blocks, not xrefs — this is a Revit export setting already in place)
- Any modification to paper space, layouts, or viewports
- Any network/cloud sync of rulesets
