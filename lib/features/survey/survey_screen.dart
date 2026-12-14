import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/data/repositories/survey_repository.dart';
import 'package:material_ui/material_ui.dart';

/// Post-trip survey delay (FR-18): the survey is due 48 h after the final
/// arrival. Entry points (the timeline survey button) gate on
/// [isSurveyDue]; the screen itself never blocks — a completed trip may be
/// surveyed manually at any time (documented manual-access path).
const int surveyDelayMs = 48 * Duration.millisecondsPerHour;

/// Whether the post-trip survey is due at [nowUtcMs] for a trip whose
/// final arrival was [finalArrivalUtcMs] (FR-18 48 h rule).
bool isSurveyDue({required int nowUtcMs, required int finalArrivalUtcMs}) {
  return nowUtcMs - finalArrivalUtcMs >= surveyDelayMs;
}

/// Minimal leg projection for the survey-due computation (I8).
typedef SurveyLegSpan = ({int arrUtcMs, String status});

/// Final arrival = max arrival over NON-CANCELED legs (a canceled later
/// leg never extends the due instant); null when no leg counts.
int? finalArrivalUtcMsOf(Iterable<SurveyLegSpan> legs) {
  int? latest;
  for (final leg in legs) {
    if (leg.status != 'CANCELED' && (latest == null || leg.arrUtcMs > latest)) {
      latest = leg.arrUtcMs;
    }
  }
  return latest;
}

/// How the survey entry should present for a trip (I8):
/// * [SurveyEntryKind.due] — strictly ≥48 h past the final non-canceled
///   arrival (the FR-18 prompt);
/// * [SurveyEntryKind.manual] — a COMPLETED trip before the 48 h mark:
///   manual/early access only, labelled as such (never "due");
/// * [SurveyEntryKind.none] — no entry.
enum SurveyEntryKind { none, due, manual }

SurveyEntryKind surveyEntryKind({
  required int nowUtcMs,
  required int? finalArrivalUtcMs,
  required String tripStatus,
}) {
  if (finalArrivalUtcMs == null) {
    return SurveyEntryKind.none;
  }
  if (isSurveyDue(nowUtcMs: nowUtcMs, finalArrivalUtcMs: finalArrivalUtcMs)) {
    return SurveyEntryKind.due;
  }
  return tripStatus == 'COMPLETED' ? SurveyEntryKind.manual : SurveyEntryKind.none;
}

/// Post-trip survey screen for `/survey/:planId` (FR-18): jet-lag severity
/// (1–5 Likert), self-reported adherence %, melatonin used, and optional
/// notes. Submitting persists the row and queues it in the sync outbox
/// (SURVEY/UPSERT) via [SurveyRepository], then fire-and-forgets the
/// anonymous telemetry batch (§4.4) through the sync service.
///
/// A plan that already has a survey shows the submitted state instead of
/// the form (no duplicate responses). A missing plan is an explicit
/// not-found state, never a crash.
class SurveyScreen extends ConsumerStatefulWidget {
  const new({required this.planId, super.key});

  final String planId;

  @override
  ConsumerState<SurveyScreen> createState() => _SurveyScreenState();
}

class _SurveyScreenState extends ConsumerState<SurveyScreen> {
  final _adherenceController = TextEditingController();
  final _notesController = TextEditingController();

