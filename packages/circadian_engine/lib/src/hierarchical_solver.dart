import 'dart:math' as math;

import 'package:circadian_engine/src/beam_search_solver.dart';
import 'package:circadian_engine/src/clinical_gates.dart';
import 'package:circadian_engine/src/context_mask.dart';
import 'package:circadian_engine/src/jfk_oscillator.dart';
import 'package:circadian_engine/src/melatonin_pk.dart';
import 'package:circadian_engine/src/models.dart';
import 'package:circadian_engine/src/phase_estimator.dart';
import 'package:circadian_engine/src/post_pass.dart';
import 'package:circadian_engine/src/sleep_caffeine.dart';
import 'package:circadian_engine/src/sleep_policy.dart';
import 'package:circadian_engine/src/solar_ephemeris.dart';
import 'package:circadian_engine/src/trip_segments.dart';

const int _slotMs = controlSlotMs; // 900,000 ms (15 min)
const int _hourMs = 3600000;
const int _dayMs = 86400000;
const double _subStepH = 0.05; // 3 min RK4
const int _subStepsPerSlot = 5;
const double _sigmaDiffusionH2PerDay = 0.15;
const double _rSafe = 0.6;
const double _rMinAbort = 0.45;
const int _hysteresisMinSlots = 4; // 1 hour
const _melatonin = MelatoninPk();

/// 4-stage hierarchical adjoint-guided circadian solver (Module 5).
class HierarchicalCircadianSolver {
  const new();

  /// Solves [input] using Stages 0-3 and validates hard invariants before returning.
  PlanResult solve(SolverInput input, {SolverTargetMode? overrideMode, bool? complianceConfirmed}) {
    final outcome = trySolve(
      input,
      overrideMode: overrideMode,
      complianceConfirmed: complianceConfirmed,
    );
    if (outcome.plan != null) {
      return outcome.plan!;
    }
    throw PriorPlanMismatchError(outcome.mismatchReason ?? 'no branch compatible with prior plan');
  }

  /// Attempts to solve [input], returning a typed mismatch reason without
  /// throwing [PriorPlanMismatchError] if replanning constraints diverge.
  ({String? mismatchReason, PlanResult? plan}) trySolve(
    SolverInput input, {
    SolverTargetMode? overrideMode,
    bool? complianceConfirmed,
  }) {
    final confirmed = complianceConfirmed ?? input.complianceConfirmed;
    final mode = overrideMode ?? input.targetMode;
    final gates = evaluateClinicalGates(input.profile);
    final init = baselineInitialState(
      profile: input.profile,
      homeOffsetMin: input.legs.first.depTzOffsetMin,
      horizonStartMs: effectiveHorizonStartMs(input),
    );
    final baseline = init.baseline;
    final horizonStartMs = effectiveHorizonStartMs(input);
    final slotCount = (effectiveHorizonEndMs(input) - horizonStartMs) ~/ _slotMs;
    final turnaround = describeTurnaround(input.legs);
    final slots = _compileStage0(input, gates, horizonStartMs, slotCount, mode, turnaround);
    final frozenOut = _extractFrozen(
      input,
      gates,
      slots,
      horizonStartMs,
      expectSoporific: _expectSoporificFor(input, mode, turnaround),
    );
    if (frozenOut.data == null) {
      return (mismatchReason: frozenOut.mismatchReason, plan: null);
    }
    final frozen = frozenOut.data!;
    final branches = _candidateBranches(input, mode, baseline, turnaround);
    return _attemptSolve(
      input: input,
      mode: mode,
      gates: gates,
      baseline: baseline,
      slots: slots,
      frozen: frozen,
      initState: init.state,
      branches: branches,
      turnaround: turnaround,
      complianceConfirmed: confirmed,
    );
  }

  ({String? mismatchReason, PlanResult? plan}) _attemptSolve({
    required SolverInput input,
    required SolverTargetMode mode,
    required ClinicalGateResult gates,
    required BaselinePhaseEstimate baseline,
    required List<_Stage0Slot> slots,
    required _FrozenData frozen,
    required EngineState initState,
    required List<double> branches,
    required TurnaroundShape? turnaround,
    required bool complianceConfirmed,
  }) {
    for (final converge in const [false, true]) {
      final solved = _solveBranches(
        input: input,
        gates: gates,
        baseline: baseline,
        slots: slots,
        frozen: frozen,
        initState: initState,
        branches: branches,
        mode: mode,
        turnaround: turnaround,
        complianceConfirmed: complianceConfirmed,
        convergeMelatoninDoses: converge,
      );
      final branch = solved.branch;
      if (branch == null) {
        if (!converge) continue;
        return (mismatchReason: solved.mismatchReason, plan: null);
      }
      if (_validateAttempt(branch.plan, input, mode, converge)) {
        return (mismatchReason: null, plan: branch.plan);
      }
    }
    return (mismatchReason: null, plan: null);
  }

  bool _validateAttempt(PlanResult plan, SolverInput input, SolverTargetMode mode, bool converged) {
    try {
      validatePlanResult(plan, input, overrideMode: mode);
      return true;
    } on Object catch (error) {
      if (error is! PlanInvariantError || converged) rethrow;
      return false;
    }
  }

  ({_SolvedBranch? branch, String? mismatchReason}) _solveBranches({
    required SolverInput input,
    required ClinicalGateResult gates,
    required BaselinePhaseEstimate baseline,
    required List<_Stage0Slot> slots,
    required _FrozenData frozen,
    required EngineState initState,
    required List<double> branches,
    required SolverTargetMode mode,
    required TurnaroundShape? turnaround,
    required bool complianceConfirmed,
    required bool convergeMelatoninDoses,
  }) {
    _SolvedBranch? best;
    String? lastMismatchReason;
    for (final branchDelta in branches) {
      final outcome = _solveBranch(
        input: input,
        gates: gates,
        baseline: baseline,
        slots: slots,
        frozen: frozen,
        initState: initState,
        targetDeltaPhi: branchDelta,
        mode: mode,
        turnaround: turnaround,
        complianceConfirmed: complianceConfirmed,
        convergeMelatoninDoses: convergeMelatoninDoses,
      );
      if (outcome.branch != null) {
        final candidate = outcome.branch!;
        if (best == null || candidate.objective < best.objective) {
          best = candidate;
        }
      } else {
        lastMismatchReason = outcome.mismatchReason;
      }
    }
    return (branch: best, mismatchReason: lastMismatchReason);
  }

  bool? _expectSoporificFor(SolverInput input, SolverTargetMode mode, TurnaroundShape? turnaround) {
    final delta = switch (mode) {
      SolverTargetMode.homeAnchor => null,
      SolverTargetMode.shiftExcursion => turnaround?.destinationDeltaPhi,
      SolverTargetMode.finalDestination => shortestShiftDeltaPhi(
        input.legs.first.depTzOffsetMin,
        input.legs.last.arrTzOffsetMin,
      ),
    };
    if (delta == null || delta.abs() < 1e-9) {
      return null;
    }
    return delta > 0;
  }

  List<double> _candidateBranches(
    SolverInput input,
    SolverTargetMode mode,
    BaselinePhaseEstimate baseline,
    TurnaroundShape? turnaround,
  ) {
    if (mode == SolverTargetMode.homeAnchor) {
      return const [0];
    }
    if (mode == SolverTargetMode.shiftExcursion && turnaround != null) {
      return [turnaround.destinationDeltaPhi];
    }
    final homeOff = input.legs.first.depTzOffsetMin;
    final destOff = input.legs.last.arrTzOffsetMin;
    final shortest = shortestShiftDeltaPhi(homeOff, destOff);
    final absH = shortest.abs() * 12.0 / math.pi;
    if (absH > 12.0 + 1e-9) {
      // Never emit an anti-phase (>12 h) long-way branch; shortestShiftDeltaPhi
      // already normalizes to (-12, 12], this guard keeps the invariant explicit.
      return [shortest];
    }
    return [shortest];
  }

  List<_Stage0Slot> _compileStage0(
    SolverInput input,
    ClinicalGateResult gates,
    int horizonStartMs,
    int slotCount,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
  ) {
    final slots = <_Stage0Slot>[];
    for (var i = 0; i < slotCount; i++) {
      final startMs = horizonStartMs + i * _slotMs;
      final (lat, lon) = groundCoordsAt(input, startMs);
      final env = ContextMask.forSlot(
        slotUtc: DateTime.fromMillisecondsSinceEpoch(startMs, isUtc: true),
        legs: input.legs,
        lat: lat,
        lon: lon,
      );
      final elev = solarElevationDeg(latDeg: lat, lonDeg: lon, utcMs: startMs);
      final anchorWake = _isAnchorWake(mode, turnaround, startMs);
      final feas = ContextMask.compileSlot(
        env: env,
        elevationDeg: elev,
        inSleepOpportunity: true,
        anchorBusinessWake: anchorWake,
        clinicalMelatoninAllowed: gates.effectiveUseMelatonin,
        clinicalPhoticAllowed: gates.photicEntrainmentEnabled,
      );
      slots.add(_Stage0Slot(startMs: startMs, feas: feas, elevDeg: elev, anchorWake: anchorWake));
    }
    return slots;
  }

  ({String? mismatchReason, _FrozenData? data}) _extractFrozen(
    SolverInput input,
    ClinicalGateResult gates,
    List<_Stage0Slot> slots,
    int horizonStartMs, {
    bool? expectSoporific,
  }) {
    if (!input.replanFromNow || input.priorPlan == null) {
      return (mismatchReason: null, data: _FrozenData.empty(horizonStartMs));
    }
    final priorPrimaries = input.priorPlan!.blocks.where((b) => b.priority == 1).toList()
      ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
    var boundaryMs = _findBoundary(slots, input.nowUtcMs, horizonStartMs);
    for (final b in priorPrimaries) {
      if (b.startUtcMs < boundaryMs && b.endUtcMs > boundaryMs) {
        boundaryMs = b.endUtcMs;
        break;
      }
    }
    final count = (boundaryMs - horizonStartMs) ~/ _slotMs;
    if (count <= 0) {
      return (mismatchReason: null, data: _FrozenData.empty(horizonStartMs));
    }
    if (count > slots.length) {
      return (mismatchReason: 'prior plan freeze boundary extends past horizon end', data: null);
    }
    final replay = _replayFrozenActions(slots, priorPrimaries, count);
    if (replay.actions == null) {
      return (mismatchReason: replay.mismatchReason, data: null);
    }
    final primaryErr = _verifyFrozenPrimaryClinical(
      input,
      gates,
      priorPrimaries,
      horizonStartMs,
      boundaryMs,
    );
    if (primaryErr != null) {
      return (mismatchReason: primaryErr, data: null);
    }
    final overlayErr = _verifyFrozenOverlays(
      input,
      gates,
      slots,
      horizonStartMs,
      boundaryMs,
      expectSoporific,
    );
    if (overlayErr != null) {
      return (mismatchReason: overlayErr, data: null);
    }
    final doses = [
      for (var i = 0; i < count; i++) _priorDoseAt(input.priorPlan!, slots[i].startMs),
    ];
    final caffeineDoses = [
      for (var i = 0; i < count; i++) _priorCaffeineDoseAt(input.priorPlan!, slots[i].startMs),
    ];
    return (
      mismatchReason: null,
      data: _FrozenData(
        count: count,
        boundaryMs: boundaryMs,
        actions: replay.actions!,
        doses: doses,
        caffeineDoses: caffeineDoses,
      ),
    );
  }

  String? _verifyFrozenPrimaryClinical(
    SolverInput input,
    ClinicalGateResult gates,
    List<ActionBlock> priorPrimaries,
    int horizonStartMs,
    int boundaryMs,
  ) {
    for (final block in priorPrimaries) {
      if (block.endUtcMs <= horizonStartMs || block.startUtcMs >= boundaryMs) {
        continue;
      }
      final err = _frozenPrimaryBlockError(input, gates, block);
      if (err != null) {
        return err;
      }
    }
    return null;
  }

  String? _frozenPrimaryBlockError(SolverInput input, ClinicalGateResult gates, ActionBlock block) {
    if (block.type == ActionType.nap && !input.profile.useNaps) {
      return 'prior frozen NAP at ${block.startUtcMs} conflicts with useNaps=false';
    }
    if (block.type != ActionType.seekLight) {
      return null;
    }
    return _seekLightClinicalError(gates, block);
  }

