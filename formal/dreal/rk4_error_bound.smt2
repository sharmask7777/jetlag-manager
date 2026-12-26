; JFK ODE algebraic Lipschitz envelope check (partial model).
; Precision: delta = 1e-4
; State box:
;   tauXh in [23.85, 24.45]
;   x, xc in [-2.0, 2.0]
;   n in [0.0, 1.0]
;   I_eff in [0.0, 10000.0]
;   melatoninEffect in [0.0, 0.019513] (M_MAX from ce-core::melatonin_pk)
;   asleep in {0 (none), 1 (false), 2 (true)} -> B_sleep_factor in [0.0, 1.0]
;
; Scope note (audit remediation):
;   This formula checks the algebraic upper bound
;     L_bound = omega^2 + mu * (1 + 3 * xc^2) + 1.5 <= 4.0
;   over the stated box. It does NOT yet encode the full Jacobian with
;   tanh(10 * xc) (piecewise split at xc = +-2.0), photic drive derivatives,
;   or the 5th-derivative Taylor remainder.
;
;   Arithmetic note: for dtH = 0.05 and L_max = 4.0,
;     dtH^5 * L_max^5 / 120 = 0.05^5 * 4^5 / 120 = 2.6667e-6 <= 3e-6
;   (previously misstated as <= 1e-6).

(set-logic QF_NRA)

(declare-fun tauXh () Real)
(declare-fun x () Real)
(declare-fun xc () Real)
(declare-fun n () Real)
(declare-fun I_eff () Real)
(declare-fun melEffect () Real)
(declare-fun b_sleep () Real)

; State box constraints
(assert (and (<= 23.85 tauXh) (<= tauXh 24.45)))
(assert (and (<= -2.0 x) (<= x 2.0)))
(assert (and (<= -2.0 xc) (<= xc 2.0)))
(assert (and (<= 0.0 n) (<= n 1.0)))
(assert (and (<= 0.0 I_eff) (<= I_eff 10000.0)))
(assert (and (<= 0.0 melEffect) (<= melEffect 0.019513)))
(assert (and (<= 0.0 b_sleep) (<= b_sleep 1.0)))

; JFK constants (matching ce-core::jfk_oscillator)
(define-fun pi_upper () Real 3.141592653589794)
(define-fun mu () Real 0.13)
(define-fun q () Real 0.3333333333333333)
(define-fun k_light () Real 0.55)
(define-fun dtH () Real 0.05)

; Conservative upper bound on omega = 2 * pi / tauXh
(declare-fun omega () Real)
(assert (= omega (/ (* 2.0 pi_upper) tauXh)))

; Assert negation of L_bound <= 4.0 (unsat proves L_bound <= 4.0 over this box)
(declare-fun L_bound () Real)
(assert (= L_bound (+ (* omega omega) (* mu (+ 1.0 (* 3.0 (* xc xc)))) 1.5)))
(assert (> L_bound 4.0))

(check-sat)
(exit)
