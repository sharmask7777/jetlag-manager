import 'dart:convert';

import 'package:circadian_engine/circadian_engine.dart' as eng;
import 'package:jetlag_manager/core/clinical_guard.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/repositories/airport_repository.dart';
import 'package:jetlag_manager/data/repositories/plan_repository.dart';
import 'package:jetlag_manager/data/repositories/profile_repository.dart';
import 'package:jetlag_manager/data/repositories/repository_support.dart';
import 'package:jetlag_manager/data/repositories/trip_repository.dart';

/// Engine stamp stored on every generated plan row (and in its snapshot).
/// Mirrors `version` in `packages/circadian_engine/pubspec.yaml`; bump both
/// together when the solver behaviour changes.
const String planEngineVersion = 'circadian_engine-0.3.0';

/// The trip does not exist (or is soft-deleted).
final class TripNotFoundError implements Exception {
  const new(this.tripId);

  final String tripId;

  @override
  String toString() => 'TripNotFoundError: trip $tripId not found';
}

/// Melatonin is enabled for this generation but the profile carries no
/// contraindication consent timestamp (FR-12). Generation is blocked before
/// any solving; the UI routes the user to the consent flow / profile edit.
final class MelatoninConsentRequiredError implements Exception {
  const new();

  @override
  String toString() => 'MelatoninConsentRequiredError: melatonin consent required';
}

/// Melatonin is requested for this generation while the profile records a
/// hard contraindication (e.g. fluvoxamine/warfarin/epilepsy/autoimmune
/// therapy) or pregnancy/lactation. Generation fails closed before solving.
final class MelatoninContraindicatedError implements Exception {
  const new();

  @override
  String toString() =>
      'MelatoninContraindicatedError: melatonin contraindicated by clinical screen';
}

/// The persisted profile carries a sleep window outside the engine's accepted
/// 4-12 h range. Generation fails closed before solving; the UI routes the
/// user to profile edit (design §5.1/§9.3) instead of leaking an engine
/// validation error.
final class InvalidProfileSleepWindowError implements Exception {
  const new();

  @override
  String toString() => 'InvalidProfileSleepWindowError: profile sleep window must be 4-12 hours';
}

/// A current plan for this trip is settings-locked (FR-02: a plan generated
/// for an ACTIVE trip). Regeneration requires explicit confirmation
/// (`confirmRegenerate: true`, from the "Regenerate from now?" dialog).
final class LockedPlanRegenerationRequiredError implements Exception {
  const new(this.tripId);

  final String tripId;

  @override
  String toString() =>
      'LockedPlanRegenerationRequiredError: trip $tripId has a locked plan; '
      'confirm regeneration from now';
}

/// A leg references an IATA code missing from the airport reference DB.
/// Thrown before solving, so no partial plan is ever persisted.
final class MissingAirportError implements Exception {
  const new(this.iata);

  final String iata;

  @override
  String toString() => 'MissingAirportError: no airport data for $iata';
}

/// Per-generation intervention toggles (FR-02). Presented in the
/// generate-confirm sheet, initialised from the profile defaults, and frozen
/// into the persisted snapshot for the plans they produce.
final class PlanSettings {
  const new({
    this.useMelatonin = false,
    this.useCaffeine = true,
    this.usePreTravel = true,
    this.useNaps = true,
    this.preTravelDays = 3,
    this.quickTurnaroundOverride = eng.QuickTurnaroundOverride.auto,
  });

  /// Sheet defaults taken from the profile row's `default_use_*` flags.
  factory fromProfile(UserProfile profile) {
    return PlanSettings(
      useMelatonin: profile.defaultUseMelatonin == 1,
      useCaffeine: profile.defaultUseCaffeine == 1,
      usePreTravel: profile.defaultUsePreTravel == 1,
      useNaps: profile.defaultUseNaps == 1,
    );
  }

  final bool useMelatonin;
  final bool useCaffeine;
  final bool usePreTravel;
  final bool useNaps;

  /// Pre-travel shift window in days (0–3, FR-02); ignored by the solver
  /// when [usePreTravel] is false.
  final int preTravelDays;
  final eng.QuickTurnaroundOverride quickTurnaroundOverride;
}

