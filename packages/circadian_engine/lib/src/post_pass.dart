import 'dart:math' as math;

import 'package:circadian_engine/src/context_mask.dart';
import 'package:circadian_engine/src/models.dart';
import 'package:circadian_engine/src/sleep_caffeine.dart';
import 'package:circadian_engine/src/sleep_policy.dart';

/// Exact FR-10 dark-fallback instruction attached to every SLEEP block via
/// [sleepDarkFallbackGuidance] (spec FR-10; design §9a item 4).
const fr10SleepFallbackText = 'If unable to sleep, remain in darkness / keep eye mask on';

/// Guidance code carried by SLEEP blocks (maps to [fr10SleepFallbackText]).
const sleepDarkFallbackGuidance = 'sleep_dark_fallback';

/// Guidance code for NAP blocks inserted by the post-pass.
const napGuidance = 'nap';

/// Guidance code for CAFFEINE_OK overlay blocks (FR-13).
const caffeineOkGuidance = 'caffeine_ok';

/// Guidance code for CAFFEINE_CUTOFF point markers (FR-13).
const caffeineCutoffGuidance = 'caffeine_cutoff';

/// Guidance code for MELATONIN point markers (FR-12).
const melatoninGuidance = 'melatonin';

/// A maximal run of consecutive core SLEEP slots (at least 3 h, §2.4 post-pass
/// definitions). Short sleep fragments are not core sleep and never anchor
/// nap/caffeine/melatonin rules.
class CoreSleepWindow {
  const new({required this.startMs, required this.endMs});

  final int startMs;
  final int endMs;
}

/// One melatonin dose placed by the beam search at slot [slotIndex].
class MelatoninDosePlacement {
  const new({required this.slotIndex, required this.doseMg});

  final int slotIndex;
  final double doseMg;
}

class _Run {
  const new({required this.action, required this.start, required this.length});

  final ActionType action;
  final int start;
  final int length;
}

/// Post-pass smoothing and booster layering (spec §2.4 step 4, FR-11..FR-13).
///
/// All functions operate on per-slot arrays (15-minute slots, contiguous,
/// epoch-aligned slot starts) and are pure. The trajectory (Process S
/// values) is treated as fixed: naps/caffeine are advisory overlays layered
/// on the solved primaries.
abstract final class PostPass {
  /// Slot length in milliseconds (15 min, Module 2 / 5).
  static const int slotMs = 900000;

  static const int _hourMs = 3600000;

  /// FR-11 / high-sleep-pressure threshold: S above this counts as high.
  static const double highSleepPressureThreshold = 0.65;

  /// Recovery-nap threshold: above this modeled sleep pressure a 75-minute
  /// recovery nap tier is used when four neutral slots exist on each side;
  /// otherwise a 15-minute tactical power nap is inserted.
  static const double recoveryNapPressureThreshold = 0.85;

  /// Tactical power-nap duration (15 min, one slot).
  static const int powerNapSlots = 1;

  /// Recovery-nap duration (75 min, five slots; within the 60-90 min tier).
  static const int recoveryNapSlots = 5;

  /// Minimum duration of a core SLEEP block (3 h, builder call): shorter
  /// sleep fragments do not anchor nap/caffeine cutoff rules.
  static const int coreSleepMinMs = 3 * _hourMs;

  /// Legacy FR-13 reference dose constant (production cutoffs use the actual
  /// 0.6 mg/kg body-weight dose and clinical/metabolism floors).
  static const double caffeineReferenceDoseMg = 80;

  /// Maximal SLEEP runs of at least [coreSleepMinMs].
  static List<CoreSleepWindow> coreSleepWindows({
    required List<ActionType> actions,
    required List<int> slotStartsMs,
  }) {
    final windows = <CoreSleepWindow>[];
    for (final run in _runs(actions)) {
      if (run.action != ActionType.sleep) {
        continue;
      }
      final startMs = slotStartsMs[run.start];
      final endMs = slotStartsMs[run.start + run.length - 1] + slotMs;
      if (endMs - startMs >= coreSleepMinMs) {
        windows.add(CoreSleepWindow(startMs: startMs, endMs: endMs));
      }
    }
    return windows;
  }

