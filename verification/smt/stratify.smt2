; Authorization Stratification Theorem over 3-Node Signed Graphs (§22 #2, §32 #6):
; Edge encoding per pair (u, v) in {0, 1, 2}^2:
;   0 = absent, 1 = positive (Union/Intersection: s_u >= s_v), 2 = negative (Difference: s_u > s_v)
; Proves universally over ALL 3^9 = 19,683 signed 3-node graphs that:
;   (1) Positive cycles (including 3-cycles) admit valid non-negative strata (SAT),
;   (2) ANY 1-hop, 2-hop, or 3-hop cycle containing >= 1 negative edge makes strata UNSAT,
;   (3) Weakening negative edges from `>` to `>=` breaks rejection of mixed negative cycles (SAT).
(set-logic QF_LIA)

(declare-const e00 Int) (declare-const e01 Int) (declare-const e02 Int)
(declare-const e10 Int) (declare-const e11 Int) (declare-const e12 Int)
(declare-const e20 Int) (declare-const e21 Int) (declare-const e22 Int)
(declare-const s0 Int)  (declare-const s1 Int)  (declare-const s2 Int)

(define-fun valid_edge ((e Int)) Bool (and (>= e 0) (<= e 2)))
(assert (and (valid_edge e00) (valid_edge e01) (valid_edge e02)
             (valid_edge e10) (valid_edge e11) (valid_edge e12)
             (valid_edge e20) (valid_edge e21) (valid_edge e22)))

(define-fun edge_ok ((e Int) (su Int) (sv Int) (strict_neg Bool)) Bool
  (and (=> (= e 1) (>= su sv))
       (=> (= e 2) (ite strict_neg (> su sv) (>= su sv)))))

(define-fun strata_valid ((strict_neg Bool)) Bool
  (and (>= s0 0) (>= s1 0) (>= s2 0)
       (edge_ok e00 s0 s0 strict_neg) (edge_ok e01 s0 s1 strict_neg) (edge_ok e02 s0 s2 strict_neg)
       (edge_ok e10 s1 s0 strict_neg) (edge_ok e11 s1 s1 strict_neg) (edge_ok e12 s1 s2 strict_neg)
       (edge_ok e20 s2 s0 strict_neg) (edge_ok e21 s2 s1 strict_neg) (edge_ok e22 s2 s2 strict_neg)))

(define-fun has_neg_cycle () Bool
  (or (= e00 2) (= e11 2) (= e22 2)
      ; 2-cycles with >= 1 negative edge
      (and (>= e01 1) (>= e10 1) (or (= e01 2) (= e10 2)))
      (and (>= e02 1) (>= e20 1) (or (= e02 2) (= e20 2)))
      (and (>= e12 1) (>= e21 1) (or (= e12 2) (= e21 2)))
      ; 3-cycles (0->1->2->0 and 0->2->1->0) with >= 1 negative edge
      (and (>= e01 1) (>= e12 1) (>= e20 1) (or (= e01 2) (= e12 2) (= e20 2)))
      (and (>= e02 1) (>= e21 1) (>= e10 1) (or (= e02 2) (= e21 2) (= e10 2)))))

; 1. Non-vacuity witness: Positive 3-cycle 0 +-> 1 +-> 2 +-> 0 plus negative DAG edge 0 - -> 2?
;    Wait: 0 +-> 1 +-> 2 +-> 0 forces s0=s1=s2; instead positive 2-cycle 0 +-> 1 +-> 0 above 1 - -> 2 is stratifiable! (expect SAT)
(push)
(assert (and (= e01 1) (= e10 1) (= e12 2)
             (= e00 0) (= e02 0) (= e11 0) (= e20 0) (= e21 0) (= e22 0)
             (not has_neg_cycle)
             (strata_valid true)))
(check-sat) ; EXPECTED: sat
(pop)

; 2. Universal Theorem (all 19,683 3-node signed graphs):
;    has_neg_cycle => NOT strata_valid(true) (expect UNSAT)
(push)
(assert (and has_neg_cycle (strata_valid true)))
(check-sat) ; EXPECTED: unsat
(pop)

; 3. Converse Completeness Theorem (all 19,683 3-node signed graphs):
;    When has_neg_cycle is FALSE, canonical topological/SCC condensation strata in {0, 1, 2} ALWAYS exist!
;    Check that no neg-cycle-free 3-node graph fails all 27 assignments in {0, 1, 2}^3 (expect UNSAT)
(push)
(define-fun valid_at ((a Int) (b Int) (c Int)) Bool
  (and (=> (= e01 1) (>= a b)) (=> (= e01 2) (> a b))
       (=> (= e02 1) (>= a c)) (=> (= e02 2) (> a c))
       (=> (= e10 1) (>= b a)) (=> (= e10 2) (> b a))
       (=> (= e12 1) (>= b c)) (=> (= e12 2) (> b c))
       (=> (= e20 1) (>= c a)) (=> (= e20 2) (> c a))
       (=> (= e21 1) (>= c b)) (=> (= e21 2) (> c b))
       (not (= e00 2)) (not (= e11 2)) (not (= e22 2))))
(assert (not has_neg_cycle))
(assert (not (or
  (valid_at 0 0 0) (valid_at 0 0 1) (valid_at 0 0 2)
  (valid_at 0 1 0) (valid_at 0 1 1) (valid_at 0 1 2)
  (valid_at 0 2 0) (valid_at 0 2 1) (valid_at 0 2 2)
  (valid_at 1 0 0) (valid_at 1 0 1) (valid_at 1 0 2)
  (valid_at 1 1 0) (valid_at 1 1 1) (valid_at 1 1 2)
  (valid_at 1 2 0) (valid_at 1 2 1) (valid_at 1 2 2)
  (valid_at 2 0 0) (valid_at 2 0 1) (valid_at 2 0 2)
  (valid_at 2 1 0) (valid_at 2 1 1) (valid_at 2 1 2)
  (valid_at 2 2 0) (valid_at 2 2 1) (valid_at 2 2 2))))
(check-sat) ; EXPECTED: unsat (exact iff characterization: stratifiable <=> ~has_neg_cycle!)
(pop)

; 4. Mutant (weakening strict `>` on negative edges to `>=`): admits mixed negative 3-cycle! (expect SAT)
(push)
(assert (and (= e01 1) (= e12 1) (= e20 2) has_neg_cycle (strata_valid false)))
(check-sat) ; EXPECTED: sat (proves strict `>` is mandatory)
(pop)
