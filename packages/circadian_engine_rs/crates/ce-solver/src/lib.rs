//! Circadian engine solver: Stage 0 masking, beam search, hierarchical solver,
//! post-pass overlays, quick-turnaround comparator, and trip-segment facade.
//!
//! Every public solve path returns [`ce_verify::CertifiedPlan`] (or
//! [`SegmentedPlanResult`] whose `stitched_plan` is a [`ce_verify::CertifiedPlan`]
//! and whose [`SegmentPlan`] slices are constructed strictly from that certified plan).

#![forbid(unsafe_code)]

pub mod beam;
pub mod facade;
pub mod frozen;
pub mod hierarchical;
pub mod post_pass;
pub mod quick_turnaround;
pub mod stage0;

pub use facade::{SegmentPlan, SegmentedPlanResult, SolveTrace, solve_trip, solve_trip_with_trace};
pub use hierarchical::HierarchicalCircadianSolver;
pub use quick_turnaround::{
    QuickTurnaroundEvaluation, compare_quick_turnaround, integrated_misalignment_total,
};