  bool _loading = true;
  bool _planMissing = false;
  bool _submitted = false;
  bool _submitting = false;
  int? _severity;
  bool _usedMelatonin = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _adherenceController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final plan = await ref.read(planRepositoryProvider).getPlan(widget.planId);
      if (!mounted) {
        return;
      }
      if (plan == null) {
        setState(() {
          _planMissing = true;
          _loading = false;
        });
        return;
      }
      final existing = await ref.read(surveyRepositoryProvider).latestForPlan(plan.id);
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _submitted = existing != null;
      });
    } on Object {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Could not load the survey. Please try again.';
        });
      }
    }
  }

  int? get _adherenceValue => int.tryParse(_adherenceController.text.trim());

  bool get _canSubmit {
    final adherence = _adherenceValue;
    return _severity != null &&
        adherence != null &&
        adherence >= 0 &&
        adherence <= 100 &&
        !_submitting;
  }

  /// Fire-and-forget telemetry (§4.4): the survey is already persisted and
  /// queued in the outbox, so a telemetry failure changes nothing locally.
  Future<void> _pushTelemetry() async {
    try {
      await ref.read(syncServiceProvider).pushSurveyTelemetry();
    } on Object {
      // Anonymous telemetry is best-effort by design (see SyncService docs).
    }
  }

  Future<void> _submit() async {
    final severity = _severity;
    final adherence = _adherenceValue;
    if (severity == null || adherence == null || adherence < 0 || adherence > 100) {
      setState(() => _error = 'Pick a severity and enter adherence between 0 and 100.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final notes = _notesController.text.trim();
    try {
      await ref
          .read(surveyRepositoryProvider)
          .submit(
            SurveyUpsert(
              planId: widget.planId,
              jetLagSeverity: severity,
              selfAdherencePct: adherence,
              usedMelatonin: _usedMelatonin,
              notes: notes.isEmpty ? null : notes,
            ),
          );
    } on Object {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = 'Could not save your survey. Please try again.';
        });
      }
      return;
    }
    if (!mounted) {
      return;
    }
    unawaited(_pushTelemetry());
    context.go('/trips');
  }

  Widget _severityPicker() {
    return Semantics(
      identifier: 'survey_severity',
      child: Row(
        children: [
          for (var value = 1; value <= 5; value++)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Semantics(
                identifier: 'survey_severity_$value',
                child: ChoiceChip(
                  label: Text('$value'),
                  selected: _severity == value,
                  onSelected: (_) => setState(() => _severity = value),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _form() {
    final errorStyle = TextStyle(color: Theme.of(context).colorScheme.error);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'This survey is shown 48 hours after your final arrival. '
            'You can also open it any time from a completed trip.',
          ),
          const SizedBox(height: 24),
          Text('How severe was your jet lag?', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          _severityPicker(),
          const SizedBox(height: 16),
          Semantics(
            identifier: 'survey_adherence',
            child: TextField(
              key: const ValueKey('survey_adherence'),
              controller: _adherenceController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'How closely did you follow your plan? (%)',
                helperText: '0–100',
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(height: 8),
          Semantics(
            identifier: 'survey_melatonin',
            child: SwitchListTile(
              title: const Text('I used melatonin'),
              value: _usedMelatonin,
              onChanged: (value) => setState(() => _usedMelatonin = value),
            ),
          ),
          const SizedBox(height: 8),
          Semantics(
            identifier: 'survey_notes',
            child: TextField(
              key: const ValueKey('survey_notes'),
              controller: _notesController,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Notes (optional)'),
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Semantics(
                identifier: 'survey_error',
                child: Text(_error!, style: errorStyle),
              ),
            ),
          const SizedBox(height: 24),
          Semantics(
            identifier: 'survey_submit',
            child: FilledButton(
              onPressed: _canSubmit ? () => unawaited(_submit()) : null,
              child: Text(_submitting ? 'Saving…' : 'Submit survey'),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        body: Center(
          child: Semantics(identifier: 'survey_loading', child: const Text('Loading survey…')),
        ),
      );
    }
    if (_planMissing) {
      return Scaffold(
        body: Center(
          child: Semantics(identifier: 'survey_missing', child: const Text('Plan not found')),
        ),
      );
    }
    if (_submitted) {
      return Scaffold(
        appBar: AppBar(title: const Text('Post-trip survey')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                identifier: 'survey_submitted',
                child: const Text('Thanks — your survey has been submitted.'),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => context.go('/trips'),
                child: const Text('Back to trips'),
              ),
            ],
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Post-trip survey')),
      body: _form(),
    );
  }
}
