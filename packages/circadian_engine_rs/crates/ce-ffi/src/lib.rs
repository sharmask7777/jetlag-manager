//! Panic-safe C ABI for the verified Rust circadian engine (`ce-ffi`).
//!
//! All `extern "C"` entrypoints catch unwinding panics, validate pointer/length
//! preconditions before constructing slices, and allocate return buffers via
//! `Box::into_raw(vec.into_boxed_slice())` to be freed exclusively by
//! [`ce_free_buffer`].

#![allow(unsafe_code)]
#![deny(unsafe_op_in_unsafe_fn)]

use std::panic::{AssertUnwindSafe, catch_unwind};
use std::ptr;

use ce_core::clinical_gates::evaluate_clinical_gates;
use ce_core::sleep_policy::{is_valid_sleep_window, sleep_budget_for_window};
use ce_solver::solve_trip;
use ce_types::{
    ActionBlock, EngineError, PlanResult, ProfileSnapshot, SolverInput, SolverTargetMode,
};
use ce_verify::{
    CaffeineCapPolicy, caffeine_rolling_cap_exceeded, current_profile_clinical_warning_codes,
    validate_plan_result,
};
use serde::{Deserialize, Serialize};

/// Maximum accepted FFI JSON payload size (16 MiB).
pub const MAX_FFI_PAYLOAD_BYTES: usize = 16 * 1024 * 1024;

/// Status code: operation succeeded.
pub const FFI_STATUS_OK: i32 = 0;
/// Status code: invalid argument, null pointer, oversized payload, or bad UTF-8.
pub const FFI_STATUS_INVALID_ARGUMENT: i32 = 1;
/// Status code: prior plan mismatch during replanning.
pub const FFI_STATUS_PRIOR_PLAN_MISMATCH: i32 = 2;
/// Status code: plan invariant violation.
pub const FFI_STATUS_PLAN_INVARIANT: i32 = 3;
/// Status code: internal panic caught at the FFI boundary.
pub const FFI_STATUS_INTERNAL_PANIC: i32 = 4;
/// Status code: JSON serialization or deserialization error.
pub const FFI_STATUS_CODEC_ERROR: i32 = 5;

/// Internal FFI result carrying either `T` or `(status_code, utf8_error_bytes)`.
type FfiResult<T = Vec<u8>> = Result<T, (i32, Vec<u8>)>;

/// JSON request for [`ce_caffeine_rolling_cap_exceeded_json`].
#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct CaffeineCapRequest {
    /// Action blocks to inspect.
    blocks: Vec<ActionBlock>,
    /// Rolling 24 h window end timestamp in UTC milliseconds.
    boundary_ms: i64,
    /// Caffeine cap in milligrams.
    cap_mg: f64,
    /// Fallback dose in milligrams when a block has no explicit dose.
    fallback_dose_mg: f64,
    /// Whether zero-duration markers count toward the cap.
    count_zero_duration_markers: bool,
}

/// JSON request for [`ce_current_profile_clinical_warning_codes_json`].
#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct ProfileWarningsRequest {
    /// Profile snapshot to evaluate.
    profile: ProfileSnapshot,
    /// Whether to include unconditional melatonin contraindication warning.
    #[serde(default)]
    include_unconditional_melatonin: bool,
}

/// JSON request for [`ce_validate_plan_json`].
#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct ValidatePlanRequest {
    /// Plan result to validate.
    plan: PlanResult,
    /// Solver input used to produce the plan.
    input: SolverInput,
    /// Optional solver target mode override.
    #[serde(default)]
    target_mode: Option<SolverTargetMode>,
}

/// JSON response DTO for [`ce_solve_trip_json`].
#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
struct SegmentedPlanResultDto<'a> {
    /// Whole-trip certified plan.
    stitched_plan: &'a PlanResult,
    /// Number of segments tiling the horizon.
    segment_count: usize,
    /// Whether a quick-turnaround evaluation was produced.
    has_quick_turnaround: bool,
}

/// JSON response DTO for [`ce_evaluate_clinical_gates_json`].
#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
struct ClinicalGateResultDto {
    /// Whether photic entrainment is enabled.
    photic_entrainment_enabled: bool,
    /// Whether phase-advance light is permitted.
    allow_phase_advance_light: bool,
    /// Whether melatonin is effectively enabled after contraindication checks.
    effective_use_melatonin: bool,
    /// Maximum prescribed illuminance in lux.
    max_prescribed_lux: f64,
    /// Daily caffeine cap in milligrams.
    daily_caffeine_cap_mg: f64,
}

