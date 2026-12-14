import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:material_ui/material_ui.dart';

/// Per-block adherence logging (FR-18): FOLLOWED / PARTIAL / SKIPPED buttons
/// writing through `PlanRepository.updateAdherence` (status + logged-ms +
/// ADHERENCE outbox row in one transaction). Logging again overwrites the
/// previous value and enqueues a fresh outbox row.
///
/// Future gate: adherence can only be logged once the block has started
/// (`start <= now` on the injected clock). For an upcoming block the
/// buttons render disabled with an explanatory note; the repository throws
/// [ArgumentError] as defense in depth if called anyway.
///
/// Semantics: every block's controls reuse the identifiers
/// `adherence_followed` / `adherence_partial` / `adherence_skipped`; the
/// block-specific context rides in the Semantics label (the mark action
/// naming the block id). Maestro flows that cannot disambiguate repeated
/// blocks should tap by the visible button text ("Followed" / "Partial" /
/// "Skipped") scoped to the on-screen block, as documented here.
class AdherenceControls extends ConsumerWidget {
  const new({required this.block, this.onLogged, super.key});

  final ActionBlock block;

  /// Called with the logged status after a successful repository write, so
  /// the host (timeline list reload, detail-sheet local state) can reflect
  /// the new value immediately.
  final ValueChanged<String>? onLogged;

  Future<void> _log(WidgetRef ref, String status) async {
    final ok = await ref.read(planRepositoryProvider).updateAdherence(block.id, status);
    if (ok) {
      onLogged?.call(status);
    }
  }

  Widget _button(String status, String label, String semanticsId, WidgetRef ref, bool enabled) {
    final selected = block.adherenceStatus == status;
    return Semantics(
      identifier: semanticsId,
      label: 'Mark $status for block ${block.id}',
      button: true,
      selected: selected,
      enabled: enabled,
      child: FilledButton.tonal(
        onPressed: enabled ? () => unawaited(_log(ref, status)) : null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (selected) ...[const Icon(Icons.check, size: 16), const SizedBox(width: 4)],
            Text(label),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final started = block.startUtcMs <= ref.watch(nowUtcMsProvider)();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (block.adherenceStatus != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text('Adherence: ${block.adherenceStatus}'),
          ),
        if (!started)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Semantics(
              identifier: 'adherence_future_note',
              child: const Text('Adherence unlocks when this block starts.'),
            ),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _button('FOLLOWED', 'Followed', 'adherence_followed', ref, started),
            _button('PARTIAL', 'Partial', 'adherence_partial', ref, started),
            _button('SKIPPED', 'Skipped', 'adherence_skipped', ref, started),
          ],
        ),
      ],
    );
  }
}