  /// Merges fragments shorter than 60 min into a neighbouring run.
  ///
  /// Slots before [lockedPrefixSlots] are never flipped (FR-07 replan
  /// preservation). A flip never assigns SLEEP to a sleep-forbidden context,
  /// a slot outside the target sleep opportunity ([inSleepOpportunity] /
  /// [sleepAllowed]), a slot in [sleepBlockedSlots] (quick-turnaround anchor
  /// destination-business-hours wakefulness, §2.5), or a slot that would push
  /// the resulting contiguous SLEEP run or rolling 24 h total past
  /// [sleepBudget]; when the preferred neighbour is infeasible the next
  /// neighbour or NEUTRAL is used. When the previous run is the locked prefix,
  /// the fragment flips forward instead of extending the preserved block.
  static List<ActionType> smoothPrimary({
    required List<ActionType> actions,
    required List<ContextEnv> contexts,
    required List<bool> sleepAllowed,
    required List<bool> inSleepOpportunity,
    required SleepBudget sleepBudget,
    int lockedPrefixSlots = 0,
    Set<int> sleepBlockedSlots = const {},
    Set<int> protectedSlots = const {},
  }) {
    final result = List<ActionType>.of(actions);
    for (var pass = 0; pass < result.length; pass++) {
      if (!_smoothOnePass(
        result,
        contexts,
        lockedPrefixSlots,
        sleepBlockedSlots,
        protectedSlots,
        sleepAllowed,
        inSleepOpportunity,
        sleepBudget,
      )) {
        break;
      }
    }
    _absorbBoundaryWakeStubs(result, lockedPrefixSlots, protectedSlots);
    return result;
  }

  /// Trims 1–3 edge slots from an adjacent core SLEEP run (`>= 3 h` remaining)
  /// when a `< 60 min` wake stub is trapped against the horizon start or end
  /// and cannot legally flip to SLEEP. Prevents orphan 15–45 min wake stubs
  /// while never eroding a short sleep below the 3 h core-sleep threshold or
  /// touching locked/protected slots.
  static void _absorbBoundaryWakeStubs(
    List<ActionType> actions,
    int lockedPrefixSlots,
    Set<int> protectedSlots,
  ) {
    final runs = _runs(actions, startOffset: lockedPrefixSlots);
    if (runs.length < 2) {
      return;
    }
    _tryAbsorbStubIntoSleep(
      actions,
      stub: runs.first,
      neighbor: runs[1],
      trimFromStart: true,
      lockedPrefixSlots: lockedPrefixSlots,
      protectedSlots: protectedSlots,
    );
    final updated = _runs(actions, startOffset: lockedPrefixSlots);
    if (updated.length < 2) {
      return;
    }
    _tryAbsorbStubIntoSleep(
      actions,
      stub: updated.last,
      neighbor: updated[updated.length - 2],
      trimFromStart: false,
      lockedPrefixSlots: lockedPrefixSlots,
      protectedSlots: protectedSlots,
    );
  }

  static bool _isAbsorbableWakeStub(_Run stub) =>
      stub.length < 4 && _isWake(stub.action) && stub.action != ActionType.seekLight;

  static void _tryAbsorbStubIntoSleep(
    List<ActionType> actions, {
    required _Run stub,
    required _Run neighbor,
    required bool trimFromStart,
    required int lockedPrefixSlots,
    required Set<int> protectedSlots,
  }) {
    final need = 4 - stub.length;
    if (!_isAbsorbableWakeStub(stub) ||
        neighbor.action != ActionType.sleep ||
        neighbor.length - need < 12) {
      return;
    }
    final trimStart = trimFromStart ? neighbor.start : neighbor.start + neighbor.length - need;
    if (!_canTrimSlots(trimStart, need, lockedPrefixSlots, protectedSlots)) {
      return;
    }
    for (var k = 0; k < need; k++) {
      actions[trimStart + k] = stub.action;
    }
  }

  static bool _canTrimSlots(int start, int count, int lockedPrefixSlots, Set<int> protectedSlots) {
    for (var k = 0; k < count; k++) {
      final idx = start + k;
      if (idx < lockedPrefixSlots || protectedSlots.contains(idx)) {
        return false;
      }
    }
    return true;
  }

