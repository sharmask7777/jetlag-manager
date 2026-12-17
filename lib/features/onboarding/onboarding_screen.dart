import 'dart:async';

import 'package:circadian_engine/circadian_engine.dart' as eng;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:jetlag_manager/core/clinical_guard.dart';
import 'package:jetlag_manager/core/providers.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/repositories/profile_repository.dart';
import 'package:jetlag_manager/features/onboarding/melatonin_consent.dart';
import 'package:material_ui/material_ui.dart';

/// Medical notice shown (and enforced at save) when the entered age is under
/// 18 (FR-01): jet lag interventions are adults-only in this app.
const under18NoticeText =
    'This app is for adults aged 18 and over. Jet lag interventions are not '
    'available for under-18s — please consult a healthcare professional for '
    'medical advice.';

/// Inline validation error for a habitual sleep window outside 4-12 h
/// (design §5.1/§5.10, FR-01/FR-02), consistent with `eng.isValidSleepWindow`.
const sleepWindowErrorText = 'Sleep window must be between 4 and 12 hours.';

/// Chronotype bands (FR-01), mirroring the `user_profiles.chronotype` CHECK.
/// Kept local to the app layer (the DB stores these strings verbatim);
/// `PlanController` maps them onto the engine enums at generation time.
enum ChronotypeChoice {
  extremeMorning(dbValue: 'EXTREME_MORNING', label: 'Extreme morning'),
  moderateMorning(dbValue: 'MODERATE_MORNING', label: 'Moderate morning'),
  intermediate(dbValue: 'INTERMEDIATE', label: 'Intermediate'),
  moderateEvening(dbValue: 'MODERATE_EVENING', label: 'Moderate evening'),
  extremeEvening(dbValue: 'EXTREME_EVENING', label: 'Extreme evening');

  new({required this.dbValue, required this.label});

  final String dbValue;
  final String label;
}

/// Sex values (FR-01), mirroring the `user_profiles.sex` CHECK.
enum SexChoice {
  female(dbValue: 'FEMALE', label: 'Female'),
  male(dbValue: 'MALE', label: 'Male'),
  otherUnspecified(dbValue: 'OTHER_UNSPECIFIED', label: 'Other / unspecified');

  new({required this.dbValue, required this.label});

  final String dbValue;
  final String label;
}

/// Caffeine metabolizer phenotypes (FR-13), mirroring the schema CHECK.
enum CaffeineMetabolismChoice {
  fast(dbValue: 'FAST', label: 'Fast'),
  normal(dbValue: 'NORMAL', label: 'Normal'),
  slow(dbValue: 'SLOW', label: 'Slow'),
  cyp1a2Inhibited(dbValue: 'CYP1A2_INHIBITED', label: 'Oral contraceptives / CYP1A2'),
  pregnancy(dbValue: 'PREGNANCY', label: 'Pregnancy (caffeine 12 h)');

  new({required this.dbValue, required this.label});

  final String dbValue;
  final String label;
}

/// Display timezone modes (FR-15), mirroring the schema CHECK.
enum DisplayTzModeChoice {
  home(dbValue: 'HOME', label: 'Home time'),
  destination(dbValue: 'DESTINATION', label: 'Destination time'),
  auto(dbValue: 'AUTO', label: 'Auto');

  new({required this.dbValue, required this.label});

  final String dbValue;
  final String label;
}

final _timePattern = RegExp(r'^(\d{2}):(\d{2})$');

/// Parses an `HH:mm` clock reading into minutes since midnight (0–1439, the
/// `sleep_start_min`/`sleep_end_min` range), or null when malformed or out
/// of range. Strictly two-digit fields: `7:00` and `23:60` are both invalid.
int? _parseMinutes(String text) {
  final match = _timePattern.firstMatch(text.trim());
  if (match == null) {
    return null;
  }
  final hour = int.parse(match.group(1)!);
  final minute = int.parse(match.group(2)!);
  if (hour > 23 || minute > 59) {
    return null;
  }
  return hour * 60 + minute;
}