  String? _seekLightClinicalError(ClinicalGateResult gates, ActionBlock block) {
    if (!gates.photicEntrainmentEnabled) {
      return 'prior frozen SEEK_LIGHT at ${block.startUtcMs} conflicts with lightPerception=false';
    }
    if (!gates.allowPhaseAdvanceLight) {
      return 'prior frozen SEEK_LIGHT at ${block.startUtcMs} conflicts with bipolar phase-advance restriction';
    }
    if (block.targetLuxMax != null && block.targetLuxMax! > gates.maxPrescribedLux) {
      return 'prior frozen SEEK_LIGHT lux ${block.targetLuxMax} exceeds clinical cap '
          '${gates.maxPrescribedLux}';
    }
    return null;
  }

  double _priorCaffeineDoseAt(PlanResult prior, int slotStartMs) {
    for (final block in prior.blocks) {
      if (block.type != ActionType.caffeineOk) {
        continue;
      }
      final mg = block.doseMgMax ?? block.doseMgMin;
      if (mg == null) {
        continue;
      }
      if (block.startUtcMs == slotStartMs && block.endUtcMs > block.startUtcMs) {
        return mg;
      }
      if (slotStartMs > block.startUtcMs &&
          slotStartMs < block.endUtcMs &&
          (slotStartMs - block.startUtcMs) % (2 * _hourMs) == 0) {
        return mg;
      }
    }
    return 0;
  }

  String? _verifyFrozenOverlays(
    SolverInput input,
    ClinicalGateResult gates,
    List<_Stage0Slot> slots,
    int horizonStartMs,
    int boundaryMs,
    bool? expectSoporific,
  ) {
    final pointErr = _verifyFrozenPointOverlays(
      input,
      gates,
      horizonStartMs,
      boundaryMs,
      expectSoporific,
    );
    if (pointErr != null) return pointErr;
    final intervalErr = _verifyFrozenIntervalOverlays(
      input,
      gates,
      slots,
      horizonStartMs,
      boundaryMs,
      expectSoporific,
    );
    if (intervalErr != null) return intervalErr;
    return _frozenCaffeineCapError(input, gates, boundaryMs);
  }

  String? _verifyFrozenPointOverlays(
    SolverInput input,
    ClinicalGateResult gates,
    int horizonStartMs,
    int boundaryMs,
    bool? expectSoporific,
  ) {
    for (final b in input.priorPlan!.blocks.where((x) => x.priority == 2 && x.isPointInTime)) {
      if (b.startUtcMs < horizonStartMs || b.startUtcMs >= boundaryMs) {
        continue;
      }
      final gateErr = _frozenOverlayGateError(input, gates, b, expectSoporific);
      if (gateErr != null) {
        return gateErr;
      }
      final (lat, lon) = groundCoordsAt(input, b.startUtcMs);
      final env = ContextMask.forSlot(
        slotUtc: DateTime.fromMillisecondsSinceEpoch(b.startUtcMs, isUtc: true),
        legs: input.legs,
        lat: lat,
        lon: lon,
      );
      if (b.contextEnv != env) {
        return 'prior overlay ${b.type.dbValue} at ${b.startUtcMs} context mismatches ${env.dbValue}';
      }
    }
    return null;
  }

  String? _verifyFrozenIntervalOverlays(
    SolverInput input,
    ClinicalGateResult gates,
    List<_Stage0Slot> slots,
    int horizonStartMs,
    int boundaryMs,
    bool? expectSoporific,
  ) {
    for (final block in input.priorPlan!.blocks.where((x) => x.priority == 2 && !x.isPointInTime)) {
      final err = _verifyFrozenIntervalOverlay(
        input,
        gates,
        slots,
        horizonStartMs,
        boundaryMs,
        block,
        expectSoporific,
      );
      if (err != null) {
        return err;
      }
    }
    return null;
  }

  String? _verifyFrozenIntervalOverlay(
    SolverInput input,
    ClinicalGateResult gates,
    List<_Stage0Slot> slots,
    int horizonStartMs,
    int boundaryMs,
    ActionBlock block,
    bool? expectSoporific,
  ) {
    if (block.endUtcMs <= horizonStartMs || block.startUtcMs >= boundaryMs) {
      return null;
    }
    final gateErr = _frozenOverlayGateError(input, gates, block, expectSoporific);
    if (gateErr != null) return gateErr;
    final clipStartMs = math.max(block.startUtcMs, horizonStartMs);
    return _frozenIntervalContextError(input, slots, block, clipStartMs, boundaryMs);
  }

  String? _frozenIntervalContextError(
    SolverInput input,
    List<_Stage0Slot> slots,
    ActionBlock block,
    int clipStartMs,
    int boundaryMs,
  ) {
    final clipped = clipStartMs != block.startUtcMs;
    ContextEnv? clippedEnv;
    for (final slot in slots) {
      if (!_slotInFrozenOverlayRange(slot, block, clipStartMs, boundaryMs)) {
        continue;
      }
      final env = _contextAtMs(input, slot.startMs);
      if (!clipped) {
        if (block.contextEnv != env) return _intervalContextMismatch(block, env);
        continue;
      }
      clippedEnv ??= env;
      if (env != clippedEnv) {
        return 'prior clipped interval overlay ${block.type.dbValue} at ${block.startUtcMs} '
            'spans multiple contexts; regenerate the plan from scratch';
      }
    }
    return null;
  }

  static String _intervalContextMismatch(ActionBlock block, ContextEnv env) =>
      'prior interval overlay ${block.type.dbValue} at ${block.startUtcMs} '
      'context ${block.contextEnv.dbValue} mismatches $env';

  bool _slotInFrozenOverlayRange(
    _Stage0Slot slot,
    ActionBlock block,
    int clipStartMs,
    int boundaryMs,
  ) => slot.startMs >= clipStartMs && slot.startMs < block.endUtcMs && slot.startMs < boundaryMs;

  ContextEnv _contextAtMs(SolverInput input, int startMs) {
    final (lat, lon) = groundCoordsAt(input, startMs);
    return ContextMask.forSlot(
      slotUtc: DateTime.fromMillisecondsSinceEpoch(startMs, isUtc: true),
      legs: input.legs,
      lat: lat,
      lon: lon,
    );
  }

  String? _frozenOverlayGateError(
    SolverInput input,
    ClinicalGateResult gates,
    ActionBlock block,
    bool? expectSoporific,
  ) {
    final melatonin = _melatoninOverlayGateError(input, gates, block, expectSoporific);
    if (melatonin != null) {
      return melatonin;
    }
    final caffeine = _caffeineOverlayGateError(input, block);
    if (caffeine != null) {
      return caffeine;
    }
    final nap = _napOverlayGateError(input, block);
    if (nap != null) {
      return nap;
    }
    if (block.type == ActionType.seekLight) {
      return _seekLightClinicalError(gates, block);
    }
    return null;
  }

  String? _melatoninOverlayGateError(
    SolverInput input,
    ClinicalGateResult gates,
    ActionBlock block,
    bool? expectSoporific,
  ) {
    if (block.type != ActionType.melatonin) {
      return null;
    }
    if (!gates.effectiveUseMelatonin || !input.profile.useMelatonin) {
      return 'prior frozen MELATONIN at ${block.startUtcMs} conflicts with current melatonin safety gates';
    }
    final mode = block.melatoninMode;
    if (mode == null) {
      return 'prior frozen MELATONIN at ${block.startUtcMs} is missing its dosing mode; '
          'regenerate the plan from scratch';
    }
    if (expectSoporific == null) {
      return null;
    }
    if (expectSoporific && mode != MelatoninMode.soporific) {
      return 'prior frozen MELATONIN at ${block.startUtcMs} is not soporific for the current westward direction';
    }
    if (!expectSoporific && mode == MelatoninMode.soporific) {
      return 'prior frozen SOPORIFIC MELATONIN at ${block.startUtcMs} conflicts with the current eastward direction';
    }
    return null;
  }

  String? _frozenCaffeineCapError(SolverInput input, ClinicalGateResult gates, int boundaryMs) {
    if (!input.profile.useCaffeine) {
      return null;
    }
    final exceeded = caffeineRollingCapExceeded(
      blocks: input.priorPlan!.blocks,
      boundaryMs: boundaryMs,
      capMg: gates.dailyCaffeineCapMg,
      fallbackDoseMg: SleepCaffeine.recommendedDoseMg(input.profile.bodyWeightKg),
    );
    if (!exceeded) {
      return null;
    }
    return 'prior frozen CAFFEINE_OK prefix exceeds the current '
        '${gates.dailyCaffeineCapMg} mg rolling 24h cap; regenerate the plan from scratch';
  }

  String? _caffeineOverlayGateError(SolverInput input, ActionBlock block) {
    if (block.type != ActionType.caffeineOk && block.type != ActionType.caffeineCutoff) {
      return null;
    }
    if (input.profile.useCaffeine) {
      return null;
    }
    return 'prior frozen ${block.type.dbValue} at ${block.startUtcMs} conflicts with useCaffeine=false';
  }

  String? _napOverlayGateError(SolverInput input, ActionBlock block) {
    if (block.type != ActionType.nap || input.profile.useNaps) {
      return null;
    }
    return 'prior frozen NAP at ${block.startUtcMs} conflicts with useNaps=false';
  }

  int _findBoundary(List<_Stage0Slot> slots, int nowUtcMs, int horizonStartMs) {
    for (final s in slots) {
      if (s.startMs >= nowUtcMs) {
        return s.startMs;
      }
    }
    return horizonStartMs + slots.length * _slotMs;
  }

  ({String? mismatchReason, List<ActionType>? actions}) _replayFrozenActions(
    List<_Stage0Slot> slots,
    List<ActionBlock> primaries,
    int count,
  ) {
    final actions = <ActionType>[];
    var p = 0;
    for (var i = 0; i < count; i++) {
      final start = slots[i].startMs;
      while (p < primaries.length && primaries[p].endUtcMs <= start) {
        p++;
      }
      if (p >= primaries.length || primaries[p].startUtcMs > start) {
        return (mismatchReason: 'prior plan gap or missing coverage at $start', actions: null);
      }
      if (primaries[p].contextEnv != slots[i].feas.env) {
        return (mismatchReason: 'prior plan context mismatch at $start', actions: null);
      }
      actions.add(primaries[p].type);
    }
    return (mismatchReason: null, actions: actions);
  }

  double _priorDoseAt(PlanResult prior, int slotStartMs) {
    for (final b in prior.blocks) {
      if (b.type == ActionType.melatonin && b.startUtcMs == slotStartMs) {
        return b.doseMgMax ?? b.doseMgMin ?? 0;
      }
    }
    return 0;
  }

  ({String? mismatchReason, _SolvedBranch? branch}) _solveBranch({
    required SolverInput input,
    required ClinicalGateResult gates,
    required BaselinePhaseEstimate baseline,
    required List<_Stage0Slot> slots,
    required _FrozenData frozen,
    required EngineState initState,
    required double targetDeltaPhi,
    required SolverTargetMode mode,
    required TurnaroundShape? turnaround,
    required bool complianceConfirmed,
    required bool convergeMelatoninDoses,
  }) {
    final budget = sleepBudgetForWindow(
      sleepStartMin: input.profile.sleepStartMin,
      sleepEndMin: input.profile.sleepEndMin,
    );
    final mismatch = _verifyFrozenSleepPolicy(
      input,
      gates,
      slots,
      frozen,
      budget,
      targetDeltaPhi,
      mode,
      turnaround,
    );
    if (mismatch != null) {
      return (mismatchReason: mismatch, branch: null);
    }
    final ctx = _BranchContext(
      input: input,
      gates: gates,
      baseline: baseline,
      slots: slots,
      frozen: frozen,
      budget: budget,
      initState: initState,
      osc: CircadianOscillator(tauXh: baseline.tauCH),
      sigma0: complianceConfirmed ? baseline.sigmaPhi0H : baseline.sigmaPhi0H + 0.5,
      targetAngles: _buildTargetAngles(
        input,
        slots,
        initState.phaseRad,
        targetDeltaPhi,
        mode,
        turnaround,
      ),
      targetDeltaPhi: targetDeltaPhi,
      mode: mode,
      turnaround: turnaround,
      seedDoses: [
        for (var i = 0; i < slots.length; i++)
          if (i < frozen.count) frozen.doses[i] else 0.0,
      ],
      convergeMelatoninDoses: convergeMelatoninDoses,
    );
    final best = _selectBestTrim(ctx);
    final outcome = _finalizeBranch(ctx, best);
    return (mismatchReason: outcome.mismatchReason, branch: outcome.branch);
  }

