import 'dart:async';

import 'package:circadian_engine/circadian_engine.dart' as eng;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:jetlag_manager/core/plan_controller.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/repositories/repository_support.dart';
import 'package:jetlag_manager/features/onboarding/melatonin_consent.dart';
import 'package:material_ui/material_ui.dart';

/// Runs generation with the sheet's settings. Returns null on success (the
/// sheet pops) or a user-facing error message (the sheet stays open and
/// shows it). Implemented by the timeline screen over [PlanController].
typedef GeneratePlanCallback = Future<String?> Function(PlanSettings settings);

/// Persists a freshly acknowledged melatonin consent timestamp (FR-12) on
/// the profile, preserving every other profile field.
typedef ConsentGrantedCallback = Future<void> Function(int consentMs);

/// Presents the generate-confirm sheet (FR-02) and returns true when a plan
/// was generated, false/null when cancelled.
Future<bool?> showGeneratePlanSheet(
  BuildContext context, {
  required UserProfile profile,
  required NowUtcMsProvider nowUtcMs,
  required ConsentGrantedCallback onConsentGranted,
  required GeneratePlanCallback onGenerate,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (context) => GeneratePlanSheet(
      profile: profile,
      nowUtcMs: nowUtcMs,
      onConsentGranted: onConsentGranted,
      onGenerate: onGenerate,
    ),
  );
}

/// Generate-confirm sheet: the four intervention toggles (FR-02) plus the
/// quick-turnaround override (FR-14), initialised from the profile defaults
/// and editable for this plan only. The override is always visible; the
/// engine ignores it on trips that are not quick-turnaround eligible.
/// Turning melatonin on without a stored consent routes to the Task 8
/// contraindication sheet; declining keeps it off, and confirming with
/// melatonin still unconsented is blocked with a pointer to the profile
/// edit. The controller re-checks consent before solving (defence in depth).
class GeneratePlanSheet extends ConsumerStatefulWidget {
  const new({
    required this.profile,
    required this.nowUtcMs,
    required this.onConsentGranted,
    required this.onGenerate,
    super.key,
  });

  final UserProfile profile;
  final NowUtcMsProvider nowUtcMs;
  final ConsentGrantedCallback onConsentGranted;
  final GeneratePlanCallback onGenerate;

  @override
  ConsumerState<GeneratePlanSheet> createState() => _GeneratePlanSheetState();
}

