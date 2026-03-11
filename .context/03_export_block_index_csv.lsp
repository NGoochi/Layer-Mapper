;;;-----------------------------------------------------------------------------
;;; 03_export_block_index_csv.lsp
;;;-----------------------------------------------------------------------------
;;; Purpose:   Export all block INSERT instances in model space to a CSV for
;;;            external semantic processing. One row per INSERT.
;;; Usage:     (APPLOAD) then type NZX_EXPORTBLOCKCSV
;;; Assumptions: Vanilla AutoCAD 2015+; model space only; single DWG.
;;; Inputs:    None (output path auto-derived from DWG location).
;;; Outputs:   FULL_BLOCK_INDEX_<DWGNAME>.csv next to DWG; summary to command line.
;;;            Fails with message if drawing not saved.
;;;
;;; TESTING:
;;;   - Save DWG, run NZX_EXPORTBLOCKCSV. Verify CSV exists next to DWG.
;;;   - Check HANDLE,BLOCKNAME header and row count.
;;;   - Run twice: same output (idempotent).
;;;-----------------------------------------------------------------------------

(defun nzx-get-block-name-safe (ent / obj result)
  (vl-load-com)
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

(defun nzx-csv-quote (str)
  (if (not str) ""
    (if (vl-string-search "," (vl-princ-to-string str))
      (strcat "\"" (vl-princ-to-string str) "\"")
      (vl-princ-to-string str))))

(defun c:NZX_EXPORTBLOCKCSV (/ prefix fname path fp ss n i ent hdl blkname cnt)
  (vl-load-com)
  (setq prefix (getvar "DWGPREFIX")
        fname  (getvar "DWGNAME"))
  (if (or (not prefix) (= prefix "") (not fname) (= fname "")
          (= (getvar "DWGTITLED") 0))
    (progn
      (princ "\n[NZX] Drawing must be saved before exporting. Save the drawing and try again.")
      (princ))
    (progn
      (setq path (strcat prefix "FULL_BLOCK_INDEX_"
                        (vl-filename-base fname) ".csv"))
      (setq fp (open path "w"))
      (if (not fp)
        (princ (strcat "\n[NZX] Could not create file: " path))
        (progn
          (write-line "HANDLE,BLOCKNAME" fp)
          (setq ss (ssget "_X" (list (cons 0 "INSERT") (cons 410 "Model")))
                cnt 0)
          (if ss
            (progn
              (setq n (sslength ss) i 0)
              (repeat n
                (setq ent (ssname ss i))
                (setq hdl (cdr (assoc 5 (entget ent)))
                      blkname (nzx-get-block-name-safe ent))
                (write-line (strcat (nzx-csv-quote hdl) ","
                                   (nzx-csv-quote blkname))
                           fp)
                (setq cnt (1+ cnt) i (1+ i)))))
          (close fp)
          (princ (strcat "\n[NZX] Written: " path))
          (princ (strcat "\n[NZX] Inserts exported: " (itoa cnt)))
          (princ "\n")))))
  (princ))