/// Formats minutes since midnight as a zero-padded `HH:mm` reading.
String _formatMinutes(int minutes) {
  final hour = (minutes ~/ 60).toString().padLeft(2, '0');
  final minute = (minutes % 60).toString().padLeft(2, '0');
  return '$hour:$minute';
}

String? _validateAge(String? value) {
  final text = value?.trim() ?? '';
  if (text.isEmpty) {
    return 'Enter your age';
  }
  final age = int.tryParse(text);
  if (age == null || age > 100) {
    return 'Age must be between 18 and 100';
  }
  if (age < 18) {
    return under18NoticeText;
  }
  return null;
}

String? _validateSleepTime(String? value) =>
    _parseMinutes(value ?? '') == null ? 'Enter time as HH:mm (00:00-23:59)' : null;

String? _validateWeight(String? value) {
  final parsed = double.tryParse((value ?? '').trim());
  if (parsed == null || !parsed.isFinite || parsed <= 0 || parsed > 500) {
    return 'Body weight must be a positive number (kg)';
  }
  return null;
}

String? _validateHabitualCaffeine(String? value) {
  final parsed = double.tryParse((value ?? '').trim());
  if (parsed == null || !parsed.isFinite || parsed < 0) {
    return 'Habitual caffeine must be 0 or more (mg)';
  }
  return null;
}

String? _validateMeq(String? value) {
  final text = (value ?? '').trim();
  if (text.isEmpty) {
    return null;
  }
  final parsed = int.tryParse(text);
  if (parsed == null || parsed < 16 || parsed > 86) {
    return 'MEQ score must be between 16 and 86';
  }
  return null;
}

bool _isUnder18Text(String text) {
  final age = int.tryParse(text.trim());
  return age != null && age < 18;
}

/// Loads the existing profile for preload, or null before onboarding.
/// Injectable seam ([OnboardingScreen.profileLoader]) so widget tests can
/// hold/fail the preload deterministically; production reads
/// `ProfileRepository.getSingle`.
typedef ProfileLoader = Future<UserProfile?> Function();

/// Onboarding / profile-edit screen (FR-01, FR-02 defaults, FR-12 consent).
///
/// Creating and editing share this screen: an existing profile is preloaded
/// on open, and saving upserts it (revision bump + outbox row inside
/// [ProfileRepository]). Saving only ever writes the profile row — it never
/// touches trips or plan snapshots, so an ACTIVE plan's locked snapshot
/// (FR-02) is unaffected by profile edits; regenerating plans from edited
/// settings is Task 10's save path, not this screen's.
///
/// Loaded-gate (C1): save stays inert until the preload settles — saving
/// with a null `_profileId` while an existing profile is still loading
/// would insert a second singleton row. While loading, a loading notice
/// shows; if the preload fails, save stays inert and a retry is offered
/// (`onboarding_profile_load_failed` / `onboarding_profile_load_retry`).
///
/// Maestro identifiers (the Task 14 contract) on this screen:
/// `onboarding_age`, `onboarding_save`, `onboarding_sleep_start`,
/// `onboarding_sleep_start_picker`, `onboarding_sleep_end`,
/// `onboarding_sleep_end_picker`, `onboarding_under18_notice`,
/// `melatonin_toggle`, `caffeine_toggle`, `pre_travel_toggle`, `naps_toggle`,
/// `chronotype_<db_value_lowercase>`, `sex_<db_value_lowercase>`,
/// `caffeine_metabolism_<value>`, `display_tz_<value>`.
class OnboardingScreen extends ConsumerStatefulWidget {
  const new({this.profileLoader, super.key});

  /// Preload seam; null reads `ProfileRepository.getSingle` (production).
  final ProfileLoader? profileLoader;

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final _formKey = GlobalKey<FormState>();
  final _ageController = TextEditingController();
  final _weightController = TextEditingController(text: '70');
  final _caffeineController = TextEditingController(text: '0');
  final _sleepStartController = TextEditingController(text: '23:00');
  final _sleepEndController = TextEditingController(text: '07:00');
  final _workSleepStartController = TextEditingController(text: '23:00');
  final _workSleepEndController = TextEditingController(text: '07:00');
  final _freeSleepStartController = TextEditingController(text: '23:00');
  final _freeSleepEndController = TextEditingController(text: '07:00');
  final _meqController = TextEditingController();

