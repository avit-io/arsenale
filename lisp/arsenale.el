;;; arsenale.el --- A plan of requirements, computed by adding them  -*- lexical-binding: t; -*-

;; Version: 0.1.0
;; Package-Requires: ((emacs "30.1") (sinopia "0.1.0"))

;;; Commentary:
;; A requirement is a quantity of an item at a time.  The requirements are not a list that a
;; program goes through: they are the elements of a group, the sums of (ITEM TIME QUANTITY)
;; with whole quantities, and the empty list is its zero.  A need is a positive quantity, and
;; what there is, in stock or on its way, is a negative one: stock is a need taken back.  It is
;; the group that the needs, which alone can only be added, make when each is given its
;; opposite.  So a need that is withdrawn is added as any other, and what changes in a plan is
;; a plan.
;;
;; There is one operation, `arsenale-add': from a state and some facts, the state after them
;; and what has changed in the orders.  The state, the facts and the change are of one type, a
;; ledger.  The plan of many facts is the facts added one at a time to `arsenale-empty', in
;; any order, or all at once: that it is the same is a law, and the law is a test.
;;
;; Three things are computed, each in its own algebra:
;;
;;   what is needed below  a sum    the bill of materials is linear: each part is the order
;;                                  of what it goes into, times a quantity, a lead time before
;;   what is ordered       a hull   `arsenale-net': the least orders that cover the needs.
;;                                  It is not linear, and it is why a change depends on the
;;                                  state: a need that the stock covers orders nothing
;;   when                  max, +   `arsenale-lead': the longest way down the bill
;;
;; The orders are as late as they can be, since they are the least that cover: an order is
;; received when it is needed, and released its lead time before (`arsenale-releases').  As
;; soon as it can be is the other question, asked of one need: the first date at which adding
;; it orders nothing that should already have been released (`arsenale-earliest').  A need
;; added later orders less, and later, at every item: so there is a first date, and it is found
;; by halving.
;;
;; A time is a whole number, a day or a bucket: a date is a string at the border.
;; ponytail: every item can be made in any quantity at once.  A capacity would make the orders
;; of two items depend on each other, and there would be no one latest plan.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'sinopia-sum)

;;;; Sums: a sorted alist with no zero, so that two that are equal are `equal'

(defun arsenale--sum (before plus one other)
  "The sum of the alists ONE and OTHER, sorted by BEFORE on their keys.
Two values under the same key are added by PLUS, and a key whose sum is 0 or
nil is left out."
  (named-let next ((one one) (other other) (sum nil))
    (cond ((null one) (append (reverse sum) other))
          ((null other) (append (reverse sum) one))
          ((funcall before (caar one) (caar other)) (next (cdr one) other (cons (car one) sum)))
          ((funcall before (caar other) (caar one)) (next one (cdr other) (cons (car other) sum)))
          (t (let ((value (funcall plus (cdar one) (cdar other))))
               (next (cdr one) (cdr other)
                     (if (memq value '(0 nil)) sum (cons (cons (caar one) value) sum))))))))

;;;; Profiles: the quantities of one item in time, ((TIME . QUANTITY) ...)

(defun arsenale-profile-sum (one other)
  "The sum of the profiles ONE and OTHER."
  (arsenale--sum #'< #'+ one other))

(defun arsenale-profile-scale (factor profile)
  "PROFILE with each quantity FACTOR times."
  (and (/= factor 0)
       (seq-map (pcase-lambda (`(,time . ,quantity)) (cons time (* factor quantity))) profile)))

(defun arsenale-profile-shift (days profile)
  "PROFILE with each time DAYS later: earlier, if DAYS is negative."
  (seq-map (pcase-lambda (`(,time . ,quantity)) (cons (+ time days) quantity)) profile))

(defun arsenale-net (lot profile)
  "The least orders that cover PROFILE: a profile of receipts, in multiples of LOT.
PROFILE is what is needed, positive, and what there is, negative.  At every
time what has been received is at least what has been needed, and the least
such: so each order is as late as it can be.  Nothing received is taken back:
what has been received starts from nothing and only grows."
  (pcase-let ((`(,_ ,_ ,receipts)
               (seq-reduce
                (pcase-lambda (`(,owed ,planned ,receipts) `(,time . ,quantity))
                  (let* ((owing (+ owed quantity))
                         (wanted (* lot (ceiling owing lot))))
                    (if (> wanted planned)
                        (list owing wanted (cons (cons time (- wanted planned)) receipts))
                      (list owing planned receipts))))
                profile
                (list 0 0 nil))))
    (reverse receipts)))

