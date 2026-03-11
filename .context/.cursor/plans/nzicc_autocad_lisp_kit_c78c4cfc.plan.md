---
name: NZICC AutoCAD LISP Kit
overview: "Create six independent LISP files for the NZICC Revit-to-DWG pipeline: explode-by-name, zero-to-layer0, export block index, apply layer map, and two layer-schema commands (export/import). Each file will be single-responsibility, vanilla AutoCAD compatible, model-space only, with clear summaries and error handling."
todos: []
isProject: false
---

# NZICC AutoCAD LISP Automation Kit

## Summary of Clarifications Applied

- **Unsaved DWG**: Scripts 3 and 5 Export show error and require user to save first
- **Script 5**: Split into two commands → **6 LISP files** total (05 export, 06 import)
- **Xref layers**: Always export all layers (no skip option)
- **Script 1 patterns**: Start with empty list; user adds patterns
- **AutoCAD**: 2015+ (Transparency supported)

---

## File and Command Mapping


| File                             | Command               | Purpose                                       |
| -------------------------------- | --------------------- | --------------------------------------------- |
| `01_explode_by_name.lsp`         | NZX_EXPLODEBYNAME     | Explode top-level INSERTs matching wildcards  |
| `02_zero_to_layer0.lsp`          | NZX_ZERO0             | Deep reset: Layer 0, ByLayer for all entities |
| `03_export_block_index_csv.lsp`  | NZX_EXPORTBLOCKCSV    | Export INSERT list to CSV                     |
| `04_apply_layer_map_csv.lsp`     | NZX_APPLYMAPCSV       | Apply HANDLE/BLOCKNAME→LAYER from CSV         |
| `05_export_layer_schema_csv.lsp` | NZX_LAYERSCHEMAEXPORT | Export layer schema to CSV                    |
| `06_import_layer_schema_csv.lsp` | NZX_LAYERSCHEMAIMPORT | Import layer schema from CSV                  |


---

## Architecture Overview

```mermaid
flowchart TB
    subgraph dwg [DWG File]
        MS[Model Space]
        Blocks[Block Definitions]
    end
    
    subgraph scripts [LISP Scripts]
        S1[01 Explode]
        S2[02 Zero0]
        S3[03 Export CSV]
        S4[04 Apply Map]
        S5[05 Export Schema]
        S6[06 Import Schema]
    end
    
    subgraph csv [CSV Files]
        BI[FULL_BLOCK_INDEX]
        MAP[Block Map]
        SCHEMA[LAYER_SCHEMA]
    end
    
    S1 --> MS
    S2 --> MS
    S2 --> Blocks
    MS --> S3
    S3 --> BI
    MAP --> S4
    S4 --> MS
    MS --> S5
    S5 --> SCHEMA
    SCHEMA --> S6
    S6 --> dwg
```



---

## Detailed Implementation

### 1. `01_explode_by_name.lsp`

- **Top**: Hardcoded list `(list)` (empty; user adds patterns like `"*AV LAYOUT*"`)
- **Logic**: Iterate model-space entities; for each INSERT: get effective name (dynamic blocks) or normal name; skip xrefs; if name matches any pattern via `wcmatch`, call `command "_explode"` on that entity (one level only)
- **Summary**: patterns used, inserts found, matched, exploded, failures (handle + name)

### 2. `02_zero_to_layer0.lsp`

- **Pass A (model space)**: For each entity: Layer→"0", Color/Linetype/Lineweight→ByLayer (256, "BYLAYER", etc.), Transparency→ByLayer where supported
- **Pass B (block defs)**: Iterate `tblsearch`/block table; skip `*Model_Space`, `*Paper_Space`*, and xref-dependent blocks; for each entity in block, apply same resets
- **Summary**: model entities processed/changed, block defs processed, entities changed in defs, skipped counts

### 3. `03_export_block_index_csv.lsp`

- **Path check**: If `(getvar "DWGPREFIX")` empty or drawing unsaved → error, instruct user to save
- **Output path**: `(strcat (getvar "DWGPREFIX") (vl-filename-base (getvar "DWGNAME")) "_FULL_BLOCK_INDEX.csv")` — note: spec says `FULL_BLOCK_INDEX_<DWGNAME>.csv`; we'll use `FULL_BLOCK_INDEX_<DWGNAME>.csv` exactly
- **CSV**: Header `HANDLE,BLOCKNAME`; one row per INSERT with handle and effective/normal block name
- **Summary**: path, count exported

### 4. `04_apply_layer_map_csv.lsp`

- **Input**: User prompted to select CSV via `getfiled` (or similar)
- **Schema**: KEYTYPE, KEY, LAYER — build `handle→layer` and `blockname→layer` lookups
- **Logic**: For each model-space INSERT: if handle in map → apply; else if blockname in map → apply; else leave unchanged. If target layer missing → set to "0" and count
- **Summary**: rows read, updated by handle, updated by blockname, unmatched, missing layers (mapped to 0)

### 5. `05_export_layer_schema_csv.lsp`

- **Path check**: Same unsaved-DWG check as Script 3
- **Output**: `LAYER_SCHEMA_<DWGNAME>.csv` next to DWG
- **Columns**: NAME, COLOR (ACI), LINETYPE, LINEWEIGHT, PLOT, DESCRIPTION, TRANSPARENCY
- **Scope**: All layers (including xref layers)
- **Summary**: layers exported, file path

### 6. `06_import_layer_schema_csv.lsp`

- **Input**: User selects CSV via `getfiled`
- **Logic**: For each row: create layer if missing; overwrite COLOR, LINETYPE, LINEWEIGHT, PLOT, DESCRIPTION, TRANSPARENCY to match schema
- **Summary**: layers created, updated, skipped

---

## Shared Conventions

- **Iteration**: `(ssget "_X" (list (cons 0 "INSERT")))` for model-space inserts; `entnext` / `tblnext` for blocks
- **Error handling**: `vl-catch-all-apply` around risky ops; skip and log rather than crash
- **Output**: `(princ)` summaries to command line; print full paths after writes
- **Headers**: Purpose, usage, assumptions, inputs/outputs, test checklist
- **CSV**: Handle quoted fields for commas; use `vl-princ-to-string` or similar for safe output

---

## CSV Format Details

**Block index (Script 3):**

```
HANDLE,BLOCKNAME
1A2B,SomeBlock
2C3D,AV LAYOUT - Floor 1
```

**Layer map (Script 4):**

```
KEYTYPE,KEY,LAYER
HANDLE,1A2B,ANNO-TEXT
BLOCKNAME,TitleBlock,A-TITLE
```

**Layer schema (Scripts 5/6):**

```
NAME,COLOR,LINETYPE,LINEWEIGHT,PLOT,DESCRIPTION,TRANSPARENCY
0,7,Continuous,0,Plot,,ByLayer
A-WALL,3,Continuous,25,Plot,Walls,ByLayer
```

---

## Testing Checklist (per script)

- Run command; verify summary counts
- Run twice; confirm no weird side effects (except explode reduces inserts)
- Verify CSV output location and content
- Spot-check entity properties after zero/apply/schema import