  String? _profileId;
  int? _melatoninConsentUtc;
  ChronotypeChoice? _chronotype;
  SexChoice? _sex;
  CaffeineMetabolismChoice _caffeineMetabolism = CaffeineMetabolismChoice.normal;
  DisplayTzModeChoice _displayTzMode = DisplayTzModeChoice.auto;
  bool _useMelatonin = false;
  bool _useCaffeine = true;
  bool _usePreTravel = true;
  bool _useNaps = true;
  bool _bipolarHistory = false;
  bool _retinalDisease = false;
  bool _photosensitizingMeds = false;
  bool _melatoninContraindications = false;
  bool _pregnantOrNursing = false;
  bool _lightPerception = true;
  bool _caffeineSensitive = false;
  bool _workTouched = false;
  bool _freeTouched = false;
  bool _chronotypeError = false;
  bool _sexError = false;
  bool _sleepWindowError = false;
  bool _mctqWindowError = false;
  bool _profileLoaded = false;
  bool _profileLoadFailed = false;

  bool get _melatoninBlocked => _pregnantOrNursing || _melatoninContraindications;

  @override
  void initState() {
    super.initState();
    unawaited(_loadExistingProfile());
  }

  @override
  void dispose() {
    _ageController.dispose();
    _weightController.dispose();
    _caffeineController.dispose();
    _sleepStartController.dispose();
    _sleepEndController.dispose();
    _workSleepStartController.dispose();
    _workSleepEndController.dispose();
    _freeSleepStartController.dispose();
    _freeSleepEndController.dispose();
    _meqController.dispose();
    super.dispose();
  }