;;;; Ledgers: the profiles of the items, ((ITEM . PROFILE) ...)

(defconst arsenale-none nil
  "The ledger with nothing in it: the zero of the sum, and the empty list.")

(defun arsenale-only (item profile)
  "The ledger of PROFILE for ITEM, and nothing else."
  (and profile (list (cons item profile))))

(defun arsenale-of (ledger item)
  "The profile of ITEM in LEDGER."
  (alist-get item ledger))

(defun arsenale-sum (one other)
  "The sum of the ledgers ONE and OTHER."
  (arsenale--sum #'string< #'arsenale-profile-sum one other))

(defun arsenale-minus (ledger)
  "The opposite of LEDGER: added to it, it gives `arsenale-none'."
  (seq-map (pcase-lambda (`(,item . ,profile)) (cons item (arsenale-profile-scale -1 profile)))
           ledger))

;;;; Facts: what one says, each a ledger

(sinopia-defdata arsenale-fact
  (need item quantity due)              ; QUANTITY of ITEM is needed at DUE
  (have item quantity at)               ; QUANTITY of ITEM is there from AT: stock, or a receipt
  (cancel fact))                        ; FACT is taken back

(defun arsenale-fact-ledger (fact)
  "The ledger that FACT says: a need is positive, what there is negative."
  (pcase-exhaustive fact
    (`(need ,item ,quantity ,due) (arsenale-only item (arsenale-profile-scale quantity `((,due . 1)))))
    (`(have ,item ,quantity ,at) (arsenale-only item (arsenale-profile-scale (- quantity) `((,at . 1)))))
    (`(cancel ,fact) (arsenale-minus (arsenale-fact-ledger fact)))))

;;;; The structure: of what each item is made, and in how long

(defun arsenale-item (name lead &optional parts lot)
  "The item NAME, made or bought in LEAD days: the list (NAME LEAD PARTS LOT).
PARTS is an alist from the items it is made of to the quantity of each in one of
it.  It is ordered in multiples of LOT, 1 if not given."
  (list name lead parts (or lot 1)))

(defun arsenale--item-p (value)
  "Whether VALUE is an item, as `arsenale-item' builds it."
  (pcase value
    (`(,(pred symbolp) ,(pred natnump) ,(and parts (pred proper-list-p)) ,(and (pred natnump) (pred (< 0))))
     (seq-every-p (lambda (part)
                    (pcase part (`(,(pred symbolp) . ,(and (pred natnump) (pred (< 0)))) t)))
                  parts))))

(define-error 'arsenale-cycle "An item is made of itself")

(defun arsenale--below (items path done name)
  "DONE with NAME before it, and before NAME what it is made of in ITEMS.
PATH is the items one came down from: NAME among them is an `arsenale-cycle'."
  (cond ((memq name done) done)
        ((memq name path) (signal 'arsenale-cycle (list name)))
        (t (cons name
                 (seq-reduce (lambda (done part) (arsenale--below items (cons name path) done (car part)))
                             (nth 2 (assq name items))
                             done)))))

(defun arsenale-structure (items)
  "The structure of ITEMS, each as `arsenale-item' builds it: a result.
It is (ok ITEMS), each item before the items it is made of, which is the order
they are planned in.  Or it is (err (not-an-item VALUE)), (err (twice NAME)),
\(err (unknown-part NAME PART)) or (err (cycle NAME))."
  (let* ((names (seq-map #'car-safe items))
         (wrong (seq-remove #'arsenale--item-p items))
         (twice (seq-find (lambda (name) (> (seq-count (lambda (other) (eq other name)) names) 1)) names))
         (unknown (seq-some (pcase-lambda (`(,name ,_ ,parts . ,_))
                              (seq-some (lambda (part) (and (not (memq (car part) names))
                                                            (list name (car part))))
                                        parts))
                            (and (not wrong) items))))
    (cond (wrong (sinopia-err (list 'not-an-item (car wrong))))
          (twice (sinopia-err (list 'twice twice)))
          (unknown (sinopia-err (cons 'unknown-part unknown)))
          (t (condition-case cycle
                 (sinopia-ok (seq-map (lambda (name) (assq name items))
                                      (seq-reduce (lambda (done name) (arsenale--below items nil done name))
                                                  names
                                                  nil)))
               (arsenale-cycle (sinopia-err (cons 'cycle (cdr cycle)))))))))

(defun arsenale-lead (structure item)
  "The days from nothing to ITEM in STRUCTURE: the longest way down its parts.
An item that STRUCTURE does not have takes none."
  (pcase (assq item structure)
    (`(,_ ,lead ,parts ,_)
     (+ lead (seq-reduce #'max (seq-map (lambda (part) (arsenale-lead structure (car part))) parts) 0)))
    (_ 0)))

;;;; The plan

(defconst arsenale-empty (list arsenale-none arsenale-none arsenale-none)
  "The state before any fact: the list (FACTS NEEDS ORDERS), three ledgers.
FACTS is what has been said.  NEEDS is what is needed of each item, by what has
been said and by the orders of what it goes into.  ORDERS is what is ordered of
each, at the time it is received.")

(defun arsenale-orders (state)
  "The orders of STATE: of each item, what is received and when."
  (nth 2 state))

(defun arsenale--step (needs orders)
  "The function that plans one item, given the NEEDS and the ORDERS before.
It takes (MORE CHANGE) and an item: MORE is what is needed more than before, and
CHANGE what is ordered more.  It gives the two after the item: its orders
cover what it needs now, and their change is needed of its parts, a lead time
earlier."
  (pcase-lambda (`(,more ,change) `(,name ,lead ,parts ,lot))
    (if (null (arsenale-of more name))
        (list more change)
      (let* ((ordered (arsenale-net lot (arsenale-profile-sum (arsenale-of needs name)
                                                               (arsenale-of more name))))
             (moved (arsenale-profile-sum ordered (arsenale-profile-scale -1 (arsenale-of orders name))))
             (released (arsenale-profile-shift (- lead) moved)))
        (list (seq-reduce (pcase-lambda (more `(,part . ,quantity))
                            (arsenale-sum more (arsenale-only part (arsenale-profile-scale quantity released))))
                          parts
                          more)
              (arsenale-sum change (arsenale-only name moved)))))))

(defun arsenale-add (structure state facts)
  "Add the ledger FACTS to STATE, in STRUCTURE: the list (STATE CHANGE).
STATE is the state after them.  CHANGE is what they change in the orders, a
ledger: a positive quantity is ordered more, a negative one less.  Only the
items that FACTS reach are planned again.  An item that STRUCTURE does not have
is bought at once."
  (pcase-let* ((`(,said ,needs ,orders) state)
               (loose (seq-remove (lambda (item) (assq item structure)) (seq-map #'car facts)))
               (`(,more ,change)
                (seq-reduce (arsenale--step needs orders)
                            (append structure (seq-map (lambda (item) (arsenale-item item 0)) loose))
                            (list facts arsenale-none))))
    (list (list (arsenale-sum said facts) (arsenale-sum needs more) (arsenale-sum orders change))
          change)))

;;;; When: as late as it can be, and as soon

(defun arsenale-releases (structure orders)
  "ORDERS, each at the time it is released: its lead time in STRUCTURE before.
It is the latest that each can start."
  (seq-map (pcase-lambda (`(,item . ,profile))
             (cons item (arsenale-profile-shift (- (or (nth 1 (assq item structure)) 0)) profile)))
           orders))

(defun arsenale-start (structure change)
  "The first time at which CHANGE releases an order, in STRUCTURE; or nil.
It is the latest that one can wait.  It is nil if CHANGE orders nothing more."
  (seq-reduce (lambda (first time) (if first (min first time) time))
              (seq-mapcat (pcase-lambda (`(,_ . ,profile))
                            (seq-take (seq-map #'car (seq-filter (lambda (order) (> (cdr order) 0)) profile))
                                      1))
                          (arsenale-releases structure change))
              nil))

(defun arsenale-in-time-p (structure state now fact)
  "Whether FACT, added to STATE, releases no order before NOW, in STRUCTURE."
  (let ((start (arsenale-start structure (nth 1 (arsenale-add structure state (arsenale-fact-ledger fact))))))
    (or (null start) (>= start now))))

(defun arsenale-earliest (structure state now item quantity)
  "The first time, from NOW on, at which QUANTITY of ITEM can be had.
It is the first date at which needing it, on top of STATE, orders nothing that
should have been released before NOW.  With nothing in stock it is NOW and the
days of `arsenale-lead', and it is never later."
  (named-let next ((low now) (high (+ now (arsenale-lead structure item))))
    (if (= low high)
        low
      (let ((middle (/ (+ low high) 2)))
        (if (arsenale-in-time-p structure state now (arsenale-fact-need item quantity middle))
            (next low middle)
          (next (1+ middle) high))))))

(provide 'arsenale)
;;; arsenale.el ends here