/// JSON response DTO for [`ce_sleep_budget_json`].
#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
struct SleepBudgetDto {
    /// Target nightly sleep in minutes.
    target_sleep_min: i32,
    /// Maximum continuous sleep slots (15 min each).
    max_continuous_sleep_slots: i32,
    /// Maximum rolling 24 h sleep slots (15 min each).
    max_rolling_24h_sleep_slots: i32,
}

/// Writes an owned byte buffer into `out_ptr` / `out_len` if both are non-null.
///
/// Empty buffers write `ptr::null_mut()` and `0`.
///
/// # Safety
///
/// `out_ptr` and `out_len`, if non-null, must be valid, aligned, writable
/// pointers for the duration of this call.
unsafe fn write_out_buffer(out_ptr: *mut *mut u8, out_len: *mut usize, bytes: Vec<u8>) {
    if out_ptr.is_null() || out_len.is_null() {
        return;
    }
    if bytes.is_empty() {
        // SAFETY: `out_ptr` was checked non-null and caller guarantees writability.
        unsafe { *out_ptr = ptr::null_mut() };
        // SAFETY: `out_len` was checked non-null and caller guarantees writability.
        unsafe { *out_len = 0 };
        return;
    }
    let boxed = bytes.into_boxed_slice();
    let len = boxed.len();
    let raw = Box::into_raw(boxed).cast::<u8>();
    // SAFETY: `out_ptr` was checked non-null and caller guarantees writability.
    unsafe { *out_ptr = raw };
    // SAFETY: `out_len` was checked non-null and caller guarantees writability.
    unsafe { *out_len = len };
}

/// Zero-initializes `out_ptr` and `out_len` if non-null.
///
/// # Safety
///
/// `out_ptr` and `out_len`, if non-null, must be valid, aligned, writable
/// pointers.
unsafe fn zero_init_out(out_ptr: *mut *mut u8, out_len: *mut usize) {
    if !out_ptr.is_null() {
        // SAFETY: `out_ptr` was checked non-null and caller guarantees writability.
        unsafe { *out_ptr = ptr::null_mut() };
    }
    if !out_len.is_null() {
        // SAFETY: `out_len` was checked non-null and caller guarantees writability.
        unsafe { *out_len = 0 };
    }
}

/// Validates and copies a C byte buffer into an owned `Vec<u8>`.
///
/// # Safety
///
/// If `len > 0`, `ptr` must be valid for `len` bytes of reads.
unsafe fn read_input_bytes(ptr: *const u8, len: usize) -> FfiResult {
    if len > MAX_FFI_PAYLOAD_BYTES {
        return Err((
            FFI_STATUS_INVALID_ARGUMENT,
            b"FFI payload exceeds 16 MiB limit".to_vec(),
        ));
    }
    if len == 0 {
        return Ok(Vec::new());
    }
    if ptr.is_null() {
        return Err((
            FFI_STATUS_INVALID_ARGUMENT,
            b"null input pointer with non-zero length".to_vec(),
        ));
    }
    // SAFETY: `ptr` is non-null, `len > 0`, and caller guarantees `len` readable bytes.
    let slice = unsafe { std::slice::from_raw_parts(ptr, len) };
    Ok(slice.to_vec())
}

/// Parses UTF-8 bytes as JSON `T`.
fn parse_json<T: serde::de::DeserializeOwned>(bytes: &[u8]) -> FfiResult<T> {
    let text = std::str::from_utf8(bytes).map_err(|e| {
        (
            FFI_STATUS_INVALID_ARGUMENT,
            format!("invalid UTF-8: {e}").into_bytes(),
        )
    })?;
    serde_json::from_str::<T>(text).map_err(|e| {
        (
            FFI_STATUS_CODEC_ERROR,
            format!("JSON decode error: {e}").into_bytes(),
        )
    })
}

/// Serializes `T` to UTF-8 JSON bytes.
fn encode_json<T: serde::Serialize>(value: &T) -> FfiResult {
    serde_json::to_vec(value).map_err(|e| {
        (
            FFI_STATUS_CODEC_ERROR,
            format!("JSON encode error: {e}").into_bytes(),
        )
    })
}