/// Reads the per-generation settings back out of a persisted snapshot JSON
/// (the format written by [PlanController._snapshotJson]). Disruption
/// replans pass these snapshot settings — never the profile defaults — so a
/// locked plan's settings govern every replan derived from it (FR-02).
/// Missing or legacy keys fall back to the generation defaults.
PlanSettings planSettingsFromSnapshotJson(String snapshotJson) {
  Object? decoded;
  try {
    decoded = jsonDecode(snapshotJson);
  } on Object {
    decoded = null;
  }
  final root = decoded is Map<String, dynamic> ? decoded : const <String, dynamic>{};
  final toggles = root['toggles'] is Map<String, dynamic>
      ? root['toggles'] as Map<String, dynamic>
      : const <String, dynamic>{};
  bool toggle(String key, bool fallback) {
    final value = toggles[key];
    return value is bool ? value : fallback;
  }

  final days = root['pre_travel_days'];
  final overrideName = root['quick_turnaround_override'];
  return PlanSettings(
    useMelatonin: toggle('use_melatonin', false),
    useCaffeine: toggle('use_caffeine', true),
    usePreTravel: toggle('use_pre_travel', true),
    useNaps: toggle('use_naps', true),
    preTravelDays: days is int ? days : 3,
    quickTurnaroundOverride: eng.QuickTurnaroundOverride.values.firstWhere(
      (value) => value.dbValue == overrideName,
      orElse: () => eng.QuickTurnaroundOverride.auto,
    ),
  );
}

/// Reads the persisted unclamped requested horizon start (new snapshots);
/// legacy snapshots return null so replan keeps its previous desired-start
/// semantics.
int? requestedHorizonStartFromSnapshotJson(String snapshotJson) {
  try {
    final decoded = jsonDecode(snapshotJson);
    if (decoded is! Map<String, dynamic>) return null;
    final value = decoded['requested_horizon_start_utc_ms'];
    return value is int ? value : null;
  } on Object {
    return null;
  }
}

/// Injectable solver seam: production runs the engine in a background
/// isolate ([eng.computeTripPlanOffline]); widget tests substitute a canned
/// result so the fake-async zone never waits on a real isolate.
typedef PlanSolver = Future<eng.SegmentedPlanResult> Function(eng.SolverInput input);

/// Outcome of one generation: the persisted current plan rows (one per
/// segment) plus the full segmented solve they were sliced from.
final class GeneratePlanOutcome {
  const new({required this.plans, required this.segmented});

  final List<CircadianPlan> plans;
  final eng.SegmentedPlanResult segmented;
}

/// Generates and persists trip plans (FR-02/FR-08/FR-14; Task 10 wiring).
///
/// Flow: load trip + legs + profile → resolve settings (explicit argument or
/// profile defaults) → FR-12 consent gate → FR-02 locked-plan gate → build
/// [eng.SolverInput] (profile snapshot, dual-store UTC legs, airport
/// locations for every distinct IATA) → solve off-isolate → persist one
/// current plan row per FR-05 segment via [PlanRepository.savePlan].
///
/// Snapshot/locking rule (FR-02): every generated plan row stores the same
/// immutable JSON snapshot (profile fields, toggles, engine version, tzdata
/// version, generation instant). `settings_locked` is 1 only when the trip
/// is ACTIVE; regenerating while a locked current plan exists requires
/// `confirmRegenerate: true`.
///
/// Trip-status rule (deliberately minimal; lifecycle lands in Tasks 11/13):
/// generation leaves the trip status unchanged, except a DRAFT trip becomes
/// UPCOMING on its first generated plan.
///
/// On regeneration the previous current plans are rebuilt into an engine
/// [eng.PlanResult] prior plan so the solver can freeze the past at `now`
/// (FR-07 shape). If the prior trajectory no longer covers the new horizon
/// the solver throws [eng.PriorPlanMismatchError] and generation rethrows it
/// to the caller — the past is never silently abandoned. Only an explicit
/// `freshSolveOnMismatch: true` (the user's "Regenerate from scratch?"
/// confirmation) discards the prior plan and solves fresh.
///
/// Legacy-plan policy (design §5.8/§9.1): a current plan stamped with any
/// `engineVersion != planEngineVersion` is never frozen/replayed. Generation
/// throws [eng.PriorPlanMismatchError] so the existing explicit
/// fresh-regeneration confirmation runs; retrying with
/// `freshSolveOnMismatch: true` solves fresh from `now` (`priorPlan: null`,
/// `replanFromNow: false`) and persists the current engine version.
///
/// Invalid persisted profile windows (design §5.1/§9.3) fail closed before
/// solving with [InvalidProfileSleepWindowError].
///
/// [onPlanGenerated] (Task 12) runs after a successful generation+promotion
/// — production wires it to the rolling notification scheduler so new
/// plans schedule their alerts immediately. Its failures are swallowed:
/// the plan is already persisted, and the next reconcile trigger
/// (timeline load, app resume, 12 h top-up) converges the queue.
final class PlanController {
  const new({
    required this.tripRepository,
    required this.profileRepository,
    required this.planRepository,
    required this.airportRepository,
    required this.nowUtcMs,
    this.solve,
    this.onPlanGenerated,
  });

