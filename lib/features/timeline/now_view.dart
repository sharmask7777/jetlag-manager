import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/features/timeline/plan_visual.dart';
import 'package:material_ui/material_ui.dart';

/// What the Now view shows for one instant: the primary block covering
/// `now`, the next primary block after it, and whether the plan is over.
final class NowViewData {
  const new({required this.current, required this.next, required this.finished, this.peakFatigue});

  /// Primary (priority 1) block with `start <= now < end`, or null when
  /// `now` sits before the horizon or after it.
  final ActionBlock? current;

  /// First primary block starting after `now`, or null.
  final ActionBlock? next;

  /// True once `now` is at/past the last primary block's end.
  final bool finished;

  /// Active `PEAK_FATIGUE` overlay at `now`, if any.
  final ActionBlock? peakFatigue;
}

/// Pure Now-view selection over persisted [blocks] (FR-15). Only primary
/// layer (priority 1) blocks tile the decides current/next: point-in-time
/// overlays (melatonin/caffeine markers) never shadow the primary action.
/// [blocks] need not be pre-sorted.
NowViewData computeNowView(List<ActionBlock> blocks, int nowMs) {
  final primaries = blocks.where((block) => block.priority == 1).toList()
    ..sort((a, b) => a.startUtcMs.compareTo(b.startUtcMs));
  if (primaries.isEmpty) {
    return const NowViewData(current: null, next: null, finished: false);
  }
  ActionBlock? current;
  ActionBlock? next;
  for (final block in primaries) {
    if (block.startUtcMs <= nowMs && nowMs < block.endUtcMs) {
      current = block;
    }
    if (next == null && block.startUtcMs > nowMs) {
      next = block;
    }
  }
  ActionBlock? peakFatigue;
  for (final block in blocks) {
    if (block.actionType == 'PEAK_FATIGUE' && block.startUtcMs <= nowMs && nowMs < block.endUtcMs) {
      peakFatigue = block;
      break;
    }
  }
  final finished = nowMs >= primaries.last.endUtcMs;
  return NowViewData(current: current, next: next, finished: finished, peakFatigue: peakFatigue);
}

/// Elapsed fraction of [block] at [nowMs], clamped to `[0, 1]`;
/// zero-length blocks report 0.
double nowProgressFraction(ActionBlock block, int nowMs) {
  final total = block.endUtcMs - block.startUtcMs;
  if (total <= 0) {
    return 0;
  }
  return ((nowMs - block.startUtcMs) / total).clamp(0.0, 1.0);
}

/// `"<prefix> in …"` countdown text for [remaining]: days and remaining
/// whole hours once a day component exists (`starts in 367 d 1 h`), else
/// whole hours and remaining whole minutes (`ends in 1 h 20 min`,
/// `starts in 45 min`). Zero and negative durations read `"<prefix> now"`.
String formatDurationCountdown(Duration remaining, {String prefix = 'ends'}) {
  final clamped = remaining.isNegative ? Duration.zero : remaining;
  final days = clamped.inDays;
  final hours = clamped.inHours % 24;
  final minutes = clamped.inMinutes % 60;
  if (days > 0) {
    return hours > 0 ? '$prefix in $days d $hours h' : '$prefix in $days d';
  }
  if (hours > 0 && minutes > 0) return '$prefix in $hours h $minutes min';
  if (hours > 0) return '$prefix in $hours h';
  if (minutes > 0) return '$prefix in $minutes min';
  return '$prefix now';
}

/// The Now view (FR-15, visual upgrade): one big card colored by the
/// current action with a large icon, progress through the block, and a
/// countdown, plus the next-action strip below. The legacy Semantics ids
/// (`now_current_action`, `now_next_action`) root the cards so existing
/// flows keep working. [labelFor] renders a block's time range in the
/// timeline's active display zone; UTC instants themselves never change.
class NowView extends StatelessWidget {
  const new({
    required this.blocks,
    required this.nowMs,
    required this.labelFor,
    required this.onTapBlock,
    this.lightRestricted = false,
    super.key,
  });

  final List<ActionBlock> blocks;
  final int nowMs;
  final String Function(ActionBlock) labelFor;
  final void Function(ActionBlock) onTapBlock;
  final bool lightRestricted;

