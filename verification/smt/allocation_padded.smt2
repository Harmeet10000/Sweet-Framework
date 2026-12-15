; Checked Padded Arena Layout Arithmetic over Alignments {1..64} & Strides incl. non-pow2 24B/48B (§21 #8, §32 #9):
; 64 KiB block = 65536 B, SIMD_TAIL_PAD = 64 B => USABLE = 65472 B, debug canary = 8 B => 65464 B
(set-logic QF_BV)

(declare-const off       (_ BitVec 64))
(declare-const count     (_ BitVec 64))
(declare-const align     (_ BitVec 64))
(declare-const elem_size (_ BitVec 64))

(assert (or (= align (_ bv1 64))  (= align (_ bv2 64))  (= align (_ bv4 64))
            (= align (_ bv8 64))  (= align (_ bv16 64)) (= align (_ bv32 64))
            (= align (_ bv64 64))))
(assert (or (= elem_size (_ bv1 64))  (= elem_size (_ bv2 64))   (= elem_size (_ bv4 64))
            (= elem_size (_ bv8 64))  (= elem_size (_ bv16 64))  (= elem_size (_ bv24 64))
            (= elem_size (_ bv32 64)) (= elem_size (_ bv48 64))  (= elem_size (_ bv64 64))
            (= elem_size (_ bv128 64)) (= elem_size (_ bv256 64))))

(define-fun cap () (_ BitVec 64) (_ bv65536 64))
(define-fun pad () (_ BitVec 64) (_ bv64 64))
(define-fun canary () (_ BitVec 64) (_ bv8 64))
(define-fun usable_debug () (_ BitVec 64) (bvsub (bvsub cap pad) canary)) ; 65464
(define-fun mask () (_ BitVec 64) (bvsub align (_ bv1 64)))

(define-fun start () (_ BitVec 64) (bvand (bvadd off mask) (bvnot mask)))
(define-fun scale64 ((c (_ BitVec 64))) (_ BitVec 64)
  (ite (= elem_size (_ bv1 64))   c
  (ite (= elem_size (_ bv2 64))   (bvshl c (_ bv1 64))
  (ite (= elem_size (_ bv4 64))   (bvshl c (_ bv2 64))
  (ite (= elem_size (_ bv8 64))   (bvshl c (_ bv3 64))
  (ite (= elem_size (_ bv16 64))  (bvshl c (_ bv4 64))
  (ite (= elem_size (_ bv24 64))  (bvmul c (_ bv24 64))
  (ite (= elem_size (_ bv32 64))  (bvshl c (_ bv5 64))
  (ite (= elem_size (_ bv48 64))  (bvmul c (_ bv48 64))
  (ite (= elem_size (_ bv64 64))  (bvshl c (_ bv6 64))
  (ite (= elem_size (_ bv128 64)) (bvshl c (_ bv7 64))
                                  (bvshl c (_ bv8 64)))))))))))))
(define-fun bytes () (_ BitVec 64) (scale64 count))
(define-fun end () (_ BitVec 64) (bvadd start bytes))

; Division-free hot-path check (since count <= 65464 and elem_size <= 256, 64-bit product <= 16,758,784 << 2^64!)
(define-fun accepted () Bool
  (and (bvule off (bvnot mask))
       (bvule start usable_debug)
       (bvule count usable_debug)
       (bvule bytes (bvsub usable_debug start))))

; Independent 128-bit reference arithmetic
(define-fun off128   () (_ BitVec 128) ((_ zero_extend 64) off))
(define-fun count128 () (_ BitVec 128) ((_ zero_extend 64) count))
(define-fun refStart () (_ BitVec 128)
  (ite (= align (_ bv1 64))  off128
  (ite (= align (_ bv2 64))  (bvmul (_ bv2 128)  (bvudiv (bvadd off128 (_ bv1 128))  (_ bv2 128)))
  (ite (= align (_ bv4 64))  (bvmul (_ bv4 128)  (bvudiv (bvadd off128 (_ bv3 128))  (_ bv4 128)))
  (ite (= align (_ bv8 64))  (bvmul (_ bv8 128)  (bvudiv (bvadd off128 (_ bv7 128))  (_ bv8 128)))
  (ite (= align (_ bv16 64)) (bvmul (_ bv16 128) (bvudiv (bvadd off128 (_ bv15 128)) (_ bv16 128)))
  (ite (= align (_ bv32 64)) (bvmul (_ bv32 128) (bvudiv (bvadd off128 (_ bv31 128)) (_ bv32 128)))
       (bvmul (_ bv64 128) (bvudiv (bvadd off128 (_ bv63 128)) (_ bv64 128))))))))))
(define-fun refBytes () (_ BitVec 128)
  (ite (= elem_size (_ bv1 64))   count128
  (ite (= elem_size (_ bv2 64))   (bvmul count128 (_ bv2 128))
  (ite (= elem_size (_ bv4 64))   (bvmul count128 (_ bv4 128))
  (ite (= elem_size (_ bv8 64))   (bvmul count128 (_ bv8 128))
  (ite (= elem_size (_ bv16 64))  (bvmul count128 (_ bv16 128))
  (ite (= elem_size (_ bv24 64))  (bvmul count128 (_ bv24 128))
  (ite (= elem_size (_ bv32 64))  (bvmul count128 (_ bv32 128))
  (ite (= elem_size (_ bv48 64))  (bvmul count128 (_ bv48 128))
  (ite (= elem_size (_ bv64 64))  (bvmul count128 (_ bv64 128))
  (ite (= elem_size (_ bv128 64)) (bvmul count128 (_ bv128 128))
                                  (bvmul count128 (_ bv256 128)))))))))))))
(define-fun refEnd () (_ BitVec 128) (bvadd refStart refBytes))
(define-fun refValid () Bool
  (bvule (bvadd (bvadd refEnd (_ bv8 128)) (_ bv64 128)) ((_ zero_extend 64) cap)))

; 1. Theorem: accepted <=> refValid /\ exact end /\ aligned /\ start >= off across all 77 align x stride pairs (expect UNSAT)
(push)
(assert (or (xor accepted refValid)
  (and accepted (or (distinct ((_ zero_extend 64) end) refEnd)
                    (bvult start off)
                    (distinct (bvand start mask) (_ bv0 64))))))
(check-sat) ; EXPECTED: unsat
(pop)

; 2. Non-vacuity witness: padded unaligned 48-byte BodyLease-stride allocation succeeds (expect SAT)
(push)
(assert (and accepted (= align (_ bv64 64)) (= elem_size (_ bv48 64))
             (= off (_ bv7 64)) (= count (_ bv100 64))))
(check-sat) ; EXPECTED: sat
(pop)

; 3. Mutant (forgetting 64B SIMD_TAIL_PAD + 8B canary, checking `end <= cap`):
;    end=65520 <= 65536 passes naive cap check while overrunning SIMD_TAIL_PAD! (expect SAT)
(push)
(assert (and (= align (_ bv64 64)) (= elem_size (_ bv8 64))
             (= off (_ bv0 64)) (= count (_ bv8190 64))
             (bvule start cap) (bvule count cap) (bvule bytes (bvsub cap start))
             (not refValid)))
(check-sat) ; EXPECTED: sat (proves SIMD tail pad + canary subtraction is mandatory)
(pop)
