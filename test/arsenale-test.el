;;; arsenale-test.el --- The laws of Arsenale, as tests  -*- lexical-binding: t; -*-

;;; Commentary:
;; The laws say the algebra: the ledgers are a group, the orders are a hull of the needs, and
;; adding is an action of the group on the states.  Then one example, a bicycle, where an
;; example says more.
;;   emacs --batch -Q -L ../sinopia/lisp -L lisp -l test/arsenale-test.el -f ert-run-tests-batch-and-exit

;;; Code:

(require 'ert)
(require 'seq)
(require 'sinopia-law)
(require 'sinopia-sum)
(require 'sinopia-effect)
(require 'arsenale)
(require 'arsenale-script)

(defconst arsenale-test--root
  (expand-file-name ".." (file-name-directory (or load-file-name buffer-file-name)))
  "The repository: this file is in its test/.")

;;;; Generators

(defconst arsenale-test--names '(a b c d e)
  "The items of the generated structures: each is made only of those after it.")

(defun arsenale-test--gen-profile ()
  "A generator of profiles, with quantities of both signs."
  (sinopia-gen-map
   (lambda (entries)
     (seq-reduce (pcase-lambda (profile `(,time ,quantity))
                   (arsenale-profile-sum profile (arsenale-profile-scale quantity `((,time . 1)))))
                 entries nil))
   (sinopia-gen-list (sinopia-gen-tuple (list (sinopia-gen-nat) (sinopia-gen-integer))))))

(defun arsenale-test--gen-nat-profile ()
  "A generator of profiles with positive quantities only."
  (sinopia-gen-map (lambda (profile) (seq-map (lambda (entry) (cons (car entry) (abs (cdr entry)))) profile))
                   (arsenale-test--gen-profile)))

(defun arsenale-test--gen-ledger (&optional quantity)
  "A generator of ledgers on the items of the tests.
QUANTITY generates the quantities: of both signs, if not given."
  (sinopia-gen-map
   (lambda (entries)
     (seq-reduce (pcase-lambda (ledger `(,item ,time ,quantity))
                   (arsenale-sum ledger (arsenale-only item (arsenale-profile-scale quantity `((,time . 1))))))
                 entries arsenale-none))
   (sinopia-gen-list (sinopia-gen-tuple (list (sinopia-gen-element arsenale-test--names)
                                              (sinopia-gen-nat)
                                              (or quantity (sinopia-gen-integer)))))))

(defun arsenale-test--gen-lot ()
  "A generator of lots: 1, 2 or 3."
  (sinopia-gen-element '(1 2 3)))

(defun arsenale-test--gen-structure (&optional lot)
  "A generator of structures on the items of the tests.
LOT generates the lots: 1, 2 or 3, if not given."
  (sinopia-gen-map
   (lambda (items)
     (pcase-exhaustive (arsenale-structure
                        (seq-map-indexed
                         (pcase-lambda (`(,lead ,lot ,parts) index)
                           (arsenale-item (nth index arsenale-test--names) lead
                                          (seq-uniq (seq-map (pcase-lambda (`(,below ,quantity))
                                                               (cons (nth (min (+ index 1 below) 4) arsenale-test--names)
                                                                     quantity))
                                                             (and (< index 4) parts))
                                                    (lambda (one other) (eq (car one) (car other))))
                                          lot))
                         items))
       (`(ok ,structure) structure)))
   (sinopia-gen-tuple
    (seq-map (lambda (_)
               (sinopia-gen-tuple
                (list (sinopia-gen-map (lambda (n) (% n 5)) (sinopia-gen-nat))
                      (or lot (arsenale-test--gen-lot))
                      (sinopia-gen-map (lambda (parts) (seq-take parts 2))
                                       (sinopia-gen-list
                                        (sinopia-gen-tuple (list (sinopia-gen-map (lambda (n) (% n 3)) (sinopia-gen-nat))
                                                                 (sinopia-gen-element '(1 2 3)))))))))
             arsenale-test--names))))

(defun arsenale-test--state (structure facts)
  "The state of FACTS, added all at once to the empty one, in STRUCTURE."
  (car (arsenale-add structure arsenale-empty facts)))

;;;; What the orders are, said without adding: from the top, each item from what it goes into

(defun arsenale-test--needs (structure facts item)
  "What is needed of ITEM, by FACTS and by the orders of what it goes into."
  (seq-reduce
   (pcase-lambda (needs `(,parent ,lead ,parts ,_))
     (let ((quantity (alist-get item parts)))
       (if quantity
           (arsenale-profile-sum
            needs
            (arsenale-profile-scale quantity
                                    (arsenale-profile-shift (- lead) (arsenale-test--orders structure facts parent))))
         needs)))
   structure
   (arsenale-of facts item)))

(defun arsenale-test--orders (structure facts item)
  "The orders of ITEM, for FACTS in STRUCTURE."
  (arsenale-net (nth 3 (assq item structure)) (arsenale-test--needs structure facts item)))

(defun arsenale-test--running (profile)
  "PROFILE summed up to each of its times: ((TIME . TOTAL) ...)."
  (cdr (seq-reduce (pcase-lambda (`(,total . ,totals) `(,time . ,quantity))
                     (cons (+ total quantity) (append totals (list (cons time (+ total quantity))))))
                   profile (list 0))))

(defun arsenale-test--at (running time)
  "The total of RUNNING, as `arsenale-test--running' gives it, at TIME."
  (or (cdar (last (seq-filter (lambda (entry) (<= (car entry) time)) running))) 0))

;;;; The laws

(defconst arsenale-test-laws
  (list
   ;; The ledgers are a group.
   (sinopia-law 'arsenale-sum-associates "Three ledgers sum the same either way."
                (list (arsenale-test--gen-ledger) (arsenale-test--gen-ledger) (arsenale-test--gen-ledger))
                (lambda (a b c) (equal (arsenale-sum (arsenale-sum a b) c) (arsenale-sum a (arsenale-sum b c)))))
   (sinopia-law 'arsenale-sum-commutes "Two ledgers sum the same in either order."
                (list (arsenale-test--gen-ledger) (arsenale-test--gen-ledger))
                (lambda (a b) (equal (arsenale-sum a b) (arsenale-sum b a))))
   (sinopia-law 'arsenale-sum-has-the-empty-list-as-zero "The empty list added changes nothing."
                (list (arsenale-test--gen-ledger))
                (lambda (a) (and (equal (arsenale-sum a arsenale-none) a) (equal (arsenale-sum arsenale-none a) a))))
   (sinopia-law 'arsenale-minus-is-the-opposite "A ledger and its opposite sum to the empty list."
                (list (arsenale-test--gen-ledger))
                (lambda (a) (equal (arsenale-sum a (arsenale-minus a)) arsenale-none)))

   ;; The orders are a hull of the needs.
   (sinopia-law 'arsenale-net-covers
                "What has been received is at every time what has been needed, or more, and not less than nothing."
                (list (arsenale-test--gen-lot) (arsenale-test--gen-profile))
                (lambda (lot profile)
                  (let ((needed (arsenale-test--running profile))
                        (received (arsenale-test--running (arsenale-net lot profile))))
                    (seq-every-p (pcase-lambda (`(,time . ,total))
                                   (>= (arsenale-test--at received time) (max total 0)))
                                 needed))))
   (sinopia-law 'arsenale-net-is-the-least
                "What has been received is less than a lot above the most that has been needed so far."
                (list (arsenale-test--gen-lot) (arsenale-test--gen-profile))
                (lambda (lot profile)
                  (let ((needed (arsenale-test--running profile))
                        (received (arsenale-test--running (arsenale-net lot profile))))
                    (seq-every-p (pcase-lambda (`(,time . ,_))
                                   (< (arsenale-test--at received time)
                                      (+ lot (seq-reduce #'max
                                                         (seq-map #'cdr (seq-filter (lambda (entry) (<= (car entry) time))
                                                                                    needed))
                                                         0))))
                                 needed))))
   (sinopia-law 'arsenale-net-orders-only-more "Every order is positive, and a multiple of the lot."
                (list (arsenale-test--gen-lot) (arsenale-test--gen-profile))
                (lambda (lot profile)
                  (seq-every-p (lambda (order) (and (> (cdr order) 0) (= (% (cdr order) lot) 0)))
                               (arsenale-net lot profile))))
   (sinopia-law 'arsenale-net-twice-is-once "The orders that cover some orders are those orders."
                (list (arsenale-test--gen-lot) (arsenale-test--gen-profile))
                (lambda (lot profile)
                  (equal (arsenale-net lot (arsenale-net lot profile)) (arsenale-net lot profile))))
   (sinopia-law 'arsenale-net-grows "More needs, sooner, are covered by more orders, sooner."
                (list (arsenale-test--gen-lot) (arsenale-test--gen-profile) (arsenale-test--gen-nat-profile))
                (lambda (lot profile more)
                  (let ((before (arsenale-test--running (arsenale-net lot profile)))
                        (after (arsenale-test--running (arsenale-net lot (arsenale-profile-sum profile more)))))
                    (seq-every-p (lambda (time) (>= (arsenale-test--at after time) (arsenale-test--at before time)))
                                 (seq-map #'car (append before after))))))

   ;; Adding is an action of the group on the states.
   (sinopia-law 'arsenale-add-one-by-one-is-all-at-once
                "Two ledgers added one after the other leave the state of their sum added at once."
                (list (arsenale-test--gen-structure) (arsenale-test--gen-ledger) (arsenale-test--gen-ledger))
                (lambda (structure a b)
                  (equal (car (arsenale-add structure (arsenale-test--state structure a) b))
                         (arsenale-test--state structure (arsenale-sum a b)))))
   (sinopia-law 'arsenale-add-nothing "The empty list added leaves the state, and changes nothing."
                (list (arsenale-test--gen-structure) (arsenale-test--gen-ledger))
                (lambda (structure a)
                  (let ((state (arsenale-test--state structure a)))
                    (equal (arsenale-add structure state arsenale-none) (list state arsenale-none)))))
   (sinopia-law 'arsenale-add-and-take-back "A ledger added and then its opposite leave the state as it was."
                (list (arsenale-test--gen-structure) (arsenale-test--gen-ledger) (arsenale-test--gen-ledger))
                (lambda (structure a b)
                  (let ((state (arsenale-test--state structure a)))
                    (equal (car (arsenale-add structure (car (arsenale-add structure state b)) (arsenale-minus b)))
                           state))))
   (sinopia-law 'arsenale-add-says-the-change "The orders after are the orders before and the change."
                (list (arsenale-test--gen-structure) (arsenale-test--gen-ledger) (arsenale-test--gen-ledger))
                (lambda (structure a b)
                  (pcase-let* ((state (arsenale-test--state structure a))
                               (`(,after ,change) (arsenale-add structure state b)))
                    (equal (arsenale-orders after) (arsenale-sum (arsenale-orders state) change)))))
   (sinopia-law 'arsenale-add-plans-as-from-the-top
                "The orders of each item cover what the facts and the orders of what it goes into need of it."
                (list (arsenale-test--gen-structure) (arsenale-test--gen-ledger) (arsenale-test--gen-ledger))
                (lambda (structure a b)
                  (let ((orders (arsenale-orders (car (arsenale-add structure (arsenale-test--state structure a) b)))))
                    (seq-every-p (lambda (item)
                                   (equal (arsenale-of orders item)
                                          (arsenale-test--orders structure (arsenale-sum a b) item)))
                                 arsenale-test--names))))
   (sinopia-law 'arsenale-add-is-linear-without-stock
                "With needs only and no lots, what a ledger changes does not depend on the state."
                (list (arsenale-test--gen-structure (sinopia-gen-element '(1)))
                      (arsenale-test--gen-ledger (sinopia-gen-nat))
                      (arsenale-test--gen-ledger (sinopia-gen-nat)))
                (lambda (structure a b)
                  (equal (nth 1 (arsenale-add structure (arsenale-test--state structure a) b))
                         (nth 1 (arsenale-add structure arsenale-empty b)))))

   ;; As soon as it can be.
   (sinopia-law 'arsenale-later-is-in-time-too "A need that is in time at a date is in time a day later."
                (list (arsenale-test--gen-structure) (arsenale-test--gen-ledger)
                      (sinopia-gen-element arsenale-test--names) (sinopia-gen-nat) (sinopia-gen-nat) (sinopia-gen-nat))
                (lambda (structure a item quantity now wait)
                  (let ((state (arsenale-test--state structure a)))
                    (or (not (arsenale-in-time-p structure state now
                                                 (arsenale-fact-need item (1+ quantity) (+ now wait))))
                        (arsenale-in-time-p structure state now
                                            (arsenale-fact-need item (1+ quantity) (+ now wait 1)))))))
   (sinopia-law 'arsenale-earliest-is-the-first
                "The earliest date is in time, the day before is not, and it is within the lead of the item."
                (list (arsenale-test--gen-structure) (arsenale-test--gen-ledger)
                      (sinopia-gen-element arsenale-test--names) (sinopia-gen-nat) (sinopia-gen-nat))
                (lambda (structure a item quantity now)
                  (let* ((state (arsenale-test--state structure a))
                         (earliest (arsenale-earliest structure state now item (1+ quantity))))
                    (and (arsenale-in-time-p structure state now (arsenale-fact-need item (1+ quantity) earliest))
                         (<= now earliest (+ now (arsenale-lead structure item)))
                         (or (= earliest now)
                             (not (arsenale-in-time-p structure state now
                                                      (arsenale-fact-need item (1+ quantity) (1- earliest)))))))))
   (sinopia-law 'arsenale-earliest-from-nothing-is-the-lead
                "With nothing said, the earliest date is the longest way down the parts, from now."
                (list (arsenale-test--gen-structure) (sinopia-gen-element arsenale-test--names)
                      (sinopia-gen-nat) (sinopia-gen-nat))
                (lambda (structure item quantity now)
                  (= (arsenale-earliest structure arsenale-empty now item (1+ quantity))
                     (+ now (arsenale-lead structure item)))))

   ;; A fact is a ledger.
   (sinopia-law 'arsenale-cancel-is-the-opposite "A fact and the same taken back say nothing."
                (list (sinopia-gen-element arsenale-test--names) (sinopia-gen-nat) (sinopia-gen-nat)
                      (sinopia-gen-element (list #'arsenale-fact-need #'arsenale-fact-have)))
                (lambda (item quantity time constructor)
                  (let ((fact (funcall constructor item quantity time)))
                    (equal (arsenale-sum (arsenale-fact-ledger fact)
                                         (arsenale-fact-ledger (arsenale-fact-cancel fact)))
                           arsenale-none)))))
  "The laws of Arsenale.")

(seq-do #'sinopia-law-ert arsenale-test-laws)
(seq-do #'sinopia-law-ert (sinopia-card-laws arsenale-fact))

;;;; The structure

(ert-deftest arsenale-structure-puts-each-item-before-its-parts ()
  (should (equal (arsenale-structure (list (arsenale-item 'spoke 5)
                                           (arsenale-item 'wheel 3 '((spoke . 36)))
                                           (arsenale-item 'bike 2 '((wheel . 2)))))
                 '(ok ((bike 2 ((wheel . 2)) 1) (wheel 3 ((spoke . 36)) 1) (spoke 5 nil 1))))))

(ert-deftest arsenale-structure-refuses-what-is-not-one ()
  (should (equal (arsenale-structure (list (arsenale-item 'a 1 '((b . 1))) (arsenale-item 'b 1 '((a . 1)))))
                 '(err (cycle a))))
  (should (equal (arsenale-structure (list (arsenale-item 'a 1 '((b . 1))))) '(err (unknown-part a b))))
  (should (equal (arsenale-structure (list (arsenale-item 'a 1) (arsenale-item 'a 2))) '(err (twice a))))
  (should (equal (arsenale-structure '((a -1 nil 1))) '(err (not-an-item (a -1 nil 1)))))
  (should (equal (arsenale-structure '((a 1 ((b . 0)) 1))) '(err (not-an-item (a 1 ((b . 0)) 1))))))

;;;; A bicycle

(defconst arsenale-test--bike
  (pcase-exhaustive (arsenale-structure (list (arsenale-item 'bike 2 '((wheel . 2) (frame . 1)))
                                              (arsenale-item 'wheel 3 '((rim . 1) (spoke . 36)))
                                              (arsenale-item 'frame 10)
                                              (arsenale-item 'rim 7)
                                              (arsenale-item 'spoke 5 nil 100)))
    (`(ok ,structure) structure))
  "A bicycle: two wheels and a frame; a wheel, a rim and 36 spokes, bought by the hundred.")

(ert-deftest arsenale-bike-from-the-empty-list ()
  "Ten bicycles for day 30: every order, at the day it is received, and the day each starts."
  (pcase-let ((`(,state ,change)
               (arsenale-add arsenale-test--bike arsenale-empty
                             (arsenale-fact-ledger (arsenale-fact-need 'bike 10 30)))))
    (should (equal change
                   '((bike (30 . 10)) (frame (28 . 10)) (rim (25 . 20)) (spoke (25 . 800)) (wheel (28 . 20)))))
    (should (equal (arsenale-orders state) change))
    (should (equal (arsenale-releases arsenale-test--bike change)
                   '((bike (28 . 10)) (frame (18 . 10)) (rim (18 . 20)) (spoke (20 . 800)) (wheel (25 . 20)))))
    (should (equal (arsenale-start arsenale-test--bike change) 18))
    (should (equal (arsenale-lead arsenale-test--bike 'bike) 12))))

(ert-deftest arsenale-bike-stock-stops-the-change ()
  "With wheels in stock a need changes only what the stock does not cover."
  (let* ((add (lambda (state fact) (arsenale-add arsenale-test--bike state (arsenale-fact-ledger fact))))
         (stocked (car (funcall add arsenale-empty (arsenale-fact-have 'wheel 30 0)))))
    (pcase-let ((`(,state ,change) (funcall add stocked (arsenale-fact-need 'bike 10 30))))
      ;; Twenty wheels come from the stock: no rim, no spoke.
      (should (equal change '((bike (30 . 10)) (frame (28 . 10)))))
      ;; Ten more need ten wheels more than the stock has: 360 spokes, so 400.
      (should (equal (nth 1 (funcall add state (arsenale-fact-need 'bike 10 40)))
                     '((bike (40 . 10)) (frame (38 . 10)) (rim (35 . 10)) (spoke (35 . 400)) (wheel (38 . 10)))))
      ;; Taken back, the change is the opposite of what it was.
      (should (equal (nth 1 (funcall add state (arsenale-fact-cancel (arsenale-fact-need 'bike 10 30))))
                     (arsenale-minus change))))))

(ert-deftest arsenale-bike-as-soon-as-it-can-be ()
  "From nothing a bicycle takes the longest way down; with frames and wheels there, its own lead."
  (let* ((add (lambda (state fact) (car (arsenale-add arsenale-test--bike state (arsenale-fact-ledger fact)))))
         (stocked (funcall add (funcall add arsenale-empty (arsenale-fact-have 'wheel 4 0))
                           (arsenale-fact-have 'frame 2 0))))
    (should (equal (arsenale-earliest arsenale-test--bike arsenale-empty 100 'bike 1) 112))
    (should (equal (arsenale-earliest arsenale-test--bike stocked 100 'bike 2) 102))
    ;; A third has no frame: ten days for it, and two to put it together.
    (should (equal (arsenale-earliest arsenale-test--bike stocked 100 'bike 3) 112))
    (should (arsenale-in-time-p arsenale-test--bike stocked 100 (arsenale-fact-need 'bike 2 102)))
    (should-not (arsenale-in-time-p arsenale-test--bike stocked 100 (arsenale-fact-need 'bike 2 101)))))

;;;; The script

(defconst arsenale-test--files
  '(("bike.eld" . "((bike 2 ((wheel . 2) (frame . 1))) (wheel 3) (frame 10))")
    ("facts" . "; stock first\n(have wheel 2 0)\n\n(need bike 1 20)\n(cancel (need bike 1 20))\n"))
  "The files of the world the script is tried in.")

(defun arsenale-test--script (argv &optional files)
  "What the script means for ARGV, with FILES more: the list (OUT ERR CODE)."
  (seq-take (sinopia-effect-denote (arsenale-script (sinopia-script-input :argv argv))
                                   (list :files (append files arsenale-test--files)))
            3))

(ert-deftest arsenale-script-says-a-step-a-fact ()
  (should (equal (arsenale-test--script '("--structure" "bike.eld" "--now" "5" "facts"))
                 (list (concat "(step (have wheel 2 0) (change nil))\n"
                               "(step (need bike 1 20) (earliest 17) (start 8) (change ((bike (20 . 1)) (frame (18 . 1)))))\n"
                               "(step (cancel (need bike 1 20)) (change ((bike (20 . -1)) (frame (18 . -1)))))\n"
                               "(done nil)\n")
                       "" 0))))

(ert-deftest arsenale-script-what-it-says-reads-back ()
  "Each line is a value, and the changes of the steps sum to the orders at the end."
  (pcase-let* ((`(,out . ,_) (arsenale-test--script '("--structure" "bike.eld" "facts")
                                                    '(("facts" . "(need bike 3 20)\n(have frame 1 0)\n(need bike 1 9)\n"))))
               (lines (seq-map (lambda (line) (car (read-from-string line))) (split-string out "\n" t))))
    (should (equal (seq-reduce #'arsenale-sum
                               (seq-map (lambda (step) (cadr (assq 'change (cddr step)))) (butlast lines))
                               arsenale-none)
                   (cadr (car (last lines)))))))

(ert-deftest arsenale-script-does-nothing-with-what-it-cannot-read ()
  (should (equal (arsenale-test--script '("--structure" "bike.eld" "facts") '(("facts" . "(need boat 1 20)\n")))
                 '("" "facts: (not-a-fact (need boat 1 20))\n" 2)))
  (should (equal (arsenale-test--script '("--structure" "bike.eld" "facts") '(("facts" . "(need bike 1 20)\n(need\n")))
                 '("" "facts: (unreadable \"(need\")\n" 2)))
  (should (equal (arsenale-test--script '("--structure" "loop.eld" "facts") '(("loop.eld" . "((a 1 ((b . 1))) (b 1 ((a . 1))))")))
                 '("" "loop.eld: (cycle a)\n" 2)))
  (should (equal (arsenale-test--script '("--structure" "none.eld" "facts"))
                 '("" "none.eld: (file-missing \"none.eld\")\n" 2)))
  (should (equal (nth 2 (arsenale-test--script '("facts"))) 2))
  (should (equal (nth 2 (arsenale-test--script '("--structure" "bike.eld" "--now" "soon" "facts"))) 2)))

(ert-deftest arsenale-keeps-to-the-good-parts ()
  "Arsenale is written in the subset of Emacs Lisp that Sinopia is: see its tools/good-parts.el.
The check is Sinopia's, found beside its lisp/; without it there the test is skipped."
  (let ((check (seq-some (lambda (directory)
                           (let ((file (expand-file-name "../tools/good-parts.el" directory)))
                             (and (file-exists-p file) file)))
                         load-path)))
    (skip-unless check)
    (load check nil t)
    (should (equal (seq-mapcat (intern "sinopia-good-parts-check-file")
                               (directory-files (expand-file-name "lisp" arsenale-test--root) t "\\.el\\'"))
                   nil))))

;;;; The book

(ert-deftest arsenale-libro-is-current ()
  "The answers written in the book (libro/*.org) are what Emacs answers now.
The examples are evaluated again in a clean Emacs (tools/libro.el); `make libro'
writes them back after a change."
  (let* ((out (with-temp-buffer
                (list (apply #'call-process (expand-file-name invocation-name invocation-directory) nil t nil
                             `("--batch" "-Q"
                               ,@(seq-mapcat (lambda (dir) (list "-L" dir)) load-path)
                               "-l" ,(expand-file-name "tools/libro.el" arsenale-test--root)
                               "-f" "arsenale-libro-check"))
                      (buffer-string)))))
    (should (equal out (list 0 (cadr out))))
    (should (string-match-p "the book is current" (cadr out)))))

(provide 'arsenale-test)
;;; arsenale-test.el ends here