/// Maps an [`EngineError`] to `(status_code, utf8_message)`.
fn map_engine_error(err: &EngineError) -> (i32, Vec<u8>) {
    let msg = err.to_string();
    let status = if msg.contains("prior plan") || msg.contains("PriorPlanMismatch") {
        FFI_STATUS_PRIOR_PLAN_MISMATCH
    } else if msg.contains("invariant") || msg.contains("PlanInvariant") {
        FFI_STATUS_PLAN_INVARIANT
    } else {
        FFI_STATUS_INVALID_ARGUMENT
    };
    (status, msg.into_bytes())
}

/// Runs a JSON-in / JSON-out FFI handler inside `catch_unwind`.
///
/// # Safety
///
/// `req_ptr` (when `req_len > 0`) must be readable for `req_len` bytes, and
/// `out_ptr`/`out_len` must be valid writable pointers if non-null.
unsafe fn run_json_ffi<F>(
    req_ptr: *const u8,
    req_len: usize,
    out_ptr: *mut *mut u8,
    out_len: *mut usize,
    handler: F,
) -> i32
where
    F: FnOnce(&[u8]) -> FfiResult,
{
    // SAFETY: Caller guarantees `out_ptr` and `out_len` are writable if non-null.
    unsafe { zero_init_out(out_ptr, out_len) };

    // SAFETY: Caller guarantees `req_ptr` is readable for `req_len` bytes when `req_len > 0`.
    let input = match unsafe { read_input_bytes(req_ptr, req_len) } {
        Ok(bytes) => bytes,
        Err((status, msg)) => {
            // SAFETY: Caller guarantees `out_ptr` and `out_len` are writable if non-null.
            unsafe { write_out_buffer(out_ptr, out_len, msg) };
            return status;
        }
    };

    let outcome = catch_unwind(AssertUnwindSafe(|| handler(&input)));
    match outcome {
        Ok(Ok(bytes)) => {
            // SAFETY: Caller guarantees `out_ptr` and `out_len` are writable if non-null.
            unsafe { write_out_buffer(out_ptr, out_len, bytes) };
            FFI_STATUS_OK
        }
        Ok(Err((status, msg))) => {
            // SAFETY: Caller guarantees `out_ptr` and `out_len` are writable if non-null.
            unsafe { write_out_buffer(out_ptr, out_len, msg) };
            status
        }
        Err(_) => {
            // SAFETY: Caller guarantees `out_ptr` and `out_len` are writable if non-null.
            unsafe { write_out_buffer(out_ptr, out_len, b"internal Rust panic".to_vec()) };
            FFI_STATUS_INTERNAL_PANIC
        }
    }
}

/// Validates a sleep window `[start_min, end_min]` (each in `0..=1439`).
///
/// Returns `1` if valid, `0` if invalid or if an internal panic occurs.
#[unsafe(no_mangle)]
pub extern "C" fn ce_is_valid_sleep_window(start_min: i32, end_min: i32) -> i32 {
    let outcome = catch_unwind(AssertUnwindSafe(|| {
        i32::from(is_valid_sleep_window(start_min, end_min))
    }));
    outcome.unwrap_or(0)
}