  /// Inserts 15-minute power or 75-minute recovery NAP primaries into NEUTRAL slots only.
  ///
  /// A nap requires modeled S > 0.65 at the slot, a context that permits
  /// sleep, an end at least 4 h before the next core SLEEP block, and at
  /// least two NEUTRAL slots on each side — otherwise replacing the slot
  /// would leave a <60 min NEUTRAL stub, breaking the post-smoothing
  /// fragment invariant (NAP is the only permitted short fragment). The
  /// locked-prefix boundary counts as a run break for the left neighbours.
  /// Consecutive naps are spaced at least 4 h apart (builder call: the beam
  /// S trajectory does not reflect nap decay, so stacking naps on stale S
  /// would over-prescribe). Every inserted NAP counts toward the rolling 24 h
  /// sleep budget ([sleepBudget]), together with core SLEEP and any earlier
  /// inserted NAP, so a nap is skipped when it would exceed the cap. NAP
  /// insertion remains governed by the FR-11/NAP rules (S > 0.65, >= 4 h
  /// before next core SLEEP, context permits sleep) and is available outside
  /// the core sleep opportunity; [sleepAllowed] and [inSleepOpportunity] are
  /// accepted for a uniform post-pass policy signature. Locked prefix slots
  /// and [sleepBlockedSlots] (anchor business-hours wakefulness) are never
  /// rewritten.
  static List<ActionType> insertNaps({
    required List<ActionType> actions,
    required List<ContextEnv> contexts,
    required List<int> slotStartsMs,
    required List<double> sleepPressureAtSlotStart,
    required List<bool> sleepAllowed,
    required List<bool> inSleepOpportunity,
    required SleepBudget sleepBudget,
    int lockedPrefixSlots = 0,
    Set<int> sleepBlockedSlots = const {},
  }) {
    final result = List<ActionType>.of(actions);
    final cores = coreSleepWindows(actions: actions, slotStartsMs: slotStartsMs);
    var lastNapStartMs = _lastLockedNapStart(actions, slotStartsMs, lockedPrefixSlots);
    var i = lockedPrefixSlots;
    while (i < actions.length) {
      final chosen = _chooseNapSpan(
        i,
        result,
        actions,
        contexts,
        slotStartsMs,
        sleepPressureAtSlotStart,
        cores,
        lastNapStartMs,
        lockedPrefixSlots,
        sleepBlockedSlots,
        sleepBudget,
      );
      if (chosen == 0) {
        i++;
        continue;
      }
      for (var k = i; k < i + chosen; k++) {
        result[k] = ActionType.nap;
      }
      lastNapStartMs = slotStartsMs[i];
      i += chosen;
    }
    return result;
  }

  static int? _lastLockedNapStart(
    List<ActionType> actions,
    List<int> slotStartsMs,
    int lockedPrefixSlots,
  ) {
    int? last;
    for (var i = 0; i < lockedPrefixSlots && i < actions.length; i++) {
      if (actions[i] == ActionType.nap) {
        last = slotStartsMs[i];
      }
    }
    return last;
  }

  static int _chooseNapSpan(
    int i,
    List<ActionType> result,
    List<ActionType> original,
    List<ContextEnv> contexts,
    List<int> slotStartsMs,
    List<double> s,
    List<CoreSleepWindow> cores,
    int? lastNapStartMs,
    int lockedPrefixSlots,
    Set<int> sleepBlockedSlots,
    SleepBudget sleepBudget,
  ) {
    final wanted = s[i] >= recoveryNapPressureThreshold ? recoveryNapSlots : powerNapSlots;
    if (_napSpanEligible(
      i,
      wanted,
      result,
      original,
      contexts,
      slotStartsMs,
      s,
      cores,
      lastNapStartMs,
      lockedPrefixSlots,
      sleepBlockedSlots,
      sleepBudget,
    )) {
      return wanted;
    }
    if (wanted == powerNapSlots) {
      return 0;
    }
    final powerOk = _napSpanEligible(
      i,
      powerNapSlots,
      result,
      original,
      contexts,
      slotStartsMs,
      s,
      cores,
      lastNapStartMs,
      lockedPrefixSlots,
      sleepBlockedSlots,
      sleepBudget,
    );
    return powerOk ? powerNapSlots : 0;
  }

