;;; ==========================================================
;;; Revit -> AutoCAD DWG post-process helpers (Optimised)
;;; 1) Clean ALL block definition entities:
;;;    - move to Layer "0"
;;;    - set Colour/Linetype/Lineweight = ByLayer
;;; 2) Move block references to target layers using wildcard rules
;;;    - rules can be loaded from a CSV (pattern,layer)
;;;
;;; Commands:
;;;   R2A_CLEANBLOCKDEFS   - clean block definitions w/ progress
;;;   R2A_LAYERBLOCKS      - move block references to layers (rules)
;;;   R2A_LOADRULES        - load rules from CSV (pattern,layer)
;;;   R2A_SHOWRULES        - print current rules to command line
;;;   R2A_LOADSCHEMA       - load layer schema CSV and create layers
;;;
;;; Notes:
;;; - Order matters: first matching pattern wins.
;;; - Progress prints every *r2a-progress-block-interval* blocks.
;;; ==========================================================

(vl-load-com)

;; ---------------------------
;; User-tweakable settings
;; ---------------------------
(setq *r2a-progress-block-interval* 25)  ;; print progress every N block defs
(setq *r2a-progress-entity-interval* 5000) ;; print entity progress every N ents (optional)

;; ---------------------------
;; Utility: ensure layer exists
;; ---------------------------
(defun r2a-ensure-layer (lay / doc lays)
  (setq doc  (vla-get-ActiveDocument (vlax-get-acad-object))
        lays (vla-get-Layers doc))
  (if (not (tblsearch "LAYER" lay))
    (vla-add lays lay))
  lay
)

;; ---------------------------
;; Utility: ensure layer exists with properties (entmake/entmod, no VLA)
;; ---------------------------
(defun r2a-ensure-layer-with-props (lay color linetype / ltName dxf en)
  ;; Resolve linetype: must exist in drawing
  (setq ltName (cond
                 ((and linetype (> (strlen linetype) 0) (tblsearch "LTYPE" linetype)) linetype)
                 ((tblsearch "LTYPE" "Continuous") "Continuous")
                 (T nil)
               )
  )
  (if (not (tblsearch "LAYER" lay))
    ;; Create new layer with entmake (no VLA/Automation)
    (progn
      (setq dxf (list (cons 0 "LAYER") (cons 2 lay) (cons 70 0)))
      (if (and color (numberp color) (> color 0) (< color 256))
        (setq dxf (append dxf (list (cons 62 color))))
      )
      (if ltName
        (setq dxf (append dxf (list (cons 6 ltName))))
      )
      (entmake dxf)
    )
    ;; Layer exists: update color/linetype via entmod
    (progn
      (setq en (tblobjname "LAYER" lay))
      (if en
        (progn
          (setq dxf (entget en))
          (if (and color (numberp color) (> color 0) (< color 256))
            (progn
              (if (assoc 62 dxf)
                (setq dxf (subst (cons 62 color) (assoc 62 dxf) dxf))
                (setq dxf (append dxf (list (cons 62 color))))
              )
            )
          )
          (if ltName
            (progn
              (if (assoc 6 dxf)
                (setq dxf (subst (cons 6 ltName) (assoc 6 dxf) dxf))
                (setq dxf (append dxf (list (cons 6 ltName))))
              )
            )
          )
          (entmod dxf)
        )
      )
    )
  )
  lay
)

;; ---------------------------
;; Utility: safe string trim
;; ---------------------------
(defun r2a-trim (s)
  (if s (vl-string-trim " \t\r\n" s) "")
)