  _TrimOutcome _selectBestTrim(_BranchContext ctx) {
    _TrimOutcome? best;
    for (final trimSlots in const [0, 2, 4]) {
      final outcome = _evaluateTrim(ctx, trimSlots);
      if (best == null || outcome.objective < best.objective) {
        best = outcome;
      }
    }
    return best!;
  }

  _TrimOutcome _evaluateTrim(_BranchContext ctx, int trimSlots) {
    final actions = _stage1MacroSleep(
      ctx.input,
      ctx.slots,
      ctx.frozen,
      ctx.budget,
      ctx.targetDeltaPhi,
      ctx.mode,
      ctx.turnaround,
      trimSlots,
    );
    final lit = _applyTrimLightPolicy(ctx, actions);
    final smoothed = _smoothProtectedPipeline(
      actions,
      ctx.slots,
      ctx.frozen,
      ctx.budget,
      ctx.input,
      ctx.targetDeltaPhi,
      ctx.mode,
      ctx.turnaround,
      lit.protected,
    );
    final finalPass = ctx.convergeMelatoninDoses
        ? _convergedMelatoninPass(ctx, smoothed, lit.protected)
        : _legacyMelatoninPass(ctx, smoothed, lit.protected);
    return (
      objective: _cartesianObjective(finalPass.states, ctx.targetAngles),
      actions: finalPass.actions,
      doses: finalPass.doses,
      states: finalPass.states,
    );
  }

  ({List<ActionType> actions, List<double> doses, List<EngineState> states})
  _convergedMelatoninPass(_BranchContext ctx, List<ActionType> smoothed, List<bool> protected) {
    final converged = _convergeMelatoninDoses(ctx, smoothed);
    return _finalizeMelatoninGuards(ctx, smoothed, converged.doses, converged.states, protected);
  }

  ({List<ActionType> actions, List<double> doses, List<EngineState> states}) _legacyMelatoninPass(
    _BranchContext ctx,
    List<ActionType> smoothed,
    List<bool> protected,
  ) {
    final fwdPreMel = _simulateBranch(ctx, smoothed, ctx.seedDoses);
    final doses = _computeMelatoninDoses(
      ctx.gates,
      ctx.slots,
      ctx.frozen,
      smoothed,
      fwdPreMel.states,
      ctx.targetAngles,
      ctx.targetDeltaPhi,
    );
    final fwd = _simulateBranch(ctx, smoothed, doses);
    return _finalizeMelatoninGuards(ctx, smoothed, doses, fwd.states, protected);
  }

  ({List<ActionType> actions, List<bool> protected}) _applyTrimLightPolicy(
    _BranchContext ctx,
    List<ActionType> actions,
  ) {
    final fwd1 = _simulateBranch(ctx, actions, ctx.seedDoses);
    var protected = _applyAdjointLightPolicy(
      ctx.gates,
      ctx.slots,
      ctx.frozen,
      actions,
      fwd1.states,
      ctx.initState,
      ctx.targetAngles,
      ctx.sigma0,
    );
    final fwd2 = _simulateBranch(ctx, actions, ctx.seedDoses);
    protected = _applyAdjointLightPolicy(
      ctx.gates,
      ctx.slots,
      ctx.frozen,
      actions,
      fwd2.states,
      ctx.initState,
      ctx.targetAngles,
      ctx.sigma0,
    );
    _enforceHysteresis(actions, ctx.slots, ctx.frozen, protected, _hysteresisMinSlots);
    _extendSeekLightForAge(
      actions,
      ctx.slots,
      ctx.frozen,
      protected,
      ctx.gates,
      fwd2.states,
      ctx.initState,
      ctx.sigma0,
    );
    return (actions: actions, protected: protected);
  }

  ({List<ActionType> actions, List<double> doses, List<EngineState> states})
  _finalizeMelatoninGuards(
    _BranchContext ctx,
    List<ActionType> smoothed,
    List<double> doses,
    List<EngineState> statesBeforeGuards,
    List<bool> protected,
  ) {
    return _stabilizeTrimGuards(
      ctx,
      List<ActionType>.of(smoothed),
      doses,
      statesBeforeGuards,
      protected,
    );
  }

  ({List<ActionType> actions, List<double> doses, List<EngineState> states}) _stabilizeTrimGuards(
    _BranchContext ctx,
    List<ActionType> actions,
    List<double> doses,
    List<EngineState> states,
    List<bool> protected,
  ) {
    if (ctx.gates.allowPhaseAdvanceLight) {
      return _singleTrimGuardPass(ctx, actions, doses, states, protected);
    }
    var currentActions = actions;
    var currentDoses = doses;
    var currentStates = states;
    for (var round = 0; round <= ctx.slots.length; round++) {
      final before = List<ActionType>.of(currentActions);
      final guarded = _enforceGuardsUntilStable(
        ctx,
        currentActions,
        currentDoses,
        protected,
        states: currentStates,
      );
      currentActions = guarded.actions;
      currentStates = guarded.states;
      if (_sameActions(before, currentActions) && round > 0) {
        return (actions: currentActions, doses: currentDoses, states: currentStates);
      }
      final smoothed = _smoothProtectedPipeline(
        currentActions,
        ctx.slots,
        ctx.frozen,
        ctx.budget,
        ctx.input,
        ctx.targetDeltaPhi,
        ctx.mode,
        ctx.turnaround,
        protected,
      );
      if (_sameActions(before, smoothed)) {
        return (actions: currentActions, doses: currentDoses, states: currentStates);
      }
      currentActions = smoothed;
      final refreshed = _refreshGuardedStates(ctx, currentActions, currentDoses, currentStates);
      currentDoses = refreshed.doses;
      currentStates = refreshed.states;
    }
    return (actions: currentActions, doses: currentDoses, states: currentStates);
  }

  ({List<ActionType> actions, List<double> doses, List<EngineState> states}) _singleTrimGuardPass(
    _BranchContext ctx,
    List<ActionType> actions,
    List<double> doses,
    List<EngineState> states,
    List<bool> protected,
  ) {
    final currentActions = actions;
    final changed = _enforcePostDoseGuards(
      ctx.gates,
      ctx.slots,
      ctx.frozen,
      currentActions,
      states,
      ctx.initState,
      ctx.sigma0,
      protected,
    );
    if (!changed) return (actions: currentActions, doses: doses, states: states);
    final smoothed = _smoothProtectedPipeline(
      currentActions,
      ctx.slots,
      ctx.frozen,
      ctx.budget,
      ctx.input,
      ctx.targetDeltaPhi,
      ctx.mode,
      ctx.turnaround,
      protected,
    );
    final refreshed = _refreshGuardedStates(ctx, smoothed, doses, states);
    return (actions: smoothed, doses: refreshed.doses, states: refreshed.states);
  }

  ({List<ActionType> actions, List<EngineState> states}) _enforceGuardsUntilStable(
    _BranchContext ctx,
    List<ActionType> actions,
    List<double> doses,
    List<bool> protected, {
    required List<EngineState> states,
  }) {
    final currentActions = actions;
    var currentStates = states;
    for (var iter = 0; iter <= ctx.slots.length; iter++) {
      final changed = _enforcePostDoseGuards(
        ctx.gates,
        ctx.slots,
        ctx.frozen,
        currentActions,
        currentStates,
        ctx.initState,
        ctx.sigma0,
        protected,
      );
      if (!changed) return (actions: currentActions, states: currentStates);
      currentStates = _simulateBranch(ctx, currentActions, doses).states;
    }
    return (actions: currentActions, states: currentStates);
  }

  ({List<double> doses, List<EngineState> states}) _refreshGuardedStates(
    _BranchContext ctx,
    List<ActionType> actions,
    List<double> doses,
    List<EngineState> states,
  ) {
    if (!ctx.convergeMelatoninDoses) {
      return (doses: doses, states: _simulateBranch(ctx, actions, doses).states);
    }
    final reconverged = _convergeMelatoninDoses(ctx, actions, initialDoses: doses);
    return (doses: reconverged.doses, states: reconverged.states);
  }

