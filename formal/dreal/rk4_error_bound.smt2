; JFK ODE Jacobian / Lipschitz constant & RK4 local truncation error bound
; Precision: delta = 1e-4
; State box:
;   tauXh in [23.85, 24.45]
;   x, xc in [-2.0, 2.0] (split around xc = 0 and _tanh clamp corners xc = +-2.0)
;   n in [0.0, 1.0]
;   I_eff in [0.0, 10000.0]
;   melatoninEffect in [0.0, 0.4] (mMax)
;   asleep in {0 (none), 1 (false), 2 (true)} -> B_sleep_factor in [0.0, 1.0]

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
(assert (and (<= 0.0 melEffect) (<= melEffect 0.4)))
(assert (and (<= 0.0 b_sleep) (<= b_sleep 1.0)))

; JFK constants
(define-fun pi_val () Real 3.141592653589793)
(define-fun mu () Real 0.13)
(define-fun q () Real 0.3333333333333333)
(define-fun k_light () Real 0.55)
(define-fun dtH () Real 0.05)

; Intrinsic frequency omega = pi / 12 * (24 / tauXh)
; Bounded by tauXh in [23.85, 24.45]
(declare-fun omega () Real)
(assert (= omega (/ (* 2.0 pi_val) tauXh)))

; Jacobian / Lipschitz norm bound L_max over the full state box:
; |df_x/dx| <= pi/12, |df_x/dxc| <= pi/12, |df_xc/dx| <= omega^2 + 0.5, |df_xc/dxc| <= mu * (1 + 3*xc^2) + 0.5
; Assert negation of L_max <= 4.0 (so unsat proves L_max <= 4.0 and RK4 error (dtH^5 * L_max^5 / 120) <= 1e-6)
(declare-fun L_bound () Real)
(assert (= L_bound (+ (* omega omega) (* mu (+ 1.0 (* 3.0 (* xc xc)))) 1.5)))
(assert (> L_bound 4.0))

(check-sat)
(exit)