;; ---------------------------
;; Utility: basic CSV parse for 2 columns
;; Handles:
;;  pattern,layer
;;  "pattern with, comma",layer
;; ---------------------------
(defun r2a-parse-csv-2 (line / i ch inq buf cols)
  (setq i 1 inq nil buf "" cols '())
  (while (<= i (strlen line))
    (setq ch (substr line i 1))
    (cond
      ((= ch "\"")
        (setq inq (not inq)))
      ((and (= ch ",") (not inq))
        (setq cols (append cols (list buf)))
        (setq buf ""))
      (T
        (setq buf (strcat buf ch)))
    )
    (setq i (1+ i))
  )
  (setq cols (append cols (list buf)))
  ;; return first two, trimmed and de-quoted
  (list
    (r2a-trim (vl-string-trim "\"" (if (nth 0 cols) (nth 0 cols) "")))
    (r2a-trim (vl-string-trim "\"" (if (nth 1 cols) (nth 1 cols) "")))
  )
)

;; ---------------------------
;; Utility: CSV parse for 4 columns (layer schema)
;; Handles:
;;  layer_name,color_index,linetype,description
;;  "name with, comma",1,Continuous,Description
;; ---------------------------
(defun r2a-parse-csv-4 (line / i ch inq buf cols)
  (setq i 1 inq nil buf "" cols '())
  (while (<= i (strlen line))
    (setq ch (substr line i 1))
    (cond
      ((= ch "\"")
        (setq inq (not inq)))
      ((and (= ch ",") (not inq))
        (setq cols (append cols (list buf)))
        (setq buf ""))
      (T
        (setq buf (strcat buf ch)))
    )
    (setq i (1+ i))
  )
  (setq cols (append cols (list buf)))
  ;; return all four columns, trimmed and de-quoted
  (list
    (r2a-trim (vl-string-trim "\"" (if (nth 0 cols) (nth 0 cols) "")))
    (r2a-trim (vl-string-trim "\"" (if (nth 1 cols) (nth 1 cols) "")))
    (r2a-trim (vl-string-trim "\"" (if (nth 2 cols) (nth 2 cols) "")))
    (r2a-trim (vl-string-trim "\"" (if (nth 3 cols) (nth 3 cols) "")))
  )
)

;; ---------------------------
;; Rules (defaults)
;; These are only used if you DON'T load a CSV.
;; Your "gospel" layer names are honoured here.
;; ---------------------------
(setq *r2a-layer-rules*
  (list
    ;; Seating – your example
    (cons "*Seat_Theatre - Flat Floor Seat*" "EVT_SEATING_FLAT")

    ;; Common event layers (edit via CSV ideally)
    (cons "*TRUSS*"     "RIG_TRUSS")
    (cons "*DRAPE*"     "RIG_DRAPE_TRUSS")
    (cons "*RIG*"       "RIG_POINTS")
    (cons "*LX*"        "LX_BARS")
    (cons "*LIGHT*"     "LX_HOUSE")
    (cons "*POWER*"     "PWR_GENERAL")
    (cons "*FLOORPIT*"  "AV_FLOORPIT")
    (cons "*AUDIO*"     "AV_AUDIO")
    (cons "*VISION*"    "AV_VISION")
    ;; You can add more, but CSV is cleaner.
  )
)

(defun c:R2A_SHOWRULES ( / r)
  (princ "\nR2A rules (first match wins):")
  (foreach r *r2a-layer-rules*
    (princ (strcat "\n  " (car r) "  ->  " (cdr r))))
  (princ)
)

;; ---------------------------
;; Load rules from CSV
;; CSV format:
;;   pattern,layer
;; Example:
;;   "*Seat_Theatre - Flat Floor Seat*",EVT_SEATING_FLAT
;;   "*TRUSS*",RIG_TRUSS
;; Lines beginning with # are ignored.
;; Empty lines ignored.
;; ---------------------------
(defun c:R2A_LOADRULES ( / fp fh line pair pat lay rules)
  (setq fp (getfiled "Select rules CSV (pattern,layer)" "" "csv" 0))
  (if (and fp (/= fp ""))
    (progn
      (setq fh (open fp "r"))
      (if fh
        (progn
          (setq rules '())
          (while (setq line (read-line fh))
            (setq line (r2a-trim line))
            (if (and (/= line "") (not (wcmatch line "#*")))
              (progn
                (setq pair (r2a-parse-csv-2 line))
                (setq pat (car pair))
                (setq lay (cadr pair))
                (if (and (/= pat "") (/= lay ""))
                  (setq rules (append rules (list (cons pat lay)))))
              )
            )
          )
          (close fh)
          (if rules
            (progn
              (setq *r2a-layer-rules* rules)
              (princ (strcat "\nLoaded " (itoa (length rules)) " rules from: " fp))
              (princ "\nTip: run R2A_SHOWRULES to confirm.")
            )
            (princ "\nNo valid rules found in CSV.")
          )
        )
        (princ "\nFailed to open CSV.")
      )
    )
    (princ "\nCancelled.")
  )
  (princ)
)

;; ---------------------------
;; Load layer schema from CSV and create layers
;; CSV format:
;;   layer_name,color_index,linetype,description
;; Example:
;;   EVT_SEATING_FLAT,1,Continuous,Flat floor seating
;;   RIG_TRUSS,3,Continuous,Truss rigging points
;; Lines beginning with # are ignored.
;; Empty lines ignored.
;; ---------------------------
(defun c:R2A_LOADSCHEMA ( / fp fh line cols layName colorIdx linetype desc count headerFound)
  (setq fp (getfiled "Select layer schema CSV (layer_name,color_index,linetype,description)" "" "csv" 0))
  (if (and fp (/= fp ""))
    (progn
      (setq fh (open fp "r"))
      (if fh
        (progn
          (setq count 0)
          (setq headerFound nil)
          (while (setq line (read-line fh))
            (setq line (r2a-trim line))
            ;; Skip comment lines and empty lines
            (if (and (/= line "") (not (wcmatch line "#*")))
              (progn
                ;; Check if this is the header line
                (if (wcmatch (strcase line) "*LAYER_NAME*COLOR*LINETYPE*")
                  (setq headerFound T)
                  ;; Process data line (skip header row if detected)
                  (progn
                    (setq cols (r2a-parse-csv-4 line))
                    (setq layName (nth 0 cols))
                    (setq colorIdx (nth 1 cols))
                    (setq linetype (nth 2 cols))
                    (setq desc (nth 3 cols))
                    ;; Skip if this looks like a header row
                    (if (and (/= layName "") (not (wcmatch (strcase layName) "*LAYER_NAME*")))
                      (progn
                        ;; Parse color index (empty = nil/ByLayer)
                        (setq colorIdx (if (and colorIdx (/= colorIdx ""))
                                          (atoi colorIdx)
                                          nil
                                        )
                        )
                        ;; Create layer with properties
                        (r2a-ensure-layer-with-props layName colorIdx linetype)
                        (setq count (1+ count))
                      )
                      ;; If we haven't found header yet and this looks like header, mark it
                      (if (wcmatch (strcase layName) "*LAYER_NAME*")
                        (setq headerFound T)
                      )
                    )
                  )
                )
              )
            )
          )
          (close fh)
          (princ (strcat "\nCreated/updated " (itoa count) " layers from schema: " fp))
          (princ "\nTip: Layers are ready for use. Run R2A_LAYERBLOCKS to apply to blocks.")
        )
        (princ "\nFailed to open CSV file.")
      )
    )
    (princ "\nCancelled.")
  )
  (princ)
)

;; ---------------------------
;; Entity check: already compliant?
;; Layer = 0, Colour=256 (ByLayer), Linetype="BYLAYER", Lineweight=-1 (ByLayer)
;; Not all entities carry every code; we treat missing as "needs set".
;; ---------------------------
(defun r2a-ent-compliant-p (ed / lay col lt lw)
  (setq lay (cdr (assoc 8 ed)))
  (setq col (cdr (assoc 62 ed)))
  (setq lt  (cdr (assoc 6 ed)))
  (setq lw  (cdr (assoc 370 ed)))
  (and
    (= (strcase (if lay lay "")) "0")
    (= (if col col -999) 256)
    (= (strcase (if lt lt "")) "BYLAYER")
    (= (if lw lw -999) -1)
  )
)

;; ---------------------------
;; Apply compliance to an entity (in block def)
;; Uses entmod only; we regen at end for speed.
;; ---------------------------
(defun r2a-ent-make-compliant (e / ed)
  (setq ed (entget e))
  (if (and ed (not (= (cdr (assoc 0 ed)) "ENDBLK")))
    (progn
      (if (not (= (strcase (cdr (assoc 8 ed))) "0"))
        (setq ed (subst (cons 8 "0") (assoc 8 ed) ed))
      )
      ;; Colour ByLayer
      (if (assoc 62 ed)
        (setq ed (subst (cons 62 256) (assoc 62 ed) ed))
        (setq ed (append ed (list (cons 62 256))))
      )
      ;; Linetype ByLayer
      (if (assoc 6 ed)
        (setq ed (subst (cons 6 "BYLAYER") (assoc 6 ed) ed))
        (setq ed (append ed (list (cons 6 "BYLAYER"))))
      )
      ;; Lineweight ByLayer
      (if (assoc 370 ed)
        (setq ed (subst (cons 370 -1) (assoc 370 ed) ed))
        (setq ed (append ed (list (cons 370 -1))))
      )
      (entmod ed)
    )
  )
)

;; ---------------------------
;; Clean a single block definition
;; ---------------------------
(defun r2a-clean-block-def (blkname / btr e ed entCount)
  (setq entCount 0)
  (setq btr (tblobjname "BLOCK" blkname))
  (if btr
    (progn
      (setq e (entnext btr))
      (while e
        (setq ed (entget e))
        (if (and ed (not (= (cdr (assoc 0 ed)) "ENDBLK")))
          (progn
            (setq entCount (1+ entCount))
            (if (not (r2a-ent-compliant-p ed))
              (r2a-ent-make-compliant e)
            )
          )
        )
        (setq e (entnext e))
      )
    )
  )
  entCount
)

;; ---------------------------
;; Count eligible block definitions for progress %
;; ---------------------------
(defun r2a-count-eligible-blocks ( / blk n name)
  (setq n 0)
  (setq blk (tblnext "BLOCK" T))
  (while blk
    (setq name (cdr (assoc 2 blk)))
    (if (and (= (cdr (assoc 70 blk)) 0)
             (not (wcmatch (strcase name) "*|*"))      ;; not xref
             (not (wcmatch (strcase name) "`**"))      ;; skip anonymous
             (not (wcmatch (strcase name) "*_SPACE*")) ;; skip layout blocks
        )
      (setq n (1+ n))
    )
    (setq blk (tblnext "BLOCK"))
  )
  n
)

;; ---------------------------
;; Command: clean all block defs with progress
;; ---------------------------
(defun c:R2A_CLEANBLOCKDEFS ( / total blk done name pct entTotal entThis)
  (vl-load-com)

  (setq total (r2a-count-eligible-blocks))
  (setq done 0 entTotal 0)

  (princ (strcat "\nR2A: Cleaning block definitions ("
                 (itoa total) " defs). This can take a while on big exports..."))

  ;; one undo step
  (command "._UNDO" "_BE")

  (setq blk (tblnext "BLOCK" T))
  (while blk
    (setq name (cdr (assoc 2 blk)))
    (if (and (= (cdr (assoc 70 blk)) 0)
             (not (wcmatch (strcase name) "*|*"))
             (not (wcmatch (strcase name) "`**"))
             (not (wcmatch (strcase name) "*_SPACE*"))
        )
      (progn
        (setq entThis (r2a-clean-block-def name))
        (setq entTotal (+ entTotal entThis))
        (setq done (1+ done))

        ;; progress (block-based)
        (if (or (= done 1)
                (= done total)
                (= (rem done *r2a-progress-block-interval*) 0))
          (progn
            (setq pct (fix (* 100.0 (/ (float done) (max 1 total)))))
            (princ (strcat "\nR2A: " (itoa done) "/" (itoa total)
                           " blocks (" (itoa pct) "%)"
                           " | ents scanned: " (itoa entTotal)))
          )
        )
      )
    )
    (setq blk (tblnext "BLOCK"))
  )

  ;; regen once at end (big speed win)
  (command "._REGEN")

  (command "._UNDO" "_END")

  (princ "\nR2A: Done. Block internals are now Layer 0 + ByLayer.")
  (princ)
)

;; ---------------------------
;; Layering: find target layer by wildcard match
;; ---------------------------
(defun r2a-find-target-layer (blkname / rules hit)
  (setq rules *r2a-layer-rules*)
  (setq hit nil)
  (while (and rules (not hit))
    (if (wcmatch (strcase blkname) (strcase (car (car rules))))
      (setq hit (cdr (car rules))))
    (setq rules (cdr rules))
  )
  hit
)

(defun r2a-get-insert-name (vlaIns / n)
  ;; dynamic blocks: prefer EffectiveName
  (setq n (vl-catch-all-apply 'vla-get-EffectiveName (list vlaIns)))
  (if (vl-catch-all-error-p n)
    (setq n (vla-get-Name vlaIns)))
  n
)

(defun r2a-layer-inserts-in-space (space / obj nm tgt)
  (vlax-for obj space
    (if (= (vla-get-ObjectName obj) "AcDbBlockReference")
      (progn
        (setq nm  (r2a-get-insert-name obj))
        (setq tgt (r2a-find-target-layer nm))
        (if tgt
          (progn
            (r2a-ensure-layer tgt)
            (vla-put-Layer obj tgt)
          )
        )
      )
    )
  )
)

;; ---------------------------
;; Command: move block references to target layers
;; Applies to Model + all Layouts (paperspace)
;; ---------------------------
;; ==========================================================
;; Layering upgrade: also process nested block references
;; ==========================================================

(defun r2a-layer-inserts-in-ents (firstEnt / e ed nm tgt)
  ;; Walk an ENTNEXT chain (e.g., inside a block definition) and
  ;; move any nested block references onto target layers.
  (setq e firstEnt)
  (while e
    (setq ed (entget e))
    (if (and ed (= (cdr (assoc 0 ed)) "INSERT"))
      (progn
        ;; block name is group 2 in INSERT
        (setq nm (cdr (assoc 2 ed)))
        ;; xref-prefixed blocks contain | ; skip if you want only local names
        (if (not (wcmatch (strcase nm) "*|*"))
          (progn
            (setq tgt (r2a-find-target-layer nm))
            (if tgt
              (progn
                (r2a-ensure-layer tgt)
                ;; set the INSERT entity's layer (group 8)
                (if (assoc 8 ed)
                  (setq ed (subst (cons 8 tgt) (assoc 8 ed) ed))
                  (setq ed (append ed (list (cons 8 tgt))))
                )
                (entmod ed)
              )
            )
          )
        )
      )
    )
    (setq e (entnext e))
  )
)

(defun r2a-layer-nested-in-blockdefs ( / blk name btr firstEnt done total pct)
  ;; Iterate all block definitions and re-layer nested INSERTs inside them.
  ;; This is what fixes the "linked RVT container block" problem.
  (setq total (r2a-count-eligible-blocks))
  (setq done 0)

  (princ (strcat "\nR2A: Layering nested block references inside block definitions ("
                 (itoa total) " defs)..."))

  (setq blk (tblnext "BLOCK" T))
  (while blk
    (setq name (cdr (assoc 2 blk)))
    (if (and (= (cdr (assoc 70 blk)) 0)
             (not (wcmatch (strcase name) "*|*"))      ;; not xref
             (not (wcmatch (strcase name) "`**"))      ;; skip anonymous
             (not (wcmatch (strcase name) "*_SPACE*")) ;; skip layout blocks
        )
      (progn
        (setq btr (tblobjname "BLOCK" name))
        (if btr
          (progn
            (setq firstEnt (entnext btr))
            (if firstEnt
              (r2a-layer-inserts-in-ents firstEnt)
            )
          )
        )

        (setq done (1+ done))
        (if (or (= done 1)
                (= done total)
                (= (rem done *r2a-progress-block-interval*) 0))
          (progn
            (setq pct (fix (* 100.0 (/ (float done) (max 1 total)))))
            (princ (strcat "\nR2A: nested pass " (itoa done) "/" (itoa total)
                           " (" (itoa pct) "%)"))
          )
        )
      )
    )
    (setq blk (tblnext "BLOCK"))
  )

  ;; One regen to reflect changes
  (command "._REGEN")
  (princ "\nR2A: Nested block reference layering complete.")
)

(defun r2a-layer-blockrefs-in-space (space / obj nm tgt)
  ;; VLA space walk (ModelSpace / Layout block):
  ;; layers top-level block references.
  (vlax-for obj space
    (if (= (vla-get-ObjectName obj) "AcDbBlockReference")
      (progn
        (setq nm  (r2a-get-insert-name obj))
        (setq tgt (r2a-find-target-layer nm))
        (if tgt
          (progn
            (r2a-ensure-layer tgt)
            (vla-put-Layer obj tgt)
          )
        )
      )
    )
  )
)

(defun c:R2A_LAYERBLOCKS ( / doc)
  (vl-load-com)
  (setq doc (vla-get-ActiveDocument (vlax-get-acad-object)))

  (princ "\nR2A: Layering block references using current rules (first match wins)...")
  (princ "\nR2A: Pass 1/2 - Top-level inserts (Model + Layouts)...")

  ;; Top-level Modelspace
  (r2a-layer-blockrefs-in-space (vla-get-ModelSpace doc))

  ;; Top-level Layouts (paperspace)
  (vlax-for lay (vla-get-Layouts doc)
    (if (/= (strcase (vla-get-Name lay)) "MODEL")
      (r2a-layer-blockrefs-in-space (vla-get-Block lay))
    )
  )

  (princ "\nR2A: Pass 2/2 - Nested inserts inside block definitions...")
  (r2a-layer-nested-in-blockdefs)

  (princ "\nR2A: Done. Block references (top-level + nested) moved to target layers.")
  (princ)
)