  /// FR-13 caffeine overlay: CAFFEINE_OK interval blocks over contiguous
  /// high-S wake slots (S > 0.65) that end by the cutoff, plus one
  /// CAFFEINE_CUTOFF point marker per core SLEEP block.
  ///
  /// The cutoff for a core sleep starting at `T` is the latest 15-min slot
  /// boundary at or before `T - fr13CutoffH(actual 0.6 mg/kg dose)`, with a
  /// 12 h CYP1A2/pregnancy floor; the residual rule keeps >=6 h before `T`. Exactly one
  /// marker is emitted per core sleep at that instant regardless of the
  /// primary state there (point-in-time marker semantics, spec §3.2) —
  /// with a ~14.2 h NORMAL cutoff the instant routinely falls inside the
  /// previous sleep block and is still the correct "no caffeine after"
  /// boundary. Clamp choice: when the raw cutoff precedes the horizon
  /// (only possible near the horizon open), the marker is clamped to the
  /// first wake slot start **before that core starts**; if none exists
  /// (horizon opens inside/just before the core), it falls back to the
  /// horizon-start slot in any state. The cutoff has already elapsed at
  /// a clamped marker, so no CAFFEINE_OK is prescribed before it and the
  /// residual rule for in-plan doses is preserved; per-core
  /// marker < core-start ordering is maintained in all cases.
  static List<ActionBlock> caffeineBlocks({
    required List<ActionType> actions,
    required List<ContextEnv> contexts,
    required List<int> slotStartsMs,
    required List<double> sleepPressureAtSlotStart,
    required CaffeineMetabolism metabolism,
    required double bodyWeightKg,
    double dailyCaffeineCapMg = 400.0,
    bool pregnantOrNursing = false,
  }) {
    final cores = coreSleepWindows(actions: actions, slotStartsMs: slotStartsMs);
    final cutoffByCoreStart = <int, int>{
      for (final core in cores)
        core.startMs: _cutoffMs(
          core.startMs,
          metabolism,
          bodyWeightKg,
          pregnantOrNursing: pregnantOrNursing,
        ),
    };
    return <ActionBlock>[
      ..._caffeineOkBlocks(
        actions,
        contexts,
        slotStartsMs,
        sleepPressureAtSlotStart,
        cores,
        cutoffByCoreStart,
        bodyWeightKg: bodyWeightKg,
        dailyCaffeineCapMg: dailyCaffeineCapMg,
      ),
      ..._caffeineCutoffBlocks(actions, contexts, slotStartsMs, cores, cutoffByCoreStart),
    ];
  }

  /// FR-12 melatonin markers for beam-placed [doses], defensively filtered:
  /// forbidden contexts dropped, >1 dose per 24 h dropped (earliest kept),
  /// doses clamped to [0.5, 3.0] mg and capped at 0.5 mg when more than 2 h
  /// before the next core SLEEP block.
  static List<ActionBlock> melatoninBlocks({
    required List<MelatoninDosePlacement> doses,
    required List<ActionType> actions,
    required List<ContextEnv> contexts,
    required List<int> slotStartsMs,
    bool? isAdvance,
  }) {
    final cores = coreSleepWindows(actions: actions, slotStartsMs: slotStartsMs);
    final sorted = List<MelatoninDosePlacement>.of(doses)
      ..sort((a, b) => a.slotIndex.compareTo(b.slotIndex));
    final blocks = <ActionBlock>[];
    int? lastKeptStartMs;
    for (final dose in sorted) {
      final block = _melatoninBlock(
        dose,
        actions,
        contexts,
        slotStartsMs,
        cores,
        lastKeptStartMs,
        isAdvance: isAdvance,
      );
      if (block == null) {
        continue;
      }
      blocks.add(block);
      lastKeptStartMs = block.startUtcMs;
    }
    return blocks;
  }

  static List<_Run> _runs(List<ActionType> actions, {int startOffset = 0}) {
    final runs = <_Run>[];
    var i = startOffset;
    while (i < actions.length) {
      var j = i + 1;
      while (j < actions.length && actions[j] == actions[i]) {
        j++;
      }
      runs.add(_Run(action: actions[i], start: i, length: j - i));
      i = j;
    }
    return runs;
  }

  static bool _smoothOnePass(
    List<ActionType> actions,
    List<ContextEnv> contexts,
    int locked,
    Set<int> sleepBlockedSlots,
    Set<int> protectedSlots,
    List<bool> sleepAllowed,
    List<bool> inSleepOpportunity,
    SleepBudget sleepBudget,
  ) {
    final runs = _runs(actions, startOffset: locked);
    for (var r = 0; r < runs.length; r++) {
      final run = runs[r];
      if (run.length >= 4 || _runIsProtected(run, protectedSlots)) {
        continue;
      }
      final replacement = _replacementFor(
        actions,
        runs,
        r,
        contexts,
        locked,
        sleepBlockedSlots,
        sleepAllowed,
        inSleepOpportunity,
        sleepBudget,
      );
      if (replacement == null || replacement == run.action) {
        continue;
      }
      for (var i = run.start; i < run.start + run.length; i++) {
        actions[i] = replacement;
      }
      return true;
    }
    return false;
  }

  static bool _runIsProtected(_Run run, Set<int> protectedSlots) {
    for (var i = run.start; i < run.start + run.length; i++) {
      if (protectedSlots.contains(i)) {
        return true;
      }
    }
    return false;
  }

