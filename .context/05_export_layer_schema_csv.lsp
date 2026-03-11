;;;-----------------------------------------------------------------------------
;;; 05_export_layer_schema_csv.lsp
;;;-----------------------------------------------------------------------------
;;; Purpose:   Export the DWG layer schema to CSV for round-trip editing.
;;; Usage:     (APPLOAD) then type NZX_LAYERSCHEMAEXPORT
;;; Assumptions: Vanilla AutoCAD 2015+; model space only; single DWG.
;;; Inputs:    None (output path auto-derived from DWG location).
;;; Outputs:   LAYER_SCHEMA_<DWGNAME>.csv next to DWG; summary to command line.
;;;            Fails with message if drawing not saved.
;;;
;;; TESTING:
;;;   - Save DWG, run NZX_LAYERSCHEMAEXPORT. Verify CSV exists.
;;;   - Check columns NAME,COLOR,LINETYPE,LINEWEIGHT,PLOT,DESCRIPTION,TRANSPARENCY.
;;;   - Run twice: same output (idempotent).
;;;-----------------------------------------------------------------------------

(defun nzx-csv-quote (str)
  (if (and str (vl-string-search "," (vl-princ-to-string str)))
    (strcat "\"" (vl-princ-to-string str) "\"")
    (if str (vl-princ-to-string str) "")))

(defun nzx-layer-lineweight-to-enum (lw)
  (cond ((= lw -3) -3)
        ((= lw -2) -2)
        ((= lw -1) -1)
        (T lw)))

(defun c:NZX_LAYERSCHEMAEXPORT (/ prefix fname path fp layers lay cnt doc)
  (vl-load-com)
  (setq prefix (getvar "DWGPREFIX")
        fname  (getvar "DWGNAME"))
  (if (or (not prefix) (= prefix "") (not fname) (= fname "")
          (= (getvar "DWGTITLED") 0))
    (progn
      (princ "\n[NZX] Drawing must be saved before exporting. Save the drawing and try again.")
      (princ))
    (progn
      (setq path (strcat prefix "LAYER_SCHEMA_"
                        (vl-filename-base fname) ".csv"))
      (setq fp (open path "w"))
      (if (not fp)
        (princ (strcat "\n[NZX] Could not create file: " path))
        (progn
          (write-line "NAME,COLOR,LINETYPE,LINEWEIGHT,PLOT,DESCRIPTION,TRANSPARENCY" fp)
          (setq doc (vla-get-activedocument (vlax-get-acad-object))
                layers (vla-get-layers doc)
                cnt 0)
          (vlax-for lay layers
            (vl-catch-all-apply
              (function
                (lambda ()
                  (write-line
                    (strcat
                      (nzx-csv-quote (vla-get-name lay)) ","
                      (itoa (vla-get-color lay)) ","
                      (nzx-csv-quote (vla-get-linetype lay)) ","
                      (itoa (nzx-layer-lineweight-to-enum (vla-get-lineweight lay))) ","
                      (nzx-csv-quote
                        (if (= (vla-get-plot lay) :vlax-true) "Plot" "NoPlot")) ","
                      (nzx-csv-quote
                        (if (vlax-property-available-p lay 'description)
                          (vla-get-description lay)
                          "")) ","
                      (nzx-csv-quote
                        (if (vlax-property-available-p lay 'transparency)
                          (vl-princ-to-string (vlax-get lay 'transparency))
                          "ByLayer")))
                    fp)
                  (setq cnt (1+ cnt))))
              '()))
          (close fp)
          (princ (strcat "\n[NZX] Layers exported: " (itoa cnt)))
          (princ (strcat "\n[NZX] Written: " path))
          (princ "\n")))))
  (princ))
