import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:material_ui/material_ui.dart';

/// What the Now view shows for one instant: the primary block covering
/// `now`, the next primary block after it, and whether the plan is over.
final class NowViewData {
  const new({required this.current, required this.next, required this.finished});

  /// Primary (priority 1) block with `start <= now < end`, or null when
  /// `now` sits before the horizon or after it.
  final ActionBlock? current;

  /// First primary block starting after `now`, or null.
  final ActionBlock? next;

  /// True once `now` is at/past the last primary block's end.
  final bool finished;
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
  final finished = nowMs >= primaries.last.endUtcMs;
  return NowViewData(current: current, next: next, finished: finished);
}

/// The 3-hour Now view (FR-15): one-glance current action with the next
/// action below. [labelFor] renders a block's time range in the timeline's
/// active display zone; UTC instants themselves never change.
class NowView extends StatelessWidget {
  const new({
    required this.blocks,
    required this.nowMs,
    required this.labelFor,
    required this.onTapBlock,
    super.key,
  });

  final List<ActionBlock> blocks;
  final int nowMs;
  final String Function(ActionBlock) labelFor;
  final void Function(ActionBlock) onTapBlock;

  Widget _actionCard({
    required String semanticsId,
    required String heading,
    required ActionBlock? block,
    required String emptyText,
  }) {
    return Semantics(
      identifier: semanticsId,
      child: Card(
        child: ListTile(
          title: Text(heading),
          subtitle: Text(block == null ? emptyText : '${block.actionType} · ${labelFor(block)}'),
          onTap: block == null ? null : () => onTapBlock(block),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final view = computeNowView(blocks, nowMs);
    if (view.finished) {
      return Semantics(
        identifier: 'now_current_action',
        child: const Card(
          child: ListTile(
            title: Text('Plan complete'),
            subtitle: Text('Your plan has finished. Safe travels!'),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _actionCard(
          semanticsId: 'now_current_action',
          heading: 'Now',
          block: view.current,
          emptyText: 'Nothing scheduled right now',
        ),
        _actionCard(
          semanticsId: 'now_next_action',
          heading: 'Next',
          block: view.next,
          emptyText: 'No further actions',
        ),
      ],
    );
  }
}
