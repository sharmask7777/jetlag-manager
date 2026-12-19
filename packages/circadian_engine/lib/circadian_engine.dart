/// Verified circadian engine backed by Rust `ce-ffi` via Dart Build Hooks.
library;

export 'src/beam_search_solver.dart'
    show
        AirportLocation,
        PlanInvariantError,
        PriorPlanMismatchError,
        SolverInput,
        validatePlanResult;
export 'src/clinical_gates.dart' show ClinicalGateResult, evaluateClinicalGates;
export 'src/ffi_bridge.dart'
    show
        CaffeineCapPolicy,
        caffeineRollingCapExceededFfi,
        ceCaffeineRollingCapExceededJsonNative,
        ceCurrentProfileClinicalWarningCodesJsonNative,
        ceEvaluateClinicalGatesJsonNative,
        ceFfiStatusCodecError,
        ceFfiStatusInternalPanic,
        ceFfiStatusInvalidArgument,
        ceFfiStatusOk,
        ceFfiStatusPlanInvariant,
        ceFfiStatusPriorPlanMismatch,
        ceFreeBufferNative,
        ceIsValidSleepWindowNative,
        ceSleepBudgetJsonNative,
        ceSolveTripJsonNative,
        ceValidatePlanJsonNative,
        computeTripPlanOfflineFfi,
        currentProfileClinicalWarningCodesFfi,
        isValidSleepWindowFfi;
export 'src/hierarchical_solver.dart' show HierarchicalCircadianSolver;
export 'src/models.dart';
export 'src/sleep_policy.dart'
    show SleepBudget, isValidSleepWindow, sleepBudgetForWindow;
export 'src/solver_facade.dart'
    show
        SegmentPlan,
        SegmentedPlanResult,
        computeTripPlanOffline,
        solveTrip;
export 'src/trip_segments.dart'
    show SegmentType, TripSegment, splitTripSegments;