  /// Preloads the saved profile when editing. Before onboarding completes
  /// there is none (the loader returns null) and the defaults stand.
  ///
  /// Loaded-gate (C1): settling — success or null — flips `_profileLoaded`
  /// so save can enable; a loader failure flips `_profileLoadFailed`
  /// instead (save stays inert, retry offered) and never escapes as an
  /// uncaught async error.
  Future<void> _loadExistingProfile() async {
    final loader = widget.profileLoader ?? () => ref.read(profileRepositoryProvider).getSingle();
    try {
      final profile = await loader();
      if (!mounted) {
        return;
      }
      setState(() {
        _profileLoaded = true;
        _profileLoadFailed = false;
        if (profile == null) {
          return;
        }
        _profileId = profile.id;
        _sleepStartController.text = _formatMinutes(profile.sleepStartMin);
        _sleepEndController.text = _formatMinutes(profile.sleepEndMin);
        _workSleepStartController.text = _formatMinutes(
          profile.workSleepStartMin ?? profile.sleepStartMin,
        );
        _workSleepEndController.text = _formatMinutes(
          profile.workSleepEndMin ?? profile.sleepEndMin,
        );
        _freeSleepStartController.text = _formatMinutes(
          profile.freeSleepStartMin ?? profile.sleepStartMin,
        );
        _freeSleepEndController.text = _formatMinutes(
          profile.freeSleepEndMin ?? profile.sleepEndMin,
        );
        _meqController.text = profile.meqScore == null ? '' : '${profile.meqScore}';
        _workTouched =
            (profile.workSleepStartMin ?? profile.sleepStartMin) != profile.sleepStartMin ||
            (profile.workSleepEndMin ?? profile.sleepEndMin) != profile.sleepEndMin;
        _freeTouched =
            (profile.freeSleepStartMin ?? profile.sleepStartMin) != profile.sleepStartMin ||
            (profile.freeSleepEndMin ?? profile.sleepEndMin) != profile.sleepEndMin;
        _chronotype = ChronotypeChoice.values.firstWhere((c) => c.dbValue == profile.chronotype);
        _sex = SexChoice.values.firstWhere((s) => s.dbValue == profile.sex);
        _ageController.text = '${profile.ageYears}';
        _caffeineMetabolism = CaffeineMetabolismChoice.values.firstWhere(
          (c) => c.dbValue == profile.caffeineMetabolism,
          orElse: () => CaffeineMetabolismChoice.normal,
        );
        _bipolarHistory = profile.bipolarHistory == 1;
        _retinalDisease = profile.retinalDisease == 1;
        _photosensitizingMeds = profile.photosensitizingMeds == 1;
        _lightPerception = profile.lightPerception == 1;
        _caffeineSensitive = profile.caffeineSensitive == 1;
        _melatoninContraindications = hasMelatoninContraindications(
          profile.melatoninContraindicationsJson,
        );
        _pregnantOrNursing =
            profile.pregnantOrNursing == 1 || profile.caffeineMetabolism == 'PREGNANCY';
        _weightController.text = '${profile.bodyWeightKg.round()}';
        _caffeineController.text = '${profile.habitualCaffeineMg.round()}';
        _useMelatonin = profile.defaultUseMelatonin == 1;
        _melatoninConsentUtc = profile.melatoninConsentUtc;
        _useCaffeine = profile.defaultUseCaffeine == 1;
        _usePreTravel = profile.defaultUsePreTravel == 1;
        _useNaps = profile.defaultUseNaps == 1;
        _displayTzMode = DisplayTzModeChoice.values.firstWhere(
          (d) => d.dbValue == profile.displayTzMode,
        );
      });
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() {
        _profileLoaded = false;
        _profileLoadFailed = true;
      });
    }
  }

  Future<void> _retryLoadProfile() async {
    setState(() {
      _profileLoaded = false;
      _profileLoadFailed = false;
    });
    await _loadExistingProfile();
  }

  Future<void> _pickTime(TextEditingController controller) async {
    final minutes = _parseMinutes(controller.text);
    final picked = await showTimePicker(
      context: context,
      initialTime: minutes == null
          ? const TimeOfDay(hour: 23, minute: 0)
          : TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60),
    );
    if (picked != null && mounted) {
      setState(() => controller.text = _formatMinutes(picked.hour * 60 + picked.minute));
      _onSleepChanged(controller);
    }
  }

  void _onSleepChanged(TextEditingController controller) {
    if (controller == _workSleepStartController || controller == _workSleepEndController) {
      _workTouched = true;
    } else if (controller == _freeSleepStartController || controller == _freeSleepEndController) {
      _freeTouched = true;
    } else {
      _syncUntouchedMctq();
    }
    _onSleepFieldChanged();
  }

  void _syncUntouchedMctq() {
    if (_parseMinutes(_sleepStartController.text) == null ||
        _parseMinutes(_sleepEndController.text) == null) {
      return;
    }
    if (!_workTouched) {
      _workSleepStartController.text = _sleepStartController.text;
      _workSleepEndController.text = _sleepEndController.text;
    }
    if (!_freeTouched) {
      _freeSleepStartController.text = _sleepStartController.text;
      _freeSleepEndController.text = _sleepEndController.text;
    }
  }

  /// Clears inline window errors once fields parse to valid 4-12 h windows;
  /// typed/picked changes never silently save an invalid window.
  void _onSleepFieldChanged() {
    var cleared = false;
    if (_sleepWindowError) {
      final start = _parseMinutes(_sleepStartController.text);
      final end = _parseMinutes(_sleepEndController.text);
      if (start != null && end != null && eng.isValidSleepWindow(start, end)) {
        _sleepWindowError = false;
        cleared = true;
      }
    }
    if (_mctqWindowError) {
      final ws = _parseMinutes(_workSleepStartController.text);
      final we = _parseMinutes(_workSleepEndController.text);
      final fs = _parseMinutes(_freeSleepStartController.text);
      final fe = _parseMinutes(_freeSleepEndController.text);
      if (ws != null &&
          we != null &&
          fs != null &&
          fe != null &&
          eng.isValidSleepWindow(ws, we) &&
          eng.isValidSleepWindow(fs, fe)) {
        _mctqWindowError = false;
        cleared = true;
      }
    }
    if (cleared) {
      setState(() {});
    }
  }

  /// Presents the contraindication sheet and, on explicit acknowledge,
  /// stamps `_melatoninConsentUtc` from the injected clock. Returns false
  /// when declined/dismissed (or unmounted), leaving consent unset. Shared
  /// by the toggle handler and the save-time gate below so both enforce the
  /// same FR-12 rule through one path.
  Future<bool> _obtainMelatoninConsent() async {
    final acknowledged = await showMelatoninConsent(context);
    if (!mounted || !acknowledged) {
      return false;
    }
    setState(() => _melatoninConsentUtc = ref.read(nowUtcMsProvider)());
    return true;
  }

  /// Melatonin may only switch on once consent is on file (FR-12): an
  /// existing consent timestamp (from a saved profile, or acknowledged
  /// earlier this session) enables immediately; otherwise the
  /// contraindication sheet must be acknowledged first, which stamps
  /// `_melatoninConsentUtc` for the next save. Declining leaves it off.
  Future<void> _onMelatoninToggle(bool value) async {
    if (!value || _melatoninBlocked) {
      setState(() => _useMelatonin = false);
      return;
    }
    if (_melatoninConsentUtc != null) {
      setState(() => _useMelatonin = true);
      return;
    }
    if (await _obtainMelatoninConsent()) {
      setState(() => _useMelatonin = true);
    }
  }

  void _setPregnantOrNursing(bool value) {
    setState(() {
      _pregnantOrNursing = value;
      if (value) {
        _useMelatonin = false;
        _caffeineMetabolism = CaffeineMetabolismChoice.pregnancy;
      } else if (_caffeineMetabolism == CaffeineMetabolismChoice.pregnancy) {
        _caffeineMetabolism = CaffeineMetabolismChoice.normal;
      }
    });
  }

  void _setMelatoninContraindication(bool value) {
    setState(() {
      _melatoninContraindications = value;
      if (value) {
        _useMelatonin = false;
      }
    });
  }

  Future<void> _save() async {
    // Loaded-gate (C1): never save before the preload settles — a null
    // `_profileId` here could insert a second singleton row.
    if (!_profileLoaded) {
      return;
    }
    if (!_formKey.currentState!.validate()) {
      return;
    }
    final sleepStartMin = _parseMinutes(_sleepStartController.text)!;
    final sleepEndMin = _parseMinutes(_sleepEndController.text)!;
    if (!eng.isValidSleepWindow(sleepStartMin, sleepEndMin)) {
      setState(() => _sleepWindowError = true);
      return;
    }
    _sleepWindowError = false;
    final workSleepStartMin = _parseMinutes(_workSleepStartController.text)!;
    final workSleepEndMin = _parseMinutes(_workSleepEndController.text)!;
    final freeSleepStartMin = _parseMinutes(_freeSleepStartController.text)!;
    final freeSleepEndMin = _parseMinutes(_freeSleepEndController.text)!;
    if (!eng.isValidSleepWindow(workSleepStartMin, workSleepEndMin) ||
        !eng.isValidSleepWindow(freeSleepStartMin, freeSleepEndMin)) {
      setState(() => _mctqWindowError = true);
      return;
    }
    _mctqWindowError = false;
    if (_chronotype == null) {
      setState(() => _chronotypeError = true);
      return;
    }
    if (_sex == null) {
      setState(() => _sexError = true);
      return;
    }
    if (_melatoninBlocked) {
      _useMelatonin = false;
    }
    // Save-time consent invariant (FR-12): melatonin must never persist
    // without a consent timestamp, however the ON state arose — toggle,
    // session, or preload of an inconsistent stored row (melatonin ON,
    // consent NULL) which the toggle handler never re-checks. Present the
    // sheet and block the save until acknowledged (which stamps consent
    // above); declining leaves the DB untouched.
    if (_useMelatonin && _melatoninConsentUtc == null) {
      if (!await _obtainMelatoninConsent()) {
        return;
      }
    }
    final meqText = _meqController.text.trim();
    await ref
        .read(profileRepositoryProvider)
        .upsert(
          ProfileUpsert(
            id: _profileId,
            sleepStartMin: sleepStartMin,
            sleepEndMin: sleepEndMin,
            chronotype: _chronotype!.dbValue,
            ageYears: int.parse(_ageController.text.trim()),
            sex: _sex!.dbValue,
            caffeineMetabolism: _caffeineMetabolism.dbValue,
            defaultUseMelatonin: _useMelatonin,
            melatoninConsentUtc: _melatoninConsentUtc,
            defaultUseCaffeine: _useCaffeine,
            defaultUsePreTravel: _usePreTravel,
            defaultUseNaps: _useNaps,
            displayTzMode: _displayTzMode.dbValue,
            workSleepStartMin: workSleepStartMin,
            workSleepEndMin: workSleepEndMin,
            freeSleepStartMin: freeSleepStartMin,
            freeSleepEndMin: freeSleepEndMin,
            meqScore: meqText.isEmpty ? null : int.parse(meqText),
            bodyWeightKg: double.parse(_weightController.text.trim()),
            habitualCaffeineMg: double.parse(_caffeineController.text.trim()),
            bipolarHistory: _bipolarHistory,
            retinalDisease: _retinalDisease,
            photosensitizingMeds: _photosensitizingMeds,
            melatoninContraindicationsJson: _melatoninContraindications
                ? '["clinical_contraindication"]'
                : '[]',
            lightPerception: _lightPerception,
            caffeineSensitive: _caffeineSensitive,
            pregnantOrNursing: _pregnantOrNursing,
          ),
        );
    try {
      await ref.read(rollingSchedulerProvider).reconcileQueue();
    } on Object {
      // Notification refresh is best-effort; next timeline load/resume converges.
    }
    if (!mounted) {
      return;
    }
    context.go('/trips');
  }

  Widget _sleepField({
    required String label,
    required TextEditingController controller,
    required String semanticsId,
    required String pickerId,
  }) {
    return Row(
      children: [
        Expanded(
          child: Semantics(
            identifier: semanticsId,
            child: TextFormField(
              key: ValueKey(semanticsId),
              controller: controller,
              decoration: InputDecoration(labelText: label),
              validator: _validateSleepTime,
              onChanged: (_) => _onSleepChanged(controller),
            ),
          ),
        ),
        Semantics(
          identifier: pickerId,
          child: IconButton(
            tooltip: 'Pick $label time',
            icon: const Icon(Icons.schedule),
            onPressed: () => unawaited(_pickTime(controller)),
          ),
        ),
      ],
    );
  }

  Widget _toggleRow({
    required String id,
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
    bool enabled = true,
  }) {
    return Semantics(
      identifier: id,
      child: SwitchListTile(
        title: Text(label),
        value: value,
        onChanged: enabled ? onChanged : null,
      ),
    );
  }

  Widget _selector<T>({
    required String title,
    required List<T> options,
    required T? selected,
    required String Function(T) idFor,
    required String Function(T) labelFor,
    required ValueChanged<T> onSelect,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final option in options)
              Semantics(
                identifier: idFor(option),
                child: ChoiceChip(
                  label: Text(labelFor(option)),
                  selected: selected == option,
                  onSelected: (_) => onSelect(option),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final errorStyle = TextStyle(color: Theme.of(context).colorScheme.error);
    return Scaffold(
      appBar: AppBar(title: const Text('Your sleep baseline')),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'These defaults shape every plan. You can change them before '
              'generating a plan; saved plans keep the settings they were '
              'generated with.',
            ),
            const SizedBox(height: 16),
            if (!_profileLoaded && !_profileLoadFailed)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Semantics(
                  identifier: 'onboarding_profile_loading',
                  child: const Text('Loading your saved profile…'),
                ),
              ),
            if (_profileLoadFailed)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Semantics(
                  identifier: 'onboarding_profile_load_failed',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Could not load your saved profile. Saving is '
                        'unavailable until it loads.',
                        style: errorStyle,
                      ),
                      Semantics(
                        identifier: 'onboarding_profile_load_retry',
                        child: TextButton(
                          onPressed: () => unawaited(_retryLoadProfile()),
                          child: const Text('Retry loading profile'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            _sleepField(
              label: 'Sleep start',
              controller: _sleepStartController,
              semanticsId: 'onboarding_sleep_start',
              pickerId: 'onboarding_sleep_start_picker',
            ),
            const SizedBox(height: 12),
            _sleepField(
              label: 'Sleep end',
              controller: _sleepEndController,
              semanticsId: 'onboarding_sleep_end',
              pickerId: 'onboarding_sleep_end_picker',
            ),
            if (_sleepWindowError)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  identifier: 'onboarding_sleep_window_error',
                  child: Text(sleepWindowErrorText, style: errorStyle),
                ),
              ),
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'Your habitual sleep window (4-12 hours) drives the daily sleep '
                'target in your plan.',
              ),
            ),
            const SizedBox(height: 12),
            Semantics(
              identifier: 'onboarding_age',
              child: TextFormField(
                key: const ValueKey('onboarding_age'),
                controller: _ageController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Age (years)'),
                validator: _validateAge,
                onChanged: (_) => setState(() {}),
              ),
            ),
            if (_isUnder18Text(_ageController.text))
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  identifier: 'onboarding_under18_notice',
                  child: Text(under18NoticeText, style: errorStyle),
                ),
              ),
            const SizedBox(height: 12),
            Semantics(
              identifier: 'onboarding_body_weight',
              child: TextFormField(
                key: const ValueKey('onboarding_body_weight'),
                controller: _weightController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Body weight (kg)'),
                validator: _validateWeight,
              ),
            ),
            const SizedBox(height: 12),
            Semantics(
              identifier: 'onboarding_habitual_caffeine',
              child: TextFormField(
                key: const ValueKey('onboarding_habitual_caffeine'),
                controller: _caffeineController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Habitual daily caffeine (mg)'),
                validator: _validateHabitualCaffeine,
              ),
            ),
            Text(
              'Workday and free-day sleep (MCTQ)',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            _sleepField(
              label: 'Workday sleep start',
              controller: _workSleepStartController,
              semanticsId: 'onboarding_work_sleep_start',
              pickerId: 'onboarding_work_sleep_start_picker',
            ),
            const SizedBox(height: 8),
            _sleepField(
              label: 'Workday sleep end',
              controller: _workSleepEndController,
              semanticsId: 'onboarding_work_sleep_end',
              pickerId: 'onboarding_work_sleep_end_picker',
            ),
            const SizedBox(height: 8),
            _sleepField(
              label: 'Free-day sleep start',
              controller: _freeSleepStartController,
              semanticsId: 'onboarding_free_sleep_start',
              pickerId: 'onboarding_free_sleep_start_picker',
            ),
            const SizedBox(height: 8),
            _sleepField(
              label: 'Free-day sleep end',
              controller: _freeSleepEndController,
              semanticsId: 'onboarding_free_sleep_end',
              pickerId: 'onboarding_free_sleep_end_picker',
            ),
            if (_mctqWindowError)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  identifier: 'onboarding_mctq_window_error',
                  child: Text(sleepWindowErrorText, style: errorStyle),
                ),
              ),
            const SizedBox(height: 8),
            Semantics(
              identifier: 'onboarding_meq_score',
              child: TextFormField(
                key: const ValueKey('onboarding_meq_score'),
                controller: _meqController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Morning-Eveningness Questionnaire score (optional, 16-86)',
                ),
                validator: _validateMeq,
              ),
            ),
            const SizedBox(height: 12),
            const SizedBox(height: 24),
            _selector<ChronotypeChoice>(
              title: 'Chronotype',
              options: ChronotypeChoice.values,
              selected: _chronotype,
              idFor: (c) => 'chronotype_${c.dbValue.toLowerCase()}',
              labelFor: (c) => c.label,
              onSelect: (c) => setState(() {
                _chronotype = c;
                _chronotypeError = false;
              }),
            ),
            if (_chronotypeError)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Text('Select a chronotype', style: errorStyle),
              ),
            _selector<SexChoice>(
              title: 'Sex',
              options: SexChoice.values,
              selected: _sex,
              idFor: (s) => 'sex_${s.dbValue.toLowerCase()}',
              labelFor: (s) => s.label,
              onSelect: (s) => setState(() {
                _sex = s;
                _sexError = false;
              }),
            ),
            if (_sexError)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Text('Select a sex', style: errorStyle),
              ),
            _selector<CaffeineMetabolismChoice>(
              title: 'Caffeine metabolism',
              options: CaffeineMetabolismChoice.values,
              selected: _caffeineMetabolism,
              idFor: (c) => 'caffeine_metabolism_${c.dbValue.toLowerCase()}',
              labelFor: (c) => c.label,
              onSelect: (c) => setState(() {
                _caffeineMetabolism = c;
                if (c == CaffeineMetabolismChoice.pregnancy) {
                  _pregnantOrNursing = true;
                  _useMelatonin = false;
                }
              }),
            ),
            _selector<DisplayTzModeChoice>(
              title: 'Clock labels',
              options: DisplayTzModeChoice.values,
              selected: _displayTzMode,
              idFor: (d) => 'display_tz_${d.dbValue.toLowerCase()}',
              labelFor: (d) => d.label,
              onSelect: (d) => setState(() => _displayTzMode = d),
            ),
            _toggleRow(
              id: 'melatonin_toggle',
              label: 'Melatonin',
              value: _useMelatonin && !_melatoninBlocked,
              onChanged: (value) => unawaited(_onMelatoninToggle(value)),
              enabled: !_melatoninBlocked,
            ),
            if (_melatoninBlocked)
              const Padding(
                padding: EdgeInsets.only(left: 16, bottom: 8),
                child: Text(
                  'Melatonin is disabled because of your clinical screen '
                  '(pregnancy/nursing or a contraindication).',
                ),
              ),
            _toggleRow(
              id: 'caffeine_toggle',
              label: 'Caffeine guidance',
              value: _useCaffeine,
              onChanged: (value) => setState(() => _useCaffeine = value),
            ),
            _toggleRow(
              id: 'pre_travel_toggle',
              label: 'Pre-travel adjustment',
              value: _usePreTravel,
              onChanged: (value) => setState(() => _usePreTravel = value),
            ),
            _toggleRow(
              id: 'naps_toggle',
              label: 'Naps',
              value: _useNaps,
              onChanged: (value) => setState(() => _useNaps = value),
            ),
            const SizedBox(height: 16),
            Text('Clinical safety screen', style: Theme.of(context).textTheme.titleMedium),
            _toggleRow(
              id: 'clinical_bipolar_toggle',
              label: 'Bipolar spectrum history (caution with morning bright light)',
              value: _bipolarHistory,
              onChanged: (value) => setState(() => _bipolarHistory = value),
            ),
            _toggleRow(
              id: 'clinical_retinal_toggle',
              label: 'Retinal disease (cap prescribed light at 500 lux)',
              value: _retinalDisease,
              onChanged: (value) => setState(() => _retinalDisease = value),
            ),
            _toggleRow(
              id: 'clinical_photosensitizing_toggle',
              label: 'Photosensitizing medications',
              value: _photosensitizingMeds,
              onChanged: (value) => setState(() => _photosensitizingMeds = value),
            ),
            _toggleRow(
              id: 'clinical_pregnant_nursing_toggle',
              label: 'Pregnant or nursing (melatonin off; caffeine cap 200 mg/day)',
              value: _pregnantOrNursing,
              onChanged: _setPregnantOrNursing,
            ),
            _toggleRow(
              id: 'clinical_melatonin_contraindications_toggle',
              label:
                  'Melatonin contraindication (fluvoxamine, warfarin, epilepsy, '
                  'autoimmune/transplant therapy)',
              value: _melatoninContraindications,
              onChanged: _setMelatoninContraindication,
            ),
            _toggleRow(
              id: 'clinical_caffeine_sensitive_toggle',
              label: 'Caffeine sensitivity (cap at 200 mg/day)',
              value: _caffeineSensitive,
              onChanged: (value) => setState(() => _caffeineSensitive = value),
            ),
            _toggleRow(
              id: 'clinical_light_perception_toggle',
              label: 'Functional light perception (ipRGC pathway)',
              value: _lightPerception,
              onChanged: (value) => setState(() => _lightPerception = value),
            ),
            const SizedBox(height: 24),
            Semantics(
              identifier: 'onboarding_save',
              child: FilledButton(
                onPressed: _profileLoaded ? _save : null,
                child: const Text('Save and continue'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
