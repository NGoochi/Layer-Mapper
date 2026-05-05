;;;-----------------------------------------------------------------------------
;;; bridge.lsp — Event Layer Mapper LISP Engine
;;;-----------------------------------------------------------------------------
;;; All ELM-* commands callable from the HTML palette via the .NET bridge.
;;; Each command reads parameters from elm_params.json and writes results
;;; to elm_result.json in the system temp directory.
;;;
;;; Commands are defined with c: prefix so they register as AutoCAD commands.
;;;-----------------------------------------------------------------------------

(vl-load-com)

;;;=============================================================================
;;; JSON FILE EXCHANGE HELPERS
;;;=============================================================================

(setq *elm-exchange-dir*
  (strcat (vl-string-right-trim "\\" (getenv "TEMP")) "\\EventLayerMapper\\"))

(defun elm-params-path ()
  (strcat *elm-exchange-dir* "elm_params.json"))

(defun elm-result-path ()
  (strcat *elm-exchange-dir* "elm_result.json"))

(defun elm-target-map-path ()
  (strcat *elm-exchange-dir* "elm_target_map.txt"))

(defun elm-progress-path ()
  (strcat *elm-exchange-dir* "elm_progress.txt"))

(defun elm-read-target-map (/ fp line tab-pos bname layer result)
  "Read block-name→layer target map from TSV file written by C# bridge.
   Returns assoc list of (UPPERCASE-BLOCKNAME . layerName).
   Overrides appear last in file, so consing gives them precedence in assoc lookup."
  (setq fp (open (elm-target-map-path) "r"))
  (if fp
    (progn
      (setq result '())
      (while (setq line (read-line fp))
        (setq tab-pos (vl-string-search "\t" line))
        (if tab-pos
          (setq bname (substr line 1 tab-pos)
                layer (substr line (+ tab-pos 2))
                result (cons (cons (strcase bname) layer) result))))
      (close fp)
      result)
    nil))

(defun elm-write-progress (current total / fp)
  "Write progress counter for the C# bridge to relay to the UI."
  (setq fp (open (elm-progress-path) "w"))
  (if fp
    (progn
      (write-line (strcat (itoa current) "\t" (itoa total)) fp)
      (close fp))))

(defun elm-root-dir ()
  "Returns the content root directory containing config/ and ui/.
   Works for both dev layout (bridge.lsp at project root) and
   bundle layout (bridge.lsp in Contents/ alongside config/)."
  (if (and (boundp '*elm-root-dir*) *elm-root-dir*)
    *elm-root-dir*
    (progn
      (setq *elm-root-dir* (vl-filename-directory (findfile "bridge.lsp")))
      *elm-root-dir*)))

(defun elm-config-path (filename)
  (strcat (elm-root-dir) "\\config\\" filename))

;;;-----------------------------------------------------------------------------
;;; Minimal JSON writer — builds JSON strings from LISP data.
;;; Handles: strings, integers, reals, lists (as arrays), assoc lists (as objects).
;;;-----------------------------------------------------------------------------

(defun elm-json-encode (val)
  "Encode a LISP value to a JSON string."
  (cond
    ((null val) "null")
    ((= val T) "true")
    ((= (type val) 'STR)
      (strcat "\"" (elm-json-escape-string val) "\""))
    ((= (type val) 'INT)
      (itoa val))
    ((= (type val) 'REAL)
      (rtos val 2 6))
    ((and (listp val) (listp (car val)) (not (null (car val)))
          (= (type (caar val)) 'STR))
      (elm-json-encode-object val))
    ((listp val)
      (elm-json-encode-array val))
    (T (vl-princ-to-string val))))

(defun elm-json-escape-string (s / out i ch)
  (setq out "" i 1)
  (while (<= i (strlen s))
    (setq ch (substr s i 1))
    (cond
      ((= ch "\"") (setq out (strcat out "\\\"")))
      ((= ch "\\") (setq out (strcat out "\\\\")))
      ((= ch "\n") (setq out (strcat out "\\n")))
      ((= ch "\r") (setq out (strcat out "\\r")))
      ((= ch "\t") (setq out (strcat out "\\t")))
      (T (setq out (strcat out ch))))
    (setq i (1+ i)))
  out)

(defun elm-json-encode-array (lst / out first item)
  (setq out "[" first T)
  (foreach item lst
    (if first (setq first nil) (setq out (strcat out ",")))
    (setq out (strcat out (elm-json-encode item))))
  (strcat out "]"))

(defun elm-json-encode-object (alist / out first pair)
  (setq out "{" first T)
  (foreach pair alist
    (if first (setq first nil) (setq out (strcat out ",")))
    (setq out (strcat out
      "\"" (elm-json-escape-string (car pair)) "\":"
      (elm-json-encode (cdr pair)))))
  (strcat out "}"))

;;;-----------------------------------------------------------------------------
;;; Minimal JSON reader — parses JSON strings into LISP data.
;;; Handles: strings, numbers, booleans, null, arrays, objects (as assoc lists).
;;;-----------------------------------------------------------------------------

(defun elm-json-read-file (path / fp content line)
  "Read and parse a JSON file. Returns LISP data or nil on failure."
  (setq content "")
  (setq fp (open path "r"))
  (if fp
    (progn
      (while (setq line (read-line fp))
        (setq content (strcat content line)))
      (close fp)
      (if (> (strlen content) 0)
        (elm-json-parse content)
        nil))
    nil))

(defun elm-json-write-file (path data / jsonStr fp)
  "Write LISP data as JSON to a file.
   Builds the full JSON string in memory BEFORE opening the file so the
   window where the file exists but is empty is negligible."
  (setq jsonStr (elm-json-encode data))
  (setq fp (open path "w"))
  (if fp
    (progn
      (write-line jsonStr fp)
      (close fp)
      T)
    nil))

(defun elm-json-parse (str / pos)
  "Parse a JSON string into LISP data."
  (setq pos 0)
  (elm-json-parse-value str))

(defun elm-json-skip-ws (str)
  (while (and (< pos (strlen str))
              (member (substr str (1+ pos) 1) '(" " "\t" "\n" "\r")))
    (setq pos (1+ pos)))
  str)

(defun elm-json-parse-value (str / ch)
  (elm-json-skip-ws str)
  (if (>= pos (strlen str)) nil
    (progn
      (setq ch (substr str (1+ pos) 1))
      (cond
        ((= ch "\"") (elm-json-parse-string str))
        ((= ch "{")  (elm-json-parse-object str))
        ((= ch "[")  (elm-json-parse-array str))
        ((= ch "t")  (setq pos (+ pos 4)) T)
        ((= ch "f")  (setq pos (+ pos 5)) nil)
        ((= ch "n")  (setq pos (+ pos 4)) nil)
        ((or (= ch "-") (and (>= (ascii ch) 48) (<= (ascii ch) 57)))
          (elm-json-parse-number str))
        (T nil)))))

(defun elm-json-parse-string (str / out ch esc)
  (setq pos (1+ pos) out "")
  (while (and (< pos (strlen str))
              (/= (setq ch (substr str (1+ pos) 1)) "\""))
    (if (= ch "\\")
      (progn
        (setq pos (1+ pos))
        (setq esc (substr str (1+ pos) 1))
        (cond
          ((= esc "\"") (setq out (strcat out "\"")))
          ((= esc "\\") (setq out (strcat out "\\")))
          ((= esc "n")  (setq out (strcat out "\n")))
          ((= esc "r")  (setq out (strcat out "\r")))
          ((= esc "t")  (setq out (strcat out "\t")))
          ((= esc "/")  (setq out (strcat out "/")))
          (T (setq out (strcat out esc)))))
      (setq out (strcat out ch)))
    (setq pos (1+ pos)))
  (setq pos (1+ pos))
  out)

(defun elm-json-parse-number (str / start numstr val)
  (setq start pos)
  (while (and (< pos (strlen str))
              (member (substr str (1+ pos) 1)
                      '("0" "1" "2" "3" "4" "5" "6" "7" "8" "9" "." "-" "+" "e" "E")))
    (setq pos (1+ pos)))
  (setq numstr (substr str (1+ start) (- pos start)))
  (if (vl-string-search "." numstr)
    (atof numstr)
    (atoi numstr)))

(defun elm-json-parse-array (str / lst val done)
  (setq pos (1+ pos) lst '() done nil)
  (elm-json-skip-ws str)
  (if (and (< pos (strlen str)) (= (substr str (1+ pos) 1) "]"))
    (progn (setq pos (1+ pos)) lst)
    (progn
      (while (and (< pos (strlen str)) (not done))
        (setq val (elm-json-parse-value str))
        (setq lst (append lst (list val)))
        (elm-json-skip-ws str)
        (cond
          ((>= pos (strlen str)) (setq done T))
          ((= (substr str (1+ pos) 1) ",") (setq pos (1+ pos)))
          ((= (substr str (1+ pos) 1) "]") (setq pos (1+ pos)) (setq done T))
          (T (setq done T))))
      lst)))

(defun elm-json-parse-object (str / alist key val done)
  (setq pos (1+ pos) alist '() done nil)
  (elm-json-skip-ws str)
  (if (and (< pos (strlen str)) (= (substr str (1+ pos) 1) "}"))
    (progn (setq pos (1+ pos)) alist)
    (progn
      (while (and (< pos (strlen str)) (not done))
        (elm-json-skip-ws str)
        (if (and (< pos (strlen str)) (= (substr str (1+ pos) 1) "}"))
          (progn (setq pos (1+ pos)) (setq done T))
          (progn
            (setq key (elm-json-parse-string str))
            (elm-json-skip-ws str)
            (if (and (< pos (strlen str)) (= (substr str (1+ pos) 1) ":"))
              (setq pos (1+ pos)))
            (setq val (elm-json-parse-value str))
            (setq alist (append alist (list (cons key val))))
            (elm-json-skip-ws str)
            (cond
              ((>= pos (strlen str)) (setq done T))
              ((= (substr str (1+ pos) 1) ",") (setq pos (1+ pos)))
              ((= (substr str (1+ pos) 1) "}") (setq pos (1+ pos)) (setq done T))
              (T (setq done T))))))
      alist)))

;;;-----------------------------------------------------------------------------
;;; Helpers: write result shorthand
;;;-----------------------------------------------------------------------------

(defun elm-write-result (data)
  (elm-json-write-file (elm-result-path) data))

(defun elm-write-error (msg)
  "Emergency error writer — uses raw file I/O to guarantee a result file
   exists even if the JSON encoder itself has issues."
  (setq fp (open (elm-result-path) "w"))
  (if fp
    (progn
      (write-line (strcat "{\"error\":\"" (elm-json-escape-string msg) "\"}") fp)
      (close fp)))
  (princ (strcat "\n[ELM] Error: " msg))
  (princ))

(defun elm-safe-command (body-fn / result)
  "Wraps a LISP command body so any unhandled error still writes a result file."
  (setq result (vl-catch-all-apply body-fn '()))
  (if (vl-catch-all-error-p result)
    (elm-write-error (vl-catch-all-error-message result)))
  (princ))

(defun elm-read-params ()
  (elm-json-read-file (elm-params-path)))

;;;=============================================================================
;;; ENTITY HELPERS
;;;=============================================================================

(defun elm-get-block-name (ent / obj result)
  "Get the effective block name for an INSERT entity (handles dynamic blocks)."
  (setq result
    (vl-catch-all-apply
      (function
        (lambda ()
          (setq obj (vlax-ename->vla-object ent))
          (if (vlax-property-available-p obj 'EffectiveName)
            (vlax-get obj 'EffectiveName)
            (vlax-get obj 'Name))))
      '()))
  (if (vl-catch-all-error-p result)
    (cdr (assoc 2 (entget ent)))
    result))

(defun elm-is-xref-p (ent / obj result)
  "Returns T if the INSERT entity is an xref."
  (setq result
    (vl-catch-all-apply
      (function
        (lambda ()
          (setq obj (vlax-ename->vla-object ent))
          (= (vla-get-IsXRef obj) :vlax-true)))
      '()))
  (and (not (vl-catch-all-error-p result)) result))

(defun elm-skip-block-p (bname b70)
  "Returns T if a block definition should be skipped during processing."
  (or (not bname)
      (wcmatch (strcase bname) "*MODEL_SPACE*")
      (wcmatch (strcase bname) "*PAPER_SPACE*")
      (= (logand 4 (if b70 b70 0)) 4)))

;;;=============================================================================
;;; COMMAND: ELM-PING
;;;=============================================================================

(defun c:ELM-PING ()
  "Connectivity test — writes a simple status response."
  (elm-write-result
    (list
      (cons "status" "ok")
      (cons "version" "1.0")
      (cons "exchangeDir" *elm-exchange-dir*)))
  (princ "\n[ELM] Ping OK.")
  (princ))

;;;=============================================================================
;;; COMMAND: ELM-PICK-BLOCK
;;;=============================================================================

(defun c:ELM-PICK-BLOCK (/ sel ent ed blkname)
  "Prompts user to click a block in the drawing, returns its name."
  (setq sel (entsel "\nSelect a block reference: "))
  (if sel
    (progn
      (setq ent (car sel)
            ed  (entget ent))
      (if (= (cdr (assoc 0 ed)) "INSERT")
        (progn
          (setq blkname (elm-get-block-name ent))
          (elm-write-result
            (list (cons "blockName" (if blkname blkname ""))))
          (princ (strcat "\n[ELM] Block: " (if blkname blkname "(unknown)"))))
        (progn
          (elm-write-result
            (list (cons "error" "Selected entity is not a block reference")))
          (princ "\n[ELM] Not a block reference."))))
    (progn
      (elm-write-result
        (list (cons "error" "No entity selected")))
      (princ "\n[ELM] Selection cancelled.")))
  (princ))

;;;=============================================================================
;;; COMMAND: ELM-RUN-PREPROCESS
;;;=============================================================================

(defun c:ELM-RUN-PREPROCESS ()
  "Executes the full pre-process pipeline: explode linked blocks, zero, purge.
   If no blocks are specified the explode step skips and the rest still runs."
  (elm-safe-command
    (function (lambda (/ params blocks log-entries)
      (setq params (elm-read-params))
      (setq blocks (if params (cdr (assoc "blocks" params)) nil))
      (setq log-entries '())
      (setq log-entries (append log-entries (list (elm-preprocess-explode blocks))))
      (setq log-entries (append log-entries (list (elm-preprocess-normalise))))
      (setq log-entries (append log-entries (list (elm-preprocess-purge))))
      (elm-write-result
        (list
          (cons "status" "ok")
          (cons "steps" log-entries)))
      (princ "\n[ELM] Pre-process complete."))))
  (princ))

;;;=============================================================================
;;; COMMAND: ELM-EXPLODE / ELM-ZERO / ELM-PURGE
;;; Individual pre-process steps so the UI can run any one in isolation.
;;;=============================================================================

(defun c:ELM-EXPLODE ()
  "Explode linked blocks only. Requires 'blocks' in params."
  (elm-safe-command
    (function (lambda (/ params blocks step)
      (setq params (elm-read-params))
      (setq blocks (if params (cdr (assoc "blocks" params)) nil))
      (setq step (elm-preprocess-explode blocks))
      (elm-write-result (cons (cons "status" "ok") step)))))
  (princ))

(defun c:ELM-ZERO ()
  "Reset every entity (model space + block definitions) to Layer 0
   and ByLayer for color, linetype, lineweight, transparency. No params required."
  (elm-safe-command
    (function (lambda (/ step)
      (setq step (elm-preprocess-normalise))
      (elm-write-result (cons (cons "status" "ok") step)))))
  (princ))

(defun c:ELM-PURGE ()
  "Purge unused block definitions only. No params required."
  (elm-safe-command
    (function (lambda (/ step)
      (setq step (elm-preprocess-purge))
      (elm-write-result (cons (cons "status" "ok") step)))))
  (princ))

(defun elm-preprocess-explode (block-patterns / ss n i ent blkname matched
                                cnt-found cnt-matched cnt-exploded cnt-fail)
  "Explode top-level INSERTs matching the block name list. One level only."
  (setq cnt-found 0 cnt-matched 0 cnt-exploded 0 cnt-fail 0)
  (if (not block-patterns)
    (progn
      (princ "\n[ELM] Explode: no linked blocks specified, skipping.")
      (list (cons "step" "explode") (cons "skipped" T) (cons "reason" "no blocks specified")))
    (progn
      (setq ss (ssget "_X" (list (cons 0 "INSERT") (cons 410 "Model"))))
      (if (not ss)
        (list (cons "step" "explode") (cons "found" 0) (cons "matched" 0)
              (cons "exploded" 0) (cons "failed" 0))
        (progn
          (setq n (sslength ss) i 0)
          (repeat n
            (setq ent (ssname ss i))
            (setq cnt-found (1+ cnt-found))
            (if (not (elm-is-xref-p ent))
              (progn
                (setq blkname (elm-get-block-name ent))
                (setq matched nil)
                (if (and blkname (> (strlen blkname) 0))
                  (foreach pat block-patterns
                    (if (and (not matched) (wcmatch (strcase blkname) (strcase pat)))
                      (setq matched T))))
                (if matched
                  (progn
                    (setq cnt-matched (1+ cnt-matched))
                    (if (vl-catch-all-error-p
                          (vl-catch-all-apply
                            (function (lambda () (command "_.EXPLODE" ent "")))
                            '()))
                      (setq cnt-fail (1+ cnt-fail))
                      (setq cnt-exploded (1+ cnt-exploded)))))))
            (setq i (1+ i)))
          (princ (strcat "\n[ELM] Explode: " (itoa cnt-matched) " matched, "
                         (itoa cnt-exploded) " exploded."))
          (list (cons "step" "explode")
                (cons "found" cnt-found)
                (cons "matched" cnt-matched)
                (cons "exploded" cnt-exploded)
                (cons "failed" cnt-fail)))))))

(defun elm-preprocess-normalise (/ ss n i ent ed changed blk bname b70 subent
                                   cnt-ms cnt-ms-changed cnt-blk cnt-blk-changed)
  "Reset all entities to Layer 0 / ByLayer properties."
  (setq cnt-ms 0 cnt-ms-changed 0 cnt-blk 0 cnt-blk-changed 0)

  ;; Pass A: Model space entities
  (setq ss (ssget "_X" (list (cons 410 "Model"))))
  (if ss
    (progn
      (setq n (sslength ss) i 0)
      (repeat n
        (setq ent (ssname ss i)
              cnt-ms (1+ cnt-ms))
        (if (elm-reset-entity ent)
          (setq cnt-ms-changed (1+ cnt-ms-changed)))
        (setq i (1+ i)))))

  ;; Pass B: Block definition internals
  (setq blk (tblnext "BLOCK" T))
  (while blk
    (setq bname (cdr (assoc 2 blk))
          b70   (cdr (assoc 70 blk)))
    (if (not (elm-skip-block-p bname b70))
      (progn
        (setq cnt-blk (1+ cnt-blk))
        (setq subent (entnext (tblobjname "BLOCK" bname)))
        (while (and subent (/= (cdr (assoc 0 (entget subent))) "ENDBLK"))
          (if (elm-reset-entity subent)
            (setq cnt-blk-changed (1+ cnt-blk-changed)))
          (setq subent (entnext subent)))))
    (setq blk (tblnext "BLOCK")))

  (princ (strcat "\n[ELM] Normalise: MS " (itoa cnt-ms-changed) "/" (itoa cnt-ms)
                 " changed, Blocks " (itoa cnt-blk-changed) " ents in " (itoa cnt-blk) " defs."))
  (list (cons "step" "normalise")
        (cons "modelSpaceProcessed" cnt-ms)
        (cons "modelSpaceChanged" cnt-ms-changed)
        (cons "blockDefsProcessed" cnt-blk)
        (cons "blockEntsChanged" cnt-blk-changed)))

(defun elm-reset-entity (ent / ed changed)
  "Set entity to Layer 0, Color/Linetype/Lineweight = ByLayer. Returns T if changed.
   Handles Revit TrueColor (DXF 420/430) and entity-level transparency (DXF 440)."
  (setq ed (entget ent '("*")) changed nil)
  (if (not ed) nil
    (progn
      ;; Layer -> "0"
      (if (and (assoc 8 ed) (/= (cdr (assoc 8 ed)) "0"))
        (setq ed (subst (cons 8 "0") (assoc 8 ed) ed) changed T))
      ;; Color -> ByLayer (256)
      (if (assoc 62 ed)
        (if (/= (cdr (assoc 62 ed)) 256)
          (setq ed (subst (cons 62 256) (assoc 62 ed) ed) changed T)))
      ;; Remove TrueColor override (DXF 420) — Revit exports set this on almost every entity
      (if (assoc 420 ed)
        (setq ed (vl-remove-if (function (lambda (p) (= (car p) 420))) ed) changed T))
      ;; Remove color book name (DXF 430)
      (if (assoc 430 ed)
        (setq ed (vl-remove-if (function (lambda (p) (= (car p) 430))) ed) changed T))
      ;; Linetype -> ByLayer
      (if (assoc 6 ed)
        (if (/= (strcase (cdr (assoc 6 ed))) "BYLAYER")
          (setq ed (subst (cons 6 "ByLayer") (assoc 6 ed) ed) changed T)))
      ;; Lineweight -> ByLayer (-1)
      (if (assoc 370 ed)
        (if (/= (cdr (assoc 370 ed)) -1)
          (setq ed (subst (cons 370 -1) (assoc 370 ed) ed) changed T)))
      ;; Remove entity-level transparency (DXF 440) so it inherits from layer
      (if (assoc 440 ed)
        (setq ed (vl-remove-if (function (lambda (p) (= (car p) 440))) ed) changed T))
      (if changed
        (if (vl-catch-all-error-p
              (vl-catch-all-apply 'entmod (list ed)))
          nil T)
        nil))))

(defun elm-preprocess-purge ()
  "Purge unused block definitions only. Layers, linetypes, styles etc. are left untouched."
  (vl-catch-all-apply
    (function (lambda ()
      (command "._PURGE" "_BLOCKS" "*" "_N")))
    '())
  (princ "\n[ELM] Purge complete (unused blocks only).")
  (list (cons "step" "purge") (cons "status" "ok")))

;;;=============================================================================
;;; COMMAND: ELM-GET-ALL-BLOCKS
;;;=============================================================================

(defun c:ELM-GET-ALL-BLOCKS ()
  "Returns all block definition names and instance counts from modelspace."
  (elm-safe-command
    (function (lambda (/ ss n i ent blkname block-map pair result)
      (setq block-map '())
      (setq ss (ssget "_X" (list (cons 0 "INSERT") (cons 410 "Model"))))
      (if ss
        (progn
          (setq n (sslength ss) i 0)
          (repeat n
            (setq ent (ssname ss i))
            (setq blkname (elm-get-block-name ent))
            (if (and blkname (> (strlen blkname) 0))
              (progn
                (setq pair (assoc blkname block-map))
                (if pair
                  (setq block-map (subst (cons blkname (1+ (cdr pair))) pair block-map))
                  (setq block-map (cons (cons blkname 1) block-map)))))
            (setq i (1+ i)))))
      (setq result
        (mapcar (function (lambda (p)
                  (list (cons "name" (car p)) (cons "count" (cdr p)))))
                block-map))
      (elm-write-result
        (list
          (cons "status" "ok")
          (cons "totalInstances" (if ss (sslength ss) 0))
          (cons "uniqueBlocks" (length block-map))
          (cons "blocks" result)))
      (princ (strcat "\n[ELM] Found " (itoa (length block-map)) " unique block definitions."))))))

;;;=============================================================================
;;; COMMAND: ELM-RUN-ENGINE
;;;=============================================================================

(defun c:ELM-RUN-ENGINE ()
  "Matches block names against rules. Writes assignments map."
  (elm-safe-command
    (function (lambda (/ params rules mode blocks assignments unmatched
                         blk-name blk-count target summary)
      (setq params (elm-read-params))
      (setq rules  (cdr (assoc "rules" params)))
      (setq mode   (if (cdr (assoc "mode" params)) (cdr (assoc "mode" params)) "specificity"))
      (setq blocks (cdr (assoc "blocks" params)))

      (setq assignments '() unmatched '())
      (foreach blk blocks
        (setq blk-name  (cdr (assoc "name" blk))
              blk-count (cdr (assoc "count" blk)))
        (setq target (elm-match-rules blk-name rules mode))
        (if target
          (setq assignments
            (append assignments
              (list (list (cons "name" blk-name)
                          (cons "count" blk-count)
                          (cons "layer" target)))))
          (setq unmatched
            (append unmatched
              (list (list (cons "name" blk-name)
                          (cons "count" blk-count)))))))

      (setq summary
        (list (cons "status" "ok")
              (cons "matched" (length assignments))
              (cons "unmatched" (length unmatched))
              (cons "assignments" assignments)
              (cons "unmatchedBlocks" unmatched)))
      (elm-write-result summary)
      (princ (strcat "\n[ELM] Engine: " (itoa (length assignments)) " matched, "
                     (itoa (length unmatched)) " unmatched."))))))

(defun elm-match-rules (blkname rules mode / best-layer best-specificity
                        rule pat layer spec)
  "Match a block name against rules. Returns target layer or nil."
  (setq best-layer nil best-specificity -1)
  (foreach rule rules
    (setq pat   (cdr (assoc "pattern" rule))
          layer (cdr (assoc "layer" rule)))
    (if (and pat layer
             (wcmatch (strcase blkname) (strcase pat)))
      (if (= mode "manual")
        ;; Manual mode: first match wins
        (if (not best-layer)
          (setq best-layer layer))
        ;; Specificity mode: longest non-wildcard content wins
        (progn
          (setq spec (elm-pattern-specificity pat))
          (if (> spec best-specificity)
            (setq best-layer layer
                  best-specificity spec))))))
  best-layer)

(defun elm-pattern-specificity (pattern / i ch count)
  "Count non-wildcard characters in a pattern for specificity ranking."
  (setq count 0 i 1)
  (while (<= i (strlen pattern))
    (setq ch (substr pattern i 1))
    (if (not (member ch '("*" "?" "#" "@" "." "[" "]" "~" "`")))
      (setq count (1+ count)))
    (setq i (1+ i)))
  count)

;;;=============================================================================
;;; COMMAND: ELM-ENSURE-LAYERS
;;;=============================================================================

(defun elm-ensure-layers-core (layers / schema cnt-created cnt-updated cnt-failed
                                failed-names layer-data
                                lname lcolor ltype lweight ltransp lplot)
  "Core layer creation/update logic. Does NOT write to the result file.
   If layers is nil, reads from layer_schema.json.
   Counters reflect actual success: a failed entmake / vla-* call increments
   cnt-failed (and the layer name is captured) instead of being miscounted
   as a success. Returns status assoc list."
  (if (not layers)
    (progn
      (setq schema (elm-json-read-file (elm-config-path "layer_schema.json")))
      (if schema (setq layers (cdr (assoc "layers" schema))))))
  (if (not layers)
    (progn
      (princ "\n[ELM] Warning: no layer data available.")
      (list (cons "error" "No layer data available")))
    (progn
      (setq cnt-created 0 cnt-updated 0 cnt-failed 0 failed-names '())
      (foreach layer-data layers
        (setq lname   (cdr (assoc "name" layer-data))
              lcolor  (cdr (assoc "color" layer-data))
              ltype   (cdr (assoc "linetype" layer-data))
              lweight (cdr (assoc "lineweight" layer-data))
              ltransp (cdr (assoc "transparency" layer-data))
              lplot   (cdr (assoc "plot" layer-data)))
        (if lname
          (if (tblsearch "LAYER" lname)
            (if (elm-update-layer lname lcolor ltype lweight ltransp lplot)
              (setq cnt-updated (1+ cnt-updated))
              (progn
                (setq cnt-failed (1+ cnt-failed))
                (setq failed-names (cons lname failed-names))))
            (if (elm-create-layer lname lcolor ltype lweight ltransp lplot)
              (setq cnt-created (1+ cnt-created))
              (progn
                (setq cnt-failed (1+ cnt-failed))
                (setq failed-names (cons lname failed-names)))))))
      (princ (strcat "\n[ELM] Layers: " (itoa cnt-created) " created, "
                     (itoa cnt-updated) " updated, "
                     (itoa cnt-failed) " failed."))
      (list (cons "status" "ok")
            (cons "created" cnt-created)
            (cons "updated" cnt-updated)
            (cons "failed" cnt-failed)
            (cons "failedLayers" (reverse failed-names))))))

(defun c:ELM-ENSURE-LAYERS ()
  "Creates/updates layers. Uses params 'layers' if provided, else reads layer_schema.json."
  (elm-safe-command
    (function (lambda (/ params layers result)
      (setq params (elm-read-params))
      (setq layers (cdr (assoc "layers" params)))
      (setq result (elm-ensure-layers-core layers))
      (elm-write-result result))))
  (princ))

(defun elm-resolve-linetype (ltname / fallbacks fb)
  "Resolve a linetype name, falling back to standard equivalents."
  (if (and ltname (> (strlen ltname) 0) (tblsearch "LTYPE" ltname))
    ltname
    (progn
      (setq fallbacks
        (list (cons "Beca DASHED" "DASHED")
              (cons "Beca HIDDEN2" "HIDDEN2")))
      (setq fb (cdr (assoc ltname fallbacks)))
      (cond
        ((and fb (tblsearch "LTYPE" fb))
          (princ (strcat "\n[ELM] Warning: '" ltname "' not found, using '" fb "'"))
          fb)
        ((tblsearch "LTYPE" "Continuous") "Continuous")
        (T nil)))))

(defun elm-lineweight-mm-to-enum (mm-val)
  "Convert a lineweight in mm (e.g. 0.13) to AutoCAD enum (e.g. 13)."
  (cond
    ((not mm-val) -1)
    ((= mm-val "Default") -3)
    ((= (type mm-val) 'STR) (fix (* (atof mm-val) 100.0)))
    ((= (type mm-val) 'REAL) (fix (* mm-val 100.0)))
    ((= (type mm-val) 'INT) mm-val)
    (T -1)))

(defun elm-create-layer (lname lcolor ltype lweight ltransp lplot / dxf resolvedLT lwEnum result)
  "Create a new layer with specified properties.
   Returns T on success, nil on failure. AutoCAD 2026 requires the
   AcDbSymbolTableRecord / AcDbLayerTableRecord subclass markers on
   table-record entmakes; older versions were lenient and omitting
   them was the silent-fail bug behind 'Load to DWG' doing nothing."
  (setq resolvedLT (elm-resolve-linetype ltype)
        lwEnum     (elm-lineweight-mm-to-enum lweight))
  (setq dxf (list (cons 0 "LAYER")
                  (cons 100 "AcDbSymbolTableRecord")
                  (cons 100 "AcDbLayerTableRecord")
                  (cons 2 lname)
                  (cons 70 0)))
  (if (and lcolor (numberp lcolor))
    (setq dxf (append dxf (list (cons 62 (fix lcolor))))))
  (if resolvedLT
    (setq dxf (append dxf (list (cons 6 resolvedLT)))))
  (setq result (entmake dxf))
  (if result
    (progn
      (elm-update-layer lname lcolor ltype lweight ltransp lplot)
      T)
    (progn
      (princ (strcat "\n[ELM] entmake failed for layer: " (if lname lname "(nil)")))
      nil)))

(defun elm-update-layer (lname lcolor ltype lweight ltransp lplot / lay resolvedLT lwEnum result)
  "Update properties of an existing layer.
   Returns T on success, nil on failure. Errors are reported to the
   command line instead of being silently swallowed."
  (setq resolvedLT (elm-resolve-linetype ltype)
        lwEnum     (elm-lineweight-mm-to-enum lweight))
  (setq result
    (vl-catch-all-apply
      (function
        (lambda ()
          (setq lay (vla-item
                      (vla-get-layers
                        (vla-get-activedocument (vlax-get-acad-object)))
                      lname))
          (if (and lcolor (numberp lcolor))
            (vla-put-color lay (fix lcolor)))
          (if resolvedLT
            (vla-put-linetype lay resolvedLT))
          (if (and lwEnum (/= lwEnum -1))
            (vla-put-lineweight lay lwEnum))
          (if lplot
            (vla-put-plottable lay
              (if (or (= lplot T) (= (strcase (if (= (type lplot) 'STR) lplot "")) "YES"))
                :vlax-true :vlax-false)))))
      '()))
  (if (vl-catch-all-error-p result)
    (progn
      (princ (strcat "\n[ELM] update failed for layer '" (if lname lname "(nil)") "': "
                     (vl-catch-all-error-message result)))
      nil)
    T))

;;;=============================================================================
;;; COMMAND: ELM-APPLY-LAYERS
;;;=============================================================================

(defun c:ELM-APPLY-LAYERS ()
  "Commits layer assignments to the drawing.
   Reads target map from fast TSV file (written by C# bridge) instead of JSON.
   Reports progress every 200 entities for UI feedback."
  (elm-safe-command
    (function (lambda (/ target-map ss n i ent blkname ed
                         target current-layer
                         cnt-applied cnt-skipped cnt-missed)
      ;; Read target map from fast TSV (no JSON parsing)
      (setq target-map (elm-read-target-map))
      (if (not target-map)
        (progn
          (elm-write-result (list (cons "error" "No target map file — check bridge")))
          (princ "\n[ELM] Error: elm_target_map.txt not found."))
        (progn
          ;; Ensure all schema layers exist (uses core helper — no result file written)
          (elm-ensure-layers-core nil)

          (command "._UNDO" "_BE")
          (setq cnt-applied 0 cnt-skipped 0 cnt-missed 0)
          (setq ss (ssget "_X" (list (cons 0 "INSERT") (cons 410 "Model"))))
          (if ss
            (progn
              (setq n (sslength ss) i 0)
              (repeat n
                (setq ent (ssname ss i))
                (setq blkname (elm-get-block-name ent))
                (if blkname
                  (progn
                    (setq target (cdr (assoc (strcase blkname) target-map)))
                    (if target
                      (if (tblsearch "LAYER" target)
                        (progn
                          (setq ed (entget ent))
                          (setq current-layer (cdr (assoc 8 ed)))
                          (if (= (strcase current-layer) (strcase target))
                            (setq cnt-skipped (1+ cnt-skipped))
                            (progn
                              (vl-catch-all-apply
                                (function (lambda ()
                                  (entmod (subst (cons 8 target) (assoc 8 ed) ed))))
                                '())
                              (setq cnt-applied (1+ cnt-applied)))))
                        (setq cnt-missed (1+ cnt-missed)))
                      (setq cnt-missed (1+ cnt-missed)))))
                (if (= (rem i 200) 0)
                  (elm-write-progress i n))
                (setq i (1+ i)))))
          (command "._UNDO" "_END")

          (elm-write-result
            (list (cons "status" "ok")
                  (cons "applied" cnt-applied)
                  (cons "skipped" cnt-skipped)
                  (cons "missed" cnt-missed)))
          (princ (strcat "\n[ELM] Applied: " (itoa cnt-applied) " changed, "
                         (itoa cnt-skipped) " already correct, "
                         (itoa cnt-missed) " missed."))))))))

;;;=============================================================================
;;; COMMAND: ELM-SAVE-RULESET / ELM-LOAD-RULESET
;;;=============================================================================

(defun c:ELM-SAVE-RULESET (/ params path rules fp)
  "Saves the current ruleset to a JSON file chosen by the user."
  (setq params (elm-read-params))
  (setq rules  (cdr (assoc "rules" params)))
  (setq path   (getfiled "Save Ruleset" "" "json" 1))
  (if (and path (/= path ""))
    (progn
      (elm-json-write-file path (list (cons "rules" rules)))
      (elm-write-result
        (list (cons "status" "ok") (cons "path" path)))
      (princ (strcat "\n[ELM] Ruleset saved to: " path)))
    (progn
      (elm-write-result (list (cons "status" "cancelled")))
      (princ "\n[ELM] Save cancelled.")))
  (princ))

(defun c:ELM-LOAD-RULESET (/ path data rules)
  "Loads a ruleset from a JSON file chosen by the user."
  (setq path (getfiled "Load Ruleset" "" "json" 0))
  (if (and path (/= path ""))
    (progn
      (setq data (elm-json-read-file path))
      (if data
        (progn
          (setq rules (cdr (assoc "rules" data)))
          (elm-write-result
            (list (cons "status" "ok")
                  (cons "path" path)
                  (cons "rules" rules)
                  (cons "count" (length rules))))
          (princ (strcat "\n[ELM] Loaded " (itoa (length rules)) " rules from: " path)))
        (progn
          (elm-write-result (list (cons "error" "Failed to parse ruleset file")))
          (princ "\n[ELM] Error reading ruleset."))))
    (progn
      (elm-write-result (list (cons "status" "cancelled")))
      (princ "\n[ELM] Load cancelled.")))
  (princ))

;;;=============================================================================
;;; COMMAND: ELM-EXPORT-RULES-CSV
;;;=============================================================================

(defun c:ELM-EXPORT-RULES-CSV (/ params rules path fp rule pat lay)
  "Exports the current ruleset as a CSV file."
  (setq params (elm-read-params))
  (setq rules  (cdr (assoc "rules" params)))
  (setq path   (getfiled "Export Rules CSV" "" "csv" 1))
  (if (and path (/= path ""))
    (progn
      (setq fp (open path "w"))
      (if fp
        (progn
          (write-line "pattern,layer" fp)
          (foreach rule rules
            (setq pat (cdr (assoc "pattern" rule))
                  lay (cdr (assoc "layer" rule)))
            (write-line (strcat "\"" pat "\",\"" lay "\"") fp))
          (close fp)
          (elm-write-result
            (list (cons "status" "ok") (cons "path" path)))
          (princ (strcat "\n[ELM] CSV exported to: " path)))
        (progn
          (elm-write-result (list (cons "error" "Could not create file")))
          (princ "\n[ELM] Error creating file."))))
    (progn
      (elm-write-result (list (cons "status" "cancelled")))
      (princ "\n[ELM] Export cancelled.")))
  (princ))

;;;=============================================================================
;;; COMMAND: ELM-IMPORT-LAYER-CSV
;;;=============================================================================

(defun c:ELM-IMPORT-LAYER-CSV (/ path fp line parts layers lname lcolor ltype
                                  lweight ltransp lplot first-line)
  "Import layer definitions from a CSV file. Returns the parsed layer list."
  (setq path (getfiled "Import Layer CSV" "" "csv" 0))
  (if (and path (/= path ""))
    (progn
      (setq fp (open path "r"))
      (if fp
        (progn
          (setq layers '() first-line T)
          (while (setq line (read-line fp))
            (if first-line
              (setq first-line nil)
              (progn
                (setq parts (elm-csv-split line))
                (if (>= (length parts) 1)
                  (progn
                    (setq lname   (nth 0 parts)
                          lcolor  (if (>= (length parts) 2) (nth 1 parts) "")
                          ltype   (if (>= (length parts) 3) (nth 2 parts) "Continuous")
                          lweight (if (>= (length parts) 4) (nth 3 parts) "")
                          ltransp (if (>= (length parts) 5) (nth 4 parts) "0")
                          lplot   (if (>= (length parts) 6) (nth 5 parts) "Yes"))
                    (if (and lname (> (strlen lname) 0))
                      (setq layers
                        (append layers
                          (list (list
                            (cons "name" lname)
                            (cons "color" (if (and lcolor (> (strlen lcolor) 0))
                                            (atoi lcolor) 7))
                            (cons "linetype" (if (and ltype (> (strlen ltype) 0))
                                               ltype "Continuous"))
                            (cons "lineweight" (if (and lweight (> (strlen lweight) 0))
                                                 lweight ""))
                            (cons "transparency" (if (and ltransp (> (strlen ltransp) 0))
                                                   (atoi ltransp) 0))
                            (cons "plot" (if (and lplot (> (strlen lplot) 0))
                                           lplot "Yes"))))))))))))
          (close fp)
          (elm-write-result
            (list (cons "status" "ok")
                  (cons "path" path)
                  (cons "count" (length layers))
                  (cons "layers" layers)))
          (princ (strcat "\n[ELM] Imported " (itoa (length layers)) " layers from: " path)))
        (progn
          (elm-write-result (list (cons "error" "Could not open file")))
          (princ "\n[ELM] Error opening CSV."))))
    (progn
      (elm-write-result (list (cons "status" "cancelled")))
      (princ "\n[ELM] Import cancelled.")))
  (princ))

(defun elm-csv-split (line / result current in-quote i ch)
  "Split a CSV line into a list of strings, respecting double-quote escaping."
  (setq result '() current "" in-quote nil i 1)
  (while (<= i (strlen line))
    (setq ch (substr line i 1))
    (cond
      ((and (= ch "\"") (not in-quote))
        (setq in-quote T))
      ((and (= ch "\"") in-quote)
        (if (and (<= (1+ i) (strlen line)) (= (substr line (1+ i) 1) "\""))
          (progn (setq current (strcat current "\"")) (setq i (1+ i)))
          (setq in-quote nil)))
      ((and (= ch ",") (not in-quote))
        (setq result (append result (list current)))
        (setq current ""))
      (T (setq current (strcat current ch))))
    (setq i (1+ i)))
  (append result (list current)))

;;;=============================================================================
;;; COMMAND: ELM-EXPORT-LAYER-CSV
;;;=============================================================================

(defun c:ELM-EXPORT-LAYER-CSV (/ schema layers path fp layer-data
                                   lname lcolor ltype lweight ltransp lplot)
  "Export the current layer schema to a CSV file."
  (setq schema (elm-json-read-file (elm-config-path "layer_schema.json")))
  (if (not schema)
    (progn
      (elm-write-result (list (cons "error" "Could not read layer_schema.json")))
      (princ "\n[ELM] Error: layer_schema.json not found."))
    (progn
      (setq layers (cdr (assoc "layers" schema)))
      (setq path (getfiled "Export Layer CSV" "" "csv" 1))
      (if (and path (/= path ""))
        (progn
          (setq fp (open path "w"))
          (if fp
            (progn
              (write-line "name,color,linetype,lineweight,transparency,plot" fp)
              (foreach layer-data layers
                (setq lname   (cdr (assoc "name" layer-data))
                      lcolor  (cdr (assoc "color" layer-data))
                      ltype   (cdr (assoc "linetype" layer-data))
                      lweight (cdr (assoc "lineweight" layer-data))
                      ltransp (cdr (assoc "transparency" layer-data))
                      lplot   (cdr (assoc "plot" layer-data)))
                (write-line
                  (strcat "\"" (if lname lname "") "\","
                          (if (numberp lcolor) (itoa (fix lcolor)) (if lcolor lcolor "")) ","
                          "\"" (if ltype ltype "Continuous") "\","
                          (cond
                            ((numberp lweight) (rtos lweight 2 2))
                            ((= (type lweight) 'STR) lweight)
                            (T ""))
                          ","
                          (if (numberp ltransp) (itoa ltransp) (if ltransp ltransp "0")) ","
                          (cond
                            ((= lplot T) "Yes")
                            ((= (type lplot) 'STR) lplot)
                            (T "Yes")))
                  fp))
              (close fp)
              (elm-write-result
                (list (cons "status" "ok") (cons "path" path)))
              (princ (strcat "\n[ELM] Layer CSV exported to: " path)))
            (progn
              (elm-write-result (list (cons "error" "Could not create file")))
              (princ "\n[ELM] Error creating file."))))
        (progn
          (elm-write-result (list (cons "status" "cancelled")))
          (princ "\n[ELM] Export cancelled.")))))
  (princ))

;;;-----------------------------------------------------------------------------
(princ "\n[ELM] bridge.lsp loaded. All ELM commands registered.")
(princ)
