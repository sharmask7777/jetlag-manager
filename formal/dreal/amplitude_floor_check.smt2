; Amplitude floor soft-barrier penalty dominance check
; Default SolverWeights { phase: 1.0, amplitude: 1000.0 }
; Verifies: 1000.0 * (0.6 - r)^2 > pi^2 for all r in [0.0, 0.45]
; using a conservative upper bound pi_upper = 3.1416 > pi.
;
; Note: ce-solver::beam enforces this soft barrier when weights.amplitude > 0.0
; in addition to the hard amplitude floor r >= 0.45 (ce-verify::validate_amplitude_floor).

(set-logic QF_NRA)

(declare-fun r () Real)
(define-fun pi_upper () Real 3.1416)

(assert (and (<= 0.0 r) (<= r 0.45)))

; Negate the desired inequality: 1000 * (0.6 - r)^2 <= pi_upper^2
(assert (<= (* 1000.0 (* (- 0.6 r) (- 0.6 r))) (* pi_upper pi_upper)))

(check-sat)
(exit)
