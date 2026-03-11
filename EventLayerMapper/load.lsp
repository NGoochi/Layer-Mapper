;;;-----------------------------------------------------------------------------
;;; load.lsp — Event Layer Mapper Entry Point (Development Use)
;;;-----------------------------------------------------------------------------
;;; For development: drag this file into AutoCAD 2026 to manually load.
;;; For deployment:  use Install.bat instead — the .bundle package
;;;                  auto-loads everything via PackageContents.xml.
;;;-----------------------------------------------------------------------------

(defun elm-resolve-root (/ src)
  "Resolve the EventLayerMapper root directory from this file's location."
  (setq src (findfile "load.lsp"))
  (if src
    (vl-filename-directory src)
    nil))

(defun C:ELM-LOAD (/ root dll-path bridge-path)
  "Load the Event Layer Mapper components."
  (vl-load-com)
  (setq root (elm-resolve-root))
  (if (not root)
    (progn
      (princ "\n[ELM] ERROR: Cannot find load.lsp directory.")
      (princ))
    (progn
      (princ (strcat "\n[ELM] Root: " root))

      ;; Load the .NET palette DLL
      (setq dll-path (strcat root "\\bin\\EventLayerMapper.dll"))
      (if (findfile dll-path)
        (progn
          (princ (strcat "\n[ELM] Loading .NET DLL: " dll-path))
          (command "._NETLOAD" dll-path))
        (princ (strcat "\n[ELM] WARNING: DLL not found at " dll-path
                       "\n      Build the src/ project first. Palette will not be available.")))

      ;; Load the LISP bridge
      (setq bridge-path (strcat root "\\bridge.lsp"))
      (if (findfile bridge-path)
        (progn
          (princ (strcat "\n[ELM] Loading bridge: " bridge-path))
          (load bridge-path))
        (princ (strcat "\n[ELM] ERROR: bridge.lsp not found at " bridge-path)))

      (princ "\n[ELM] ============================================")
      (princ "\n[ELM]  Event Layer Mapper loaded successfully.")
      (princ "\n[ELM]  Type ELM to open the palette.")
      (princ "\n[ELM] ============================================")
      (princ "\n")))
  (princ))

(defun C:ELM-AUTOLOAD (/ root load-path acaddoc acaddoc-path fp content
                         marker already-installed)
  "Install Event Layer Mapper to auto-load on every AutoCAD startup.
   Writes a load line into acaddoc.lsp in AutoCAD's support folder."
  (setq root (elm-resolve-root))
  (if (not root)
    (progn (princ "\n[ELM] Cannot resolve root directory.") (princ))
    (progn
      (setq load-path (strcat root "\\load.lsp"))
      (setq marker ";;; EVENT-LAYER-MAPPER-AUTOLOAD")

      ;; Find or create acaddoc.lsp
      (setq acaddoc-path (findfile "acaddoc.lsp"))
      (if (not acaddoc-path)
        (setq acaddoc-path
          (strcat (vl-filename-directory (findfile "acad.lsp"))
                  "\\acaddoc.lsp")))
      (if (not acaddoc-path)
        (setq acaddoc-path
          (strcat (getvar "ROAMABLEROOTPREFIX") "Support\\acaddoc.lsp")))

      ;; Check if already installed
      (setq already-installed nil)
      (if (findfile acaddoc-path)
        (progn
          (setq fp (open acaddoc-path "r") content "")
          (while (setq line (read-line fp))
            (setq content (strcat content line "\n")))
          (close fp)
          (if (vl-string-search marker content)
            (setq already-installed T))))

      (if already-installed
        (princ "\n[ELM] Auto-load already installed.")
        (progn
          (setq fp (open acaddoc-path "a"))
          (if fp
            (progn
              (write-line "" fp)
              (write-line marker fp)
              (write-line (strcat "(if (findfile \"" (vl-string-translate "\\" "/" load-path)
                                  "\") (load \"" (vl-string-translate "\\" "/" load-path) "\"))") fp)
              (close fp)
              (princ (strcat "\n[ELM] Auto-load installed in: " acaddoc-path)))
            (princ "\n[ELM] Could not write to acaddoc.lsp"))))
      (princ))))

;; Auto-run on load
(C:ELM-LOAD)