  final TripRepository tripRepository;
  final ProfileRepository profileRepository;
  final PlanRepository planRepository;
  final AirportRepository airportRepository;
  final NowUtcMsProvider nowUtcMs;

  /// Null selects the isolate facade ([eng.computeTripPlanOffline]).
  final PlanSolver? solve;

  /// Post-generation hook (rolling-scheduler reconcile in production);
  /// errors are swallowed by [generate].
  final Future<void> Function()? onPlanGenerated;

  /// Generates, persists and returns the current plans for [tripId].
  ///
  /// CANCELED legs are excluded from the solve (FR-07 disruption replans);
  /// a regeneration whose prior plan cannot cover the new horizon throws
  /// [eng.PriorPlanMismatchError] unless [freshSolveOnMismatch] is set —
  /// callers surface the explicit "Regenerate from scratch?" confirmation
  /// and retry with the flag (Task 11).
  Future<GeneratePlanOutcome> generate(
    String tripId, {
    PlanSettings? settings,
    bool confirmRegenerate = false,
    bool freshSolveOnMismatch = false,
  }) async {
    final trip = await tripRepository.getById(tripId);
    if (trip == null) {
      throw TripNotFoundError(tripId);
    }
    final profile = await _requireProfile(trip.profileId);
    _ensureValidProfileWindow(profile);
    final effective = settings ?? PlanSettings.fromProfile(profile);
    if (effective.useMelatonin && isMelatoninContraindicatedProfile(profile)) {
      throw const MelatoninContraindicatedError();
    }
    if (effective.useMelatonin && profile.melatoninConsentUtc == null) {
      throw const MelatoninConsentRequiredError();
    }
    final existing = await planRepository.getCurrentPlans(tripId);
    // FR-02 lock (fix round 1): a current plan is protected when the trip is
    // ACTIVE *or* a stored current row is locked — the status arm covers a
    // plan generated while UPCOMING (locked=0) whose trip later went ACTIVE.
    // The gate only applies when a current plan exists to protect (a first
    // generation for an ACTIVE trip has no snapshot at risk).
    final isLocked =
        existing.isNotEmpty &&
        (trip.status == 'ACTIVE' || existing.any((plan) => plan.settingsLocked == 1));
    if (!confirmRegenerate && isLocked) {
      throw LockedPlanRegenerationRequiredError(tripId);
    }
    final legs = [
      for (final leg in await tripRepository.getLegsForTrip(tripId))
        if (leg.status != 'CANCELED') leg,
    ];
    if (legs.isEmpty) {
      throw StateError('trip $tripId has no flight legs to solve');
    }
    final airports = await _airportLocations(legs);
    final prior = await _resolvePrior(existing, freshSolveOnMismatch: freshSolveOnMismatch);
    final priorPlan = prior?.plan;
    final nowMs = nowUtcMs();
    final complianceConfirmed =
        prior == null ||
        prior.rows
            .where((row) => row.priority == 1 && row.startUtcMs < nowMs)
            .every((row) => row.adherenceStatus == 'FOLLOWED');
    final input = _solverInput(
      profile: profile,
      settings: effective,
      legs: legs,
      airports: airports,
      priorPlan: priorPlan,
      complianceConfirmed: complianceConfirmed,
    );
    final segmented = await _solve(input, allowFresh: freshSolveOnMismatch);
    final outcome = await _persist(
      trip: trip,
      profile: profile,
      settings: effective,
      legs: legs,
      segmented: segmented,
      priorBlockRows: prior?.rows ?? const [],
    );
    await _promoteDraft(trip);
    final hook = onPlanGenerated;
    if (hook != null) {
      try {
        await hook();
      } on Object {
        // Notifications are best-effort refreshes of an already-persisted
        // plan; the next reconcile trigger converges the queue.
      }
    }
    return outcome;
  }

