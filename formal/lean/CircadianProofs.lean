import CircadianProofs.Constants
import CircadianProofs.Photoreceptor
import CircadianProofs.MelatoninPk
import CircadianProofs.SleepCaffeine
import CircadianProofs.PhaseEstimator
import CircadianProofs.SolarEphemeris
import CircadianProofs.NonVacuity
import CircadianProofs.Axioms

/-!
# CircadianProofs Root Module

Aggregates analytical proof modules for the continuous ODE, PK/PD, phase
estimator, and solar ephemeris models in `packages/circadian_engine_rs/crates/ce-core`.

Note: These Lean 4 theorems verify exact-`ℝ` mathematical properties of the
transcribed continuous formulas. Equivalence between IEEE-754 `f64` Rust code
and exact `ℝ` is bounded separately by differential parity testing and dReal.
-/
