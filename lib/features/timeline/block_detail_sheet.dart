import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/features/timeline/adherence_controls.dart';
import 'package:jetlag_manager/features/timeline/plan_visual.dart';
import 'package:material_ui/material_ui.dart';

/// Exact FR-10 dark-fallback string (spec FR-10; engine `post_pass.dart`
/// carries the same constant). Every SLEEP detail sheet shows it.
const String fr10FallbackText = 'If unable to sleep, remain in darkness / keep eye mask on';

/// Asset path of the bundled English guidance copy (FR-16).
const String guidanceAssetPath = 'assets/copy/guidance_cards_en.json';

/// One education card from the guidance JSON: behavioural instruction,
/// physiological rationale ("Why now?"), practical tips, and the optional
/// explicit fallback (carried by SLEEP cards, FR-10).
final class GuidanceCard {
  const new({required this.instruction, required this.whyNow, required this.tips, this.fallback});

  final String instruction;
  final String whyNow;
  final List<String> tips;
  final String? fallback;
}

/// Parses the guidance asset JSON (`{"cards": {...}}`).
Map<String, GuidanceCard> parseGuidanceCards(String source) {
  final decoded = jsonDecode(source) as Map<String, dynamic>;
  final cards = decoded['cards'] as Map<String, dynamic>? ?? const {};
  return {
    for (final entry in cards.entries) entry.key: _parseCard(entry.value as Map<String, dynamic>),
  };
}

GuidanceCard _parseCard(Map<String, dynamic> json) {
  return GuidanceCard(
    instruction: json['instruction'] as String? ?? '',
    whyNow: json['why_now'] as String? ?? '',
    tips: [for (final tip in json['tips'] as List<dynamic>? ?? const []) tip as String],
    fallback: json['fallback'] as String?,
  );
}

/// Guidance resolution per the asset `_meta` contract, applied in order:
/// 1. context-specific composite key `<ACTION_TYPE>_<CONTEXT_ENV>`;
/// 2. the exact engine `guidanceCode`; 3. the uppercase action type.
/// Returns null when no card matches (the sheet then says so honestly).
GuidanceCard? resolveGuidanceCard(
  Map<String, GuidanceCard> cards, {
  required String guidanceCode,
  required String actionType,
  required String contextEnv,
}) {
  return cards['${actionType}_$contextEnv'] ?? cards[guidanceCode] ?? cards[actionType];
}

/// Bundled guidance cards (FR-16), loaded once from the asset bundle.
final guidanceCardsProvider = FutureProvider<Map<String, GuidanceCard>>((ref) async {
  // cache: false — the provider itself memoizes per scope; bypassing the
  // asset bundle's string cache avoids futures created in a previous
  // (test) zone being replayed into a new one.
  final source = await rootBundle.loadString(guidanceAssetPath, cache: false);
  return parseGuidanceCards(source);
});

/// The FR-10 fallback to display for a SLEEP block: the card's own fallback
/// when present, else the exact spec string. Non-SLEEP blocks show none.
String? sleepFallbackFor(ActionBlock block, GuidanceCard? card) {
  if (block.actionType != 'SLEEP') {
    return null;
  }
  return card?.fallback ?? fr10FallbackText;
}

/// Framing under the SLEEP duration line (design §5.10): the block is a
/// bounded plan window, not a target to force extra sleep.
const String sleepWindowBoundedText =
    'This is a bounded plan sleep window, not a target to sleep longer.';

/// Dynamic line for a SLEEP block (design §5.10):
/// `Scheduled sleep · <duration> h · <whenLabel / ends HH:mm>`.
///
/// [whenLabel] is the timeline's display-zone `START → END` label; direct
/// callers without one get the ending device-local `HH:mm`.
String sleepDurationLine(ActionBlock block, {String? whenLabel}) {
  final hours = (block.endUtcMs - block.startUtcMs) / Duration.millisecondsPerHour;
  final rounded = (hours * 10).round() / 10;
  final duration = rounded == rounded.roundToDouble()
      ? '${rounded.toInt()}'
      : rounded.toStringAsFixed(1);
  final when = whenLabel ?? 'ends ${_formatLocalEnd(block.endUtcMs)}';
  return 'Scheduled sleep · $duration h · $when';
}