  Future<eng.SegmentedPlanResult> _solve(eng.SolverInput input, {required bool allowFresh}) async {
    final solver = solve ?? eng.computeTripPlanOffline;
    try {
      return await solver(input);
    } on Object catch (error) {
      // The prior trajectory cannot cover the new horizon (e.g. an
      // earlier-departure reroute). The name check also catches the error
      // if an isolate wraps its type. Without the caller's explicit fresh
      // confirmation the typed mismatch propagates (normalised here, since
      // [Isolate.run] may wrap it) so the UI can ask before discarding the
      // preserved past; with it, regenerate from scratch.
      final isMismatch =
          error is eng.PriorPlanMismatchError ||
          error.toString().contains('PriorPlanMismatchError');
      if (!isMismatch) {
        rethrow;
      }
      if (!allowFresh) {
        throw eng.PriorPlanMismatchError(error.toString());
      }
      return await solver(_freshInput(input));
    }
  }

  eng.SolverInput _freshInput(eng.SolverInput input) {
    return eng.SolverInput(
      profile: input.profile,
      legs: input.legs,
      nowUtcMs: input.nowUtcMs,
      replanFromNow: false,
      airportLocations: input.airportLocations,
      weights: input.weights,
      preTravelDays: input.preTravelDays,
      targetMode: input.targetMode,
      quickTurnaroundOverride: input.quickTurnaroundOverride,
      complianceConfirmed: input.complianceConfirmed,
    );
  }

  Future<UserProfile> _requireProfile(String profileId) async {
    final profile = await profileRepository.get(profileId) ?? await profileRepository.getSingle();
    if (profile == null) {
      throw StateError('no user profile to generate a plan from');
    }
    return profile;
  }

  /// Rejects persisted/synced profile windows outside the engine's accepted
  /// 4-12 h range before any solver input construction or solving.
  void _ensureValidProfileWindow(UserProfile profile) {
    if (!eng.isValidSleepWindow(profile.sleepStartMin, profile.sleepEndMin)) {
      throw const InvalidProfileSleepWindowError();
    }
  }

  /// Builds the prior plan used for freeze/replay, or returns null for a fresh
  /// solve. Legacy plans (any current row stamped by a different engine
  /// version) are never frozen: without explicit fresh confirmation this
  /// throws [eng.PriorPlanMismatchError] so the existing confirm-fresh flow
  /// runs; with it, solve fresh from now.
  Future<({eng.PlanResult plan, List<ActionBlock> rows})?> _resolvePrior(
    List<CircadianPlan> existing, {
    required bool freshSolveOnMismatch,
  }) async {
    if (existing.isEmpty) {
      return null;
    }
    final legacy = existing.any((plan) => plan.engineVersion != planEngineVersion);
    if (legacy) {
      if (!freshSolveOnMismatch) {
        throw eng.PriorPlanMismatchError(
          'current plan was generated by an older engine version; '
          'regenerate fresh from now',
        );
      }
      return null;
    }
    return await _priorPlan(existing);
  }

