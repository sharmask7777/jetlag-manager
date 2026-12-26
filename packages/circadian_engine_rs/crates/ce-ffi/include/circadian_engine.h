#ifndef CIRCADIAN_ENGINE_H
#define CIRCADIAN_ENGINE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define CE_FFI_STATUS_OK 0
#define CE_FFI_STATUS_INVALID_ARGUMENT 1
#define CE_FFI_STATUS_PRIOR_PLAN_MISMATCH 2
#define CE_FFI_STATUS_PLAN_INVARIANT 3
#define CE_FFI_STATUS_INTERNAL_PANIC 4
#define CE_FFI_STATUS_CODEC_ERROR 5

int32_t ce_is_valid_sleep_window(int32_t start_min, int32_t end_min);

int32_t ce_caffeine_rolling_cap_exceeded_json(
    const uint8_t *ptr,
    size_t len,
    uint8_t *out_bool,
    uint8_t **out_err_ptr,
    size_t *out_err_len);

int32_t ce_current_profile_clinical_warning_codes_json(
    const uint8_t *req_ptr,
    size_t req_len,
    uint8_t **out_ptr,
    size_t *out_len);

int32_t ce_solve_trip_json(
    const uint8_t *req_ptr,
    size_t req_len,
    uint8_t **out_ptr,
    size_t *out_len);

int32_t ce_validate_plan_json(
    const uint8_t *req_ptr,
    size_t req_len,
    uint8_t **out_ptr,
    size_t *out_len);

int32_t ce_evaluate_clinical_gates_json(
    const uint8_t *req_ptr,
    size_t req_len,
    uint8_t **out_ptr,
    size_t *out_len);

int32_t ce_sleep_budget_json(
    int32_t start_min,
    int32_t end_min,
    uint8_t **out_ptr,
    size_t *out_len);

void ce_free_buffer(uint8_t *ptr, size_t len);

#ifdef __cplusplus
}
#endif

#endif /* CIRCADIAN_ENGINE_H */
