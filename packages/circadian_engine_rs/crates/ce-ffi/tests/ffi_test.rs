//! Integration tests for the panic-safe `ce-ffi` C ABI.

#![allow(unsafe_code, clippy::expect_used)]

use std::collections::BTreeMap;
use std::ptr;

use ce_types::{
    AirportLocation, FlightLegUtc, ProfileSnapshot, ProfileSnapshotInput, QuickTurnaroundOverride,
    SolverInput, SolverTargetMode, SolverWeights,
};
use circadian_engine::{
    FFI_STATUS_CODEC_ERROR, FFI_STATUS_INVALID_ARGUMENT, FFI_STATUS_OK,
    ce_caffeine_rolling_cap_exceeded_json, ce_current_profile_clinical_warning_codes_json,
    ce_evaluate_clinical_gates_json, ce_free_buffer, ce_is_valid_sleep_window,
    ce_sleep_budget_json, ce_solve_trip_json, ce_validate_plan_json,
};

const BASE_MS: i64 = 1_780_272_000_000;
const HOUR_MS: i64 = 3_600_000;
const DAY_MS: i64 = 24 * HOUR_MS;

fn sample_solver_input() -> SolverInput {
    let mut airports = BTreeMap::new();
    airports.insert(
        "LHR".to_owned(),
        AirportLocation {
            lat: 51.47,
            lon: -0.4543,
            elevation_m: Some(25.0),
        },
    );
    airports.insert(
        "JFK".to_owned(),
        AirportLocation {
            lat: 40.6413,
            lon: -73.7781,
            elevation_m: Some(4.0),
        },
    );
    SolverInput {
        profile: ProfileSnapshot::new(ProfileSnapshotInput::default()).expect("valid profile"),
        legs: vec![FlightLegUtc {
            origin_iata: "LHR".to_owned(),
            dest_iata: "JFK".to_owned(),
            dep_utc_ms: BASE_MS + 2 * DAY_MS,
            arr_utc_ms: BASE_MS + 2 * DAY_MS + 8 * HOUR_MS,
            dep_tz_offset_min: 60,
            arr_tz_offset_min: -240,
            tzdata_version: "2026a".to_owned(),
        }],
        now_utc_ms: BASE_MS,
        replan_from_now: false,
        airport_locations: airports,
        weights: SolverWeights::default(),
        pre_travel_days: 1,
        prior_plan: None,
        target_mode: SolverTargetMode::FinalDestination,
        quick_turnaround_override: QuickTurnaroundOverride::Auto,
        compliance_confirmed: false,
    }
}

unsafe fn read_and_free(ptr: *mut u8, len: usize) -> String {
    assert!(!ptr.is_null());
    // SAFETY: `ptr` was allocated by `ce-ffi` for `len` bytes.
    let bytes = unsafe { std::slice::from_raw_parts(ptr, len) }.to_vec();
    // SAFETY: `ptr` and `len` match the buffer returned by `ce-ffi`.
    unsafe { ce_free_buffer(ptr, len) };
    String::from_utf8(bytes).expect("valid utf8")
}

#[test]
fn ffi_sleep_window_and_budget() {
    assert_eq!(ce_is_valid_sleep_window(1380, 420), 1);
    assert_eq!(ce_is_valid_sleep_window(0, 60), 0);

    let mut out_ptr: *mut u8 = ptr::null_mut();
    let mut out_len: usize = 0;
    // SAFETY: output pointers are valid stack locals.
    let rc = unsafe { ce_sleep_budget_json(1380, 420, &raw mut out_ptr, &raw mut out_len) };
    assert_eq!(rc, FFI_STATUS_OK);
    // SAFETY: buffer came from `ce_sleep_budget_json`.
    let json = unsafe { read_and_free(out_ptr, out_len) };
    assert!(json.contains("targetSleepMin"));

    // SAFETY: output pointers are valid stack locals.
    let bad = unsafe { ce_sleep_budget_json(0, 60, &raw mut out_ptr, &raw mut out_len) };
    assert_eq!(bad, FFI_STATUS_INVALID_ARGUMENT);
    if !out_ptr.is_null() {
        // SAFETY: error buffer came from FFI.
        unsafe { ce_free_buffer(out_ptr, out_len) };
    }
}

