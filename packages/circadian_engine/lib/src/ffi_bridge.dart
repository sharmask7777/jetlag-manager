import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:circadian_engine/src/beam_search_solver.dart'
    show PlanInvariantError, PriorPlanMismatchError, SolverInput;
import 'package:circadian_engine/src/models.dart';
import 'package:ffi/ffi.dart';

/// Status code: operation succeeded.
const int ceFfiStatusOk = 0;

/// Status code: invalid argument, null pointer, oversized payload, or bad UTF-8.
const int ceFfiStatusInvalidArgument = 1;

/// Status code: prior plan mismatch during replanning.
const int ceFfiStatusPriorPlanMismatch = 2;

/// Status code: plan invariant violation.
const int ceFfiStatusPlanInvariant = 3;

/// Status code: internal panic caught at the FFI boundary.
const int ceFfiStatusInternalPanic = 4;

/// Status code: JSON serialization or deserialization error.
const int ceFfiStatusCodecError = 5;

@ffi.Native<ffi.Int32 Function(ffi.Int32, ffi.Int32)>(symbol: 'ce_is_valid_sleep_window')
external int ceIsValidSleepWindowNative(int startMin, int endMin);

@ffi.Native<
  ffi.Int32 Function(
    ffi.Pointer<ffi.Uint8>,
    ffi.Size,
    ffi.Pointer<ffi.Uint8>,
    ffi.Pointer<ffi.Pointer<ffi.Uint8>>,
    ffi.Pointer<ffi.Size>,
  )
>(symbol: 'ce_caffeine_rolling_cap_exceeded_json')
external int ceCaffeineRollingCapExceededJsonNative(
  ffi.Pointer<ffi.Uint8> ptr,
  int len,
  ffi.Pointer<ffi.Uint8> outBool,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>> outErrPtr,
  ffi.Pointer<ffi.Size> outErrLen,
);

@ffi.Native<
  ffi.Int32 Function(
    ffi.Pointer<ffi.Uint8>,
    ffi.Size,
    ffi.Pointer<ffi.Pointer<ffi.Uint8>>,
    ffi.Pointer<ffi.Size>,
  )
>(symbol: 'ce_current_profile_clinical_warning_codes_json')
external int ceCurrentProfileClinicalWarningCodesJsonNative(
  ffi.Pointer<ffi.Uint8> reqPtr,
  int reqLen,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>> outPtr,
  ffi.Pointer<ffi.Size> outLen,
);

@ffi.Native<
  ffi.Int32 Function(
    ffi.Pointer<ffi.Uint8>,
    ffi.Size,
    ffi.Pointer<ffi.Pointer<ffi.Uint8>>,
    ffi.Pointer<ffi.Size>,
  )
>(symbol: 'ce_solve_trip_json')
external int ceSolveTripJsonNative(
  ffi.Pointer<ffi.Uint8> reqPtr,
  int reqLen,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>> outPtr,
  ffi.Pointer<ffi.Size> outLen,
);

@ffi.Native<
  ffi.Int32 Function(
    ffi.Pointer<ffi.Uint8>,
    ffi.Size,
    ffi.Pointer<ffi.Pointer<ffi.Uint8>>,
    ffi.Pointer<ffi.Size>,
  )
>(symbol: 'ce_validate_plan_json')
external int ceValidatePlanJsonNative(
  ffi.Pointer<ffi.Uint8> reqPtr,
  int reqLen,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>> outPtr,
  ffi.Pointer<ffi.Size> outLen,
);

@ffi.Native<
  ffi.Int32 Function(
    ffi.Pointer<ffi.Uint8>,
    ffi.Size,
    ffi.Pointer<ffi.Pointer<ffi.Uint8>>,
    ffi.Pointer<ffi.Size>,
  )
>(symbol: 'ce_evaluate_clinical_gates_json')
external int ceEvaluateClinicalGatesJsonNative(
  ffi.Pointer<ffi.Uint8> reqPtr,
  int reqLen,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>> outPtr,
  ffi.Pointer<ffi.Size> outLen,
);

@ffi.Native<
  ffi.Int32 Function(
    ffi.Int32,
    ffi.Int32,
    ffi.Pointer<ffi.Pointer<ffi.Uint8>>,
    ffi.Pointer<ffi.Size>,
  )
>(symbol: 'ce_sleep_budget_json')
external int ceSleepBudgetJsonNative(
  int startMin,
  int endMin,
  ffi.Pointer<ffi.Pointer<ffi.Uint8>> outPtr,
  ffi.Pointer<ffi.Size> outLen,
);