  /// Locations for every distinct leg IATA. A missing airport is a typed
  /// [MissingAirportError] thrown before any solving/persisting.
  ///
  /// Elevation: the bundled airport DB (Task 7) carries no elevation column,
  /// and the engine uses elevation only as a validation gate (never in its
  /// lux/solar math), so we pass 0.0 explicitly and revisit when the seed
  /// gains elevations. Coordinates always come from the reference DB.
  Future<Map<String, eng.AirportLocation>> _airportLocations(List<FlightLeg> legs) async {
    final iatas = <String>{
      for (final leg in legs) ...[leg.originIata, leg.destIata],
    };
    final locations = <String, eng.AirportLocation>{};
    for (final iata in iatas) {
      final airport = await airportRepository.byIata(iata);
      if (airport == null) {
        throw MissingAirportError(iata);
      }
      locations[iata] = eng.AirportLocation(
        lat: airport.latitude,
        lon: airport.longitude,
        elevationM: 0,
      );
    }
    return locations;
  }

  eng.SolverInput _solverInput({
    required UserProfile profile,
    required PlanSettings settings,
    required List<FlightLeg> legs,
    required Map<String, eng.AirportLocation> airports,
    required eng.PlanResult? priorPlan,
    required bool complianceConfirmed,
  }) {
    return eng.SolverInput(
      profile: eng.ProfileSnapshot(
        sleepStartMin: profile.sleepStartMin,
        sleepEndMin: profile.sleepEndMin,
        workSleepStartMin: profile.workSleepStartMin,
        workSleepEndMin: profile.workSleepEndMin,
        freeSleepStartMin: profile.freeSleepStartMin,
        freeSleepEndMin: profile.freeSleepEndMin,
        meqScore: profile.meqScore,
        chronotype: _chronotypeFor(profile.chronotype),
        ageYears: profile.ageYears,
        sex: _sexFor(profile.sex),
        caffeineMetabolism: _caffeineFor(profile.caffeineMetabolism),
        bodyWeightKg: profile.bodyWeightKg,
        habitualCaffeineMg: profile.habitualCaffeineMg,
        clinicalScreen: eng.ClinicalScreen(
          bipolarHistory: profile.bipolarHistory == 1,
          retinalDisease: profile.retinalDisease == 1,
          photosensitizingMeds: profile.photosensitizingMeds == 1,
          melatoninContraindications: hasMelatoninContraindications(
            profile.melatoninContraindicationsJson,
          ),
          lightPerception: profile.lightPerception == 1,
          caffeineSensitive: profile.caffeineSensitive == 1,
          pregnantOrNursing:
              profile.pregnantOrNursing == 1 || profile.caffeineMetabolism == 'PREGNANCY',
        ),
        useMelatonin: settings.useMelatonin,
        useCaffeine: settings.useCaffeine,
        usePreTravel: settings.usePreTravel,
        useNaps: settings.useNaps,
      ),
      legs: [
        for (final leg in legs)
          eng.FlightLegUtc(
            originIata: leg.originIata,
            destIata: leg.destIata,
            depUtcMs: leg.depUtcMs,
            arrUtcMs: leg.arrUtcMs,
            depTzOffsetMin: leg.depTzOffsetMin,
            arrTzOffsetMin: leg.arrTzOffsetMin,
            tzdataVersion: leg.tzdataVersion,
          ),
      ],
      nowUtcMs: nowUtcMs(),
      replanFromNow: priorPlan != null,
      airportLocations: airports,
      priorPlan: priorPlan,
      preTravelDays: settings.preTravelDays,
      quickTurnaroundOverride: settings.quickTurnaroundOverride,
      complianceConfirmed: complianceConfirmed,
    );
  }

  /// Rebuilds the stitched prior trajectory from the persisted current plans
  /// (blocks + checkpoints across segments, stitched in time order), along
  /// with the source rows so adherence logged on preserved blocks can be
  /// carried onto their identical successors in the new generation (FR-07/18).
  Future<({eng.PlanResult plan, List<ActionBlock> rows})> _priorPlan(
    List<CircadianPlan> plans,
  ) async {
    final blocks = <eng.ActionBlock>[];
    final checkpoints = <eng.StateCheckpoint>[];
    final rows = <ActionBlock>[];
    for (final plan in plans) {
      for (final row in await planRepository.getPlanBlocks(plan.id)) {
        rows.add(row);
        blocks.add(_engineBlock(row));
      }
      for (final row in await planRepository.getPlanCheckpoints(plan.id)) {
        checkpoints.add(_engineCheckpoint(row));
      }
    }
    blocks.sort(_compareEngineBlocks);
    checkpoints.sort((a, b) => a.timestampUtcMs.compareTo(b.timestampUtcMs));
    return (
      plan: eng.PlanResult(
        blocks: blocks,
        checkpoints: checkpoints,
        strategy: _strategyFor(plans.first.strategy),
        requestedHorizonStartUtcMs: plans.isEmpty
            ? null
            : requestedHorizonStartFromSnapshotJson(plans.first.profileSnapshotJson),
      ),
      rows: rows,
    );
  }

