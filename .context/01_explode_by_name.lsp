;;;-----------------------------------------------------------------------------
;;; 01_explode_by_name.lsp
;;;-----------------------------------------------------------------------------
;;; Purpose:   Explode top-level container blocks (typically Revit-linked export
;;;            blocks) so nested content becomes accessible. Matches block names
;;;            against wildcard patterns; explodes only matching INSERTs.
;;; Usage:     (APPLOAD) then type NZX_EXPLODEBYNAME
;;; Assumptions: Vanilla AutoCAD 2015+; model space only; single DWG.
;;; Inputs:    Hardcoded wildcard patterns (edit list below).
;;; Outputs:   Command-line summary: patterns used, inserts found, matched,
;;;            exploded, failures (handle + name).
;;;-----------------------------------------------------------------------------

(vl-load-com)

;;;-----------------------------------------------------------------------------
;;; EDIT THIS LIST
;;; Use wildcard patterns if you want partial matching (recommended):
;;;   e.g. "*AV LAYOUT*", "*FirstNZICC_MCK_ELEC*"
;;; If you paste full names without * then it becomes exact match.
;;;-----------------------------------------------------------------------------
(setq *nzx-explode-patterns*
  (list
    "*20250295 - ENCLOSURE - 20260210*"
    "*FirstNZICC_BEC_MECH_ZZ_R21*"
    "*FirstNZICC_MCK_ELEC_ZZ_ALL SYSTEMS_R21*"
    "*20250295 - FAR_STRU_BMU - 20260210*"
    "*20250295 - BCE_GUT - 20260210*"
    "*20250295 - BEC_STRU_X1_SUPERSTRUC - 20260210*"
    "*20250295 - BEC_STRU_X2_SUPERSTRUC - 20260210*"
    "*FirstNZICC_BEC_ELEC_ZZ_R21*"
    "*firstNZICC_ITL_DATA_ZZ_R21*"
    "*checkNZICC_LWK_LIHT_ZZ_SPECIALIST LIGHTING_R21*"
  )
)

;;;-----------------------------------------------------------------------------
;;; Helpers
;;;-----------------------------------------------------------------------------

(defun nzx-get-block-name-safe (ent / d)
  ;; Returns block name string for an INSERT, or nil.
  (setq d (entget ent))
  (cdr (assoc 2 d))
)

(defun nzx-is-xref-insert (ent / res obj)
  ;; Returns T if INSERT is an xref insert, else nil.
  (setq res
    (vl-catch-all-apply
      (function
        (lambda ()
          (setq obj (vlax-ename->vla-object ent))
          (vla-get-IsXRef obj)
        )
      )
      '()
    )
  )
  (and (not (vl-catch-all-error-p res)) res)
)

(defun nzx-explode-insert-safe (ent / r)
  ;; Returns T if explode command succeeds, nil if error.
  (setq r
    (vl-catch-all-apply
      (function (lambda () (command "_.EXPLODE" ent "")))
      '()
    )
  )
  (not (vl-catch-all-error-p r))
)

;;;-----------------------------------------------------------------------------
;;; Command
;;;-----------------------------------------------------------------------------

(defun c:NZX_EXPLODEBYNAME (/ patterns ss i n ent blkname match
                             cnt-found cnt-matched cnt-exploded cnt-fail)

  (vl-load-com)
  (setq patterns *nzx-explode-patterns*)

  (if (not (and patterns (> (length patterns) 0)))
    (progn
      (princ "\n[NZX] No patterns defined. Edit *nzx-explode-patterns* at top of file.")
      (princ)
    )
    (progn
      (setq cnt-found 0
            cnt-matched 0
            cnt-exploded 0
            cnt-fail 0
      )

      ;; model space INSERTs only
      (setq ss (ssget "_X" (list (cons 0 "INSERT") (cons 410 "Model"))))

      (if (not ss)
        (princ "\n[NZX] No INSERT entities in model space.")
        (progn
          (setq n (sslength ss)
                i 0
          )

          (repeat n
            (setq ent (ssname ss i))
            (setq cnt-found (1+ cnt-found))

            ;; skip xref inserts (explode would be useless / blocked anyway)
            (if (not (nzx-is-xref-insert ent))
              (progn
                (setq blkname (nzx-get-block-name-safe ent))

                ;; guard wcmatch against nil
                (if (and blkname (> (strlen blkname) 0))
                  (setq match (vl-some (function (lambda (p) (wcmatch blkname p))) patterns))
                  (setq match nil)
                )

                (if match
                  (progn
                    (setq cnt-matched (1+ cnt-matched))
                    (if (nzx-explode-insert-safe ent)
                      (setq cnt-exploded (1+ cnt-exploded))
                      (progn
                        (setq cnt-fail (1+ cnt-fail))
                        (princ
                          (strcat "\n[NZX] Failed: "
                                  (cdr (assoc 5 (entget ent)))  ;; handle
                                  " "
                                  blkname
                          )
                        )
                      )
                    )
                  )
                )
              )
            )

            (setq i (1+ i))
          )

          (princ (strcat "\n[NZX] Patterns: " (itoa (length patterns))))
          (princ (strcat "\n[NZX] Inserts found: " (itoa cnt-found)))
          (princ (strcat "\n[NZX] Matched: " (itoa cnt-matched)))
          (princ (strcat "\n[NZX] Exploded: " (itoa cnt-exploded)))
          (if (> cnt-fail 0)
            (princ (strcat "\n[NZX] Failures: " (itoa cnt-fail)))
          )
          (princ "\n")
        )
      )
    )
  )

  (princ)
)