@ffi.Native<ffi.Void Function(ffi.Pointer<ffi.Uint8>, ffi.Size)>(symbol: 'ce_free_buffer')
external void ceFreeBufferNative(ffi.Pointer<ffi.Uint8> ptr, int len);

/// Policy controlling rolling 24 h caffeine cap evaluation.
class CaffeineCapPolicy {
  /// Creates a caffeine cap policy.
  const new({required this.fallbackDoseMg, required this.countZeroDurationMarkers});

  /// Fallback dose in milligrams when a block has no explicit dose.
  final double fallbackDoseMg;

  /// Whether zero-duration markers count toward the cap.
  final bool countZeroDurationMarkers;
}

/// Validates a sleep window `[startMin, endMin]` (each in `0..=1439`).
bool isValidSleepWindowFfi(int startMin, int endMin) =>
    ceIsValidSleepWindowNative(startMin, endMin) == 1;

/// Evaluates whether the rolling 24 h caffeine cap is exceeded via Rust FFI.
bool caffeineRollingCapExceededFfi({
  required List<ActionBlock> blocks,
  required int boundaryMs,
  required double capMg,
  required CaffeineCapPolicy policy,
}) {
  final payload = utf8.encode(
    jsonEncode({
      'blocks': blocks.map(_actionBlockToJson).toList(),
      'boundaryMs': boundaryMs,
      'capMg': capMg,
      'fallbackDoseMg': policy.fallbackDoseMg,
      'countZeroDurationMarkers': policy.countZeroDurationMarkers,
    }),
  );
  return using((arena) {
    final reqPtr = arena<ffi.Uint8>(payload.length);
    reqPtr.asTypedList(payload.length).setAll(0, payload);
    final outBool = arena<ffi.Uint8>();
    final outErrPtr = arena<ffi.Pointer<ffi.Uint8>>();
    final outErrLen = arena<ffi.Size>();

    final status = ceCaffeineRollingCapExceededJsonNative(
      reqPtr,
      payload.length,
      outBool,
      outErrPtr,
      outErrLen,
    );
    try {
      if (status != ceFfiStatusOk) {
        final msg = _decodeBuffer(outErrPtr.value, outErrLen.value);
        _throwForStatus(status, msg);
      }
      return outBool.value != 0;
    } finally {
      ceFreeBufferNative(outErrPtr.value, outErrLen.value);
    }
  });
}

/// Computes clinical warning codes for [profile] via Rust FFI.
List<String> currentProfileClinicalWarningCodesFfi(
  ProfileSnapshot profile, {
  bool includeUnconditionalMelatonin = false,
}) {
  final response = _callJsonFfi(
    ceCurrentProfileClinicalWarningCodesJsonNative,
    utf8.encode(
      jsonEncode({
        'profile': _profileToJson(profile),
        'includeUnconditionalMelatonin': includeUnconditionalMelatonin,
      }),
    ),
  );
  final decoded = jsonDecode(response) as List<dynamic>;
  return decoded.cast<String>();
}

/// Computes a trip plan in a background [Isolate] via Rust FFI.
Future<Map<String, dynamic>> computeTripPlanOfflineFfi(SolverInput input) {
  final payload = utf8.encode(jsonEncode(_solverInputToJson(input)));
  return Isolate.run(() {
    final response = _callJsonFfi(ceSolveTripJsonNative, payload);
    final decoded = jsonDecode(response) as Map<String, dynamic>;
    return decoded['stitchedPlan'] as Map<String, dynamic>;
  });
}

Map<String, dynamic> _actionBlockToJson(ActionBlock b) => {
  'type': b.type.dbValue,
  'startUtcMs': b.startUtcMs,
  'endUtcMs': b.endUtcMs,
  'contextEnv': b.contextEnv.dbValue,
  'guidanceCode': b.guidanceCode,
  'priority': b.priority,
  'doseMgMin': b.doseMgMin,
  'doseMgMax': b.doseMgMax,
};