  Color _cardColor(BuildContext context, ActionBlock? block) {
    if (block == null) {
      return Theme.of(context).colorScheme.surfaceContainerHighest;
    }
    final colored = planActionColor(block.actionType, Theme.of(context).brightness);
    // NEUTRAL fills are transparent by design; the card needs a surface.
    return colored == Colors.transparent
        ? Theme.of(context).colorScheme.surfaceContainerHighest
        : colored;
  }

  Color _foreground(BuildContext context, ActionBlock? block) {
    if (block == null) {
      return Theme.of(context).colorScheme.onSurface;
    }
    final colored = planActionColor(block.actionType, Theme.of(context).brightness);
    return colored == Colors.transparent
        ? Theme.of(context).colorScheme.onSurface
        : planActionOnColor(block.actionType, Theme.of(context).brightness);
  }

  String? _countdownFor(ActionBlock? block, {required bool isCurrent}) {
    if (block == null) {
      return null;
    }
    if (isCurrent) {
      return formatDurationCountdown(Duration(milliseconds: block.endUtcMs - nowMs));
    }
    return formatDurationCountdown(
      Duration(milliseconds: block.startUtcMs - nowMs),
      prefix: 'starts',
    );
  }

  Widget _actionCard({
    required BuildContext context,
    required String semanticsId,
    required String heading,
    required ActionBlock? block,
    required String emptyTitle,
    required bool showProgress,
    required String? countdown,
  }) {
    final foreground = _foreground(context, block);
    final icon = block == null ? Icons.schedule : planActionIcon(block.actionType);
    return Semantics(
      identifier: semanticsId,
      child: Card(
        color: _cardColor(context, block),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: block == null ? null : () => onTapBlock(block),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 48, color: foreground),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            heading,
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(color: foreground.withValues(alpha: 0.8)),
                          ),
                          Text(
                            block == null
                                ? emptyTitle
                                : planActionLabel(
                                    block.actionType,
                                    lightRestricted: lightRestricted,
                                  ),
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(color: foreground),
                          ),
                          if (block != null) ...[
                            Text(
                              '${planContextLabel(block.contextEnv)} · ${labelFor(block)}',
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(color: foreground),
                            ),
                            if (countdown != null)
                              Text(
                                countdown,
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(color: foreground, fontWeight: FontWeight.w600),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                if (showProgress && block != null) ...[
                  const SizedBox(height: 12),
                  Semantics(
                    identifier: 'now_progress',
                    label: 'Progress through current block',
                    child: LinearProgressIndicator(
                      value: nowProgressFraction(block, nowMs),
                      color: foreground,
                      backgroundColor: foreground.withValues(alpha: 0.25),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _finishedCard(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      identifier: 'now_current_action',
      child: Card(
        color: scheme.surfaceContainerHighest,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(Icons.check_circle, size: 48, color: scheme.primary),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Plan complete', style: Theme.of(context).textTheme.titleLarge),
                    const Text('Your plan has finished. Safe travels!'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final view = computeNowView(blocks, nowMs);
    if (view.finished) {
      return _finishedCard(context);
    }
    final fatigue = view.peakFatigue;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (fatigue != null)
          Semantics(
            identifier: 'now_peak_fatigue_banner',
            child: Card(
              color: const Color(0xFFD32F2F),
              child: InkWell(
                onTap: () => onTapBlock(fatigue),
                child: const Padding(
                  padding: EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Icon(Icons.warning_amber_rounded, color: Colors.white),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Peak fatigue window — avoid driving or high-risk tasks',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        _actionCard(
          context: context,
          semanticsId: 'now_current_action',
          heading: 'Now',
          block: view.current,
          emptyTitle: 'No current action',
          showProgress: view.current != null,
          countdown: _countdownFor(view.current, isCurrent: true),
        ),
        _actionCard(
          context: context,
          semanticsId: 'now_next_action',
          heading: 'Next',
          block: view.next,
          emptyTitle: 'No further actions',
          showProgress: false,
          countdown: _countdownFor(view.next, isCurrent: false),
        ),
      ],
    );
  }
}
