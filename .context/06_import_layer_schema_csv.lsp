;;;-----------------------------------------------------------------------------
;;; 06_import_layer_schema_csv.lsp
;;;-----------------------------------------------------------------------------
;;; Purpose:   Import a layer schema from CSV; create missing layers and
;;;            overwrite properties to match schema.
;;; Usage:     (APPLOAD) then type NZX_LAYERSCHEMAIMPORT
;;; Assumptions: Vanilla AutoCAD 2015+; model space only; single DWG.
;;; Inputs:    User selects schema CSV via file dialog.
;;; Outputs:   Summary: layers created, updated, skipped.
;;;
;;; TESTING:
;;;   - Export schema, edit CSV, run NZX_LAYERSCHEMAIMPORT, select file.
;;;   - Verify layer properties match CSV.
;;;   - Run twice: idempotent.
;;;-----------------------------------------------------------------------------

(defun nzx-split-csv-line (line / lst pos)
  (setq line (vl-string-trim " \t\r\n" line) lst '())
  (while (setq pos (vl-string-search "," line))
    (setq lst (append lst (list (vl-string-trim " \t\"" (substr line 1 pos))))
          line (substr line (+ pos 2))))
  (if (> (strlen line) 0)
    (setq lst (append lst (list (vl-string-trim " \t\"" line)))))
  lst)

(defun nzx-parse-int (str default)
  (if (and str (> (strlen str) 0))
    (cond ((numberp (read str)) (atoi str))
          (T default))
    default))

(defun c:NZX_LAYERSCHEMAIMPORT (/ path fp line parts name color linetype
                                  lineweight plot desc transparency
                                  cnt-created cnt-updated cnt-skipped
                                  lay exists color-val lw-val)
  (vl-load-com)
  (setq path (getfiled "Select layer schema CSV" "" "csv" 0))
  (if (not path)
    (princ "\n[NZX] Cancelled.")
    (progn
      (setq cnt-created 0 cnt-updated 0 cnt-skipped 0)
      (setq fp (open path "r"))
      (if (not fp)
        (princ (strcat "\n[NZX] Could not open: " path))
        (progn
          (read-line fp)
          (while (setq line (read-line fp))
            (if (>= (strlen (vl-string-trim " \t\r\n" line)) 1)
              (progn
                (setq parts (nzx-split-csv-line line))
                (if (>= (length parts) 1)
                  (progn
                    (setq name (nth 0 parts))
                    (if (> (strlen name) 0)
                      (progn
                        (setq color (if (>= (length parts) 2) (nth 1 parts) "7"))
                        (setq linetype (if (>= (length parts) 3) (nth 2 parts) "Continuous"))
                        (setq lineweight (if (>= (length parts) 4) (nth 3 parts) "-1"))
                        (setq plot (if (>= (length parts) 5) (nth 4 parts) "Plot"))
                        (setq desc (if (>= (length parts) 6) (nth 5 parts) ""))
                        (setq transparency (if (>= (length parts) 7) (nth 6 parts) "ByLayer"))
                        (setq exists (tblsearch "LAYER" name))
                        (if (not exists)
                          (progn
                            (if (vl-catch-all-error-p
                                  (vl-catch-all-apply
                                    (function (lambda () (command "_.LAYER" "_M" name "")))
                                    '()))
                              (setq cnt-skipped (1+ cnt-skipped))
                              (setq cnt-created (1+ cnt-created)))))
                        (if (tblsearch "LAYER" name)
                          (progn
                            (setq lay (vla-item (vla-get-layers (vla-get-activedocument (vlax-get-acad-object))) name))
                            (if (vl-catch-all-error-p
                                  (vl-catch-all-apply
                                    (function
                                      (lambda ()
                                        (setq color-val (nzx-parse-int color 7))
                                        (setq lw-val (nzx-parse-int lineweight -1))
                                        (vla-put-color lay color-val)
                                        (vla-put-linetype lay linetype)
                                        (vla-put-lineweight lay lw-val)
                                        (vla-put-plot lay (if (wcmatch (strcase plot) "*PLOT*") :vlax-true :vlax-false))
                                        (if (vlax-property-available-p lay 'description)
                                          (vla-put-description lay desc))))
                                    '()))
                              (setq cnt-skipped (1+ cnt-skipped))
                              (setq cnt-updated (1+ cnt-updated))))))))))))
          (close fp)
          (princ (strcat "\n[NZX] Layers created: " (itoa cnt-created)))
          (princ (strcat "\n[NZX] Layers updated: " (itoa cnt-updated)))
          (princ (strcat "\n[NZX] Layers skipped: " (itoa cnt-skipped)))
          (princ "\n")))))
  (princ))
