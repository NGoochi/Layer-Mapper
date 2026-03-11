(defun c:SELWALL ()
  (setq ss (ssget "X" '((0 . "INSERT") (2 . "*System Panel - Operable_Wall_*"))))
  (if ss
    (progn
      (sssetfirst nil ss)
      (princ (strcat "\n" (itoa (sslength ss)) " Operable Wall block(s) selected."))
    )
    (princ "\nNo matching blocks found.")
  )
  (princ)
)