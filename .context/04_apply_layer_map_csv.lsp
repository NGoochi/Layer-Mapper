;;;-----------------------------------------------------------------------------
;;; 04_apply_layer_map_csv.lsp
;;;-----------------------------------------------------------------------------
;;; Purpose:   Read a block-to-layer mapping CSV and set INSERT entity layers
;;;            accordingly. Does NOT touch nested geometry or block definitions.
;;; Usage:     (APPLOAD) then type NZX_APPLYMAPCSV
;;; Assumptions: Vanilla AutoCAD 2015+; model space only; single DWG.
;;; Inputs:    User selects CSV via file dialog (BLOCKNAME, OUTPUT_LAYER columns).
;;;            Block matching is wildcard/substring: a CSV key matches any INSERT
;;;            whose effective block name CONTAINS that key (case-insensitive).
;;;            First matching rule in file order wins.
;;; Outputs:   Summary: rows read, updated, unmatched, missing layers (-> layer 0).
;;;
;;; CSV Format (two-column, no KEYTYPE):
;;;   BLOCKNAME,OUTPUT_LAYER
;;;   5721_Seat_Theatre,EVT_SEATS_TPP_FULL
;;;   Railing,LX_BARS
;;;   ...
;;;
;;; TESTING:
;;;   - Load and run NZX_APPLYMAPCSV, select mapping CSV.
;;;   - Verify inserts moved to correct layers; check summary counts.
;;;   - Run twice: no side effects (idempotent when mapping is unchanged).
;;;-----------------------------------------------------------------------------

(vl-load-com)

;;; Safe string trim: returns "" for nil to avoid stringp errors.
(defun nzx-trim (s) (if s (vl-string-trim " \t\r\n" s) ""))

(defun nzx-get-block-name-safe (ent / obj result)
  (setq result
    (vl-catch-all-apply
      (function
        (lambda nil
          (setq obj (vlax-ename->vla-object ent))
          (if (vlax-property-available-p obj 'effectivename)
            (vlax-get obj 'effectivename)
            (vlax-get obj 'name))))
      '()))
  (if (vl-catch-all-error-p result)
    (cdr (assoc 2 (entget ent)))
    result))

;;; Split a single CSV line on commas; trims whitespace and quotes from each field.
;;; Correctly advances `line` inside the while so it terminates.
(defun nzx-split-csv-line (line / lst pos)
  (setq line (nzx-trim line)
        lst  '())
  (while (setq pos (vl-string-search "," line))
    (setq lst  (append lst (list (vl-string-trim " \t\"" (substr line 1 pos))))
          line (substr line (+ pos 2))))
  (if (> (strlen line) 0)
    (setq lst (append lst (list (vl-string-trim " \t\"" line)))))
  lst)

;;; Read two-column CSV (BLOCKNAME, OUTPUT_LAYER). Returns (blockname-map rows).
;;; blockname-map is an assoc list of (key . layer) in file order.
(defun nzx-read-layer-map-csv (path / fp line parts key layer blockname-map rows)
  (setq blockname-map '()
        rows          0)
  (setq fp (open path "r"))
  (if fp
    (progn
      (read-line fp)  ; skip header row
      (while (setq line (read-line fp))
        (setq line (nzx-trim line))
        (if (and line (> (strlen line) 0))
          (progn
            (setq parts (nzx-split-csv-line line))
            (if (>= (length parts) 2)
              (progn
                (setq key   (nzx-trim (if (nth 0 parts) (nth 0 parts) ""))
                      layer (nzx-trim (if (nth 1 parts) (nth 1 parts) "")))
                (if (> (strlen key) 0)
                  (setq rows          (1+ rows)
                        blockname-map (cons (cons key layer) blockname-map))))))))
      (close fp)))
  ; reverse to preserve file order so first rule wins on conflict
  (list (reverse blockname-map) rows))

(defun nzx-layer-exists-p (name)
  (and name (= (type name) 'STR) (> (strlen name) 0) (tblsearch "LAYER" name)))

;;; Wildcard/substring match: returns OUTPUT_LAYER for the first CSV rule whose
;;; key is found anywhere inside blkname (case-insensitive). Returns nil if none.
(defun nzx-wildcard-match (blkname blockname-map / pair result)
  (if (not (and blkname (= (type blkname) 'STR)))
    nil
    (progn
      (setq result nil)
      (foreach pair blockname-map
        (if (not result)
          (if (and pair (car pair) (= (type (car pair)) 'STR))
            (if (vl-string-search (strcase (car pair)) (strcase blkname))
              (setq result (cdr pair))))))
      result)))

(defun c:NZX_APPLYMAPCSV (/ path maps blockname-map rows
                           ss n i ent blkname target-layer
                           cnt-block cnt-unmatched cnt-missing)
  (setq path (getfiled "Select layer mapping CSV" "" "csv" 0))
  (if (not (and path (/= path "")))
    (princ "\n[NZX] Cancelled.")
    (progn
      (setq maps         (nzx-read-layer-map-csv path)
            blockname-map (nth 0 maps)
            rows          (nth 1 maps)
            cnt-block     0
            cnt-unmatched 0
            cnt-missing   0)
      (setq ss (ssget "_X" (list (cons 0 "INSERT") (cons 410 "Model"))))
      (if ss
        (progn
          (setq n (sslength ss) i 0)
          (repeat n
            (setq ent     (ssname ss i)
                  blkname (nzx-get-block-name-safe ent))
            (if blkname
              (progn
                (setq target-layer (nzx-wildcard-match blkname blockname-map))
                (if target-layer
                  (progn
                    (if (not (nzx-layer-exists-p target-layer))
                      (setq cnt-missing (1+ cnt-missing)
                            target-layer "0"))
                    (if (entmod (subst (cons 8 target-layer)
                                       (assoc 8 (entget ent))
                                       (entget ent)))
                      (setq cnt-block (1+ cnt-block))))
                  (setq cnt-unmatched (1+ cnt-unmatched))))
              (setq cnt-unmatched (1+ cnt-unmatched)))
            (setq i (1+ i)))))
      (princ (strcat "\n[NZX] Rows read:    " (itoa rows)))
      (princ (strcat "\n[NZX] Updated:      " (itoa cnt-block)))
      (princ (strcat "\n[NZX] Unmatched:    " (itoa cnt-unmatched)))
      (if (> cnt-missing 0)
        (princ (strcat "\n[NZX] Missing layers (moved to 0): " (itoa cnt-missing))))
      (princ "\n")))
  (princ))