#[test]
fn ffi_caffeine_cap_checks() {
    let cap_req = serde_json::json!({
        "blocks": [],
        "boundaryMs": BASE_MS + DAY_MS,
        "capMg": 400.0,
        "fallbackDoseMg": 80.0,
        "countZeroDurationMarkers": false
    })
    .to_string();
    let mut out_bool: u8 = 9;
    let mut err_ptr: *mut u8 = ptr::null_mut();
    let mut err_len: usize = 0;
    // SAFETY: valid input slice and output pointers.
    let rc = unsafe {
        ce_caffeine_rolling_cap_exceeded_json(
            cap_req.as_ptr(),
            cap_req.len(),
            &raw mut out_bool,
            &raw mut err_ptr,
            &raw mut err_len,
        )
    };
    assert_eq!(rc, FFI_STATUS_OK);
    assert_eq!(out_bool, 0);

    // SAFETY: null pointer with non-zero length is validated inside the ABI.
    let bad = unsafe {
        ce_caffeine_rolling_cap_exceeded_json(
            ptr::null(),
            4,
            &raw mut out_bool,
            &raw mut err_ptr,
            &raw mut err_len,
        )
    };
    assert_eq!(bad, FFI_STATUS_INVALID_ARGUMENT);
    if !err_ptr.is_null() {
        // SAFETY: error buffer came from FFI.
        unsafe { ce_free_buffer(err_ptr, err_len) };
    }
}

#[test]
fn ffi_warnings_and_gates() {
    let profile = ProfileSnapshot::new(ProfileSnapshotInput::default()).expect("valid profile");
    let warn_req = serde_json::json!({
        "profile": profile,
        "includeUnconditionalMelatonin": true
    })
    .to_string();
    let mut out_ptr: *mut u8 = ptr::null_mut();
    let mut out_len: usize = 0;
    // SAFETY: valid input slice and output pointers.
    let w_rc = unsafe {
        ce_current_profile_clinical_warning_codes_json(
            warn_req.as_ptr(),
            warn_req.len(),
            &raw mut out_ptr,
            &raw mut out_len,
        )
    };
    assert_eq!(w_rc, FFI_STATUS_OK);
    // SAFETY: buffer came from FFI.
    let _ = unsafe { read_and_free(out_ptr, out_len) };

    let prof_json = serde_json::to_string(&profile).expect("serialize profile");
    // SAFETY: valid input slice and output pointers.
    let g_rc = unsafe {
        ce_evaluate_clinical_gates_json(
            prof_json.as_ptr(),
            prof_json.len(),
            &raw mut out_ptr,
            &raw mut out_len,
        )
    };
    assert_eq!(g_rc, FFI_STATUS_OK);
    // SAFETY: buffer came from FFI.
    let gates_json = unsafe { read_and_free(out_ptr, out_len) };
    assert!(gates_json.contains("maxPrescribedLux"));
}

#[test]
fn ffi_solve_and_validate_round_trip() {
    let input = sample_solver_input();
    let input_json = serde_json::to_string(&input).expect("serialize input");
    let mut out_ptr: *mut u8 = ptr::null_mut();
    let mut out_len: usize = 0;

    // SAFETY: valid input slice and output pointers.
    let s_rc = unsafe {
        ce_solve_trip_json(
            input_json.as_ptr(),
            input_json.len(),
            &raw mut out_ptr,
            &raw mut out_len,
        )
    };
    assert_eq!(s_rc, FFI_STATUS_OK);
    // SAFETY: buffer came from FFI.
    let solved_str = unsafe { read_and_free(out_ptr, out_len) };
    let solved_val: serde_json::Value =
        serde_json::from_str(&solved_str).expect("valid solved JSON");
    assert_eq!(solved_val["segmentCount"], 1);

    let validate_req = serde_json::json!({
        "plan": solved_val["stitchedPlan"],
        "input": input,
        "targetMode": "finalDestination"
    })
    .to_string();
    // SAFETY: valid input slice and output pointers.
    let v_rc = unsafe {
        ce_validate_plan_json(
            validate_req.as_ptr(),
            validate_req.len(),
            &raw mut out_ptr,
            &raw mut out_len,
        )
    };
    assert_eq!(v_rc, FFI_STATUS_OK);
    // SAFETY: buffer came from FFI.
    let _ = unsafe { read_and_free(out_ptr, out_len) };

    let bad_json = "{not-json";
    // SAFETY: valid input slice and output pointers.
    let e_rc = unsafe {
        ce_solve_trip_json(
            bad_json.as_ptr(),
            bad_json.len(),
            &raw mut out_ptr,
            &raw mut out_len,
        )
    };
    assert_eq!(e_rc, FFI_STATUS_CODEC_ERROR);
    if !out_ptr.is_null() {
        // SAFETY: error buffer came from FFI.
        unsafe { ce_free_buffer(out_ptr, out_len) };
    }
}