String _formatLocalEnd(int endUtcMs) {
  final local = DateTime.fromMillisecondsSinceEpoch(endUtcMs);
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(local.hour)}:${two(local.minute)}';
}

/// Tap-to-learn detail sheet (FR-16): instruction, rationale and tips for
/// one persisted block. SLEEP blocks always carry the FR-10 fallback text
/// (FR-10) and the bounded duration/when line (design §5.10); a missing card
/// renders an honest "unavailable" message. The sheet also carries the
/// block's adherence controls (FR-18), reflecting the latest logged value
/// locally as soon as it is written.
class BlockDetailSheet extends ConsumerStatefulWidget {
  const new({
    required this.block,
    this.whenLabel,
    this.zoneLabel,
    this.lightRestricted = false,
    super.key,
  });

  final ActionBlock block;

  /// Optional display-zone label for the block span, passed by the timeline
  /// so the SLEEP line respects the active HOME/DESTINATION/AUTO mode.
  final String? whenLabel;

  /// Optional name of the active display zone (`Auto`, `Home time`,
  /// `Destination time`), appended to the context line so the sheet states
  /// which zone its times are projected into instead of implying it.
  final String? zoneLabel;

  /// Retinal disease or photosensitizing medication: replaces SEEK_LIGHT card
  /// with clinician-safe light-restriction copy (never "leave sunglasses off").
  final bool lightRestricted;

  @override
  ConsumerState<BlockDetailSheet> createState() => _BlockDetailSheetState();
}

class _BlockDetailSheetState extends ConsumerState<BlockDetailSheet> {
  late ActionBlock _current;

  @override
  void initState() {
    super.initState();
    _current = widget.block;
  }