  static ActionType? _replacementFor(
    List<ActionType> actions,
    List<_Run> runs,
    int runIndex,
    List<ContextEnv> contexts,
    int locked,
    Set<int> sleepBlockedSlots,
    List<bool> sleepAllowed,
    List<bool> inSleepOpportunity,
    SleepBudget sleepBudget,
  ) {
    final run = runs[runIndex];
    final candidates = <ActionType>[];
    if (runIndex > 0 && runs[runIndex - 1].start >= locked) {
      candidates.add(runs[runIndex - 1].action);
    }
    if (runIndex + 1 < runs.length) {
      candidates.add(runs[runIndex + 1].action);
    }
    candidates.add(ActionType.neutral);
    for (final candidate in candidates) {
      if (_allowedAtRun(
        candidate,
        actions,
        run,
        contexts,
        sleepBlockedSlots,
        sleepAllowed,
        inSleepOpportunity,
        sleepBudget,
      )) {
        return candidate;
      }
    }
    return null;
  }

  static bool _allowedAtRun(
    ActionType candidate,
    List<ActionType> actions,
    _Run run,
    List<ContextEnv> contexts,
    Set<int> sleepBlockedSlots,
    List<bool> sleepAllowed,
    List<bool> inSleepOpportunity,
    SleepBudget sleepBudget,
  ) {
    if (candidate != ActionType.sleep) {
      return true;
    }
    if (!_sleepFlipSlotsAllowed(
      run,
      contexts,
      sleepBlockedSlots,
      sleepAllowed,
      inSleepOpportunity,
    )) {
      return false;
    }
    return _sleepCapsAllowRun(actions, run, sleepBudget);
  }

  static bool _sleepFlipSlotsAllowed(
    _Run run,
    List<ContextEnv> contexts,
    Set<int> sleepBlockedSlots,
    List<bool> sleepAllowed,
    List<bool> inSleepOpportunity,
  ) {
    for (var i = run.start; i < run.start + run.length; i++) {
      if (ContextMask.sleepForbidden(contexts[i]) ||
          sleepBlockedSlots.contains(i) ||
          !sleepAllowed[i] ||
          !inSleepOpportunity[i]) {
        return false;
      }
    }
    return true;
  }

  static bool _sleepCapsAllowRun(List<ActionType> actions, _Run run, SleepBudget budget) {
    var left = run.start - 1;
    while (left >= 0 && actions[left] == ActionType.sleep) {
      left--;
    }
    var right = run.start + run.length;
    while (right < actions.length && actions[right] == ActionType.sleep) {
      right++;
    }
    if (right - left - 1 > budget.maxContinuousSleepSlots) {
      return false;
    }
    return _rollingCapAllowRun(actions, run, budget.maxRolling24hSleepSlots);
  }

  static bool _rollingCapAllowRun(List<ActionType> actions, _Run run, int maxRolling) {
    final firstStart = math.max(0, run.start - (rollingSleepWindowSlots - 1));
    final lastStart = math.min(run.start + run.length - 1, actions.length - 1);
    for (var start = firstStart; start <= lastStart; start++) {
      final end = math.min(actions.length, start + rollingSleepWindowSlots);
      if (_asleepCountInWindow(actions, run, start, end) > maxRolling) {
        return false;
      }
    }
    return true;
  }

  static int _asleepCountInWindow(List<ActionType> actions, _Run run, int start, int end) {
    var count = 0;
    for (var i = start; i < end; i++) {
      if ((i >= run.start && i < run.start + run.length) ||
          actions[i] == ActionType.sleep ||
          actions[i] == ActionType.nap) {
        count++;
      }
    }
    return count;
  }

  static bool _napSpanEligible(
    int startIdx,
    int spanSlots,
    List<ActionType> result,
    List<ActionType> original,
    List<ContextEnv> contexts,
    List<int> slotStartsMs,
    List<double> s,
    List<CoreSleepWindow> cores,
    int? lastNapStartMs,
    int lockedPrefixSlots,
    Set<int> sleepBlockedSlots,
    SleepBudget sleepBudget,
  ) {
    final endIdx = startIdx + spanSlots;
    if (endIdx > original.length) {
      return false;
    }
    if (result[startIdx] != ActionType.neutral) {
      return false;
    }
    for (var k = startIdx; k < endIdx; k++) {
      if (result[k] != ActionType.neutral ||
          original[k] != ActionType.neutral ||
          ContextMask.sleepForbidden(contexts[k]) ||
          sleepBlockedSlots.contains(k)) {
        return false;
      }
    }
    if (!_hasFourNeutralEachSideOfSpan(original, startIdx, endIdx, lockedPrefixSlots)) {
      return false;
    }
    if (s[startIdx] <= highSleepPressureThreshold) {
      return false;
    }
    final napEndMs = slotStartsMs[endIdx - 1] + slotMs;
    final nextCore = _nextCoreStartMs(cores, slotStartsMs[startIdx]);
    if (nextCore != null && napEndMs > nextCore - 4 * _hourMs) {
      return false;
    }
    if (lastNapStartMs != null && slotStartsMs[startIdx] - lastNapStartMs < 4 * _hourMs) {
      return false;
    }
    // Rolling accounting must include naps already written into `result` by
    // earlier iterations, not just the pre-insertion `original` snapshot.
    return _napSpanWithinRollingCap(
      result,
      startIdx,
      spanSlots,
      sleepBudget.maxRolling24hSleepSlots,
    );
  }

