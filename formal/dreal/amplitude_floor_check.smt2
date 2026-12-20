; Amplitude floor soft-barrier penalty dominance check
; Default SolverWeights { phase: 1.0, amplitude: 1000.0 }
; Verifies: 1000.0 * (0.6 - r)^2 > pi^2 for all r in [0.0, 0.45]

(set-logic QF_NRA)

(declare-fun r () Real)
(define-fun pi_val () Real 3.141592653589793)

(assert (and (<= 0.0 r) (<= r 0.45)))

; Negate the desired inequality: 1000 * (0.6 - r)^2 <= pi^2
(assert (<= (* 1000.0 (* (- 0.6 r) (- 0.6 r))) (* pi_val pi_val)))

(check-sat)
(exit)
