//! Concrete FR-05 boundary tests for [`split_trip_segments`].
#![allow(
    clippy::expect_used,
    clippy::indexing_slicing,
    missing_docs,
    clippy::missing_docs_in_private_items
)]

use ce_core::trip_segments::{SegmentType, TripSegment, split_trip_segments};
use ce_types::FlightLegUtc;

/// First leg arrival instant used to anchor the second leg.
const ARR1_MS: i64 = 10_000_000_000;
/// Duration of each synthetic leg (6 h).
const LEG_MS: i64 = 21_600_000;
/// FR-05 split threshold: strictly more than 36 h of layover splits.
const SPLIT_LAYOVER_MS: i64 = 36 * 3_600_000;

fn leg(origin: &str, dest: &str, dep_ms: i64, arr_ms: i64) -> FlightLegUtc {
    FlightLegUtc::new(
        origin.to_owned(),
        dest.to_owned(),
        dep_ms,
        arr_ms,
        0,
        0,
        "2025a".to_owned(),
    )
    .expect("valid leg")
}

fn segments_for_gap(gap_ms: i64) -> Vec<TripSegment> {
    let dep2_ms = ARR1_MS.saturating_add(gap_ms);
    let legs = [
        leg("AAA", "BBB", ARR1_MS - LEG_MS, ARR1_MS),
        leg("BBB", "CCC", dep2_ms, dep2_ms.saturating_add(LEG_MS)),
    ];
    split_trip_segments(&legs).expect("non-empty legs")
}

fn total_legs(segs: &[TripSegment]) -> usize {
    segs.iter().map(|s| s.legs.len()).sum()
}

#[test]
fn exactly_36h_layover_does_not_split() {
    let segs = segments_for_gap(SPLIT_LAYOVER_MS);
    assert_eq!(segs.len(), 1);
    assert_eq!(segs[0].segment_type, SegmentType::Outbound);
    assert_eq!(total_legs(&segs), 2);
}

#[test]
fn just_over_36h_layover_splits() {
    let segs = segments_for_gap(SPLIT_LAYOVER_MS + 1);
    assert_eq!(segs.len(), 2);
    assert_eq!(segs[0].segment_type, SegmentType::Outbound);
    assert_eq!(segs[1].segment_type, SegmentType::Homebound);
    assert_eq!(total_legs(&segs), 2);
}

#[test]
fn empty_legs_error() {
    assert!(split_trip_segments(&[]).is_err());
}