  static bool _napSpanWithinRollingCap(
    List<ActionType> actions,
    int startIdx,
    int spanSlots,
    int maxRollingSlots,
  ) {
    final firstStart = math.max(0, startIdx - (rollingSleepWindowSlots - 1));
    final lastStart = math.min(startIdx + spanSlots - 1, actions.length - 1);
    for (var start = firstStart; start <= lastStart; start++) {
      final end = math.min(actions.length, start + rollingSleepWindowSlots);
      if (_napAsleepCount(actions, startIdx, spanSlots, start, end) > maxRollingSlots) {
        return false;
      }
    }
    return true;
  }

  static int _napAsleepCount(
    List<ActionType> actions,
    int napIndex,
    int spanSlots,
    int start,
    int end,
  ) {
    var count = 0;
    for (var i = start; i < end; i++) {
      final action = actions[i];
      if ((i >= napIndex && i < napIndex + spanSlots) ||
          action == ActionType.sleep ||
          action == ActionType.nap) {
        count++;
      }
    }
    return count;
  }

  /// The freeze boundary is a run break for emitted blocks (the solver
  /// splits primary runs at `lockedPrefixSlots`), so the left neighbours
  /// must be unlocked slots: a nap starting near the boundary would
  /// otherwise leave a short emitted NEUTRAL fragment before it.
  static bool _hasFourNeutralEachSideOfSpan(
    List<ActionType> actions,
    int startIdx,
    int endIdxExclusive,
    int lockedPrefixSlots,
  ) {
    if (startIdx - 4 < lockedPrefixSlots || endIdxExclusive + 4 > actions.length) {
      return false;
    }
    for (var offset = 1; offset <= 4; offset++) {
      if (actions[startIdx - offset] != ActionType.neutral ||
          actions[endIdxExclusive + offset - 1] != ActionType.neutral) {
        return false;
      }
    }
    return true;
  }

  static int? _nextCoreStartMs(List<CoreSleepWindow> cores, int fromMs) {
    for (final core in cores) {
      if (core.startMs > fromMs) {
        return core.startMs;
      }
    }
    return null;
  }

  static int _cutoffMs(
    int coreStartMs,
    CaffeineMetabolism metabolism,
    double bodyWeightKg, {
    bool pregnantOrNursing = false,
  }) {
    final doseMg = SleepCaffeine.recommendedDoseMg(bodyWeightKg);
    var cutoffH = SleepCaffeine.fr13CutoffH(
      doseMg: doseMg,
      metabolism: metabolism,
      bodyWeightKg: bodyWeightKg,
    );
    if (metabolism == CaffeineMetabolism.cyp1a2Inhibited ||
        metabolism == CaffeineMetabolism.pregnancy ||
        pregnantOrNursing) {
      if (cutoffH < 12) {
        cutoffH = 12;
      }
    }
    final rawMs = coreStartMs - (cutoffH * _hourMs).round();
    return (rawMs ~/ slotMs) * slotMs;
  }

  static bool _isWake(ActionType action) =>
      action == ActionType.seekLight ||
      action == ActionType.avoidLight ||
      action == ActionType.neutral;

