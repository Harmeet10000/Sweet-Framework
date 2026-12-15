; Proof-Carrying Authorization Filter Plan (§22 #4, §32 #3, §33 #11)
; 3-valued Kleene logic: 0 = False, 1 = Indeterminate/NULL/Missing, 2 = True
; Rule: read = (owner_user | owner_userset | viewer_user | viewer_public | parent_read)
;              AND NOT(archived & !admin) AND NOT(unrep_deny)
(set-logic QF_LIA)

(define-fun k_valid ((x Int)) Bool (and (>= x 0) (<= x 2)))
(define-fun k_not ((x Int)) Int (- 2 x))
(define-fun k_or  ((x Int) (y Int)) Int (ite (>= x y) x y))
(define-fun k_and ((x Int) (y Int)) Int (ite (<= x y) x y))

; Symbolic 3VL leaves ({False=0, NULL/Missing=1, True=2} and TupleMember {User, Userset, Public})
(declare-const owner_user    Int)
(declare-const owner_userset Int)
(declare-const viewer_user   Int)
(declare-const viewer_public Int)
(declare-const parent_read   Int)
(declare-const archived      Int) ; 0=false, 1=NULL/Missing, 2=true
(declare-const is_admin      Int) ; 0=false, 1=NULL/Missing, 2=true
(declare-const unrep_deny    Int) ; unrepresentable deny guard under NOT

(assert (and (k_valid owner_user) (k_valid owner_userset)
             (k_valid viewer_user) (k_valid viewer_public)
             (k_valid parent_read) (k_valid archived)
             (k_valid is_admin) (k_valid unrep_deny)))

; Ground-truth check(r) = Allow iff allow == 2 AND every deny guard == 0
(define-fun allow_val () Int
  (k_or (k_or owner_user owner_userset)
        (k_or (k_or viewer_user viewer_public) parent_read)))
(define-fun deny_arch () Int (k_and archived (k_not is_admin)))
(define-fun check_allow () Bool
  (and (= allow_val 2) (= deny_arch 0) (= unrep_deny 0)))

; Parameterized Filter Compiler + Release Pipeline:
; - drop_public: Mutant (§6 #3) omitting public-grant disjunct
; - collapse_not_to_exact_allow: Mutant (§6 #1) collapsing unrepresentable subtree under NOT
;   into unconditional Exact AlwaysAllow (skipping mandatory post-check!)
; - two_valued_null_deny: Mutant (§22 #6) translating NOT(archived AND NOT is_admin) into
;   naive SQL `WHERE archived = FALSE OR is_admin = TRUE` without NULL-safe Kleene parity
;   Wait: for archived=NULL(1), is_admin=TRUE(2), `is_admin = TRUE` holds; but for
;   naive `WHERE archived = FALSE` (dropping admin override under NOT) it drops NULL rows!
(define-fun compiled_sql_admits ((drop_public Bool) (collapse_not_to_exact_allow Bool)) Bool
  (ite collapse_not_to_exact_allow
       true
       (and (or (= owner_user 2)
                (= owner_userset 2)
                (= viewer_user 2)
                (and (not drop_public) (= viewer_public 2))
                (= parent_read 2))
            ; SQL `COALESCE(NOT (archived AND NOT is_admin), FALSE)` / `IS DISTINCT FROM TRUE`:
            ; admits Deny=0 (incl. archived=NULL & is_admin=True => k_and(1,0)=0);
            ; unrep_deny widens to Superset (requires post-check before row release).
            (not (= deny_arch 2)))))

(define-fun plan_is_superset ((collapse_not_to_exact_allow Bool)) Bool
  (not collapse_not_to_exact_allow))

(define-fun row_released ((drop_public Bool) (collapse_not_to_exact_allow Bool)) Bool
  (and (compiled_sql_admits drop_public collapse_not_to_exact_allow)
       (ite (plan_is_superset collapse_not_to_exact_allow) check_allow true)))

; 1. Theorem: Soundness & Exact Release Parity of clean compiler (expect UNSAT)
;    (a) check_allow => compiled_sql_admits (no false negatives in SQL pre-filter)
;    (b) row_released <=> check_allow (no unauthorized release after Superset post-check)
(push)
(assert (or
  (and check_allow (not (compiled_sql_admits false false)))
  (xor (row_released false false) check_allow)))
(check-sat) ; EXPECTED: unsat
(pop)

; 2. Non-vacuity witness: NULL `archived` column with `is_admin = True` & `unrep_deny = False`
;    is cleanly admitted and released (expect SAT)
(push)
(assert (and (= archived 1) (= is_admin 2) (= unrep_deny 0)
             check_allow (row_released false false)))
(check-sat) ; EXPECTED: sat
(pop)

; 3. Mutant A (§6 #3): Filter compiler drops `viewer_public` disjunct -> false negative! (expect SAT)
(push)
(assert (and check_allow (not (compiled_sql_admits true false))))
(check-sat) ; EXPECTED: sat (catches false negative on public grant)
(pop)

; 4. Mutant B (§6 #1): Filter compiler collapses unrepresentable NOT-subtree to AlwaysAllow Exact
;    (bypassing post-check) -> releases unauthorized row! (expect SAT)
(push)
(assert (and (row_released false true) (not check_allow)))
(check-sat) ; EXPECTED: sat (catches unauthorized row release when unrep_deny != 0)
(pop)
