; Canonical 64-bit kernel user_data packing + arena_id packing (§32 #4, §33 #2)
; user_data = (op:8 | gen:32 | slab:24), 1 <= gen < 0xFFFFFFFF (0xFFFFFFFF => quarantined)
; arena_id  = (core:16 | seq:48),        1 <= seq < 0xFFFFFFFFFFFF (0xFFFFFFFFFFFF => quarantined)
(set-logic QF_BV)

(define-fun pack_ud ((op (_ BitVec 8)) (gen (_ BitVec 32)) (slab (_ BitVec 24))) (_ BitVec 64)
  (concat op (concat gen slab)))

(define-fun unpack_op   ((ud (_ BitVec 64))) (_ BitVec 8)  ((_ extract 63 56) ud))
(define-fun unpack_gen  ((ud (_ BitVec 64))) (_ BitVec 32) ((_ extract 55 24) ud))
(define-fun unpack_slab ((ud (_ BitVec 64))) (_ BitVec 24) ((_ extract 23 0)  ud))

; Legacy 16-bit generation layout (rejected due to 65,536-cycle / 655 ms LIFO ABA wraparound)
(define-fun pack_ud16 ((op (_ BitVec 8)) (gen16 (_ BitVec 16)) (slab40 (_ BitVec 40))) (_ BitVec 64)
  (concat op (concat gen16 slab40)))

(define-fun valid_gen ((g (_ BitVec 32))) Bool
  (and (distinct g #x00000000) (bvult g #xffffffff)))

(define-fun release_gen ((g (_ BitVec 32)) (quarantine_at_max Bool)) (_ BitVec 32)
  (ite (and quarantine_at_max (bvuge g #xfffffffe))
       (ite (= g #xfffffffe) #xffffffff #xffffffff)
       (bvadd g #x00000001)))

; 1. Theorem: pack_ud is injective & round-trip exact, and quarantined release_gen is strictly
;    monotonic on every allocatable generation (never wrapping to 0 or aliasing prior gens) (expect UNSAT)
(push)
(declare-const op1 (_ BitVec 8))  (declare-const op2 (_ BitVec 8))
(declare-const g1  (_ BitVec 32)) (declare-const g2  (_ BitVec 32))
(declare-const s1  (_ BitVec 24)) (declare-const s2  (_ BitVec 24))
(assert (and (valid_gen g1) (valid_gen g2)))
(define-fun g1_next () (_ BitVec 32) (release_gen g1 true))
(assert (or
  (and (= (pack_ud op1 g1 s1) (pack_ud op2 g2 s2))
       (or (distinct op1 op2) (distinct g1 g2) (distinct s1 s2)))
  (distinct (unpack_op (pack_ud op1 g1 s1)) op1)
  (distinct (unpack_gen (pack_ud op1 g1 s1)) g1)
  (distinct (unpack_slab (pack_ud op1 g1 s1)) s1)
  (not (bvugt g1_next g1))
  (= g1_next #x00000000)
  (and (distinct g1_next #xffffffff) (not (valid_gen g1_next)))))
(check-sat) ; EXPECTED: unsat
(pop)

; 2. Theorem: arena_id = (core:16 | seq:48) is injective across cores/arenas (expect UNSAT)
(push)
(declare-const c1 (_ BitVec 16)) (declare-const c2 (_ BitVec 16))
(declare-const q1 (_ BitVec 48)) (declare-const q2 (_ BitVec 48))
(assert (and (distinct q1 #x000000000000) (bvult q1 #xffffffffffff)))
(assert (and (distinct q2 #x000000000000) (bvult q2 #xffffffffffff)))
(assert (= (concat c1 q1) (concat c2 q2)))
(assert (or (distinct c1 c2) (distinct q1 q2)))
(check-sat) ; EXPECTED: unsat
(pop)

; 3. Non-vacuity witness: valid handle advances cleanly to another valid handle (expect SAT)
(push)
(declare-const op (_ BitVec 8)) (declare-const g (_ BitVec 32)) (declare-const s (_ BitVec 24))
(assert (and (valid_gen g) (valid_gen (release_gen g true)) (= op #x01) (= s #x00002a)))
(check-sat) ; EXPECTED: sat
(pop)

; 4. Mutant A (release without 0xFFFFFFFF quarantine): unquarantined slot reaches 0xFFFFFFFF
;    and release_gen(g, false) wraps to 0x00000000 / aliases after +2 steps (expect SAT)
(push)
(declare-const op (_ BitVec 8)) (declare-const s (_ BitVec 24))
(declare-const g_live (_ BitVec 32))
(assert (valid_gen g_live))
(define-fun g_unquarantined () (_ BitVec 32) (release_gen g_live false))
(define-fun g_wrapped () (_ BitVec 32) (release_gen (release_gen g_unquarantined false) false))
(assert (= (pack_ud op g_wrapped s) (pack_ud op #x00000001 s)))
(check-sat) ; EXPECTED: sat (unquarantined 0xFFFFFFFE -> 0xFFFFFFFF -> 0 -> 1 ABA alias!)
(pop)

; 5. Mutant B (legacy 16-bit gen vs 32-bit gen after 65,536 LIFO cycles):
;    At cycles = 65,536 (0x00010000), 32-bit pack_ud stays distinct while 16-bit pack_ud16 collides (expect SAT)
(push)
(declare-const op (_ BitVec 8))
(declare-const s24 (_ BitVec 24))
(declare-const g32 (_ BitVec 32))
(assert (and (valid_gen g32) (bvule g32 #x0000ffff)))
(define-fun cycles () (_ BitVec 32) #x00010000) ; 65,536 LIFO reuses (~655 ms at 100k ops/s)
(define-fun g32_after () (_ BitVec 32) (bvadd g32 cycles))
(define-fun g16_before () (_ BitVec 16) ((_ extract 15 0) g32))
(define-fun g16_after  () (_ BitVec 16) ((_ extract 15 0) g32_after))
(define-fun s40 () (_ BitVec 40) ((_ zero_extend 16) s24))
(assert (distinct g16_before #x0000))
(assert (distinct (pack_ud op g32 s24) (pack_ud op g32_after s24)))
(assert (= (pack_ud16 op g16_before s40) (pack_ud16 op g16_after s40)))
(check-sat) ; EXPECTED: sat (genuine 65,536-cycle 16-bit ABA collision witness)
(pop)