  static List<ActionBlock> _caffeineOkBlocks(
    List<ActionType> actions,
    List<ContextEnv> contexts,
    List<int> slotStartsMs,
    List<double> s,
    List<CoreSleepWindow> cores,
    Map<int, int> cutoffByCoreStart, {
    double bodyWeightKg = SleepCaffeine.defaultBodyWeightKg,
    double dailyCaffeineCapMg = 400.0,
  }) {
    final blocks = <ActionBlock>[];
    final doseMg = SleepCaffeine.recommendedDoseMg(bodyWeightKg);
    final minDoseMg = SleepCaffeine.recommendedMinDoseMg(bodyWeightKg);
    final history = <int>[];
    var lastDoseMs = -86400000;
    int? runStartSlot;
    for (var i = 0; i < actions.length; i++) {
      final tMs = slotStartsMs[i];
      history.removeWhere((prevMs) => tMs - prevMs >= 86400000);
      if (!_caffeineOkAt(i, actions, slotStartsMs, s, cores, cutoffByCoreStart)) {
        runStartSlot = _flushCaffeineOk(
          blocks,
          contexts,
          slotStartsMs,
          runStartSlot,
          i,
          minDoseMg,
          doseMg,
        );
        continue;
      }
      final step = _advancePostPassCaffeine(
        blocks: blocks,
        contexts: contexts,
        slotStartsMs: slotStartsMs,
        history: history,
        runStartSlot: runStartSlot,
        i: i,
        tMs: tMs,
        lastDoseMs: lastDoseMs,
        minDoseMg: minDoseMg,
        doseMg: doseMg,
        capMg: dailyCaffeineCapMg,
      );
      runStartSlot = step.runStartSlot;
      lastDoseMs = step.lastDoseMs;
    }
    _flushCaffeineOk(
      blocks,
      contexts,
      slotStartsMs,
      runStartSlot,
      actions.length,
      minDoseMg,
      doseMg,
    );
    return blocks;
  }

  static ({int? runStartSlot, int lastDoseMs}) _advancePostPassCaffeine({
    required List<ActionBlock> blocks,
    required List<ContextEnv> contexts,
    required List<int> slotStartsMs,
    required List<int> history,
    required int? runStartSlot,
    required int i,
    required int tMs,
    required int lastDoseMs,
    required double minDoseMg,
    required double doseMg,
    required double capMg,
  }) {
    final envChanged = runStartSlot != null && contexts[i] != contexts[runStartSlot];
    final needsDose = runStartSlot == null || envChanged || tMs - lastDoseMs >= 2 * _hourMs;
    if (needsDose && (history.length + 1) * doseMg > capMg + 1e-6) {
      _flushCaffeineOk(blocks, contexts, slotStartsMs, runStartSlot, i, minDoseMg, doseMg);
      return (runStartSlot: null, lastDoseMs: lastDoseMs);
    }
    if (needsDose) history.add(tMs);
    final nextStart = envChanged
        ? (_flushCaffeineOk(blocks, contexts, slotStartsMs, runStartSlot, i, minDoseMg, doseMg) ??
              i)
        : (runStartSlot ?? i);
    return (runStartSlot: nextStart, lastDoseMs: needsDose ? tMs : lastDoseMs);
  }

  static int? _flushCaffeineOk(
    List<ActionBlock> blocks,
    List<ContextEnv> contexts,
    List<int> slotStartsMs,
    int? runStartSlot,
    int endSlotExclusive,
    double minDoseMg,
    double maxDoseMg,
  ) {
    if (runStartSlot != null) {
      blocks.add(
        _buildCaffeineOkBlock(
          contexts,
          slotStartsMs,
          runStartSlot,
          endSlotExclusive,
          minDoseMg,
          maxDoseMg,
        ),
      );
    }
    return null;
  }

  static ActionBlock _buildCaffeineOkBlock(
    List<ContextEnv> contexts,
    List<int> slotStartsMs,
    int startSlot,
    int endSlotExclusive,
    double minDoseMg,
    double maxDoseMg,
  ) => ActionBlock(
    startUtcMs: slotStartsMs[startSlot],
    endUtcMs: slotStartsMs[endSlotExclusive - 1] + slotMs,
    type: ActionType.caffeineOk,
    contextEnv: contexts[startSlot],
    guidanceCode: caffeineOkGuidance,
    priority: 2,
    doseMgMin: minDoseMg,
    doseMgMax: maxDoseMg,
  );

  static bool _caffeineOkAt(
    int i,
    List<ActionType> actions,
    List<int> slotStartsMs,
    List<double> s,
    List<CoreSleepWindow> cores,
    Map<int, int> cutoffByCoreStart,
  ) {
    if (!_isWake(actions[i])) {
      return false;
    }
    final nextCore = _nextCoreStartMs(cores, slotStartsMs[i]);
    if (nextCore == null) {
      return true;
    }
    final cutoff = cutoffByCoreStart[nextCore];
    return cutoff == null || slotStartsMs[i] < cutoff;
  }

  static List<ActionBlock> _caffeineCutoffBlocks(
    List<ActionType> actions,
    List<ContextEnv> contexts,
    List<int> slotStartsMs,
    List<CoreSleepWindow> cores,
    Map<int, int> cutoffByCoreStart,
  ) {
    final blocks = <ActionBlock>[];
    for (final core in cores) {
      final rawMs = cutoffByCoreStart[core.startMs]!;
      final (markerMs, idx) = _cutoffPlacement(rawMs, actions, slotStartsMs, core.startMs);
      blocks.add(
        ActionBlock(
          startUtcMs: markerMs,
          endUtcMs: markerMs,
          type: ActionType.caffeineCutoff,
          contextEnv: contexts[idx],
          guidanceCode: caffeineCutoffGuidance,
          priority: 2,
        ),
      );
    }
    return blocks;
  }