/// Evaluates whether the rolling 24 h caffeine cap is exceeded.
///
/// # Safety
///
/// `ptr` must be readable for `len` bytes when `len > 0`. `out_bool`,
/// `out_err_ptr`, and `out_err_len` must be valid writable pointers if non-null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ce_caffeine_rolling_cap_exceeded_json(
    ptr: *const u8,
    len: usize,
    out_bool: *mut u8,
    out_err_ptr: *mut *mut u8,
    out_err_len: *mut usize,
) -> i32 {
    if !out_bool.is_null() {
        // SAFETY: `out_bool` was checked non-null and caller guarantees writability.
        unsafe { *out_bool = 0 };
    }
    // SAFETY: Caller guarantees `out_err_ptr` and `out_err_len` are writable if non-null.
    unsafe { zero_init_out(out_err_ptr, out_err_len) };

    // SAFETY: Caller guarantees `ptr` is readable for `len` bytes when `len > 0`.
    let input = match unsafe { read_input_bytes(ptr, len) } {
        Ok(bytes) => bytes,
        Err((status, msg)) => {
            // SAFETY: Caller guarantees `out_err_ptr` and `out_err_len` are writable if non-null.
            unsafe { write_out_buffer(out_err_ptr, out_err_len, msg) };
            return status;
        }
    };

    let outcome = catch_unwind(AssertUnwindSafe(|| {
        let req: CaffeineCapRequest = parse_json(&input)?;
        if !req.cap_mg.is_finite() || !req.fallback_dose_mg.is_finite() {
            return Err((
                FFI_STATUS_INVALID_ARGUMENT,
                b"non-finite caffeine cap or fallback dose".to_vec(),
            ));
        }
        let policy = CaffeineCapPolicy {
            fallback_dose_mg: req.fallback_dose_mg,
            count_zero_duration_markers: req.count_zero_duration_markers,
        };
        Ok(caffeine_rolling_cap_exceeded(
            &req.blocks,
            req.boundary_ms,
            req.cap_mg,
            policy,
        ))
    }));

    match outcome {
        Ok(Ok(exceeded)) => {
            if !out_bool.is_null() {
                // SAFETY: `out_bool` was checked non-null and caller guarantees writability.
                unsafe { *out_bool = u8::from(exceeded) };
            }
            FFI_STATUS_OK
        }
        Ok(Err((status, msg))) => {
            // SAFETY: Caller guarantees `out_err_ptr` and `out_err_len` are writable if non-null.
            unsafe { write_out_buffer(out_err_ptr, out_err_len, msg) };
            status
        }
        Err(_) => {
            // SAFETY: Caller guarantees `out_err_ptr` and `out_err_len` are writable if non-null.
            unsafe { write_out_buffer(out_err_ptr, out_err_len, b"internal Rust panic".to_vec()) };
            FFI_STATUS_INTERNAL_PANIC
        }
    }
}

/// Computes clinical warning codes for a `ProfileSnapshot`.
///
/// # Safety
///
/// `req_ptr` must be readable for `req_len` bytes when `req_len > 0`.
/// `out_ptr` and `out_len` must be valid writable pointers if non-null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ce_current_profile_clinical_warning_codes_json(
    req_ptr: *const u8,
    req_len: usize,
    out_ptr: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    // SAFETY: Caller guarantees pointer preconditions for `run_json_ffi`.
    unsafe {
        run_json_ffi(req_ptr, req_len, out_ptr, out_len, |bytes| {
            let req: ProfileWarningsRequest = parse_json(bytes)?;
            let codes = current_profile_clinical_warning_codes(
                &req.profile,
                req.include_unconditional_melatonin,
            );
            encode_json(&codes)
        })
    }
}

/// Solves a trip from a JSON `SolverInput` and returns a JSON `SegmentedPlanResult`.
///
/// # Safety
///
/// `req_ptr` must be readable for `req_len` bytes when `req_len > 0`.
/// `out_ptr` and `out_len` must be valid writable pointers if non-null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ce_solve_trip_json(
    req_ptr: *const u8,
    req_len: usize,
    out_ptr: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    // SAFETY: Caller guarantees pointer preconditions for `run_json_ffi`.
    unsafe {
        run_json_ffi(req_ptr, req_len, out_ptr, out_len, |bytes| {
            let input: SolverInput = parse_json(bytes)?;
            let result = solve_trip(&input).map_err(|e| map_engine_error(&e))?;
            let dto = SegmentedPlanResultDto {
                stitched_plan: result.stitched_plan.as_plan(),
                segment_count: result.segments.len(),
                has_quick_turnaround: result.quick_turnaround_evaluation.is_some(),
            };
            encode_json(&dto)
        })
    }
}

/// Validates a JSON `PlanResult` and returns the certified `PlanResult` JSON.
///
/// # Safety
///
/// `req_ptr` must be readable for `req_len` bytes when `req_len > 0`.
/// `out_ptr` and `out_len` must be valid writable pointers if non-null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ce_validate_plan_json(
    req_ptr: *const u8,
    req_len: usize,
    out_ptr: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    // SAFETY: Caller guarantees pointer preconditions for `run_json_ffi`.
    unsafe {
        run_json_ffi(req_ptr, req_len, out_ptr, out_len, |bytes| {
            let req: ValidatePlanRequest = parse_json(bytes)?;
            let certified = validate_plan_result(req.plan, &req.input, req.target_mode)
                .map_err(|e| map_engine_error(&e))?;
            encode_json(certified.as_plan())
        })
    }
}