class _GeneratePlanSheetState extends ConsumerState<GeneratePlanSheet> {
  late bool _useMelatonin;
  late bool _useCaffeine;
  late bool _usePreTravel;
  late bool _useNaps;
  late eng.QuickTurnaroundOverride _quickTurnaroundOverride;
  int? _consentUtcMs;
  bool _busy = false;
  bool _consentBlocked = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final defaults = PlanSettings.fromProfile(widget.profile);
    _useMelatonin = defaults.useMelatonin;
    _useCaffeine = defaults.useCaffeine;
    _usePreTravel = defaults.usePreTravel;
    _useNaps = defaults.useNaps;
    _quickTurnaroundOverride = defaults.quickTurnaroundOverride;
    _consentUtcMs = widget.profile.melatoninConsentUtc;
  }

  PlanSettings get _settings => PlanSettings(
    useMelatonin: _useMelatonin,
    useCaffeine: _useCaffeine,
    usePreTravel: _usePreTravel,
    useNaps: _useNaps,
    quickTurnaroundOverride: _quickTurnaroundOverride,
  );

  /// Shows the FR-12 contraindication sheet; on acknowledgement stamps the
  /// consent (persisted via [GeneratePlanSheet.onConsentGranted]) and
  /// returns true. Declining/dismissing leaves consent unset.
  Future<bool> _ensureConsent() async {
    if (_consentUtcMs != null) {
      return true;
    }
    final acknowledged = await showMelatoninConsent(context);
    if (!mounted || !acknowledged) {
      return false;
    }
    final stamp = widget.nowUtcMs();
    await widget.onConsentGranted(stamp);
    if (!mounted) {
      return false;
    }
    setState(() => _consentUtcMs = stamp);
    return true;
  }

  Future<void> _onMelatoninToggle(bool value) async {
    if (!value) {
      setState(() {
        _useMelatonin = false;
        _consentBlocked = false;
      });
      return;
    }
    if (await _ensureConsent()) {
      setState(() {
        _useMelatonin = true;
        _consentBlocked = false;
      });
    }
  }

  void _setCaffeine(bool value) => setState(() => _useCaffeine = value);

  void _setPreTravel(bool value) => setState(() => _usePreTravel = value);

  void _setNaps(bool value) => setState(() => _useNaps = value);

  Future<void> _confirm() async {
    if (_busy) {
      return;
    }
    if (_useMelatonin && _consentUtcMs == null) {
      if (!await _ensureConsent()) {
        if (mounted) {
          setState(() => _consentBlocked = true);
        }
        return;
      }
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    // Notification permission (design §5a.1): one-time explainer + OS
    // prompt on Allow, BEFORE solving so the post-generation reconcile
    // sees the final status. The result is ignored for generation —
    // declining/dismissing/failure never blocks the plan (§2).
    try {
      await ref.read(notificationPermissionServiceProvider).ensurePermissionForGeneration(context);
    } on Object {
      // Defence in depth (the service already fails open): permission
      // trouble must never block generation.
    }
    if (!mounted) {
      return;
    }
    final error = await widget.onGenerate(_settings);
    if (!mounted) {
      return;
    }
    if (error == null) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  Widget _toggle({
    required String id,
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Semantics(
      identifier: id,
      child: SwitchListTile(title: Text(label), value: value, onChanged: onChanged),
    );
  }

  /// Quick-turnaround override (FR-14/I3): always visible. The engine
  /// only honours it on eligible quick-turnaround trips (short stay
  /// returning near the origin offset); on every other trip it is
  /// ignored and the normal strategy ships — hence the note text.
  Widget _quickTurnaroundOverrideSelector() {
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Quick turnaround strategy', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Semantics(
            identifier: 'settings_quick_turnaround_override',
            child: SegmentedButton<eng.QuickTurnaroundOverride>(
              segments: const [
                ButtonSegment<eng.QuickTurnaroundOverride>(
                  value: eng.QuickTurnaroundOverride.auto,
                  label: Text('Auto'),
                ),
                ButtonSegment<eng.QuickTurnaroundOverride>(
                  value: eng.QuickTurnaroundOverride.forceShift,
                  label: Text('Force shift'),
                ),
                ButtonSegment<eng.QuickTurnaroundOverride>(
                  value: eng.QuickTurnaroundOverride.forceAnchor,
                  label: Text('Force anchor'),
                ),
              ],
              selected: {_quickTurnaroundOverride},
              onSelectionChanged: (selection) =>
                  setState(() => _quickTurnaroundOverride = selection.first),
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Only applies to eligible quick-turnaround trips (short stay '
            'returning near your origin time zone); ignored otherwise.',
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final errorStyle = TextStyle(color: Theme.of(context).colorScheme.error);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Generate plan', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            const Text('These settings apply to this plan only.'),
            _toggle(
              id: 'settings_melatonin_toggle',
              label: 'Melatonin',
              value: _useMelatonin,
              onChanged: (value) => unawaited(_onMelatoninToggle(value)),
            ),
            _toggle(
              id: 'settings_caffeine_toggle',
              label: 'Caffeine guidance',
              value: _useCaffeine,
              onChanged: _setCaffeine,
            ),
            _toggle(
              id: 'settings_pre_travel_toggle',
              label: 'Pre-travel adjustment',
              value: _usePreTravel,
              onChanged: _setPreTravel,
            ),
            _toggle(
              id: 'settings_naps_toggle',
              label: 'Naps',
              value: _useNaps,
              onChanged: _setNaps,
            ),
            _quickTurnaroundOverrideSelector(),
            if (_consentBlocked)
              Semantics(
                identifier: 'generate_consent_blocked',
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Melatonin needs the safety acknowledgement first. '
                        'Turn it on to review the contraindications, or edit your profile.',
                        style: errorStyle,
                      ),
                      TextButton(
                        onPressed: () => context.go('/onboarding'),
                        child: const Text('Edit profile'),
                      ),
                    ],
                  ),
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  identifier: 'generate_error',
                  child: Text(_error!, style: errorStyle),
                ),
              ),
            const SizedBox(height: 16),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              overflowAlignment: OverflowBarAlignment.end,
              spacing: 8,
              overflowSpacing: 8,
              children: [
                Semantics(
                  identifier: 'generate_cancel',
                  child: TextButton(
                    onPressed: _busy ? null : () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                ),
                Semantics(
                  identifier: 'generate_confirm',
                  child: FilledButton(
                    onPressed: _busy ? null : _confirm,
                    child: const Text('Generate plan'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