  int _compareEngineBlocks(eng.ActionBlock a, eng.ActionBlock b) {
    final byStart = a.startUtcMs.compareTo(b.startUtcMs);
    if (byStart != 0) {
      return byStart;
    }
    return a.priority.compareTo(b.priority);
  }

  eng.ActionBlock _engineBlock(ActionBlock row) {
    return eng.ActionBlock(
      startUtcMs: row.startUtcMs,
      endUtcMs: row.endUtcMs,
      type: _actionTypeFor(row.actionType),
      contextEnv: _contextFor(row.contextEnv),
      guidanceCode: row.guidanceCode,
      priority: row.priority,
      targetLuxMin: row.targetLuxMin,
      targetLuxMax: row.targetLuxMax,
      doseMgMin: row.doseMgMin,
      doseMgMax: row.doseMgMax,
      eyewearMode: _eyewearModeFor(row.eyewearMode),
      melatoninMode: _melatoninModeFor(row.melatoninMode),
      napTier: _napTierFor(row.napTier),
    );
  }

  static eng.EyewearMode? _eyewearModeFor(String? dbValue) {
    if (dbValue == null) return null;
    for (final value in eng.EyewearMode.values) {
      if (value.dbValue == dbValue) return value;
    }
    return null;
  }

  static eng.MelatoninMode? _melatoninModeFor(String? dbValue) {
    if (dbValue == null) return null;
    for (final value in eng.MelatoninMode.values) {
      if (value.dbValue == dbValue) return value;
    }
    return null;
  }

  static eng.NapTier? _napTierFor(String? dbValue) {
    if (dbValue == null) return null;
    for (final value in eng.NapTier.values) {
      if (value.dbValue == dbValue) return value;
    }
    return null;
  }

  eng.StateCheckpoint _engineCheckpoint(CircadianStateCheckpoint row) {
    return eng.StateCheckpoint(
      timestampUtcMs: row.timestampUtcMs,
      state: eng.EngineState(
        x: row.oscX,
        xc: row.oscXc,
        n: row.photoreceptorN,
        s: row.sleepPressureS,
        caffeineMgL: row.caffeinePlasmaC,
        sleepInertiaW: row.sleepInertiaW,
        phaseSigmaH: row.phaseSigmaH,
        melatoninH1: row.melatoninH1,
        melatoninH2: row.melatoninH2,
        melatoninH3: row.melatoninH3,
      ),
      predictedCbtminMs: row.predictedCbtminMs,
    );
  }

  Future<GeneratePlanOutcome> _persist({
    required Trip trip,
    required UserProfile profile,
    required PlanSettings settings,
    required List<FlightLeg> legs,
    required eng.SegmentedPlanResult segmented,
    required List<ActionBlock> priorBlockRows,
  }) async {
    final now = nowUtcMs();
    final snapshot = _snapshotJson(
      profile: profile,
      settings: settings,
      tzdataVersion: legs.first.tzdataVersion,
      generatedAtMs: now,
      clinicalWarnings: segmented.clinicalWarnings,
      requestedHorizonStartMs: segmented.stitchedPlan.requestedHorizonStartUtcMs,
    );
    final strategy = segmented.quickTurnaroundEvaluation?.strategy ?? segmented.strategy;
    final locked = trip.status == 'ACTIVE';
    final ranges = _segmentRanges(segmented);
    final checkpointsBySegment = _checkpointsBySegment(segmented, ranges);
    // One atomic generation save (fix round 1): demotes same-segment
    // successors AND stale-segment currents absent from this generation,
    // and rolls back entirely if any segment fails to persist.
    // Adherence carry-over pool: each prior row can donate its logged
    // adherence to at most one identical successor block (FR-07 past
    // preservation includes the user's logged adherence on frozen blocks).
    final priorPool = [...priorBlockRows];
    final saves = [
      for (var i = 0; i < segmented.segments.length; i++)
        PlanSave(
          PlanUpsert(
            tripId: trip.id,
            segmentType: segmented.segments[i].segment.type.dbValue,
            strategy: strategy.dbValue,
            engineVersion: planEngineVersion,
            settingsLocked: locked,
            profileSnapshotJson: snapshot,
            horizonStartUtcMs: ranges[i].startMs,
            horizonEndUtcMs: ranges[i].endMs,
          ),
          blocks: [
            for (final block in segmented.segments[i].plan.blocks) _blockUpsert(block, priorPool),
          ],
          checkpoints: checkpointsBySegment[i],
        ),
    ];
    final plans = await planRepository.saveGeneration(trip.id, saves);
    return GeneratePlanOutcome(plans: plans, segmented: segmented);
  }