/// Evaluates clinical gates for a JSON `ProfileSnapshot`.
///
/// # Safety
///
/// `req_ptr` must be readable for `req_len` bytes when `req_len > 0`.
/// `out_ptr` and `out_len` must be valid writable pointers if non-null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ce_evaluate_clinical_gates_json(
    req_ptr: *const u8,
    req_len: usize,
    out_ptr: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    // SAFETY: Caller guarantees pointer preconditions for `run_json_ffi`.
    unsafe {
        run_json_ffi(req_ptr, req_len, out_ptr, out_len, |bytes| {
            let profile: ProfileSnapshot = parse_json(bytes)?;
            let gates = evaluate_clinical_gates(&profile);
            let dto = ClinicalGateResultDto {
                photic_entrainment_enabled: gates.photic_entrainment_enabled,
                allow_phase_advance_light: gates.allow_phase_advance_light,
                effective_use_melatonin: gates.effective_use_melatonin,
                max_prescribed_lux: gates.max_prescribed_lux,
                daily_caffeine_cap_mg: gates.daily_caffeine_cap_mg,
            };
            encode_json(&dto)
        })
    }
}

/// Computes the validated `SleepBudget` JSON for `[start_min, end_min]`.
///
/// # Safety
///
/// `out_ptr` and `out_len` must be valid writable pointers if non-null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ce_sleep_budget_json(
    start_min: i32,
    end_min: i32,
    out_ptr: *mut *mut u8,
    out_len: *mut usize,
) -> i32 {
    // SAFETY: Caller guarantees `out_ptr` and `out_len` are writable if non-null.
    unsafe { zero_init_out(out_ptr, out_len) };

    let outcome = catch_unwind(AssertUnwindSafe(|| {
        let budget =
            sleep_budget_for_window(start_min, end_min).map_err(|e| map_engine_error(&e))?;
        let dto = SleepBudgetDto {
            target_sleep_min: budget.target_sleep_min,
            max_continuous_sleep_slots: budget.max_continuous_sleep_slots,
            max_rolling_24h_sleep_slots: budget.max_rolling_24h_sleep_slots,
        };
        encode_json(&dto)
    }));

    match outcome {
        Ok(Ok(bytes)) => {
            // SAFETY: Caller guarantees `out_ptr` and `out_len` are writable if non-null.
            unsafe { write_out_buffer(out_ptr, out_len, bytes) };
            FFI_STATUS_OK
        }
        Ok(Err((status, msg))) => {
            // SAFETY: Caller guarantees `out_ptr` and `out_len` are writable if non-null.
            unsafe { write_out_buffer(out_ptr, out_len, msg) };
            status
        }
        Err(_) => {
            // SAFETY: Caller guarantees `out_ptr` and `out_len` are writable if non-null.
            unsafe { write_out_buffer(out_ptr, out_len, b"internal Rust panic".to_vec()) };
            FFI_STATUS_INTERNAL_PANIC
        }
    }
}

/// Frees a buffer previously allocated by `ce-ffi`.
///
/// No-op if `ptr` is null or `len == 0`.
///
/// # Safety
///
/// `ptr` and `len` must have been returned by a `ce-ffi` function in this
/// process and not yet freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ce_free_buffer(ptr: *mut u8, len: usize) {
    if ptr.is_null() || len == 0 {
        return;
    }
    let slice_ptr = ptr::slice_from_raw_parts_mut(ptr, len);
    // SAFETY: `ptr`/`len` came from `Box::into_raw(boxed_slice)` in `write_out_buffer`.
    let boxed = unsafe { Box::from_raw(slice_ptr) };
    drop(boxed);
}

#[cfg(test)]
mod tests {
    #![allow(clippy::expect_used)]

    use super::*;

    /// The app's Dart parser is correctly rounded, so the FFI JSON codec must
    /// not round floats to a neighboring double.
    #[test]
    fn json_float_parsing_is_correctly_rounded() {
        // 1675862819481060.3 is the double 0x4317_d0c0_e030_9791; serde_json's
        // default parser returns the neighbor 0x4317_d0c0_e030_9792.
        let parsed = parse_json::<f64>(b"1675862819481060.3").expect("float parses");
        assert_eq!(parsed.to_bits(), 0x4317_d0c0_e030_9791);
    }
}