  @override
  void didUpdateWidget(covariant BlockDetailSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.block != widget.block) {
      _current = widget.block;
    }
  }

  Widget _adherence() {
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: AdherenceControls(
        block: _current,
        onLogged: (status) =>
            setState(() => _current = _current.copyWith(adherenceStatus: Value(status))),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cardsAsync = ref.watch(guidanceCardsProvider);
    return Semantics(
      identifier: 'block_detail_sheet',
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: SingleChildScrollView(
          child: cardsAsync.when(
            loading: () => const Text('Loading guidance…'),
            error: (error, stackTrace) => _unavailable(context, null),
            data: (cards) {
              final resolved = resolveGuidanceCard(
                cards,
                guidanceCode: _current.guidanceCode,
                actionType: _current.actionType,
                contextEnv: _current.contextEnv,
              );
              final card = widget.lightRestricted && _current.actionType == 'SEEK_LIGHT'
                  ? (cards['SEEK_LIGHT_LIGHT_RESTRICTED'] ?? resolved)
                  : resolved;
              return card == null ? _unavailable(context, null) : _content(context, card);
            },
          ),
        ),
      ),
    );
  }

  List<Widget> _clinicalMetadata(BuildContext context) {
    final lines = <String>[];
    switch (_current.eyewearMode) {
      case 'NONE':
        lines.add('Eyewear: none');
      case 'CAT3_DRIVING':
        lines.add(
          'Eyewear: Category 3 driving lenses (8-18% VLT) — driving/daytime only; '
          'never Category 4 while driving or indoors.',
        );
      case 'AMBER_INDOOR_530NM':
        lines.add(
          'Eyewear: Amber indoor lenses (<530 nm) — indoors/bright spaces only; '
          'remove before walking or driving. For daytime driving use Category 3 '
          '(8-18% VLT), never Category 4.',
        );
      case 'BLACKOUT_MASK':
        lines.add('Eyewear: Opaque blackout eye mask');
    }
    switch (_current.melatoninMode) {
      case 'CHRONOBIOTIC':
        lines.add('Melatonin mode: Chronobiotic (0.5 mg IR at DLMO − 3.5 h)');
      case 'COMBINED':
        lines.add('Melatonin mode: Combined (30-60 min pre-bedtime)');
      case 'SOPORIFIC':
        lines.add('Melatonin mode: Soporific (bedtime only)');
    }
    switch (_current.napTier) {
      case 'POWER_15_MIN':
        lines.add('Nap tier: Power (15-20 min)');
      case 'RECOVERY_75_MIN':
        lines.add(
          'Nap tier: Recovery (75 min) — allow at least 30-45 min after waking '
          'before driving or safety-critical work.',
        );
    }
    if (lines.isEmpty) {
      return const [];
    }
    return [
      const SizedBox(height: 8),
      for (final line in lines)
        Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: Text(line, style: Theme.of(context).textTheme.bodySmall),
        ),
    ];
  }

  Widget? _sleepWindow(BuildContext context) {
    if (_current.actionType != 'SLEEP') {
      return null;
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            identifier: 'sleep_duration_line',
            child: Text(
              sleepDurationLine(_current, whenLabel: widget.whenLabel),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          const SizedBox(height: 4),
          const Text(sleepWindowBoundedText),
        ],
      ),
    );
  }

  /// Friendly action title plus the projected context line (context, range
  /// and active zone when supplied), shared by both sheet bodies.
  Widget _titleBlock(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          planActionLabel(_current.actionType, lightRestricted: widget.lightRestricted),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 4),
        Semantics(
          identifier: 'block_detail_context',
          child: Text(
            [
              planContextLabel(_current.contextEnv),
              if (widget.whenLabel != null) widget.whenLabel!,
              if (widget.zoneLabel != null) widget.zoneLabel!,
            ].join(' · '),
          ),
        ),
      ],
    );
  }

  Widget _unavailable(BuildContext context, GuidanceCard? card) {
    final fallback = sleepFallbackFor(_current, card);
    final sleepWindow = _sleepWindow(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _titleBlock(context),
        ?sleepWindow,
        ..._clinicalMetadata(context),
        if (_current.doseMgMin != null || _current.doseMgMax != null) ...[
          const SizedBox(height: 6),
          Text(
            _current.doseMgMin != null &&
                    _current.doseMgMax != null &&
                    _current.doseMgMin != _current.doseMgMax
                ? 'Recommended dose: ${_current.doseMgMin!.toStringAsFixed(1)}–${_current.doseMgMax!.toStringAsFixed(1)} mg'
                : 'Recommended dose: ${(_current.doseMgMax ?? _current.doseMgMin)!.toStringAsFixed(1)} mg',
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ],
        const SizedBox(height: 12),
        const Text('Guidance unavailable for this action yet.'),
        if (fallback != null) ...[const SizedBox(height: 12), Text(fallback)],
        _adherence(),
      ],
    );
  }

  Widget _content(BuildContext context, GuidanceCard card) {
    final fallback = sleepFallbackFor(_current, card);
    final showFallback = fallback != null && !card.tips.contains(fallback);
    final sleepWindow = _sleepWindow(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _titleBlock(context),
        ?sleepWindow,
        ..._clinicalMetadata(context),
        if (_current.doseMgMin != null || _current.doseMgMax != null) ...[
          const SizedBox(height: 6),
          Text(
            _current.doseMgMin != null &&
                    _current.doseMgMax != null &&
                    _current.doseMgMin != _current.doseMgMax
                ? 'Recommended dose: ${_current.doseMgMin!.toStringAsFixed(1)}–${_current.doseMgMax!.toStringAsFixed(1)} mg'
                : 'Recommended dose: ${(_current.doseMgMax ?? _current.doseMgMin)!.toStringAsFixed(1)} mg',
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ],
        const SizedBox(height: 12),
        Text(card.instruction),
        const SizedBox(height: 16),
        Text('Why now?', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Text(card.whyNow),
        if (card.tips.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('Tips', style: Theme.of(context).textTheme.titleMedium),
          for (final tip in card.tips) Text('• $tip'),
        ],
        if (showFallback) ...[const SizedBox(height: 16), Text(fallback)],
        _adherence(),
      ],
    );
  }
}

/// Opens [BlockDetailSheet] for [block] as a modal bottom sheet (FR-16).
Future<void> showBlockDetail(
  BuildContext context,
  ActionBlock block, {
  String? whenLabel,
  String? zoneLabel,
  bool lightRestricted = false,
}) {
  return showModalBottomSheet<void>(
    context: context,
    builder: (context) => BlockDetailSheet(
      block: block,
      whenLabel: whenLabel,
      zoneLabel: zoneLabel,
      lightRestricted: lightRestricted,
    ),
  );
}