  /// Marker instant + context slot index for one core sleep: the raw cutoff
  /// instant (any primary state), clamped when the raw instant precedes the
  /// horizon. The clamp target is the first wake slot **before this core
  /// starts** — searching the whole horizon could place this core's marker
  /// after its own start (and after the next core's raw marker), breaking
  /// marker↔core monotonicity for sorted-pairing consumers. When no wake
  /// slot precedes the core (horizon opens inside/just before it), fall
  /// back to the horizon-start slot in any state, consistent with emitting
  /// point markers inside sleep blocks.
  static (int, int) _cutoffPlacement(
    int rawMs,
    List<ActionType> actions,
    List<int> slotStartsMs,
    int coreStartMs,
  ) {
    if (rawMs >= slotStartsMs.first) {
      final idx = ((rawMs - slotStartsMs.first) ~/ slotMs).clamp(0, slotStartsMs.length - 1);
      return (rawMs, idx);
    }
    var idx = 0;
    for (var i = 0; i < actions.length; i++) {
      if (slotStartsMs[i] < coreStartMs && _isWake(actions[i])) {
        idx = i;
        break;
      }
    }
    return (slotStartsMs[idx], idx);
  }

  static ActionBlock? _melatoninBlock(
    MelatoninDosePlacement dose,
    List<ActionType> actions,
    List<ContextEnv> contexts,
    List<int> slotStartsMs,
    List<CoreSleepWindow> cores,
    int? lastKeptStartMs, {
    bool? isAdvance,
  }) {
    final i = dose.slotIndex;
    if (!_melatoninSlotAllowed(i, actions, contexts, slotStartsMs)) {
      return null;
    }
    final startMs = slotStartsMs[i];
    if (lastKeptStartMs != null && startMs - lastKeptStartMs < 24 * _hourMs) {
      return null;
    }
    final nextCore = _nextCoreStartMs(cores, startMs);
    final resolved = _resolveMelatoninDoseMode(dose.doseMg, nextCore, startMs, isAdvance);
    if (resolved == null) {
      return null;
    }
    return ActionBlock(
      startUtcMs: startMs,
      endUtcMs: startMs,
      type: ActionType.melatonin,
      contextEnv: contexts[i],
      guidanceCode: melatoninGuidance,
      priority: 2,
      doseMgMin: resolved.mg,
      doseMgMax: resolved.mg,
      melatoninMode: resolved.mode,
    );
  }

  static bool _melatoninSlotAllowed(
    int i,
    List<ActionType> actions,
    List<ContextEnv> contexts,
    List<int> slotStartsMs,
  ) {
    if (i < 0 || i >= slotStartsMs.length) return false;
    if (ContextMask.melatoninForbidden(contexts[i])) return false;
    return actions[i] != ActionType.sleep && actions[i] != ActionType.nap;
  }

  static ({double mg, MelatoninMode? mode})? _resolveMelatoninDoseMode(
    double rawDoseMg,
    int? nextCore,
    int startMs,
    bool? isAdvance,
  ) {
    final mg = rawDoseMg.clamp(0.5, 3.0);
    final untilCoreMs = nextCore == null ? null : nextCore - startMs;
    if (isAdvance == false) return _resolveDelayDose(mg, untilCoreMs);
    if (isAdvance == true) return _resolveAdvanceDose(mg, untilCoreMs);
    return (mg: _capLegacyDose(mg, untilCoreMs), mode: null);
  }

  static ({double mg, MelatoninMode? mode})? _resolveDelayDose(double mg, int? untilCoreMs) {
    if (untilCoreMs == null || untilCoreMs > _hourMs) return null;
    return (mg: mg, mode: MelatoninMode.soporific);
  }

  static ({double mg, MelatoninMode? mode})? _resolveAdvanceDose(double mg, int? untilCoreMs) {
    if (untilCoreMs != null && untilCoreMs <= _hourMs) {
      if (untilCoreMs >= 30 * 60000) return (mg: mg, mode: MelatoninMode.combined);
      return null;
    }
    return (mg: 0.5, mode: MelatoninMode.chronobiotic);
  }

  static double _capLegacyDose(double mg, int? untilCoreMs) {
    if (mg > 0.5 && (untilCoreMs == null || untilCoreMs > 2 * _hourMs)) return 0.5;
    return mg;
  }
}