Map<String, dynamic> _profileToJson(ProfileSnapshot p) => {
  'sleepStartMin': p.sleepStartMin,
  'sleepEndMin': p.sleepEndMin,
  'workSleepStartMin': p.workSleepStartMin,
  'workSleepEndMin': p.workSleepEndMin,
  'freeSleepStartMin': p.freeSleepStartMin,
  'freeSleepEndMin': p.freeSleepEndMin,
  'chronotype': p.chronotype.dbValue,
  'meqScore': p.meqScore,
  'caffeineMetabolism': p.caffeineMetabolism.dbValue,
  'useMelatonin': p.useMelatonin,
  'useCaffeine': p.useCaffeine,
  'usePreTravel': p.usePreTravel,
  'useNaps': p.useNaps,
  'ageYears': p.ageYears,
  'sex': p.sex.dbValue,
  'bodyWeightKg': p.bodyWeightKg,
  'habitualCaffeineMg': p.habitualCaffeineMg,
  'clinicalScreen': {
    'bipolarHistory': p.clinicalScreen.bipolarHistory,
    'retinalDisease': p.clinicalScreen.retinalDisease,
    'photosensitizingMeds': p.clinicalScreen.photosensitizingMeds,
    'melatoninContraindications': p.clinicalScreen.melatoninContraindications,
    'lightPerception': p.clinicalScreen.lightPerception,
    'caffeineSensitive': p.clinicalScreen.caffeineSensitive,
    'pregnantOrNursing': p.clinicalScreen.pregnantOrNursing,
  },
};

Map<String, dynamic> _solverInputToJson(SolverInput input) => {
  'nowUtcMs': input.nowUtcMs,
  'replanFromNow': input.replanFromNow,
  'preTravelDays': input.preTravelDays,
  'targetMode': input.targetMode.name,
  'quickTurnaroundOverride': input.quickTurnaroundOverride.dbValue,
  'complianceConfirmed': input.complianceConfirmed,
  'profile': _profileToJson(input.profile),
  'legs': input.legs
      .map<Map<String, dynamic>>(
        (l) => {
          'originIata': l.originIata,
          'destIata': l.destIata,
          'depTzOffsetMin': l.depTzOffsetMin,
          'arrTzOffsetMin': l.arrTzOffsetMin,
          'depUtcMs': l.depUtcMs,
          'arrUtcMs': l.arrUtcMs,
          'tzdataVersion': l.tzdataVersion,
        },
      )
      .toList(),
  'airportLocations': input.airportLocations.map<String, Map<String, double?>>(
    (k, v) => MapEntry(k, {'lat': v.lat, 'lon': v.lon, 'elevationM': v.elevationM}),
  ),
  'weights': {
    'phase': input.weights.phase,
    'amplitude': input.weights.amplitude,
    'sleepDebt': input.weights.sleepDebt,
    'context': input.weights.context,
    'switchPenalty': input.weights.switchPenalty,
    'wakeInOpportunity': input.weights.wakeInOpportunity,
    'oversleep': input.weights.oversleep,
  },
};

/// Invokes a JSON-in / JSON-out FFI function with raw bytes and returns UTF-8.
String _callJsonFfi(
  int Function(
    ffi.Pointer<ffi.Uint8>,
    int,
    ffi.Pointer<ffi.Pointer<ffi.Uint8>>,
    ffi.Pointer<ffi.Size>,
  )
  fn,
  Uint8List payload,
) {
  return using((arena) {
    final reqPtr = payload.isEmpty
        ? ffi.nullptr.cast<ffi.Uint8>()
        : arena<ffi.Uint8>(payload.length);
    if (payload.isNotEmpty) {
      reqPtr.asTypedList(payload.length).setAll(0, payload);
    }
    final outPtr = arena<ffi.Pointer<ffi.Uint8>>();
    final outLen = arena<ffi.Size>();

    final status = fn(reqPtr, payload.length, outPtr, outLen);
    try {
      final text = _decodeBuffer(outPtr.value, outLen.value);
      if (status != ceFfiStatusOk) {
        _throwForStatus(status, text);
      }
      return text;
    } finally {
      ceFreeBufferNative(outPtr.value, outLen.value);
    }
  });
}

String _decodeBuffer(ffi.Pointer<ffi.Uint8> ptr, int len) {
  if (ptr == ffi.nullptr || len == 0) {
    return '';
  }
  return utf8.decode(ptr.asTypedList(len));
}

Never _throwForStatus(int status, String message) {
  switch (status) {
    case ceFfiStatusPriorPlanMismatch:
      throw PriorPlanMismatchError(message);
    case ceFfiStatusPlanInvariant:
      throw PlanInvariantError(message);
    case ceFfiStatusInvalidArgument:
      throw ArgumentError(message);
    default:
      throw StateError('ce-ffi error ($status): $message');
  }
}