  static bool _sameActions(List<ActionType> a, List<ActionType> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  ({List<ActionType> actions, List<double> doses, List<EngineState> states}) _stabilizeFinalGuards(
    _BranchContext ctx,
    List<ActionType> actions,
    List<double> doses,
    List<EngineState> states,
  ) {
    var currentActions = actions;
    var currentDoses = doses;
    var currentStates = states;
    final protected = List<bool>.generate(
      ctx.slots.length,
      (i) => currentActions[i] == ActionType.nap,
    );
    for (var round = 0; round <= ctx.slots.length; round++) {
      final before = List<ActionType>.of(currentActions);
      final guarded = _enforceGuardsUntilStable(
        ctx,
        currentActions,
        currentDoses,
        protected,
        states: currentStates,
      );
      currentActions = guarded.actions;
      currentStates = guarded.states;
      if (_sameActions(before, currentActions) && round > 0) {
        return (actions: currentActions, doses: currentDoses, states: currentStates);
      }
      final smoothed = _smoothProtectedPipeline(
        currentActions,
        ctx.slots,
        ctx.frozen,
        ctx.budget,
        ctx.input,
        ctx.targetDeltaPhi,
        ctx.mode,
        ctx.turnaround,
        protected,
      );
      if (_sameActions(before, smoothed)) {
        return (actions: currentActions, doses: currentDoses, states: currentStates);
      }
      currentActions = smoothed;
      final refreshed = _refreshGuardedStates(ctx, currentActions, currentDoses, currentStates);
      final stripped = _dosesWithoutSleep(refreshed.doses, currentActions);
      final strippedChanged = !_sameDoses(stripped, refreshed.doses);
      currentDoses = stripped;
      currentStates = strippedChanged
          ? _simulateBranch(ctx, currentActions, currentDoses).states
          : refreshed.states;
    }
    return (actions: currentActions, doses: currentDoses, states: currentStates);
  }

  /// Iterates dose placement against the state trajectory that already
  /// includes earlier non-frozen doses. Earlier doses shift the oscillator,
  /// so a single pass against the pre-dose trajectory can place later doses
  /// outside the DLMO-3.5 h window enforced by the validator.
  ({List<double> doses, List<EngineState> states}) _convergeMelatoninDoses(
    _BranchContext ctx,
    List<ActionType> actions, {
    List<double>? initialDoses,
  }) {
    var doses =
        initialDoses ??
        _computeMelatoninDoses(
          ctx.gates,
          ctx.slots,
          ctx.frozen,
          actions,
          _simulateBranch(ctx, actions, ctx.seedDoses).states,
          ctx.targetAngles,
          ctx.targetDeltaPhi,
        );
    var states = _simulateBranch(ctx, actions, doses).states;
    for (var iter = 0; iter < 8; iter++) {
      final next = _computeMelatoninDoses(
        ctx.gates,
        ctx.slots,
        ctx.frozen,
        actions,
        states,
        ctx.targetAngles,
        ctx.targetDeltaPhi,
      );
      if (_sameDoses(next, doses)) {
        return (doses: doses, states: states);
      }
      doses = next;
      states = _simulateBranch(ctx, actions, doses).states;
    }
    return (doses: doses, states: states);
  }

  static bool _sameDoses(List<double> a, List<double> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  ({List<EngineState> states}) _simulateBranch(
    _BranchContext ctx,
    List<ActionType> actions,
    List<double> doses, {
    List<double>? caffeineDoses,
  }) {
    return _forwardSimulate(
      ctx.osc,
      ctx.gates,
      ctx.baseline,
      ctx.slots,
      actions,
      doses,
      ctx.initState,
      ctx.sigma0,
      caffeineDoses: caffeineDoses ?? ctx.frozen.caffeineDoses,
      metabolism: ctx.input.profile.caffeineMetabolism,
      bodyWeightKg: ctx.input.profile.bodyWeightKg,
    );
  }

  ({String? mismatchReason, _SolvedBranch? branch}) _finalizeBranch(
    _BranchContext ctx,
    _TrimOutcome best,
  ) {
    var finalActions = _maybeInsertNaps(
      ctx.input,
      ctx.slots,
      ctx.frozen,
      best.actions,
      best.states,
      ctx.initState,
      ctx.budget,
    );
    var finalDoses = _dosesWithoutSleep(best.doses, finalActions);
    var firstSim = _simulateBranch(ctx, finalActions, finalDoses);
    if (ctx.convergeMelatoninDoses) {
      final reconverged = _convergeMelatoninDoses(ctx, finalActions, initialDoses: best.doses);
      finalDoses = _dosesWithoutSleep(reconverged.doses, finalActions);
      firstSim = _simulateBranch(ctx, finalActions, finalDoses);
    }
    final stable = _stabilizeFinalGuards(ctx, finalActions, finalDoses, firstSim.states);
    finalActions = stable.actions;
    finalDoses = stable.doses;
    firstSim = (states: stable.states);
    if (_hasAmplitudeAbort(firstSim.states)) {
      return (mismatchReason: _amplitudeAbortReason, branch: null);
    }
    final caffeine = _applyFinalCaffeine(ctx, finalActions, finalDoses, firstSim.states);
    if (caffeine.mismatchReason != null) {
      return (mismatchReason: caffeine.mismatchReason, branch: null);
    }
    final melErr = _frozenMelatoninSleepMismatch(ctx.slots, ctx.frozen, finalActions);
    if (melErr != null) {
      return (mismatchReason: melErr, branch: null);
    }
    final blocks = _assembleBlocks(
      ctx.input,
      ctx.gates,
      ctx.slots,
      ctx.frozen,
      finalActions,
      finalDoses,
      caffeine.states,
      ctx.targetAngles,
      ctx.targetDeltaPhi,
      ctx.mode,
      ctx.turnaround,
      caffeine.blocks,
    );
    return (
      mismatchReason: null,
      branch: _SolvedBranch(
        objective: best.objective,
        plan: PlanResult(
          blocks: blocks,
          checkpoints: _buildCheckpoints(ctx.slots, caffeine.states),
          strategy: _strategyFor(ctx.mode, ctx.targetDeltaPhi),
          solvedDeltaPhiRad: ctx.targetDeltaPhi,
          clinicalWarnings: ctx.gates.warnings,
          requestedHorizonStartUtcMs: requestedHorizonStartMs(ctx.input),
        ),
      ),
    );
  }

  List<double> _dosesWithoutSleep(List<double> doses, List<ActionType> actions) {
    final result = List<double>.of(doses);
    for (var i = 0; i < result.length; i++) {
      if (actions[i] == ActionType.sleep || actions[i] == ActionType.nap) {
        result[i] = 0;
      }
    }
    return result;
  }

  ({List<EngineState> states, List<ActionBlock> blocks, String? mismatchReason})
  _applyFinalCaffeine(
    _BranchContext ctx,
    List<ActionType> actions,
    List<double> doses,
    List<EngineState> states,
  ) {
    if (!ctx.input.profile.useCaffeine) {
      return (states: states, blocks: const [], mismatchReason: null);
    }
    final cores = PostPass.coreSleepWindows(
      actions: actions,
      slotStartsMs: [for (final s in ctx.slots) s.startMs],
    );
    final cutoffs = _buildCaffeineCutoffs(
      ctx.input,
      ctx.slots,
      cores,
      ctx.frozen.boundaryMs,
      ctx.targetDeltaPhi,
      ctx.mode,
      ctx.turnaround,
    );
    final scheduled = _scheduleCaffeine(
      ctx.input,
      ctx.gates,
      ctx.slots,
      actions,
      states,
      cores,
      cutoffs.cutoffs,
      ctx.frozen.boundaryMs,
    );
    final blocks = [...cutoffs.blocks, ...scheduled.blocks];
    if (!scheduled.doses.any((dose) => dose > 0)) {
      return (states: states, blocks: blocks, mismatchReason: null);
    }
    final combinedDoses = List<double>.filled(ctx.slots.length, 0);
    for (var i = 0; i < ctx.frozen.caffeineDoses.length && i < combinedDoses.length; i++) {
      combinedDoses[i] = ctx.frozen.caffeineDoses[i];
    }
    for (var i = 0; i < scheduled.doses.length && i < combinedDoses.length; i++) {
      if (scheduled.doses[i] > 0) {
        combinedDoses[i] = scheduled.doses[i];
      }
    }
    final sim = _simulateBranch(ctx, actions, doses, caffeineDoses: combinedDoses);
    if (_hasAmplitudeAbort(sim.states)) {
      return (states: states, blocks: blocks, mismatchReason: _amplitudeAbortReason);
    }
    return (states: sim.states, blocks: blocks, mismatchReason: null);
  }

  Strategy _strategyFor(SolverTargetMode mode, double targetDeltaPhi) =>
      mode == SolverTargetMode.homeAnchor
      ? Strategy.quickTurnaroundAnchor
      : shiftStrategyForDeltaPhi(targetDeltaPhi);

  List<ActionType> _smoothProtectedPipeline(
    List<ActionType> actions,
    List<_Stage0Slot> slots,
    _FrozenData frozen,
    SleepBudget budget,
    SolverInput input,
    double targetDeltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
    List<bool> protected,
  ) {
    final protectedSet = <int>{
      for (var i = 0; i < protected.length; i++)
        if (protected[i]) i,
    };
    final smoothed = _smoothWithPostPass(
      actions,
      slots,
      frozen,
      budget,
      input,
      targetDeltaPhi,
      mode,
      turnaround,
      protectedSet,
    );
    _growShortProtectedAvoidLight(smoothed, frozen.count, protected, _hysteresisMinSlots);
    final postGrowProtected = <int>{
      for (var i = 0; i < protected.length; i++)
        if (protected[i]) i,
    };
    return _smoothWithPostPass(
      smoothed,
      slots,
      frozen,
      budget,
      input,
      targetDeltaPhi,
      mode,
      turnaround,
      postGrowProtected,
    );
  }

  String? _frozenMelatoninSleepMismatch(
    List<_Stage0Slot> slots,
    _FrozenData frozen,
    List<ActionType> actions,
  ) {
    if (frozen.count == 0) {
      return null;
    }
    final cores = PostPass.coreSleepWindows(
      actions: actions,
      slotStartsMs: [for (final s in slots) s.startMs],
    );
    for (var i = 0; i < frozen.count; i++) {
      if (frozen.doses[i] <= 0.5) {
        continue;
      }
      final nextCore = _nextCoreMs(cores, slots[i].startMs);
      if (nextCore != null && nextCore - slots[i].startMs > 2 * _hourMs) {
        return 'frozen high-dose melatonin at ${slots[i].startMs} >2h before core SLEEP';
      }
    }
    return null;
  }

  String? _verifyFrozenSleepPolicy(
    SolverInput input,
    ClinicalGateResult gates,
    List<_Stage0Slot> slots,
    _FrozenData frozen,
    SleepBudget budget,
    double targetDeltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
  ) {
    final tracker = _RollingSleepTracker();
    for (var i = 0; i < frozen.count; i++) {
      final act = frozen.actions[i];
      final slotErr = _frozenSlotViolation(
        act,
        input,
        gates,
        slots[i],
        budget,
        targetDeltaPhi,
        mode,
        turnaround,
      );
      if (slotErr != null) {
        return slotErr;
      }
      tracker.record(act);
      if (tracker.exceeds(budget)) {
        return 'frozen sleep exceeds sleep budget caps';
      }
    }
    return null;
  }

  String? _frozenSlotViolation(
    ActionType act,
    SolverInput input,
    ClinicalGateResult gates,
    _Stage0Slot slot,
    SleepBudget budget,
    double targetDeltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
  ) {
    if (act == ActionType.nap && !input.profile.useNaps) {
      return 'frozen NAP conflicts with useNaps=false at ${slot.startMs}';
    }
    if (act == ActionType.seekLight && !gates.photicEntrainmentEnabled) {
      return 'frozen SEEK_LIGHT conflicts with lightPerception=false at ${slot.startMs}';
    }
    if (act == ActionType.seekLight && !gates.allowPhaseAdvanceLight) {
      return 'frozen SEEK_LIGHT conflicts with bipolar phase-advance restriction at ${slot.startMs}';
    }
    if (act == ActionType.sleep &&
        !_frozenSleepSlotOk(input, slot, budget, targetDeltaPhi, mode, turnaround)) {
      return 'frozen SLEEP violates sleep policy at ${slot.startMs}';
    }
    if (act == ActionType.nap && (ContextMask.sleepForbidden(slot.feas.env) || slot.anchorWake)) {
      return 'frozen NAP violates sleep policy at ${slot.startMs}';
    }
    return null;
  }

  bool _frozenSleepSlotOk(
    SolverInput input,
    _Stage0Slot slot,
    SleepBudget budget,
    double targetDeltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
  ) {
    if (ContextMask.sleepForbidden(slot.feas.env) || slot.anchorWake) {
      return false;
    }
    if (slot.feas.env == ContextEnv.inFlight) {
      return true;
    }
    final deltaH =
        _targetDeltaAtMs(input, slot.startMs, targetDeltaPhi, mode, turnaround) * 12.0 / math.pi;
    return _slotInOpportunity(input, slot.startMs, budget, deltaH);
  }

  List<ActionType> _stage1MacroSleep(
    SolverInput input,
    List<_Stage0Slot> slots,
    _FrozenData frozen,
    SleepBudget budget,
    double targetDeltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
    int trimSlots,
  ) {
    final actions = List<ActionType>.filled(slots.length, ActionType.neutral)
      ..setRange(0, frozen.count, frozen.actions);
    final tracker = _RollingSleepTracker();
    for (var i = 0; i < frozen.count; i++) {
      tracker.record(frozen.actions[i]);
    }
    final maxRun = math.max(12, budget.targetSleepMin ~/ 15 - trimSlots);
    var skipRestOfOpp = false;
    for (var i = frozen.count; i < slots.length; i++) {
      final wantSleep = _wantStage1Sleep(input, slots[i], budget, targetDeltaPhi, mode, turnaround);
      if (!wantSleep) {
        skipRestOfOpp = false;
      }
      final take =
          wantSleep &&
          !skipRestOfOpp &&
          tracker.canTakeSleep(maxRun, budget.maxRolling24hSleepSlots);
      if (wantSleep && !take && tracker.run > 0) {
        skipRestOfOpp = true;
      }
      final act = take ? ActionType.sleep : ActionType.neutral;
      actions[i] = act;
      tracker.record(act);
    }
    return actions;
  }

  bool _wantStage1Sleep(
    SolverInput input,
    _Stage0Slot slot,
    SleepBudget budget,
    double targetDeltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
  ) {
    final deltaH =
        _targetDeltaAtMs(input, slot.startMs, targetDeltaPhi, mode, turnaround) * 12.0 / math.pi;
    final inOpp = _slotInOpportunity(input, slot.startMs, budget, deltaH);
    return inOpp && !ContextMask.sleepForbidden(slot.feas.env) && !slot.anchorWake;
  }

  bool _slotInOpportunity(SolverInput input, int startMs, SleepBudget budget, double deltaH) {
    return isInSleepOpportunity(
      slotMidMs: startMs + _slotMs ~/ 2,
      homeOffsetMin: input.legs.first.depTzOffsetMin,
      sleepStartMin: input.profile.sleepStartMin,
      targetSleepMin: budget.targetSleepMin,
      targetDeltaH: deltaH,
    );
  }

  List<ActionType> _smoothWithPostPass(
    List<ActionType> actions,
    List<_Stage0Slot> slots,
    _FrozenData frozen,
    SleepBudget budget,
    SolverInput input,
    double targetDeltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
    Set<int> protectedSlots,
  ) {
    final contexts = [for (final s in slots) s.feas.env];
    final sleepBlocked = <int>{
      for (var i = 0; i < slots.length; i++)
        if (slots[i].anchorWake) i,
    };
    final inOppList = <bool>[];
    final sleepAllowed = <bool>[];
    for (final s in slots) {
      final deltaH =
          _targetDeltaAtMs(input, s.startMs, targetDeltaPhi, mode, turnaround) * 12.0 / math.pi;
      final inOpp = _slotInOpportunity(input, s.startMs, budget, deltaH);
      inOppList.add(inOpp);
      sleepAllowed.add(
        !ContextMask.sleepForbidden(s.feas.env) &&
            !s.anchorWake &&
            (inOpp || s.feas.env == ContextEnv.inFlight),
      );
    }
    return PostPass.smoothPrimary(
      actions: actions,
      contexts: contexts,
      sleepAllowed: sleepAllowed,
      inSleepOpportunity: inOppList,
      sleepBudget: budget,
      lockedPrefixSlots: frozen.count,
      sleepBlockedSlots: sleepBlocked,
      protectedSlots: protectedSlots,
    );
  }

  List<ActionType> _maybeInsertNaps(
    SolverInput input,
    List<_Stage0Slot> slots,
    _FrozenData frozen,
    List<ActionType> actions,
    List<EngineState> states,
    EngineState initState,
    SleepBudget budget,
  ) {
    if (!input.profile.useNaps) {
      return actions;
    }
    final contexts = [for (final s in slots) s.feas.env];
    // states[i] is the state AFTER slot i; nap eligibility needs slot-start S.
    final sAtStart = [initState.s, for (var i = 0; i + 1 < states.length; i++) states[i].s];
    final sleepBlocked = <int>{
      for (var i = 0; i < slots.length; i++)
        if (slots[i].anchorWake) i,
    };
    return PostPass.insertNaps(
      actions: actions,
      contexts: contexts,
      slotStartsMs: [for (final s in slots) s.startMs],
      sleepPressureAtSlotStart: sAtStart,
      sleepAllowed: List.filled(slots.length, false),
      inSleepOpportunity: List.filled(slots.length, false),
      sleepBudget: budget,
      lockedPrefixSlots: frozen.count,
      sleepBlockedSlots: sleepBlocked,
    );
  }

  ({List<EngineState> states}) _forwardSimulate(
    CircadianOscillator osc,
    ClinicalGateResult gates,
    BaselinePhaseEstimate baseline,
    List<_Stage0Slot> slots,
    List<ActionType> actions,
    List<double> doses,
    EngineState initState,
    double sigma0, {
    List<double> caffeineDoses = const [],
    CaffeineMetabolism metabolism = CaffeineMetabolism.normal,
    double bodyWeightKg = 70,
  }) {
    final states = <EngineState>[];
    var cur = initState;
    var wasLongSleep = false;
    var sleepRun = 0;
    final originMs = slots.first.startMs;
    final caffeineEvents = <CaffeineDose>[
      for (var i = 0; i < caffeineDoses.length && i < slots.length; i++)
        if (caffeineDoses[i] > 0)
          CaffeineDose(atH: (slots[i].startMs - originMs) / _hourMs, mg: caffeineDoses[i]),
    ];
    for (var i = 0; i < slots.length; i++) {
      final act = actions[i];
      final asleep = act == ActionType.sleep || act == ActionType.nap;
      sleepRun = asleep ? sleepRun + 1 : 0;
      final justWokeLong = !asleep && wasLongSleep;
      final effLux = _effectiveLuxFor(act, slots[i], gates, baseline, asleep);
      final t0H = (slots[i].startMs - originMs) / _hourMs;
      cur = cur.copyWith(
        caffeineMgL: caffeineEvents.isEmpty
            ? 0
            : SleepCaffeine.concentrationAt(
                doses: caffeineEvents,
                atH: t0H,
                metabolism: metabolism,
                bodyWeightKg: bodyWeightKg,
              ),
      );
      cur = _advanceSlotPhysics(
        osc,
        cur,
        effLux,
        doses[i],
        asleep,
        justWokeLong,
        caffeineEvents: caffeineEvents,
        t0H: t0H,
        metabolism: metabolism,
        bodyWeightKg: bodyWeightKg,
      );
      final daysElapsed = (slots[i].startMs - originMs) / _dayMs;
      cur = cur.copyWith(
        phaseSigmaH: math.sqrt(sigma0 * sigma0 + _sigmaDiffusionH2PerDay * daysElapsed),
      );
      wasLongSleep = sleepRun >= 2;
      states.add(cur);
    }
    return (states: states);
  }

  EngineState _advanceSlotPhysics(
    CircadianOscillator osc,
    EngineState start,
    double effLux,
    double doseMg,
    bool asleep,
    bool justWokeLong, {
    List<CaffeineDose> caffeineEvents = const [],
    double t0H = 0,
    CaffeineMetabolism metabolism = CaffeineMetabolism.normal,
    double bodyWeightKg = 70,
  }) {
    var cur = start;
    for (var s = 0; s < _subStepsPerSlot; s++) {
      final drive = CircadianOscillator.lightDrive(cur, effLux);
      final withMel = _melatonin.step(
        cur,
        dtH: _subStepH,
        lightDrive: drive,
        oralDoseMg: s == 0 ? doseMg : 0,
      );
      cur = osc.step(
        withMel,
        effLux,
        _subStepH,
        _melatonin.effect(withMel.melatoninH2),
        asleep: asleep,
      );
      cur = cur.copyWith(
        s: SleepCaffeine.advanceSModulated(
          cur.s,
          asleep,
          _subStepH,
          oscX: cur.x,
          caffeineMgL: cur.caffeineMgL,
        ),
        sleepInertiaW: SleepCaffeine.advanceSleepInertia(
          cur.sleepInertiaW,
          asleep: asleep,
          justWokeFromLongSleep: justWokeLong && s == 0,
          dtH: _subStepH,
        ),
      );
      final tH = t0H + (s + 1) * _subStepH;
      cur = cur.copyWith(
        caffeineMgL: caffeineEvents.isEmpty
            ? 0
            : SleepCaffeine.concentrationAt(
                doses: caffeineEvents,
                atH: tH,
                metabolism: metabolism,
                bodyWeightKg: bodyWeightKg,
              ),
      );
    }
    return cur;
  }

  double _effectiveLuxFor(
    ActionType act,
    _Stage0Slot slot,
    ClinicalGateResult gates,
    BaselinePhaseEstimate baseline,
    bool asleep,
  ) {
    if (!gates.photicEntrainmentEnabled) {
      return 0;
    }
    return CircadianOscillator.effectiveMelanopicLux(
      ambientLux: _ambientLuxFor(act, slot, gates),
      asleep: asleep,
      hasBlackoutMask: asleep,
      etaAge: baseline.etaAge,
      etaLens: act == ActionType.avoidLight ? 0.12 : 1.0,
      kappaSpec: slot.feas.kappaSpec,
    );
  }

  bool _slotInDeadbandOrAbort(
    EngineState startSt,
    EngineState endSt,
    double daysElapsed,
    double sigma0,
  ) {
    final sigma = math.sqrt(sigma0 * sigma0 + _sigmaDiffusionH2PerDay * daysElapsed);
    final deadbandH = math.max(1.5, 1.96 * sigma);
    return _circDistH(startSt.phaseRad, math.pi) < deadbandH ||
        _circDistH(endSt.phaseRad, math.pi) < deadbandH ||
        startSt.r < _rMinAbort ||
        endSt.r < _rMinAbort;
  }

  bool _inAdvanceZone(EngineState st) {
    final hUntilCbt = ((st.phaseRad - math.pi) % (2 * math.pi)) * 24.0 / (2 * math.pi);
    return hUntilCbt >= 18.0;
  }

  bool _enforcePostDoseGuards(
    ClinicalGateResult gates,
    List<_Stage0Slot> slots,
    _FrozenData frozen,
    List<ActionType> actions,
    List<EngineState> states,
    EngineState initState,
    double sigma0,
    List<bool> protected,
  ) {
    if (!gates.photicEntrainmentEnabled) {
      return false;
    }
    var changed = false;
    for (var i = frozen.count; i < slots.length; i++) {
      if (actions[i] != ActionType.seekLight) {
        continue;
      }
      final startSt = i == 0 ? initState : states[i - 1];
      final endSt = states[i];
      final daysElapsed = (slots[i].startMs - slots.first.startMs) / _dayMs;
      final badDeadband = _slotInDeadbandOrAbort(startSt, endSt, daysElapsed, sigma0);
      final badBipolar =
          !gates.allowPhaseAdvanceLight && (_inAdvanceZone(startSt) || _inAdvanceZone(endSt));
      if (badDeadband || badBipolar) {
        actions[i] = ActionType.avoidLight;
        protected[i] = true;
        changed = true;
      }
    }
    return changed;
  }

  List<bool> _applyAdjointLightPolicy(
    ClinicalGateResult gates,
    List<_Stage0Slot> slots,
    _FrozenData frozen,
    List<ActionType> actions,
    List<EngineState> states,
    EngineState initState,
    List<double> targetAngles,
    double sigma0,
  ) {
    final protected = List<bool>.filled(slots.length, false);
    if (!gates.photicEntrainmentEnabled) {
      return protected;
    }
    var lamX = 0.0;
    var lamXc = 0.0;
    for (var i = slots.length - 1; i >= frozen.count; i--) {
      final st = states[i];
      lamX = 0.85 * lamX + 0.5 * (st.x - math.cos(targetAngles[i]));
      lamXc = 0.85 * lamXc + 0.5 * (st.xc - math.sin(targetAngles[i]));
      if (actions[i] == ActionType.sleep || actions[i] == ActionType.nap) {
        continue;
      }
      final startSt = i == 0 ? initState : states[i - 1];
      final daysElapsed = (slots[i].startMs - slots.first.startMs) / _dayMs;
      _applyAdjointLightSlot(
        i,
        st,
        startSt,
        daysElapsed,
        lamX,
        lamXc,
        gates,
        slots,
        actions,
        protected,
        targetAngles,
        sigma0,
      );
    }
    return protected;
  }

  void _applyAdjointLightSlot(
    int i,
    EngineState st,
    EngineState startSt,
    double daysElapsed,
    double lamX,
    double lamXc,
    ClinicalGateResult gates,
    List<_Stage0Slot> slots,
    List<ActionType> actions,
    List<bool> protected,
    List<double> targetAngles,
    double sigma0,
  ) {
    if (_slotInDeadbandOrAbort(startSt, st, daysElapsed, sigma0)) {
      actions[i] = ActionType.avoidLight;
      protected[i] = true;
      return;
    }
    final inAdvance = _inAdvanceZone(startSt) || _inAdvanceZone(st);
    if (_circDistH(st.phaseRad, targetAngles[i]) < 0.75) {
      actions[i] = ActionType.neutral;
      return;
    }
    final sens = (1.0 - st.n) * (1.0 - 0.4 * st.x) * (1.0 - 0.4 * st.xc);
    final switching = sens * (lamX + lamXc * (0.33 * st.xc - 0.55 * st.x));
    actions[i] = _chooseLightAction(
      switching,
      slots[i].feas,
      gates.allowPhaseAdvanceLight || !inAdvance,
    );
    if (!gates.allowPhaseAdvanceLight && inAdvance && actions[i] == ActionType.avoidLight) {
      protected[i] = true;
    }
  }

  ActionType _chooseLightAction(double switching, SlotFeasibility feas, bool allowSeek) {
    if (switching < -0.05 && feas.canBrightLight && allowSeek) {
      return ActionType.seekLight;
    }
    if (switching > 0.05) {
      return ActionType.avoidLight;
    }
    return ActionType.neutral;
  }

  /// Age >= 60 guidance: extend SEEK_LIGHT runs by [ClinicalGateResult.photicDurationMultiplier]
  /// (1.35x) into adjacent unblocked neutral bright-light slots.
  void _extendSeekLightForAge(
    List<ActionType> actions,
    List<_Stage0Slot> slots,
    _FrozenData frozen,
    List<bool> protected,
    ClinicalGateResult gates,
    List<EngineState> states,
    EngineState initState,
    double sigma0,
  ) {
    final mult = gates.photicDurationMultiplier;
    if (mult <= 1.0 || !gates.allowPhaseAdvanceLight) {
      return;
    }
    var i = frozen.count;
    while (i < actions.length) {
      if (actions[i] != ActionType.seekLight) {
        i++;
        continue;
      }
      final end = _seekRunEnd(actions, i);
      final extra = ((end - i) * (mult - 1.0)).ceil();
      final grown = _growSeekRun(
        actions,
        slots,
        frozen.count,
        protected,
        states,
        initState,
        sigma0,
        start: i,
        end: end,
        extra: extra,
      );
      i = grown.end;
    }
  }

  int _seekRunEnd(List<ActionType> actions, int start) {
    var end = start + 1;
    while (end < actions.length && actions[end] == ActionType.seekLight) {
      end++;
    }
    return end;
  }

  ({int start, int end}) _growSeekRun(
    List<ActionType> actions,
    List<_Stage0Slot> slots,
    int frozenCount,
    List<bool> protected,
    List<EngineState> states,
    EngineState initState,
    double sigma0, {
    required int start,
    required int end,
    required int extra,
  }) {
    var s = start;
    var e = end;
    var remaining = extra;
    while (remaining > 0) {
      if (_canExtendSeekRight(actions, slots, protected, states, initState, sigma0, e)) {
        actions[e] = ActionType.seekLight;
        protected[e] = true;
        e++;
        remaining--;
      } else if (_canExtendSeekLeft(
        actions,
        slots,
        frozenCount,
        protected,
        states,
        initState,
        sigma0,
        s,
      )) {
        s--;
        actions[s] = ActionType.seekLight;
        protected[s] = true;
        remaining--;
      } else {
        break;
      }
    }
    return (start: s, end: e);
  }

  bool _canExtendSeekRight(
    List<ActionType> actions,
    List<_Stage0Slot> slots,
    List<bool> protected,
    List<EngineState> states,
    EngineState initState,
    double sigma0,
    int index,
  ) =>
      index < actions.length &&
      actions[index] == ActionType.neutral &&
      slots[index].feas.canBrightLight &&
      !protected[index] &&
      _ageExtensionSlotSafe(index, states, initState, sigma0, slots);

  bool _canExtendSeekLeft(
    List<ActionType> actions,
    List<_Stage0Slot> slots,
    int frozenCount,
    List<bool> protected,
    List<EngineState> states,
    EngineState initState,
    double sigma0,
    int index,
  ) =>
      index - 1 >= frozenCount &&
      actions[index - 1] == ActionType.neutral &&
      slots[index - 1].feas.canBrightLight &&
      !protected[index - 1] &&
      _ageExtensionSlotSafe(index - 1, states, initState, sigma0, slots);

  bool _ageExtensionSlotSafe(
    int index,
    List<EngineState> states,
    EngineState initState,
    double sigma0,
    List<_Stage0Slot> slots,
  ) {
    final startSt = index == 0 ? initState : states[index - 1];
    final endSt = states[index];
    final daysElapsed = (slots[index].startMs - slots.first.startMs) / _dayMs;
    return !_slotInDeadbandOrAbort(startSt, endSt, daysElapsed, sigma0);
  }

  void _enforceHysteresis(
    List<ActionType> actions,
    List<_Stage0Slot> slots,
    _FrozenData frozen,
    List<bool> protected,
    int minRun,
  ) {
    _growShortProtectedAvoidLight(actions, frozen.count, protected, minRun);
    var i = frozen.count;
    while (i < actions.length) {
      var j = i + 1;
      while (j < actions.length && actions[j] == actions[i]) {
        j++;
      }
      if (j - i < minRun) {
        _replaceShortRun(actions, i, j, frozen.count, protected);
      }
      i = j;
    }
  }

  void _growShortProtectedAvoidLight(
    List<ActionType> actions,
    int frozenCount,
    List<bool> protected,
    int minRun,
  ) {
    var i = frozenCount;
    while (i < actions.length) {
      var j = i + 1;
      while (j < actions.length && actions[j] == actions[i]) {
        j++;
      }
      if (actions[i] == ActionType.avoidLight && j - i < minRun && _anyProtected(protected, i, j)) {
        i = _expandProtectedRun(actions, frozenCount, protected, minRun, i, j);
      } else {
        i = j;
      }
    }
  }

  int _expandProtectedRun(
    List<ActionType> actions,
    int frozenCount,
    List<bool> protected,
    int minRun,
    int start,
    int end,
  ) {
    var s = start;
    var e = end;
    while (e - s < minRun) {
      if (e < actions.length && _isWakeAction(actions[e])) {
        actions[e] = ActionType.avoidLight;
        protected[e] = true;
        e++;
      } else if (s > frozenCount && _isWakeAction(actions[s - 1])) {
        s--;
        actions[s] = ActionType.avoidLight;
        protected[s] = true;
      } else {
        break;
      }
    }
    return e;
  }

  bool _anyProtected(List<bool> protected, int start, int end) {
    for (var k = start; k < end; k++) {
      if (protected[k]) return true;
    }
    return false;
  }

  bool _isWakeAction(ActionType act) => act != ActionType.sleep && act != ActionType.nap;

  void _replaceShortRun(
    List<ActionType> actions,
    int start,
    int end,
    int frozenCount,
    List<bool> protected,
  ) {
    if (actions[start] == ActionType.sleep || actions[start] == ActionType.nap) {
      return;
    }
    for (var k = start; k < end; k++) {
      if (protected[k]) {
        return;
      }
    }
    final replacement = start > frozenCount ? actions[start - 1] : ActionType.neutral;
    if (replacement == ActionType.sleep || replacement == ActionType.nap) {
      return;
    }
    for (var k = start; k < end; k++) {
      actions[k] = replacement;
    }
  }

  double _cartesianObjective(List<EngineState> states, List<double> targetAngles) {
    var total = 0.0;
    for (var i = 0; i < states.length; i++) {
      final st = states[i];
      final dx = st.x - math.cos(targetAngles[i]);
      final dxc = st.xc - math.sin(targetAngles[i]);
      final ampShort = math.max(0, _rSafe - st.r);
      total += (dx * dx + dxc * dxc) + 100 * ampShort * ampShort;
    }
    return total;
  }

  List<double> _computeMelatoninDoses(
    ClinicalGateResult gates,
    List<_Stage0Slot> slots,
    _FrozenData frozen,
    List<ActionType> actions,
    List<EngineState> states,
    List<double> targetAngles,
    double targetDeltaPhi,
  ) {
    final doses = List<double>.filled(slots.length, 0);
    for (var i = 0; i < frozen.count; i++) {
      doses[i] = frozen.doses[i];
    }
    if (!gates.effectiveUseMelatonin) {
      return doses;
    }
    final cores = PostPass.coreSleepWindows(
      actions: actions,
      slotStartsMs: [for (final s in slots) s.startMs],
    );
    int? lastDoseMs;
    for (var i = 0; i < frozen.count; i++) {
      if (doses[i] > 0) {
        lastDoseMs = slots[i].startMs;
      }
    }
    final isAdvanceShift = targetDeltaPhi <= 0;
    for (var i = frozen.count; i < slots.length; i++) {
      final dose = _melatoninDoseAt(
        slots[i],
        states[i],
        targetAngles[i],
        actions[i],
        cores,
        lastDoseMs,
        isAdvanceShift,
      );
      if (dose > 0) {
        doses[i] = dose;
        lastDoseMs = slots[i].startMs;
      }
    }
    return doses;
  }

  double _melatoninDoseAt(
    _Stage0Slot slot,
    EngineState state,
    double targetAngle,
    ActionType action,
    List<CoreSleepWindow> cores,
    int? lastDoseMs,
    bool isAdvanceShift,
  ) {
    if (!slot.feas.canMelatonin) {
      return 0;
    }
    // Doses are only actionable while awake; never place one inside SLEEP/NAP.
    if (action == ActionType.sleep || action == ActionType.nap) {
      return 0;
    }
    if (lastDoseMs != null && slot.startMs - lastDoseMs < _dayMs) {
      return 0;
    }
    final signedErr = _signedAngleDiff(state.phaseRad, targetAngle);
    if (signedErr.abs() < math.pi / 12.0) {
      return 0;
    }
    final nextCore = _nextCoreMs(cores, slot.startMs);
    final untilCoreMs = nextCore == null ? null : nextCore - slot.startMs;
    if (!isAdvanceShift) {
      return _delayMelatoninDose(untilCoreMs);
    }
    return _advanceMelatoninDose(state, untilCoreMs);
  }

  double _delayMelatoninDose(int? untilCoreMs) {
    // Westward/delay: soporific-only at bedtime; no morning or pre-wake dose.
    return untilCoreMs != null && untilCoreMs <= _hourMs ? 3.0 : 0;
  }

  double _advanceMelatoninDose(EngineState state, int? untilCoreMs) {
    if (untilCoreMs != null && untilCoreMs <= _hourMs) {
      // Combined window is 30-60 min pre-bedtime; the 0-30 min gap skips the
      // dose rather than falling through to a conflicting chronobiotic dose.
      return untilCoreMs >= 30 * 60000 ? 3 : 0;
    }
    final hUntilCbt = ((state.phaseRad - math.pi) % (2 * math.pi)) * 24 / (2 * math.pi);
    // Chronobiotic mode: 0.5 mg IR at DLMO - 3.5 h (DLMO ~7 h before CBTmin).
    const targetH = 10.5;
    if (_circDistH(hUntilCbt * math.pi / 12.0, targetH * math.pi / 12.0) > 0.25) {
      return 0;
    }
    return 0.5;
  }

  double _signedAngleDiff(double a, double b) {
    var d = (a - b) % (2 * math.pi);
    if (d > math.pi) d -= 2 * math.pi;
    if (d <= -math.pi) d += 2 * math.pi;
    return d;
  }

  int? _nextCoreMs(List<CoreSleepWindow> cores, int fromMs) {
    for (final c in cores) {
      if (c.startMs > fromMs) {
        return c.startMs;
      }
    }
    return null;
  }

  List<ActionBlock> _assembleBlocks(
    SolverInput input,
    ClinicalGateResult gates,
    List<_Stage0Slot> slots,
    _FrozenData frozen,
    List<ActionType> actions,
    List<double> doses,
    List<EngineState> states,
    List<double> targetAngles,
    double targetDeltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
    List<ActionBlock> caffeineBlocks,
  ) {
    final blocks = <ActionBlock>[];
    var i = 0;
    while (i < actions.length) {
      var j = i + 1;
      while (j < actions.length &&
          actions[j] == actions[i] &&
          slots[j].feas.env == slots[i].feas.env &&
          j != frozen.count) {
        j++;
      }
      blocks.add(_buildPrimaryBlock(actions[i], i, j, slots, gates, actions));
      i = j;
    }
    if (frozen.count > 0) {
      _addFrozenOverlays(blocks, input, frozen.boundaryMs);
    }
    _addPeakFatigueBlocks(blocks, slots, actions, states, frozen.boundaryMs);
    _addMelatoninBlockList(
      blocks,
      slots,
      doses,
      actions,
      states,
      targetAngles,
      targetDeltaPhi,
      frozen.boundaryMs,
    );
    blocks
      ..addAll(caffeineBlocks)
      ..sort((a, b) {
        final cmp = a.startUtcMs.compareTo(b.startUtcMs);
        return cmp != 0 ? cmp : a.priority.compareTo(b.priority);
      });
    return blocks;
  }

  ActionBlock _buildPrimaryBlock(
    ActionType act,
    int startIdx,
    int endIdx,
    List<_Stage0Slot> slots,
    ClinicalGateResult gates,
    List<ActionType> actions,
  ) {
    final env = slots[startIdx].feas.env;
    var luxMin = 1 << 30;
    var luxMax = 0;
    for (var k = startIdx; k < endIdx; k++) {
      final bounds = ContextMask.luxBounds(env, elevationDeg: slots[k].elevDeg);
      final lo = switch (act) {
        ActionType.seekLight => math.min(250, gates.maxPrescribedLux.round()),
        ActionType.avoidLight => bounds.avoidLightFloorLux.round(),
        ActionType.neutral => bounds.minLux.round(),
        _ => 0,
      };
      final hi = math.max(lo, _ambientLuxFor(act, slots[k], gates).round());
      luxMin = math.min(luxMin, lo);
      luxMax = math.max(luxMax, hi);
    }
    final napTier = act == ActionType.nap
        ? (_napRunLength(actions, startIdx) >= PostPass.recoveryNapSlots
              ? NapTier.recovery75Min
              : NapTier.power15Min)
        : null;
    return ActionBlock(
      startUtcMs: slots[startIdx].startMs,
      endUtcMs: slots[endIdx - 1].startMs + _slotMs,
      type: act,
      contextEnv: env,
      guidanceCode: _guidanceCodeFor(act),
      targetLuxMin: luxMin,
      targetLuxMax: luxMax,
      eyewearMode: _eyewearFor(act, env),
      napTier: napTier,
    );
  }

  int _napRunLength(List<ActionType> actions, int index) {
    var start = index;
    while (start > 0 && actions[start - 1] == ActionType.nap) {
      start--;
    }
    var end = index + 1;
    while (end < actions.length && actions[end] == ActionType.nap) {
      end++;
    }
    return end - start;
  }

  void _addFrozenOverlays(List<ActionBlock> blocks, SolverInput input, int boundaryMs) {
    final horizonStartMs = effectiveHorizonStartMs(input);
    for (final b in input.priorPlan!.blocks.where((x) => x.priority == 2)) {
      if (b.isPointInTime) {
        if (b.startUtcMs >= horizonStartMs && b.startUtcMs < boundaryMs) {
          blocks.add(b);
        }
        continue;
      }
      final startMs = math.max(b.startUtcMs, horizonStartMs);
      final endMs = math.min(b.endUtcMs, boundaryMs);
      if (startMs < endMs) {
        final (lat, lon) = groundCoordsAt(input, startMs);
        final env = ContextMask.forSlot(
          slotUtc: DateTime.fromMillisecondsSinceEpoch(startMs, isUtc: true),
          legs: input.legs,
          lat: lat,
          lon: lon,
        );
        blocks.add(
          ActionBlock(
            startUtcMs: startMs,
            endUtcMs: endMs,
            type: b.type,
            contextEnv: env,
            guidanceCode: b.guidanceCode,
            priority: b.priority,
            targetLuxMin: b.targetLuxMin,
            targetLuxMax: b.targetLuxMax,
            doseMgMin: b.doseMgMin,
            doseMgMax: b.doseMgMax,
            eyewearMode: b.eyewearMode,
            melatoninMode: b.melatoninMode,
            napTier: b.napTier,
          ),
        );
      }
    }
  }

  void _addPeakFatigueBlocks(
    List<ActionBlock> blocks,
    List<_Stage0Slot> slots,
    List<ActionType> actions,
    List<EngineState> states,
    int boundaryMs,
  ) {
    var startIdx = -1;
    for (var i = 0; i < states.length; i++) {
      if (slots[i].startMs < boundaryMs) {
        continue;
      }
      final awake = actions[i] != ActionType.sleep && actions[i] != ActionType.nap;
      final baseA = SleepCaffeine.baseAlertness(
        s: states[i].s,
        x: states[i].x,
        xc: states[i].xc,
        sleepInertiaW: states[i].sleepInertiaW,
      );
      final effA = SleepCaffeine.effectiveAlertness(
        baseAlertnessValue: baseA,
        caffeineMgL: states[i].caffeineMgL,
      );
      final isFatigued = awake && effA < SleepCaffeine.criticalAlertnessThreshold;
      if (startIdx != -1 && (!isFatigued || slots[i].feas.env != slots[startIdx].feas.env)) {
        _emitPeakFatigue(blocks, slots, startIdx, i - 1);
        startIdx = -1;
      }
      if (isFatigued && startIdx == -1) {
        startIdx = i;
      }
    }
    if (startIdx != -1) {
      _emitPeakFatigue(blocks, slots, startIdx, states.length - 1);
    }
  }

  void _emitPeakFatigue(List<ActionBlock> blocks, List<_Stage0Slot> slots, int sIdx, int eIdx) {
    blocks.add(
      ActionBlock(
        startUtcMs: slots[sIdx].startMs,
        endUtcMs: slots[eIdx].startMs + _slotMs,
        type: ActionType.peakFatigue,
        contextEnv: slots[sIdx].feas.env,
        guidanceCode: 'peak_fatigue',
        priority: 2,
      ),
    );
  }

  void _addMelatoninBlockList(
    List<ActionBlock> blocks,
    List<_Stage0Slot> slots,
    List<double> doses,
    List<ActionType> actions,
    List<EngineState> states,
    List<double> targetAngles,
    double targetDeltaPhi,
    int boundaryMs,
  ) {
    final cores = PostPass.coreSleepWindows(
      actions: actions,
      slotStartsMs: [for (final s in slots) s.startMs],
    );
    final isAdvanceShift = targetDeltaPhi <= 0;
    for (var i = 0; i < slots.length; i++) {
      if (doses[i] > 0 && slots[i].startMs >= boundaryMs) {
        blocks.add(
          _buildMelatoninBlock(
            slots[i],
            doses[i],
            cores,
            states[i],
            targetAngles[i],
            isAdvanceShift,
          ),
        );
      }
    }
  }

  ActionBlock _buildMelatoninBlock(
    _Stage0Slot slot,
    double doseMg,
    List<CoreSleepWindow> cores,
    EngineState state,
    double targetAngle,
    bool isAdvanceShift,
  ) {
    final nextCore = _nextCoreMs(cores, slot.startMs);
    final untilCoreMs = nextCore == null ? null : nextCore - slot.startMs;
    final nearSleep = untilCoreMs != null && untilCoreMs >= 30 * 60000 && untilCoreMs <= _hourMs;
    final mode = isAdvanceShift
        ? (nearSleep ? MelatoninMode.combined : MelatoninMode.chronobiotic)
        : MelatoninMode.soporific;
    final effDose = mode == MelatoninMode.chronobiotic ? 0.5 : doseMg.clamp(0.5, 3.0);
    return ActionBlock(
      startUtcMs: slot.startMs,
      endUtcMs: slot.startMs,
      type: ActionType.melatonin,
      contextEnv: slot.feas.env,
      guidanceCode: melatoninGuidance,
      priority: 2,
      doseMgMin: effDose,
      doseMgMax: effDose,
      melatoninMode: mode,
    );
  }

  ({Map<int, int> cutoffs, List<ActionBlock> blocks}) _buildCaffeineCutoffs(
    SolverInput input,
    List<_Stage0Slot> slots,
    List<CoreSleepWindow> cores,
    int boundaryMs,
    double targetDeltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
  ) {
    final cutoffs = <int, int>{};
    final blocks = <ActionBlock>[];
    final cutoffH = _baseCaffeineCutoffH(input);
    final baseline = estimateBaselinePhase(input.profile);
    for (final core in cores) {
      var rawCutoffMs = core.startMs - (cutoffH * _hourMs).round();
      if (_isEastwardAt(input, core.startMs, targetDeltaPhi, mode, turnaround)) {
        rawCutoffMs = math.min(
          rawCutoffMs,
          _eastwardDlmoCutoffMs(input, core.startMs, baseline, targetDeltaPhi, mode, turnaround),
        );
      }
      final aligned = math.max(slots.first.startMs, (rawCutoffMs ~/ _slotMs) * _slotMs);
      cutoffs[core.startMs] = aligned;
      final block = _caffeineCutoffBlock(aligned, boundaryMs, slots);
      if (block != null) {
        blocks.add(block);
      }
    }
    return (cutoffs: cutoffs, blocks: blocks);
  }

  double _baseCaffeineCutoffH(SolverInput input) {
    final doseMg = SleepCaffeine.recommendedDoseMg(input.profile.bodyWeightKg);
    final cutoffH = SleepCaffeine.fr13CutoffH(
      doseMg: doseMg,
      metabolism: input.profile.caffeineMetabolism,
      bodyWeightKg: input.profile.bodyWeightKg,
    );
    final cypOrPregnancy =
        input.profile.caffeineMetabolism == CaffeineMetabolism.cyp1a2Inhibited ||
        input.profile.caffeineMetabolism == CaffeineMetabolism.pregnancy ||
        input.profile.clinicalScreen.pregnantOrNursing;
    return cypOrPregnancy ? math.max(cutoffH, 12) : cutoffH;
  }

  bool _isEastwardAt(
    SolverInput input,
    int coreMs,
    double targetDeltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
  ) {
    final deltaSlope =
        _targetDeltaAtMs(input, coreMs, targetDeltaPhi, mode, turnaround) -
        _targetDeltaAtMs(input, coreMs - _dayMs, targetDeltaPhi, mode, turnaround);
    return deltaSlope < -1e-4 || (mode == SolverTargetMode.finalDestination && targetDeltaPhi < 0);
  }

  int _eastwardDlmoCutoffMs(
    SolverInput input,
    int coreMs,
    BaselinePhaseEstimate baseline,
    double targetDeltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
  ) {
    final deltaH =
        _targetDeltaAtMs(input, coreMs, targetDeltaPhi, mode, turnaround) * 12.0 / math.pi;
    final homeOffsetMin = input.legs.first.depTzOffsetMin;
    final coreHomeLocalH = _mod24((coreMs + homeOffsetMin * 60000) / _hourMs);
    final dlmoHomeLocalH = _mod24(baseline.dlmo0H + deltaH);
    final diffH = _wrapHourDiff(dlmoHomeLocalH - coreHomeLocalH);
    final dlmoMs = coreMs + (diffH * _hourMs).round();
    return dlmoMs - 5 * _hourMs;
  }

  double _wrapHourDiff(double hours) {
    if (hours > 12) return hours - 24;
    if (hours < -12) return hours + 24;
    return hours;
  }

  ActionBlock? _caffeineCutoffBlock(int aligned, int boundaryMs, List<_Stage0Slot> slots) {
    if (aligned < boundaryMs) {
      return null;
    }
    final idx = ((aligned - slots.first.startMs) ~/ _slotMs).clamp(0, slots.length - 1);
    return ActionBlock(
      startUtcMs: aligned,
      endUtcMs: aligned,
      type: ActionType.caffeineCutoff,
      contextEnv: slots[idx].feas.env,
      guidanceCode: caffeineCutoffGuidance,
      priority: 2,
    );
  }

  ({List<double> doses, List<ActionBlock> blocks}) _scheduleCaffeine(
    SolverInput input,
    ClinicalGateResult gates,
    List<_Stage0Slot> slots,
    List<ActionType> actions,
    List<EngineState> states,
    List<CoreSleepWindow> cores,
    Map<int, int> cutoffs,
    int boundaryMs,
  ) {
    final doses = List<double>.filled(slots.length, 0);
    final blocks = <ActionBlock>[];
    final doseMg = SleepCaffeine.recommendedDoseMg(input.profile.bodyWeightKg);
    final minDoseMg = SleepCaffeine.recommendedMinDoseMg(input.profile.bodyWeightKg);
    final pkHistory = _seedFrozenCaffeineHistory(input, doseMg, boundaryMs);
    final windowHistory = List<({int ms, double mg})>.from(pkHistory);
    var lastPkDoseMs = pkHistory.isEmpty ? -_dayMs : pkHistory.last.ms;
    var lastWindowDoseMs = windowHistory.isEmpty ? -_dayMs : windowHistory.last.ms;

    int? runStartSlot;
    for (var i = 0; i < slots.length; i++) {
      final tMs = slots[i].startMs;
      if (tMs < boundaryMs || !_isWake(actions[i]) || _afterCutoff(tMs, cores, cutoffs)) {
        runStartSlot = _flushCaffeineWindow(blocks, slots, runStartSlot, i, minDoseMg, doseMg);
        continue;
      }
      final step = _advanceCaffeineWindow(
        blocks: blocks,
        slots: slots,
        history: windowHistory,
        runStartSlot: runStartSlot,
        i: i,
        tMs: tMs,
        lastDoseMs: lastWindowDoseMs,
        minDoseMg: minDoseMg,
        doseMg: doseMg,
        capMg: gates.dailyCaffeineCapMg,
      );
      runStartSlot = step.runStartSlot;
      lastWindowDoseMs = step.lastDoseMs;

      lastPkDoseMs = _maybeSimulateCaffeineDose(
        i,
        tMs,
        doseMg,
        gates.dailyCaffeineCapMg,
        states[i],
        pkHistory,
        lastPkDoseMs,
        doses,
      );
    }
    _flushCaffeineWindow(blocks, slots, runStartSlot, slots.length, minDoseMg, doseMg);
    return (doses: doses, blocks: blocks);
  }

  ({int? runStartSlot, int lastDoseMs}) _advanceCaffeineWindow({
    required List<ActionBlock> blocks,
    required List<_Stage0Slot> slots,
    required List<({int ms, double mg})> history,
    required int? runStartSlot,
    required int i,
    required int tMs,
    required int lastDoseMs,
    required double minDoseMg,
    required double doseMg,
    required double capMg,
  }) {
    final envChanged = runStartSlot != null && slots[i].feas.env != slots[runStartSlot].feas.env;
    final needsDose = runStartSlot == null || envChanged || tMs - lastDoseMs >= 2 * _hourMs;
    if (!_consumeRollingCapSlot(history, tMs, doseMg, capMg, needsDose)) {
      _flushCaffeineWindow(blocks, slots, runStartSlot, i, minDoseMg, doseMg);
      return (runStartSlot: null, lastDoseMs: lastDoseMs);
    }
    final nextStart = envChanged
        ? (_flushCaffeineWindow(blocks, slots, runStartSlot, i, minDoseMg, doseMg) ?? i)
        : (runStartSlot ?? i);
    return (runStartSlot: nextStart, lastDoseMs: needsDose ? tMs : lastDoseMs);
  }

  int? _flushCaffeineWindow(
    List<ActionBlock> blocks,
    List<_Stage0Slot> slots,
    int? runStartSlot,
    int endSlotExclusive,
    double minDoseMg,
    double maxDoseMg,
  ) {
    if (runStartSlot != null) {
      blocks.add(
        _buildCaffeineOkBlock(slots, runStartSlot, endSlotExclusive, minDoseMg, maxDoseMg),
      );
    }
    return null;
  }

  ActionBlock _buildCaffeineOkBlock(
    List<_Stage0Slot> slots,
    int startSlot,
    int endSlotExclusive,
    double minDoseMg,
    double maxDoseMg,
  ) => ActionBlock(
    startUtcMs: slots[startSlot].startMs,
    endUtcMs: slots[endSlotExclusive - 1].startMs + _slotMs,
    type: ActionType.caffeineOk,
    contextEnv: slots[startSlot].feas.env,
    guidanceCode: caffeineOkGuidance,
    priority: 2,
    doseMgMin: minDoseMg,
    doseMgMax: maxDoseMg,
  );

  bool _consumeRollingCapSlot(
    List<({int ms, double mg})> history,
    int tMs,
    double doseMg,
    double capMg,
    bool needsDose,
  ) {
    history.removeWhere((d) => tMs - d.ms >= _dayMs);
    if (!needsDose) return true;
    final usedMg = history.fold<double>(0, (s, d) => s + d.mg);
    if (usedMg + doseMg > capMg + 1e-6) return false;
    history.add((ms: tMs, mg: doseMg));
    return true;
  }

  int _maybeSimulateCaffeineDose(
    int i,
    int tMs,
    double doseMg,
    double capMg,
    EngineState state,
    List<({int ms, double mg})> pkHistory,
    int lastPkDoseMs,
    List<double> doses,
  ) {
    pkHistory.removeWhere((d) => tMs - d.ms >= _dayMs);
    final usedMg = pkHistory.fold<double>(0, (s, d) => s + d.mg);
    if (usedMg + doseMg > capMg + 1e-6 || tMs - lastPkDoseMs < 2 * _hourMs) {
      return lastPkDoseMs;
    }
    final baseA = SleepCaffeine.baseAlertness(
      s: state.s,
      x: state.x,
      xc: state.xc,
      sleepInertiaW: state.sleepInertiaW,
    );
    if (baseA >= SleepCaffeine.targetAlertnessThreshold) return lastPkDoseMs;
    doses[i] = doseMg;
    pkHistory.add((ms: tMs, mg: doseMg));
    return tMs;
  }

  List<({int ms, double mg})> _seedFrozenCaffeineHistory(
    SolverInput input,
    double fallbackDose,
    int boundaryMs,
  ) {
    final history = <({int ms, double mg})>[];
    final prior = input.priorPlan;
    if (!input.replanFromNow || prior == null) {
      return history;
    }
    for (final b in prior.blocks) {
      if (b.type == ActionType.caffeineOk && b.startUtcMs < boundaryMs) {
        final mg = b.doseMgMax ?? b.doseMgMin ?? fallbackDose;
        for (var t = b.startUtcMs; t < b.endUtcMs && t < boundaryMs; t += 2 * _hourMs) {
          history.add((ms: t, mg: mg));
        }
      }
    }
    history.sort((a, b) => a.ms.compareTo(b.ms));
    return history;
  }

  double _mod24(double h) {
    final r = h % 24.0;
    return r < 0 ? r + 24.0 : r;
  }

  bool _afterCutoff(int ms, List<CoreSleepWindow> cores, Map<int, int> cutoffs) {
    final nextCore = _nextCoreMs(cores, ms);
    if (nextCore == null) {
      return false;
    }
    final cutoff = cutoffs[nextCore];
    return cutoff != null && ms >= cutoff;
  }

  bool _isWake(ActionType t) =>
      t == ActionType.seekLight || t == ActionType.avoidLight || t == ActionType.neutral;

  List<StateCheckpoint> _buildCheckpoints(List<_Stage0Slot> slots, List<EngineState> states) {
    final cps = <StateCheckpoint>[];
    for (var i = 0; i < states.length; i++) {
      if ((i + 1) % 4 != 0 && i != states.length - 1) {
        continue;
      }
      final ts = slots[i].startMs + _slotMs;
      final hUntil = ((states[i].phaseRad - math.pi) % (2 * math.pi)) * 24.0 / (2 * math.pi);
      cps.add(
        StateCheckpoint(
          timestampUtcMs: ts,
          state: states[i],
          predictedCbtminMs: ts + (hUntil * _hourMs).round(),
        ),
      );
    }
    return cps;
  }

  List<double> _buildTargetAngles(
    SolverInput input,
    List<_Stage0Slot> slots,
    double phi0,
    double deltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
  ) {
    final startMs = slots.first.startMs;
    return [
      for (final slot in slots)
        () {
          // states[i] is the state at the END of slot i, so compare it against
          // the target evaluated at the same slot-end instant (no 15-min bias).
          final tMs = slot.startMs + _slotMs;
          return phi0 -
              2.0 * math.pi * (tMs - startMs) / _dayMs +
              _targetDeltaAtMs(input, tMs, deltaPhi, mode, turnaround);
        }(),
    ];
  }

  double _targetDeltaAtMs(
    SolverInput input,
    int tMs,
    double deltaPhi,
    SolverTargetMode mode,
    TurnaroundShape? turnaround,
  ) {
    if (mode == SolverTargetMode.homeAnchor) {
      return 0;
    }
    final preDays = input.profile.usePreTravel ? input.preTravelDays : 0;
    final shiftStart = math.max(
      input.legs.first.depUtcMs - preDays * _dayMs,
      effectiveHorizonStartMs(input),
    );
    final deltaH = deltaPhi.abs() * 12.0 / math.pi;
    if (deltaH < 1e-9) {
      return 0;
    }
    final departureMs = input.legs.first.depUtcMs;
    if (mode == SolverTargetMode.shiftExcursion && turnaround != null) {
      final returnDep = turnaround.returnDepartureMs;
      if (tMs <= returnDep) {
        final upH = cumulativeAllowedShiftH(
          tMs: tMs,
          startMs: shiftStart,
          departureMs: departureMs,
        );
        return deltaPhi * (upH / deltaH).clamp(0.0, 1.0);
      }
      final peakH = cumulativeAllowedShiftH(
        tMs: returnDep,
        startMs: shiftStart,
        departureMs: departureMs,
      );
      final upPeak = (peakH / deltaH).clamp(0.0, 1.0);
      final downH = cumulativeAllowedShiftH(tMs: tMs, startMs: returnDep, departureMs: returnDep);
      final down = (downH / deltaH).clamp(0.0, upPeak);
      return deltaPhi * (upPeak - down);
    }
    final allowedH = cumulativeAllowedShiftH(
      tMs: tMs,
      startMs: shiftStart,
      departureMs: departureMs,
    );
    return deltaPhi * (allowedH / deltaH).clamp(0.0, 1.0);
  }

  double _ambientLuxFor(ActionType act, _Stage0Slot slot, ClinicalGateResult gates) {
    final bounds = ContextMask.luxBounds(slot.feas.env, elevationDeg: slot.elevDeg);
    final raw = switch (act) {
      ActionType.seekLight => slot.feas.iAmbLux,
      ActionType.avoidLight => math.max<double>(10, bounds.avoidLightFloorLux),
      ActionType.neutral => math.min<double>(250, slot.feas.iAmbLux),
      _ => 0.0,
    };
    return math.min(raw, gates.maxPrescribedLux);
  }

  EyewearMode _eyewearFor(ActionType act, ContextEnv env) {
    if (act == ActionType.sleep) {
      return env == ContextEnv.inFlight ? EyewearMode.blackoutMask : EyewearMode.none;
    }
    if (act == ActionType.avoidLight) {
      // Ground-day avoid-light defaults to amber indoor lenses (<530 nm);
      // Category 3 driving lenses are reserved for explicit daytime-driving
      // guidance and must never be recommended indoors or as Cat 4.
      return EyewearMode.amberIndoor530nm;
    }
    return EyewearMode.none;
  }

  String _guidanceCodeFor(ActionType act) {
    return switch (act) {
      ActionType.seekLight => 'seek_light',
      ActionType.avoidLight => 'avoid_light',
      ActionType.neutral => 'neutral',
      ActionType.sleep => sleepDarkFallbackGuidance,
      ActionType.nap => napGuidance,
      ActionType.melatonin => melatoninGuidance,
      ActionType.caffeineOk => caffeineOkGuidance,
      ActionType.caffeineCutoff => caffeineCutoffGuidance,
      ActionType.peakFatigue => 'peak_fatigue',
    };
  }

  double _circDistH(double a, double b) {
    var d = ((a - b) % (2 * math.pi)).abs();
    if (d > math.pi) {
      d = 2 * math.pi - d;
    }
    return d * 12.0 / math.pi;
  }

  bool _isAnchorWake(SolverTargetMode mode, TurnaroundShape? shape, int startMs) {
    if (mode != SolverTargetMode.homeAnchor || shape == null) {
      return false;
    }
    if (startMs < shape.outboundArrivalMs || startMs >= shape.returnDepartureMs) {
      return false;
    }
    final localMin = ((startMs + shape.destinationOffsetMin * 60000) ~/ 60000) % 1440;
    final norm = localMin < 0 ? localMin + 1440 : localMin;
    return norm >= 540 && norm < 1080;
  }
}

bool _hasAmplitudeAbort(List<EngineState> states) {
  for (final state in states) {
    if (state.r < _rMinAbort) {
      return true;
    }
  }
  return false;
}

const String _amplitudeAbortReason = 'oscillator amplitude below safety floor r_min=0.45';

typedef _TrimOutcome = ({
  double objective,
  List<ActionType> actions,
  List<double> doses,
  List<EngineState> states,
});

class _BranchContext {
  const new({
    required this.input,
    required this.gates,
    required this.baseline,
    required this.slots,
    required this.frozen,
    required this.budget,
    required this.initState,
    required this.osc,
    required this.sigma0,
    required this.targetAngles,
    required this.targetDeltaPhi,
    required this.mode,
    required this.turnaround,
    required this.seedDoses,
    required this.convergeMelatoninDoses,
  });

  final SolverInput input;
  final ClinicalGateResult gates;
  final BaselinePhaseEstimate baseline;
  final List<_Stage0Slot> slots;
  final _FrozenData frozen;
  final SleepBudget budget;
  final EngineState initState;
  final CircadianOscillator osc;
  final double sigma0;
  final List<double> targetAngles;
  final double targetDeltaPhi;
  final SolverTargetMode mode;
  final TurnaroundShape? turnaround;
  final List<double> seedDoses;
  final bool convergeMelatoninDoses;
}

class _Stage0Slot {
  const new({
    required this.startMs,
    required this.feas,
    required this.elevDeg,
    required this.anchorWake,
  });

  final int startMs;
  final SlotFeasibility feas;
  final double elevDeg;
  final bool anchorWake;
}

class _FrozenData {
  const new({
    required this.count,
    required this.boundaryMs,
    required this.actions,
    required this.doses,
    required this.caffeineDoses,
  });

  factory empty(int horizonStartMs) => _FrozenData(
    count: 0,
    boundaryMs: horizonStartMs,
    actions: const [],
    doses: const [],
    caffeineDoses: const [],
  );

  final int count;
  final int boundaryMs;
  final List<ActionType> actions;
  final List<double> doses;
  final List<double> caffeineDoses;
}

class _SolvedBranch {
  const new({required this.objective, required this.plan});

  final double objective;
  final PlanResult plan;
}

class _RollingSleepTracker {
  int _run = 0;
  int _rolling = 0;
  final List<int> _history = <int>[];

  int get run => _run;

  bool canTakeSleep(int maxRun, int maxRolling) => _run < maxRun && _rolling < maxRolling;

  bool exceeds(SleepBudget budget) =>
      _run > budget.maxContinuousSleepSlots || _rolling > budget.maxRolling24hSleepSlots;

  void record(ActionType act) {
    final bit = (act == ActionType.sleep || act == ActionType.nap) ? 1 : 0;
    _run = act == ActionType.sleep ? _run + 1 : 0;
    _history.add(bit);
    _rolling += bit;
    if (_history.length > rollingSleepWindowSlots) {
      _rolling -= _history.removeAt(0);
    }
  }
}