  /// Primary-block time range per engine segment slice, in segment order.
  List<({int startMs, int endMs})> _segmentRanges(eng.SegmentedPlanResult segmented) {
    return [for (final slice in segmented.segments) (startMs: slice.startMs, endMs: slice.endMs)];
  }

  /// Assigns every stitched checkpoint to the first segment whose range end
  /// covers its timestamp (timestamps before the first range land in segment
  /// 0; after the last range in the final segment). Every checkpoint is
  /// assigned exactly once — none is dropped silently.
  List<List<CheckpointUpsert>> _checkpointsBySegment(
    eng.SegmentedPlanResult segmented,
    List<({int startMs, int endMs})> ranges,
  ) {
    final bySegment = [for (var i = 0; i < ranges.length; i++) <CheckpointUpsert>[]];
    for (final checkpoint in segmented.checkpoints) {
      bySegment[_segmentIndexFor(checkpoint.timestampUtcMs, ranges)].add(
        CheckpointUpsert(
          timestampUtcMs: checkpoint.timestampUtcMs,
          oscX: checkpoint.state.x,
          oscXc: checkpoint.state.xc,
          photoreceptorN: checkpoint.state.n,
          sleepPressureS: checkpoint.state.s,
          caffeinePlasmaC: checkpoint.state.caffeineMgL,
          predictedCbtminMs: checkpoint.predictedCbtminMs,
          sleepInertiaW: checkpoint.state.sleepInertiaW,
          phaseSigmaH: checkpoint.state.phaseSigmaH,
          melatoninH1: checkpoint.state.melatoninH1,
          melatoninH2: checkpoint.state.melatoninH2,
          melatoninH3: checkpoint.state.melatoninH3,
        ),
      );
    }
    return bySegment;
  }

  int _segmentIndexFor(int timestampMs, List<({int startMs, int endMs})> ranges) {
    for (var i = 0; i < ranges.length; i++) {
      if (timestampMs <= ranges[i].endMs) {
        return i;
      }
    }
    return ranges.length - 1;
  }

  /// Maps one engine block to its persisted row, consuming an identical
  /// prior row (same span/type/context/priority) when one exists so its
  /// logged adherence carries over. Block DB ids cannot be reused across
  /// plan generations (the demoted prior plan keeps its rows), so temporal
  /// identity above — not the id — is the preservation key.
  BlockUpsert _blockUpsert(eng.ActionBlock block, List<ActionBlock> priorPool) {
    ActionBlock? match;
    for (final prior in priorPool) {
      if (prior.startUtcMs == block.startUtcMs &&
          prior.endUtcMs == block.endUtcMs &&
          prior.actionType == block.type.dbValue &&
          prior.contextEnv == block.contextEnv.dbValue &&
          prior.priority == block.priority) {
        match = prior;
        break;
      }
    }
    if (match != null) {
      priorPool.remove(match);
    }
    return BlockUpsert(
      startUtcMs: block.startUtcMs,
      endUtcMs: block.endUtcMs,
      actionType: block.type.dbValue,
      contextEnv: block.contextEnv.dbValue,
      guidanceCode: block.guidanceCode,
      priority: block.priority,
      targetLuxMin: block.targetLuxMin,
      targetLuxMax: block.targetLuxMax,
      doseMgMin: block.doseMgMin,
      doseMgMax: block.doseMgMax,
      eyewearMode: block.eyewearMode?.dbValue,
      melatoninMode: block.melatoninMode?.dbValue,
      napTier: block.napTier?.dbValue,
      adherenceStatus: match?.adherenceStatus,
      adherenceLoggedMs: match?.adherenceLoggedMs,
    );
  }

