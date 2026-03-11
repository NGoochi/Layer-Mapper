;;;-----------------------------------------------------------------------------
;;; 02_zero_to_layer0.lsp
;;;-----------------------------------------------------------------------------
;;; Purpose:   Hard normalise DWG so all content is on Layer 0 and has ByLayer
;;;            properties. Affects model space entities AND entities inside all
;;;            block definitions (deep reset).
;;; Usage:     (APPLOAD) then type NZX_ZERO0
;;; Assumptions: Vanilla AutoCAD 2015+; model space only; single DWG.
;;; Inputs:    None.
;;; Outputs:   Command-line summary: model entities processed/changed, block
;;;            defs processed, entities changed in defs, skipped counts.
;;;
;;; TESTING:
;;;   - Run NZX_ZERO0 on a DWG with mixed layers/properties.
;;;   - Verify all entities on Layer 0, Color/LT/LW ByLayer.
;;;   - Run twice: should report 0 changes second time (idempotent).
;;;-----------------------------------------------------------------------------

(defun nzx-reset-entity (ent / ed changed)
  (setq ed (entget ent) changed nil)
  ;; Layer -> "0"
  (if (assoc 8 ed)
    (if (/= (cdr (assoc 8 ed)) "0")
      (setq ed (subst (cons 8 "0") (assoc 8 ed) ed) changed T))
    (setq ed (append ed (list (cons 8 "0"))) changed T))
  ;; Color -> ByLayer (256); remove 62 or set to 256
  (if (assoc 62 ed)
    (if (/= (cdr (assoc 62 ed)) 256)
      (setq ed (subst (cons 62 256) (assoc 62 ed) ed) changed T))
    (setq ed (append ed (list (cons 62 256))) changed T))
  ;; Linetype -> ByLayer; remove 6 or set to "ByLayer"
  (if (assoc 6 ed)
    (if (/= (strcase (cdr (assoc 6 ed))) "BYLAYER")
      (setq ed (subst (cons 6 "ByLayer") (assoc 6 ed) ed) changed T))
    (setq ed (append ed (list (cons 6 "ByLayer"))) changed T))
  ;; Lineweight -> ByLayer (-1)
  (if (assoc 370 ed)
    (if (/= (cdr (assoc 370 ed)) -1)
      (setq ed (subst (cons 370 -1) (assoc 370 ed) ed) changed T))
    (setq ed (append ed (list (cons 370 -1))) changed T))
  (if changed
    (if (entmod ed) T nil)
    nil))


(defun nzx-skip-block-p (bname b70)
  (or (wcmatch bname "*Model_Space*")
      (wcmatch bname "*Paper_Space*")
      (= (logand 4 b70) 4)))

(defun c:NZX_ZERO0 (/ ss n i ent blk bname b70 blkobj subent
                    cnt-ms-processed cnt-ms-changed cnt-blks cnt-blk-changed
                    cnt-skipped result)
  (setq cnt-ms-processed 0 cnt-ms-changed 0 cnt-blks 0 cnt-blk-changed 0 cnt-skipped 0)
  ;; Pass A: Model space entities
  (setq ss (ssget "_X" (list (cons 410 "Model"))))
  (if ss
    (progn
      (setq n (sslength ss) i 0)
      (repeat n
        (setq ent (ssname ss i))
        (setq cnt-ms-processed (1+ cnt-ms-processed))
        (setq result (vl-catch-all-apply
                       (function (lambda () (nzx-reset-entity ent)))
                       '()))
        (if (and (not (vl-catch-all-error-p result)) result)
          (setq cnt-ms-changed (1+ cnt-ms-changed)))
        (setq i (1+ i)))))
  (princ (strcat "\n[NZX] Model space: " (itoa cnt-ms-processed) " processed, "
                 (itoa cnt-ms-changed) " changed."))
  ;; Pass B: Block definitions
  (setq blk (tblnext "BLOCK" T))
  (while blk
    (setq bname (cdr (assoc 2 blk)) b70 (cdr (assoc 70 blk)))
    (if (nzx-skip-block-p bname (if b70 b70 0))
      (setq cnt-skipped (1+ cnt-skipped))
      (progn
        (setq cnt-blks (1+ cnt-blks))
        (setq blkobj (tblobjname "BLOCK" bname))
        (if blkobj
          (progn
            (setq subent (entnext blkobj))
            (while (and subent (/= (cdr (assoc 0 (entget subent))) "ENDBLK"))
              (setq result (vl-catch-all-apply
                             (function (lambda () (nzx-reset-entity subent)))
                             '()))
              (if (and (not (vl-catch-all-error-p result)) result)
                (setq cnt-blk-changed (1+ cnt-blk-changed)))
              (setq subent (entnext subent)))))))
    (setq blk (tblnext "BLOCK")))
  (princ (strcat "\n[NZX] Block defs: " (itoa cnt-blks) " processed, "
                 (itoa cnt-blk-changed) " entities changed."))
  (if (> cnt-skipped 0)
    (princ (strcat "\n[NZX] Skipped blocks: " (itoa cnt-skipped))))
  (princ "\n")
  (princ))
