;;; ==========================================================
;;; R2A Block Name Extractor (SAFE / defensive)
;;; Exports CSV:
;;;   block_name,top_level_count,nested_count,in_block_table,example_layer
;;;
;;; Command:
;;;   R2A_EXPORTBLOCKINDEX
;;;
;;; Notes:
;;; - Uses assoc-list (no Scripting.Dictionary) for maximum compatibility.
;;; - Wraps ALL property access in vl-catch-all-apply to avoid COM exceptions.
;;; - Excludes xref-prefixed names containing '|' by default.
;;; ==========================================================

(vl-load-com)

;; ---------- Settings ----------
(setq *r2a-extract-include-layouts* T)
(setq *r2a-extract-include-nested*  T)
(setq *r2a-extract-exclude-xrefs*   T)
(setq *r2a-extract-progress-every*  5000) ;; top-level refs progress tick

(defun r2a--is-xref-name (nm)
  (and nm (wcmatch (strcase nm) "*|*"))
)

(defun r2a--safe (fn args / r)
  (setq r (vl-catch-all-apply fn args))
  (if (vl-catch-all-error-p r) nil r)
)

(defun r2a--safe-get (obj prop)
  (r2a--safe 'vlax-get-property (list obj prop))
)

(defun r2a--safe-invoke (obj method)
  (r2a--safe 'vlax-invoke (list obj method))
)

(defun r2a--effective-name (ins / n)
  ;; Try EffectiveName (dynamic blocks); fall back to Name
  (setq n (r2a--safe-get ins 'EffectiveName))
  (if (or (null n) (= n ""))
    (setq n (r2a--safe-get ins 'Name))
  )
  n
)

;; data record: (name top nested intable exampleLayer)
;; stored in assoc list by name
(defun r2a--get-rec (db name)
  (assoc name db)
)

(defun r2a--set-rec (db rec)
  ;; replace if exists, else append
  (if (assoc (car rec) db)
    (subst rec (assoc (car rec) db) db)
    (cons rec db)
  )
)

(defun r2a--inc (db name which / rec top nested intable ex)
  (setq rec (r2a--get-rec db name))
  (if rec
    (progn
      (setq top (cadr rec)
            nested (caddr rec)
            intable (cadddr rec)
            ex (car (cddddr rec)))
    )
    (progn
      (setq top 0 nested 0 intable "NO" ex "")
    )
  )

  (cond
    ((= which 0) (setq top (1+ top)))
    ((= which 1) (setq nested (1+ nested)))
  )

  (r2a--set-rec db (list name top nested intable ex))
)

(defun r2a--set-intable (db name / rec top nested intable ex)
  (setq rec (r2a--get-rec db name))
  (if rec
    (progn
      (setq top (cadr rec)
            nested (caddr rec)
            intable "YES"
            ex (car (cddddr rec)))
    )
    (progn
      (setq top 0 nested 0 intable "YES" ex "")
    )
  )
  (r2a--set-rec db (list name top nested intable ex))
)

(defun r2a--set-example-layer (db name lay / rec top nested intable ex)
  (if (and lay (/= lay ""))
    (progn
      (setq rec (r2a--get-rec db name))
      (if rec
        (progn
          (setq top (cadr rec)
                nested (caddr rec)
                intable (cadddr rec)
                ex (car (cddddr rec)))
        )
        (progn
          (setq top 0 nested 0 intable "NO" ex "")
        )
      )
      (if (= ex "")
        (setq ex lay)
      )
      (r2a--set-rec db (list name top nested intable ex))
    )
    db
  )
)

(defun r2a--csv-escape (s)
  (if (not s) (setq s ""))
  (if (or (wcmatch s "*,*") (wcmatch s "*\"*"))
    (strcat "\"" (vl-string-subst "\"\"" "\"" s) "\"")
    s
  )
)

(defun r2a--scan-top-level (doc db / ms obj nm lay cnt)
  (setq cnt 0)
  (setq ms (r2a--safe-get doc 'ModelSpace))
  (if ms
    (vlax-for obj ms
      (if (= (r2a--safe-get obj 'ObjectName) "AcDbBlockReference")
        (progn
          (setq nm  (r2a--effective-name obj))
          (setq lay (r2a--safe-get obj 'Layer))
          (if (and nm
                   (not (and *r2a-extract-exclude-xrefs* (r2a--is-xref-name nm))))
            (progn
              (setq db (r2a--inc db nm 0))
              (setq db (r2a--set-example-layer db nm lay))
            )
          )
          (setq cnt (1+ cnt))
          (if (= (rem cnt *r2a-extract-progress-every*) 0)
            (princ (strcat "\n  top-level scanned: " (itoa cnt)))
          )
        )
      )
    )
  )

  ;; Layouts (paperspace)
  (if *r2a-extract-include-layouts*
    (progn
      (princ "\nScanning layouts...")
      (vlax-for layObj (r2a--safe-get doc 'Layouts)
        (if (/= (strcase (r2a--safe-get layObj 'Name)) "MODEL")
          (progn
            (setq psBlock (r2a--safe-get layObj 'Block))
            (if psBlock
              (vlax-for obj psBlock
                (if (= (r2a--safe-get obj 'ObjectName) "AcDbBlockReference")
                  (progn
                    (setq nm  (r2a--effective-name obj))
                    (setq lay (r2a--safe-get obj 'Layer))
                    (if (and nm
                             (not (and *r2a-extract-exclude-xrefs* (r2a--is-xref-name nm))))
                      (progn
                        (setq db (r2a--inc db nm 0))
                        (setq db (r2a--set-example-layer db nm lay))
                      )
                    )
                  )
                )
              )
            )
          )
        )
      )
    )
  )

  db
)

(defun r2a--scan-block-table (db / blk name)
  (setq blk (tblnext "BLOCK" T))
  (while blk
    (setq name (cdr (assoc 2 blk)))
    (if (and name
             (= (cdr (assoc 70 blk)) 0)
             (not (wcmatch (strcase name) "`**"))        ;; anonymous
             (not (wcmatch (strcase name) "*_SPACE*"))   ;; layouts
             (not (and *r2a-extract-exclude-xrefs* (r2a--is-xref-name name))))
      (setq db (r2a--set-intable db name))
    )
    (setq blk (tblnext "BLOCK"))
  )
  db
)

(defun r2a--scan-nested (db / blk bname btr e ed nm done total pct)
  (if *r2a-extract-include-nested*
    (progn
      ;; count eligible blocks for progress
      (setq total 0)
      (setq blk (tblnext "BLOCK" T))
      (while blk
        (setq bname (cdr (assoc 2 blk)))
        (if (and bname
                 (= (cdr (assoc 70 blk)) 0)
                 (not (wcmatch (strcase bname) "`**"))
                 (not (wcmatch (strcase bname) "*_SPACE*"))
                 (not (and *r2a-extract-exclude-xrefs* (r2a--is-xref-name bname))))
          (setq total (1+ total))
        )
        (setq blk (tblnext "BLOCK"))
      )

      (setq done 0)
      (princ (strcat "\nScanning nested INSERTs in " (itoa total) " block defs..."))

      (setq blk (tblnext "BLOCK" T))
      (while blk
        (setq bname (cdr (assoc 2 blk)))
        (if (and bname
                 (= (cdr (assoc 70 blk)) 0)
                 (not (wcmatch (strcase bname) "`**"))
                 (not (wcmatch (strcase bname) "*_SPACE*"))
                 (not (and *r2a-extract-exclude-xrefs* (r2a--is-xref-name bname))))
          (progn
            (setq btr (tblobjname "BLOCK" bname))
            (if btr
              (progn
                (setq e (entnext btr))
                (while e
                  (setq ed (entget e))
                  (if (and ed (= (cdr (assoc 0 ed)) "INSERT"))
                    (progn
                      (setq nm (cdr (assoc 2 ed)))
                      (if (and nm
                               (not (and *r2a-extract-exclude-xrefs* (r2a--is-xref-name nm))))
                        (setq db (r2a--inc db nm 1))
                      )
                    )
                  )
                  (setq e (entnext e))
                )
              )
            )

            (setq done (1+ done))
            (if (or (= done 1) (= done total) (= (rem done 50) 0))
              (progn
                (setq pct (fix (* 100.0 (/ (float done) (max 1 total)))))
                (princ (strcat "\n  nested pass: " (itoa done) "/" (itoa total)
                               " (" (itoa pct) "%)"))
              )
            )
          )
        )
        (setq blk (tblnext "BLOCK"))
      )
      (princ "\nNested scan done.")
    )
  )
  db
)

(defun r2a--write-csv (path db / fh rec)
  (setq fh (open path "w"))
  (if (not fh)
    nil
    (progn
      (write-line "block_name,top_level_count,nested_count,in_block_table,example_layer" fh)
      ;; db is assoc list: (name top nested intable exLayer)
      (foreach rec db
        (write-line
          (strcat
            (r2a--csv-escape (car rec)) ","
            (itoa (cadr rec)) ","
            (itoa (caddr rec)) ","
            (cadddr rec) ","
            (r2a--csv-escape (car (cddddr rec)))
          )
          fh
        )
      )
      (close fh)
      T
    )
  )
)

(defun c:R2A_EXPORTBLOCKINDEX ( / doc out db ok)
  (vl-load-com)
  (setq doc (vla-get-ActiveDocument (vlax-get-acad-object)))

  (setq out (getfiled "Save block lexicon CSV as..." "" "csv" 1))
  (if (or (not out) (= out ""))
    (progn (princ "\nCancelled.") (princ))
    (progn
      (setq db '())

      (princ "\nR2A_EXPORTBLOCKINDEX: scanning top-level inserts (defensive)...")
      (setq db (r2a--scan-top-level doc db))

      (princ "\nR2A_EXPORTBLOCKINDEX: scanning block table...")
      (setq db (r2a--scan-block-table db))

      (setq db (r2a--scan-nested db))

      (princ "\nR2A_EXPORTBLOCKINDEX: writing CSV...")
      (setq ok (r2a--write-csv out db))

      (if ok
        (princ (strcat "\nDone. Wrote lexicon to: " out))
        (princ "\nFailed to write lexicon CSV (check folder permissions/path).")
      )
      (princ)
    )
  )
)