  /// The immutable per-generation snapshot (FR-02): profile fields, the
  /// toggles actually used, engine/tzdata stamps and generation instant.
  String _snapshotJson({
    required UserProfile profile,
    required PlanSettings settings,
    required String tzdataVersion,
    required int generatedAtMs,
    List<String> clinicalWarnings = const [],
    int? requestedHorizonStartMs,
  }) {
    return jsonEncode({
      'profile': {
        'sleep_start_min': profile.sleepStartMin,
        'sleep_end_min': profile.sleepEndMin,
        'work_sleep_start_min': profile.workSleepStartMin,
        'work_sleep_end_min': profile.workSleepEndMin,
        'free_sleep_start_min': profile.freeSleepStartMin,
        'free_sleep_end_min': profile.freeSleepEndMin,
        'meq_score': profile.meqScore,
        'chronotype': profile.chronotype,
        'age_years': profile.ageYears,
        'sex': profile.sex,
        'caffeine_metabolism': profile.caffeineMetabolism,
        'body_weight_kg': profile.bodyWeightKg,
        'habitual_caffeine_mg': profile.habitualCaffeineMg,
        'clinical_screen': {
          'bipolar_history': profile.bipolarHistory == 1,
          'retinal_disease': profile.retinalDisease == 1,
          'photosensitizing_meds': profile.photosensitizingMeds == 1,
          'melatonin_contraindications_json': profile.melatoninContraindicationsJson,
          'light_perception': profile.lightPerception == 1,
          'caffeine_sensitive': profile.caffeineSensitive == 1,
          'pregnant_or_nursing': profile.pregnantOrNursing == 1,
        },
      },
      'toggles': {
        'use_melatonin': settings.useMelatonin,
        'use_caffeine': settings.useCaffeine,
        'use_pre_travel': settings.usePreTravel,
        'use_naps': settings.useNaps,
      },
      'clinical_warnings': clinicalWarnings,
      'pre_travel_days': settings.preTravelDays,
      'quick_turnaround_override': settings.quickTurnaroundOverride.dbValue,
      'engine_version': planEngineVersion,
      'tzdata_version': tzdataVersion,
      'generated_at_utc_ms': generatedAtMs,
      'requested_horizon_start_utc_ms': ?requestedHorizonStartMs,
    });
  }

  /// Documented minimal status rule: generation never moves a trip except
  /// DRAFT → UPCOMING on its first generated plan (see class docs).
  Future<void> _promoteDraft(Trip trip) async {
    if (trip.status != 'DRAFT') {
      return;
    }
    await tripRepository.updateTrip(
      trip.id,
      TripUpsert(
        profileId: trip.profileId,
        title: trip.title,
        status: 'UPCOMING',
        homeIanaTz: trip.homeIanaTz,
      ),
    );
  }

  static eng.Chronotype _chronotypeFor(String dbValue) {
    return eng.Chronotype.values.firstWhere((value) => value.dbValue == dbValue);
  }

  static eng.Sex _sexFor(String dbValue) {
    return eng.Sex.values.firstWhere((value) => value.dbValue == dbValue);
  }

  static eng.CaffeineMetabolism _caffeineFor(String dbValue) {
    return eng.CaffeineMetabolism.values.firstWhere((value) => value.dbValue == dbValue);
  }

  static eng.Strategy _strategyFor(String dbValue) {
    return eng.Strategy.values.firstWhere((value) => value.dbValue == dbValue);
  }

  static eng.ActionType _actionTypeFor(String dbValue) =>
      eng.ActionType.values.firstWhere((value) => value.dbValue == dbValue);

  static eng.ContextEnv _contextFor(String dbValue) =>
      eng.ContextEnv.values.firstWhere((value) => value.dbValue == dbValue);
}
