;;; arsenale-script.el --- Facts read a line each, and what each changes said  -*- lexical-binding: t; -*-

;; Package-Requires: ((emacs "30.1") (sinopia "0.1.0"))

;;; Commentary:
;; The border of Arsenale.  A structure and the facts are read from text into values, and
;; refused there if they are not what they say.  The facts are added one at a time, from the
;; empty state, and each gives a line of Lisp, to be read again with `read':
;;
;;   (step FACT (earliest DAY) (start DAY) (change LEDGER))
;;
;; and the last line is (done ORDERS).  `earliest' is said of a need: the first day it could be
;; had.  `start' is said if the fact orders something more: the first day one of those orders
;; is released, which is the latest one can wait.  A need whose `earliest' is after its date
;; is late, and its `start' is before now.

;;; Code:

(require 'seq)
(require 'subr-x)
(require 'sinopia-sum)
(require 'sinopia-codec)
(require 'sinopia-effect)
(require 'sinopia-steps)
(require 'arsenale)

;;;; Reading

(defun arsenale-script--values (text)
  "The values of TEXT, one a line: a result.
An empty line and one that starts with a semicolon say nothing.  It is
\(err (unreadable LINE)) at the first line that does not read."
  (let* ((lines (seq-remove (lambda (line) (or (string-empty-p line) (string-prefix-p ";" line)))
                            (seq-map #'string-trim (split-string text "\n"))))
         (read (seq-map (lambda (line) (cons line (sinopia-try (lambda () (car (read-from-string line))))))
                        lines))
         (unread (seq-find (lambda (pair) (eq (cadr pair) 'err)) read)))
    (if unread
        (sinopia-err (list 'unreadable (car unread)))
      (sinopia-ok (seq-map #'caddr read)))))

(defun arsenale-script-structure (text)
  "The structure that TEXT says, a list of (NAME LEAD [PARTS [LOT]]): a result."
  (pcase (sinopia-try (lambda () (car (read-from-string text))))
    (`(ok ,(and items (pred proper-list-p)))
     (pcase (sinopia-try (lambda () (seq-map (lambda (item) (apply #'arsenale-item item)) items)))
       (`(ok ,items) (arsenale-structure items))
       (_ (sinopia-err '(not-a-structure)))))
    (_ (sinopia-err '(not-a-structure)))))

(defun arsenale-script--fact-p (structure fact)
  "Whether FACT is one, of an item of STRUCTURE, with whole numbers."
  (pcase fact
    (`(,(or 'need 'have) ,item ,quantity ,time)
     (and (assq item structure) (natnump quantity) (integerp time)))
    (`(cancel ,fact) (arsenale-script--fact-p structure fact))))

(defun arsenale-script-facts (structure text)
  "The facts that TEXT says, one a line, about the items of STRUCTURE: a result.
It is (err (not-a-fact VALUE)) at the first that is not one."
  (pcase (arsenale-script--values text)
    (`(ok ,facts)
     (let ((wrong (seq-remove (lambda (fact) (arsenale-script--fact-p structure fact)) facts)))
       (if wrong (sinopia-err (list 'not-a-fact (car wrong))) (sinopia-ok facts))))
    (err err)))

;;;; Adding, a fact a line

(defun arsenale-script--step (structure now state fact)
  "What FACT, added to STATE at NOW in STRUCTURE, gives: the list (STATE STEP)."
  (pcase-let* ((`(,after ,change) (arsenale-add structure state (arsenale-fact-ledger fact)))
               (start (arsenale-start structure change)))
    (list after
          `(step ,fact
                 ,@(pcase fact
                     (`(need ,item ,(and quantity (pred (< 0))) ,_)
                      `((earliest ,(arsenale-earliest structure state now item quantity)))))
                 ,@(and start `((start ,start)))
                 (change ,change)))))

(defun arsenale-script-steps (structure now facts)
  "The lines of FACTS added one at a time, from the empty state.
They are added at NOW, in STRUCTURE.  A step for each fact, and last
\(done ORDERS)."
  (pcase-let ((`(,state ,steps)
               (seq-reduce (pcase-lambda (`(,state ,steps) fact)
                             (pcase-let ((`(,after ,step) (arsenale-script--step structure now state fact)))
                               (list after (cons step steps))))
                           facts
                           (list arsenale-empty nil))))
    (append (reverse steps) (list `(done ,(arsenale-orders state))))))

;;;; The script

(defconst arsenale-script-options
  '((structure value "the file of the structure: a list of (NAME LEAD [PARTS [LOT]])")
    (now value "today, a whole number: 0 if not given"))
  "The options of the script.")

(defun arsenale-script--usage ()
  "The plan that says how the script is called, and leaves with 2."
  (list (sinopia-effect-say (concat "usage: arsenale --structure FILE [--now DAY] [FACTS]\n"
                                    (sinopia-flags-usage arsenale-script-options "  ")
                                    "FACTS is a file of facts, one a line; the standard input if not given:\n"
                                    "  (need ITEM QUANTITY DUE)  (have ITEM QUANTITY AT)  (cancel FACT)\n"))
        (sinopia-effect-exit 2)))

(defun arsenale-script--read (path reader)
  "The steps that read the file at PATH with READER, from its text to a result.
They give the value, or say why there is none and leave with 2: nothing is done."
  (sinopia-steps-use
   (sinopia-steps-effect #'sinopia-effect-read path)
   (lambda (read)
     (pcase (pcase read (`(ok ,text) (funcall reader text)) (err err))
       (`(ok ,value) (sinopia-steps-done value))
       (`(err ,reason) (sinopia-steps-fail (format "%s: %S" path reason) 2))))))

(defun arsenale-script (input)
  "The plan of the script arsenale for INPUT."
  (pcase (sinopia-try (lambda () (sinopia-flags-parse arsenale-script-options (sinopia-script-input-argv input))))
    ((and `(ok (,options ,files))
          (guard (alist-get 'structure options))
          (guard (string-match-p "\\`-?[0-9]+\\'" (alist-get 'now options "0")))
          (guard (null (cdr files))))
     (sinopia-steps-plan
      (sinopia-steps-use
       (arsenale-script--read (alist-get 'structure options) #'arsenale-script-structure)
       (lambda (structure)
         (sinopia-steps-use
          (arsenale-script--read (or (car files) sinopia-effect-stdin)
                                 (lambda (text) (arsenale-script-facts structure text)))
          (lambda (facts)
            (sinopia-steps-of
             (seq-map (lambda (line) (sinopia-effect-out (format "%S\n" line)))
                      (arsenale-script-steps structure (string-to-number (alist-get 'now options "0"))
                                             facts)))))))))
    (_ (arsenale-script--usage))))

(provide 'arsenale-script)
;;; arsenale-script.el ends here
