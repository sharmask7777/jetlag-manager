// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_database.dart';

// ignore_for_file: type=lint
class $UserProfilesTable extends UserProfiles with TableInfo<$UserProfilesTable, UserProfile> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $UserProfilesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sleepStartMinMeta = const VerificationMeta('sleepStartMin');
  @override
  late final GeneratedColumn<int> sleepStartMin = GeneratedColumn<int>(
    'sleep_start_min',
    aliasedName,
    false,
    check: () => ComparableExpr(sleepStartMin).isBetweenValues(0, 1439),
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sleepEndMinMeta = const VerificationMeta('sleepEndMin');
  @override
  late final GeneratedColumn<int> sleepEndMin = GeneratedColumn<int>(
    'sleep_end_min',
    aliasedName,
    false,
    check: () => ComparableExpr(sleepEndMin).isBetweenValues(0, 1439),
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _chronotypeMeta = const VerificationMeta('chronotype');
  @override
  late final GeneratedColumn<String> chronotype = GeneratedColumn<String>(
    'chronotype',
    aliasedName,
    false,
    check: () => chronotype.isIn(const [
      'EXTREME_MORNING',
      'MODERATE_MORNING',
      'INTERMEDIATE',
      'MODERATE_EVENING',
      'EXTREME_EVENING',
    ]),
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _ageYearsMeta = const VerificationMeta('ageYears');
  @override
  late final GeneratedColumn<int> ageYears = GeneratedColumn<int>(
    'age_years',
    aliasedName,
    false,
    check: () => ComparableExpr(ageYears).isBetweenValues(18, 100),
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sexMeta = const VerificationMeta('sex');
  @override
  late final GeneratedColumn<String> sex = GeneratedColumn<String>(
    'sex',
    aliasedName,
    false,
    check: () => sex.isIn(const ['FEMALE', 'MALE', 'OTHER_UNSPECIFIED']),
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _caffeineMetabolismMeta = const VerificationMeta(
    'caffeineMetabolism',
  );
  @override
  late final GeneratedColumn<String> caffeineMetabolism = GeneratedColumn<String>(
    'caffeine_metabolism',
    aliasedName,
    false,
    check: () =>
        caffeineMetabolism.isIn(const ['FAST', 'NORMAL', 'SLOW', 'CYP1A2_INHIBITED', 'PREGNANCY']),
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('NORMAL'),
  );
  static const VerificationMeta _workSleepStartMinMeta = const VerificationMeta(
    'workSleepStartMin',
  );
  @override
  late final GeneratedColumn<int> workSleepStartMin = GeneratedColumn<int>(
    'work_sleep_start_min',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _workSleepEndMinMeta = const VerificationMeta('workSleepEndMin');
  @override
  late final GeneratedColumn<int> workSleepEndMin = GeneratedColumn<int>(
    'work_sleep_end_min',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _freeSleepStartMinMeta = const VerificationMeta(
    'freeSleepStartMin',
  );
  @override
  late final GeneratedColumn<int> freeSleepStartMin = GeneratedColumn<int>(
    'free_sleep_start_min',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _freeSleepEndMinMeta = const VerificationMeta('freeSleepEndMin');
  @override
  late final GeneratedColumn<int> freeSleepEndMin = GeneratedColumn<int>(
    'free_sleep_end_min',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _meqScoreMeta = const VerificationMeta('meqScore');
  @override
  late final GeneratedColumn<int> meqScore = GeneratedColumn<int>(
    'meq_score',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _bodyWeightKgMeta = const VerificationMeta('bodyWeightKg');
  @override
  late final GeneratedColumn<double> bodyWeightKg = GeneratedColumn<double>(
    'body_weight_kg',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(70),
  );
  static const VerificationMeta _habitualCaffeineMgMeta = const VerificationMeta(
    'habitualCaffeineMg',
  );
  @override
  late final GeneratedColumn<double> habitualCaffeineMg = GeneratedColumn<double>(
    'habitual_caffeine_mg',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _bipolarHistoryMeta = const VerificationMeta('bipolarHistory');
  @override
  late final GeneratedColumn<int> bipolarHistory = GeneratedColumn<int>(
    'bipolar_history',
    aliasedName,
    false,
    check: () => bipolarHistory.isIn(const [0, 1]),
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _retinalDiseaseMeta = const VerificationMeta('retinalDisease');
  @override
  late final GeneratedColumn<int> retinalDisease = GeneratedColumn<int>(
    'retinal_disease',
    aliasedName,
    false,
    check: () => retinalDisease.isIn(const [0, 1]),
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _photosensitizingMedsMeta = const VerificationMeta(
    'photosensitizingMeds',
  );
  @override
  late final GeneratedColumn<int> photosensitizingMeds = GeneratedColumn<int>(
    'photosensitizing_meds',
    aliasedName,
    false,
    check: () => photosensitizingMeds.isIn(const [0, 1]),
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _melatoninContraindicationsJsonMeta = const VerificationMeta(
    'melatoninContraindicationsJson',
  );
  @override
  late final GeneratedColumn<String> melatoninContraindicationsJson = GeneratedColumn<String>(
    'melatonin_contraindications_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('[]'),
  );
  static const VerificationMeta _lightPerceptionMeta = const VerificationMeta('lightPerception');
  @override
  late final GeneratedColumn<int> lightPerception = GeneratedColumn<int>(
    'light_perception',
    aliasedName,
    false,
    check: () => lightPerception.isIn(const [0, 1]),
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(1),
  );
  static const VerificationMeta _caffeineSensitiveMeta = const VerificationMeta(
    'caffeineSensitive',
  );
  @override
  late final GeneratedColumn<int> caffeineSensitive = GeneratedColumn<int>(
    'caffeine_sensitive',
    aliasedName,
    false,
    check: () => caffeineSensitive.isIn(const [0, 1]),
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _pregnantOrNursingMeta = const VerificationMeta(
    'pregnantOrNursing',
  );
  @override
  late final GeneratedColumn<int> pregnantOrNursing = GeneratedColumn<int>(
    'pregnant_or_nursing',
    aliasedName,
    false,
    check: () => pregnantOrNursing.isIn(const [0, 1]),
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _defaultUseMelatoninMeta = const VerificationMeta(
    'defaultUseMelatonin',
  );
  @override
  late final GeneratedColumn<int> defaultUseMelatonin = GeneratedColumn<int>(
    'default_use_melatonin',
    aliasedName,
    false,
    check: () => defaultUseMelatonin.isIn(const [0, 1]),
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _melatoninConsentUtcMeta = const VerificationMeta(
    'melatoninConsentUtc',
  );
  @override
  late final GeneratedColumn<int> melatoninConsentUtc = GeneratedColumn<int>(
    'melatonin_consent_utc',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _defaultUseCaffeineMeta = const VerificationMeta(
    'defaultUseCaffeine',
  );
  @override
  late final GeneratedColumn<int> defaultUseCaffeine = GeneratedColumn<int>(
    'default_use_caffeine',
    aliasedName,
    false,
    check: () => defaultUseCaffeine.isIn(const [0, 1]),
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(1),
  );
  static const VerificationMeta _defaultUsePreTravelMeta = const VerificationMeta(
    'defaultUsePreTravel',
  );
  @override
  late final GeneratedColumn<int> defaultUsePreTravel = GeneratedColumn<int>(
    'default_use_pre_travel',
    aliasedName,
    false,
    check: () => defaultUsePreTravel.isIn(const [0, 1]),
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(1),
  );
  static const VerificationMeta _defaultUseNapsMeta = const VerificationMeta('defaultUseNaps');
  @override
  late final GeneratedColumn<int> defaultUseNaps = GeneratedColumn<int>(
    'default_use_naps',
    aliasedName,
    false,
    check: () => defaultUseNaps.isIn(const [0, 1]),
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(1),
  );
  static const VerificationMeta _displayTzModeMeta = const VerificationMeta('displayTzMode');
  @override
  late final GeneratedColumn<String> displayTzMode = GeneratedColumn<String>(
    'display_tz_mode',
    aliasedName,
    false,
    check: () => displayTzMode.isIn(const ['HOME', 'DESTINATION', 'AUTO']),
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('AUTO'),
  );
  static const VerificationMeta _revisionMeta = const VerificationMeta('revision');
  @override
  late final GeneratedColumn<int> revision = GeneratedColumn<int>(
    'revision',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(1),
  );
  static const VerificationMeta _updatedAtUtcMsMeta = const VerificationMeta('updatedAtUtcMs');
  @override
  late final GeneratedColumn<int> updatedAtUtcMs = GeneratedColumn<int>(
    'updated_at_utc_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    sleepStartMin,
    sleepEndMin,
    chronotype,
    ageYears,
    sex,
    caffeineMetabolism,
    workSleepStartMin,
    workSleepEndMin,
    freeSleepStartMin,
    freeSleepEndMin,
    meqScore,
    bodyWeightKg,
    habitualCaffeineMg,
    bipolarHistory,
    retinalDisease,
    photosensitizingMeds,
    melatoninContraindicationsJson,
    lightPerception,
    caffeineSensitive,
    pregnantOrNursing,
    defaultUseMelatonin,
    melatoninConsentUtc,
    defaultUseCaffeine,
    defaultUsePreTravel,
    defaultUseNaps,
    displayTzMode,
    revision,
    updatedAtUtcMs,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'user_profiles';
  @override
  VerificationContext validateIntegrity(
    Insertable<UserProfile> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('sleep_start_min')) {
      context.handle(
        _sleepStartMinMeta,
        sleepStartMin.isAcceptableOrUnknown(data['sleep_start_min']!, _sleepStartMinMeta),
      );
    } else if (isInserting) {
      context.missing(_sleepStartMinMeta);
    }
    if (data.containsKey('sleep_end_min')) {
      context.handle(
        _sleepEndMinMeta,
        sleepEndMin.isAcceptableOrUnknown(data['sleep_end_min']!, _sleepEndMinMeta),
      );
    } else if (isInserting) {
      context.missing(_sleepEndMinMeta);
    }
    if (data.containsKey('chronotype')) {
      context.handle(
        _chronotypeMeta,
        chronotype.isAcceptableOrUnknown(data['chronotype']!, _chronotypeMeta),
      );
    } else if (isInserting) {
      context.missing(_chronotypeMeta);
    }
    if (data.containsKey('age_years')) {
      context.handle(
        _ageYearsMeta,
        ageYears.isAcceptableOrUnknown(data['age_years']!, _ageYearsMeta),
      );
    } else if (isInserting) {
      context.missing(_ageYearsMeta);
    }
    if (data.containsKey('sex')) {
      context.handle(_sexMeta, sex.isAcceptableOrUnknown(data['sex']!, _sexMeta));
    } else if (isInserting) {
      context.missing(_sexMeta);
    }
    if (data.containsKey('caffeine_metabolism')) {
      context.handle(
        _caffeineMetabolismMeta,
        caffeineMetabolism.isAcceptableOrUnknown(
          data['caffeine_metabolism']!,
          _caffeineMetabolismMeta,
        ),
      );
    }
    if (data.containsKey('work_sleep_start_min')) {
      context.handle(
        _workSleepStartMinMeta,
        workSleepStartMin.isAcceptableOrUnknown(
          data['work_sleep_start_min']!,
          _workSleepStartMinMeta,
        ),
      );
    }
    if (data.containsKey('work_sleep_end_min')) {
      context.handle(
        _workSleepEndMinMeta,
        workSleepEndMin.isAcceptableOrUnknown(data['work_sleep_end_min']!, _workSleepEndMinMeta),
      );
    }
    if (data.containsKey('free_sleep_start_min')) {
      context.handle(
        _freeSleepStartMinMeta,
        freeSleepStartMin.isAcceptableOrUnknown(
          data['free_sleep_start_min']!,
          _freeSleepStartMinMeta,
        ),
      );
    }
    if (data.containsKey('free_sleep_end_min')) {
      context.handle(
        _freeSleepEndMinMeta,
        freeSleepEndMin.isAcceptableOrUnknown(data['free_sleep_end_min']!, _freeSleepEndMinMeta),
      );
    }
    if (data.containsKey('meq_score')) {
      context.handle(
        _meqScoreMeta,
        meqScore.isAcceptableOrUnknown(data['meq_score']!, _meqScoreMeta),
      );
    }
    if (data.containsKey('body_weight_kg')) {
      context.handle(
        _bodyWeightKgMeta,
        bodyWeightKg.isAcceptableOrUnknown(data['body_weight_kg']!, _bodyWeightKgMeta),
      );
    }
    if (data.containsKey('habitual_caffeine_mg')) {
      context.handle(
        _habitualCaffeineMgMeta,
        habitualCaffeineMg.isAcceptableOrUnknown(
          data['habitual_caffeine_mg']!,
          _habitualCaffeineMgMeta,
        ),
      );
    }
    if (data.containsKey('bipolar_history')) {
      context.handle(
        _bipolarHistoryMeta,
        bipolarHistory.isAcceptableOrUnknown(data['bipolar_history']!, _bipolarHistoryMeta),
      );
    }
    if (data.containsKey('retinal_disease')) {
      context.handle(
        _retinalDiseaseMeta,
        retinalDisease.isAcceptableOrUnknown(data['retinal_disease']!, _retinalDiseaseMeta),
      );
    }
    if (data.containsKey('photosensitizing_meds')) {
      context.handle(
        _photosensitizingMedsMeta,
        photosensitizingMeds.isAcceptableOrUnknown(
          data['photosensitizing_meds']!,
          _photosensitizingMedsMeta,
        ),
      );
    }
    if (data.containsKey('melatonin_contraindications_json')) {
      context.handle(
        _melatoninContraindicationsJsonMeta,
        melatoninContraindicationsJson.isAcceptableOrUnknown(
          data['melatonin_contraindications_json']!,
          _melatoninContraindicationsJsonMeta,
        ),
      );
    }
    if (data.containsKey('light_perception')) {
      context.handle(
        _lightPerceptionMeta,
        lightPerception.isAcceptableOrUnknown(data['light_perception']!, _lightPerceptionMeta),
      );
    }
    if (data.containsKey('caffeine_sensitive')) {
      context.handle(
        _caffeineSensitiveMeta,
        caffeineSensitive.isAcceptableOrUnknown(
          data['caffeine_sensitive']!,
          _caffeineSensitiveMeta,
        ),
      );
    }
    if (data.containsKey('pregnant_or_nursing')) {
      context.handle(
        _pregnantOrNursingMeta,
        pregnantOrNursing.isAcceptableOrUnknown(
          data['pregnant_or_nursing']!,
          _pregnantOrNursingMeta,
        ),
      );
    }
    if (data.containsKey('default_use_melatonin')) {
      context.handle(
        _defaultUseMelatoninMeta,
        defaultUseMelatonin.isAcceptableOrUnknown(
          data['default_use_melatonin']!,
          _defaultUseMelatoninMeta,
        ),
      );
    }
    if (data.containsKey('melatonin_consent_utc')) {
      context.handle(
        _melatoninConsentUtcMeta,
        melatoninConsentUtc.isAcceptableOrUnknown(
          data['melatonin_consent_utc']!,
          _melatoninConsentUtcMeta,
        ),
      );
    }
    if (data.containsKey('default_use_caffeine')) {
      context.handle(
        _defaultUseCaffeineMeta,
        defaultUseCaffeine.isAcceptableOrUnknown(
          data['default_use_caffeine']!,
          _defaultUseCaffeineMeta,
        ),
      );
    }
    if (data.containsKey('default_use_pre_travel')) {
      context.handle(
        _defaultUsePreTravelMeta,
        defaultUsePreTravel.isAcceptableOrUnknown(
          data['default_use_pre_travel']!,
          _defaultUsePreTravelMeta,
        ),
      );
    }
    if (data.containsKey('default_use_naps')) {
      context.handle(
        _defaultUseNapsMeta,
        defaultUseNaps.isAcceptableOrUnknown(data['default_use_naps']!, _defaultUseNapsMeta),
      );
    }
    if (data.containsKey('display_tz_mode')) {
      context.handle(
        _displayTzModeMeta,
        displayTzMode.isAcceptableOrUnknown(data['display_tz_mode']!, _displayTzModeMeta),
      );
    }
    if (data.containsKey('revision')) {
      context.handle(
        _revisionMeta,
        revision.isAcceptableOrUnknown(data['revision']!, _revisionMeta),
      );
    }
    if (data.containsKey('updated_at_utc_ms')) {
      context.handle(
        _updatedAtUtcMsMeta,
        updatedAtUtcMs.isAcceptableOrUnknown(data['updated_at_utc_ms']!, _updatedAtUtcMsMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtUtcMsMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  UserProfile map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return UserProfile(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      sleepStartMin: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}sleep_start_min'],
      )!,
      sleepEndMin: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}sleep_end_min'],
      )!,
      chronotype: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}chronotype'],
      )!,
      ageYears: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}age_years'],
      )!,
      sex: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}sex'])!,
      caffeineMetabolism: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}caffeine_metabolism'],
      )!,
      workSleepStartMin: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}work_sleep_start_min'],
      ),
      workSleepEndMin: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}work_sleep_end_min'],
      ),
      freeSleepStartMin: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}free_sleep_start_min'],
      ),
      freeSleepEndMin: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}free_sleep_end_min'],
      ),
      meqScore: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}meq_score'],
      ),
      bodyWeightKg: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}body_weight_kg'],
      )!,
      habitualCaffeineMg: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}habitual_caffeine_mg'],
      )!,
      bipolarHistory: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}bipolar_history'],
      )!,
      retinalDisease: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}retinal_disease'],
      )!,
      photosensitizingMeds: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}photosensitizing_meds'],
      )!,
      melatoninContraindicationsJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}melatonin_contraindications_json'],
      )!,
      lightPerception: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}light_perception'],
      )!,
      caffeineSensitive: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}caffeine_sensitive'],
      )!,
      pregnantOrNursing: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}pregnant_or_nursing'],
      )!,
      defaultUseMelatonin: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}default_use_melatonin'],
      )!,
      melatoninConsentUtc: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}melatonin_consent_utc'],
      ),
      defaultUseCaffeine: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}default_use_caffeine'],
      )!,
      defaultUsePreTravel: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}default_use_pre_travel'],
      )!,
      defaultUseNaps: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}default_use_naps'],
      )!,
      displayTzMode: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}display_tz_mode'],
      )!,
      revision: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}revision'],
      )!,
      updatedAtUtcMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at_utc_ms'],
      )!,
    );
  }

  @override
  $UserProfilesTable createAlias(String alias) {
    return $UserProfilesTable(attachedDatabase, alias);
  }
}

class UserProfile extends DataClass implements Insertable<UserProfile> {
  final String id;
  final int sleepStartMin;
  final int sleepEndMin;
  final String chronotype;
  final int ageYears;
  final String sex;
  final String caffeineMetabolism;
  final int? workSleepStartMin;
  final int? workSleepEndMin;
  final int? freeSleepStartMin;
  final int? freeSleepEndMin;
  final int? meqScore;
  final double bodyWeightKg;
  final double habitualCaffeineMg;
  final int bipolarHistory;
  final int retinalDisease;
  final int photosensitizingMeds;
  final String melatoninContraindicationsJson;
  final int lightPerception;
  final int caffeineSensitive;

  /// Explicit pregnancy/lactation safety flag (independent of caffeine
  /// metabolism phenotype): suppresses melatonin and caps caffeine at 200 mg.
  final int pregnantOrNursing;
  final int defaultUseMelatonin;

  /// Epoch ms when melatonin contraindications were acknowledged; NULL until then.
  final int? melatoninConsentUtc;
  final int defaultUseCaffeine;
  final int defaultUsePreTravel;
  final int defaultUseNaps;
  final String displayTzMode;
  final int revision;
  final int updatedAtUtcMs;
  const UserProfile({
    required this.id,
    required this.sleepStartMin,
    required this.sleepEndMin,
    required this.chronotype,
    required this.ageYears,
    required this.sex,
    required this.caffeineMetabolism,
    this.workSleepStartMin,
    this.workSleepEndMin,
    this.freeSleepStartMin,
    this.freeSleepEndMin,
    this.meqScore,
    required this.bodyWeightKg,
    required this.habitualCaffeineMg,
    required this.bipolarHistory,
    required this.retinalDisease,
    required this.photosensitizingMeds,
    required this.melatoninContraindicationsJson,
    required this.lightPerception,
    required this.caffeineSensitive,
    required this.pregnantOrNursing,
    required this.defaultUseMelatonin,
    this.melatoninConsentUtc,
    required this.defaultUseCaffeine,
    required this.defaultUsePreTravel,
    required this.defaultUseNaps,
    required this.displayTzMode,
    required this.revision,
    required this.updatedAtUtcMs,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['sleep_start_min'] = Variable<int>(sleepStartMin);
    map['sleep_end_min'] = Variable<int>(sleepEndMin);
    map['chronotype'] = Variable<String>(chronotype);
    map['age_years'] = Variable<int>(ageYears);
    map['sex'] = Variable<String>(sex);
    map['caffeine_metabolism'] = Variable<String>(caffeineMetabolism);
    if (!nullToAbsent || workSleepStartMin != null) {
      map['work_sleep_start_min'] = Variable<int>(workSleepStartMin);
    }
    if (!nullToAbsent || workSleepEndMin != null) {
      map['work_sleep_end_min'] = Variable<int>(workSleepEndMin);
    }
    if (!nullToAbsent || freeSleepStartMin != null) {
      map['free_sleep_start_min'] = Variable<int>(freeSleepStartMin);
    }
    if (!nullToAbsent || freeSleepEndMin != null) {
      map['free_sleep_end_min'] = Variable<int>(freeSleepEndMin);
    }
    if (!nullToAbsent || meqScore != null) {
      map['meq_score'] = Variable<int>(meqScore);
    }
    map['body_weight_kg'] = Variable<double>(bodyWeightKg);
    map['habitual_caffeine_mg'] = Variable<double>(habitualCaffeineMg);
    map['bipolar_history'] = Variable<int>(bipolarHistory);
    map['retinal_disease'] = Variable<int>(retinalDisease);
    map['photosensitizing_meds'] = Variable<int>(photosensitizingMeds);
    map['melatonin_contraindications_json'] = Variable<String>(melatoninContraindicationsJson);
    map['light_perception'] = Variable<int>(lightPerception);
    map['caffeine_sensitive'] = Variable<int>(caffeineSensitive);
    map['pregnant_or_nursing'] = Variable<int>(pregnantOrNursing);
    map['default_use_melatonin'] = Variable<int>(defaultUseMelatonin);
    if (!nullToAbsent || melatoninConsentUtc != null) {
      map['melatonin_consent_utc'] = Variable<int>(melatoninConsentUtc);
    }
    map['default_use_caffeine'] = Variable<int>(defaultUseCaffeine);
    map['default_use_pre_travel'] = Variable<int>(defaultUsePreTravel);
    map['default_use_naps'] = Variable<int>(defaultUseNaps);
    map['display_tz_mode'] = Variable<String>(displayTzMode);
    map['revision'] = Variable<int>(revision);
    map['updated_at_utc_ms'] = Variable<int>(updatedAtUtcMs);
    return map;
  }

  UserProfilesCompanion toCompanion(bool nullToAbsent) {
    return UserProfilesCompanion(
      id: Value(id),
      sleepStartMin: Value(sleepStartMin),
      sleepEndMin: Value(sleepEndMin),
      chronotype: Value(chronotype),
      ageYears: Value(ageYears),
      sex: Value(sex),
      caffeineMetabolism: Value(caffeineMetabolism),
      workSleepStartMin: workSleepStartMin == null && nullToAbsent
          ? const Value.absent()
          : Value(workSleepStartMin),
      workSleepEndMin: workSleepEndMin == null && nullToAbsent
          ? const Value.absent()
          : Value(workSleepEndMin),
      freeSleepStartMin: freeSleepStartMin == null && nullToAbsent
          ? const Value.absent()
          : Value(freeSleepStartMin),
      freeSleepEndMin: freeSleepEndMin == null && nullToAbsent
          ? const Value.absent()
          : Value(freeSleepEndMin),
      meqScore: meqScore == null && nullToAbsent ? const Value.absent() : Value(meqScore),
      bodyWeightKg: Value(bodyWeightKg),
      habitualCaffeineMg: Value(habitualCaffeineMg),
      bipolarHistory: Value(bipolarHistory),
      retinalDisease: Value(retinalDisease),
      photosensitizingMeds: Value(photosensitizingMeds),
      melatoninContraindicationsJson: Value(melatoninContraindicationsJson),
      lightPerception: Value(lightPerception),
      caffeineSensitive: Value(caffeineSensitive),
      pregnantOrNursing: Value(pregnantOrNursing),
      defaultUseMelatonin: Value(defaultUseMelatonin),
      melatoninConsentUtc: melatoninConsentUtc == null && nullToAbsent
          ? const Value.absent()
          : Value(melatoninConsentUtc),
      defaultUseCaffeine: Value(defaultUseCaffeine),
      defaultUsePreTravel: Value(defaultUsePreTravel),
      defaultUseNaps: Value(defaultUseNaps),
      displayTzMode: Value(displayTzMode),
      revision: Value(revision),
      updatedAtUtcMs: Value(updatedAtUtcMs),
    );
  }

  factory UserProfile.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return UserProfile(
      id: serializer.fromJson<String>(json['id']),
      sleepStartMin: serializer.fromJson<int>(json['sleepStartMin']),
      sleepEndMin: serializer.fromJson<int>(json['sleepEndMin']),
      chronotype: serializer.fromJson<String>(json['chronotype']),
      ageYears: serializer.fromJson<int>(json['ageYears']),
      sex: serializer.fromJson<String>(json['sex']),
      caffeineMetabolism: serializer.fromJson<String>(json['caffeineMetabolism']),
      workSleepStartMin: serializer.fromJson<int?>(json['workSleepStartMin']),
      workSleepEndMin: serializer.fromJson<int?>(json['workSleepEndMin']),
      freeSleepStartMin: serializer.fromJson<int?>(json['freeSleepStartMin']),
      freeSleepEndMin: serializer.fromJson<int?>(json['freeSleepEndMin']),
      meqScore: serializer.fromJson<int?>(json['meqScore']),
      bodyWeightKg: serializer.fromJson<double>(json['bodyWeightKg']),
      habitualCaffeineMg: serializer.fromJson<double>(json['habitualCaffeineMg']),
      bipolarHistory: serializer.fromJson<int>(json['bipolarHistory']),
      retinalDisease: serializer.fromJson<int>(json['retinalDisease']),
      photosensitizingMeds: serializer.fromJson<int>(json['photosensitizingMeds']),
      melatoninContraindicationsJson: serializer.fromJson<String>(
        json['melatoninContraindicationsJson'],
      ),
      lightPerception: serializer.fromJson<int>(json['lightPerception']),
      caffeineSensitive: serializer.fromJson<int>(json['caffeineSensitive']),
      pregnantOrNursing: serializer.fromJson<int>(json['pregnantOrNursing']),
      defaultUseMelatonin: serializer.fromJson<int>(json['defaultUseMelatonin']),
      melatoninConsentUtc: serializer.fromJson<int?>(json['melatoninConsentUtc']),
      defaultUseCaffeine: serializer.fromJson<int>(json['defaultUseCaffeine']),
      defaultUsePreTravel: serializer.fromJson<int>(json['defaultUsePreTravel']),
      defaultUseNaps: serializer.fromJson<int>(json['defaultUseNaps']),
      displayTzMode: serializer.fromJson<String>(json['displayTzMode']),
      revision: serializer.fromJson<int>(json['revision']),
      updatedAtUtcMs: serializer.fromJson<int>(json['updatedAtUtcMs']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'sleepStartMin': serializer.toJson<int>(sleepStartMin),
      'sleepEndMin': serializer.toJson<int>(sleepEndMin),
      'chronotype': serializer.toJson<String>(chronotype),
      'ageYears': serializer.toJson<int>(ageYears),
      'sex': serializer.toJson<String>(sex),
      'caffeineMetabolism': serializer.toJson<String>(caffeineMetabolism),
      'workSleepStartMin': serializer.toJson<int?>(workSleepStartMin),
      'workSleepEndMin': serializer.toJson<int?>(workSleepEndMin),
      'freeSleepStartMin': serializer.toJson<int?>(freeSleepStartMin),
      'freeSleepEndMin': serializer.toJson<int?>(freeSleepEndMin),
      'meqScore': serializer.toJson<int?>(meqScore),
      'bodyWeightKg': serializer.toJson<double>(bodyWeightKg),
      'habitualCaffeineMg': serializer.toJson<double>(habitualCaffeineMg),
      'bipolarHistory': serializer.toJson<int>(bipolarHistory),
      'retinalDisease': serializer.toJson<int>(retinalDisease),
      'photosensitizingMeds': serializer.toJson<int>(photosensitizingMeds),
      'melatoninContraindicationsJson': serializer.toJson<String>(melatoninContraindicationsJson),
      'lightPerception': serializer.toJson<int>(lightPerception),
      'caffeineSensitive': serializer.toJson<int>(caffeineSensitive),
      'pregnantOrNursing': serializer.toJson<int>(pregnantOrNursing),
      'defaultUseMelatonin': serializer.toJson<int>(defaultUseMelatonin),
      'melatoninConsentUtc': serializer.toJson<int?>(melatoninConsentUtc),
      'defaultUseCaffeine': serializer.toJson<int>(defaultUseCaffeine),
      'defaultUsePreTravel': serializer.toJson<int>(defaultUsePreTravel),
      'defaultUseNaps': serializer.toJson<int>(defaultUseNaps),
      'displayTzMode': serializer.toJson<String>(displayTzMode),
      'revision': serializer.toJson<int>(revision),
      'updatedAtUtcMs': serializer.toJson<int>(updatedAtUtcMs),
    };
  }

  UserProfile copyWith({
    String? id,
    int? sleepStartMin,
    int? sleepEndMin,
    String? chronotype,
    int? ageYears,
    String? sex,
    String? caffeineMetabolism,
    Value<int?> workSleepStartMin = const Value.absent(),
    Value<int?> workSleepEndMin = const Value.absent(),
    Value<int?> freeSleepStartMin = const Value.absent(),
    Value<int?> freeSleepEndMin = const Value.absent(),
    Value<int?> meqScore = const Value.absent(),
    double? bodyWeightKg,
    double? habitualCaffeineMg,
    int? bipolarHistory,
    int? retinalDisease,
    int? photosensitizingMeds,
    String? melatoninContraindicationsJson,
    int? lightPerception,
    int? caffeineSensitive,
    int? pregnantOrNursing,
    int? defaultUseMelatonin,
    Value<int?> melatoninConsentUtc = const Value.absent(),
    int? defaultUseCaffeine,
    int? defaultUsePreTravel,
    int? defaultUseNaps,
    String? displayTzMode,
    int? revision,
    int? updatedAtUtcMs,
  }) => UserProfile(
    id: id ?? this.id,
    sleepStartMin: sleepStartMin ?? this.sleepStartMin,
    sleepEndMin: sleepEndMin ?? this.sleepEndMin,
    chronotype: chronotype ?? this.chronotype,
    ageYears: ageYears ?? this.ageYears,
    sex: sex ?? this.sex,
    caffeineMetabolism: caffeineMetabolism ?? this.caffeineMetabolism,
    workSleepStartMin: workSleepStartMin.present ? workSleepStartMin.value : this.workSleepStartMin,
    workSleepEndMin: workSleepEndMin.present ? workSleepEndMin.value : this.workSleepEndMin,
    freeSleepStartMin: freeSleepStartMin.present ? freeSleepStartMin.value : this.freeSleepStartMin,
    freeSleepEndMin: freeSleepEndMin.present ? freeSleepEndMin.value : this.freeSleepEndMin,
    meqScore: meqScore.present ? meqScore.value : this.meqScore,
    bodyWeightKg: bodyWeightKg ?? this.bodyWeightKg,
    habitualCaffeineMg: habitualCaffeineMg ?? this.habitualCaffeineMg,
    bipolarHistory: bipolarHistory ?? this.bipolarHistory,
    retinalDisease: retinalDisease ?? this.retinalDisease,
    photosensitizingMeds: photosensitizingMeds ?? this.photosensitizingMeds,
    melatoninContraindicationsJson:
        melatoninContraindicationsJson ?? this.melatoninContraindicationsJson,
    lightPerception: lightPerception ?? this.lightPerception,
    caffeineSensitive: caffeineSensitive ?? this.caffeineSensitive,
    pregnantOrNursing: pregnantOrNursing ?? this.pregnantOrNursing,
    defaultUseMelatonin: defaultUseMelatonin ?? this.defaultUseMelatonin,
    melatoninConsentUtc: melatoninConsentUtc.present
        ? melatoninConsentUtc.value
        : this.melatoninConsentUtc,
    defaultUseCaffeine: defaultUseCaffeine ?? this.defaultUseCaffeine,
    defaultUsePreTravel: defaultUsePreTravel ?? this.defaultUsePreTravel,
    defaultUseNaps: defaultUseNaps ?? this.defaultUseNaps,
    displayTzMode: displayTzMode ?? this.displayTzMode,
    revision: revision ?? this.revision,
    updatedAtUtcMs: updatedAtUtcMs ?? this.updatedAtUtcMs,
  );
  UserProfile copyWithCompanion(UserProfilesCompanion data) {
    return UserProfile(
      id: data.id.present ? data.id.value : this.id,
      sleepStartMin: data.sleepStartMin.present ? data.sleepStartMin.value : this.sleepStartMin,
      sleepEndMin: data.sleepEndMin.present ? data.sleepEndMin.value : this.sleepEndMin,
      chronotype: data.chronotype.present ? data.chronotype.value : this.chronotype,
      ageYears: data.ageYears.present ? data.ageYears.value : this.ageYears,
      sex: data.sex.present ? data.sex.value : this.sex,
      caffeineMetabolism: data.caffeineMetabolism.present
          ? data.caffeineMetabolism.value
          : this.caffeineMetabolism,
      workSleepStartMin: data.workSleepStartMin.present
          ? data.workSleepStartMin.value
          : this.workSleepStartMin,
      workSleepEndMin: data.workSleepEndMin.present
          ? data.workSleepEndMin.value
          : this.workSleepEndMin,
      freeSleepStartMin: data.freeSleepStartMin.present
          ? data.freeSleepStartMin.value
          : this.freeSleepStartMin,
      freeSleepEndMin: data.freeSleepEndMin.present
          ? data.freeSleepEndMin.value
          : this.freeSleepEndMin,
      meqScore: data.meqScore.present ? data.meqScore.value : this.meqScore,
      bodyWeightKg: data.bodyWeightKg.present ? data.bodyWeightKg.value : this.bodyWeightKg,
      habitualCaffeineMg: data.habitualCaffeineMg.present
          ? data.habitualCaffeineMg.value
          : this.habitualCaffeineMg,
      bipolarHistory: data.bipolarHistory.present ? data.bipolarHistory.value : this.bipolarHistory,
      retinalDisease: data.retinalDisease.present ? data.retinalDisease.value : this.retinalDisease,
      photosensitizingMeds: data.photosensitizingMeds.present
          ? data.photosensitizingMeds.value
          : this.photosensitizingMeds,
      melatoninContraindicationsJson: data.melatoninContraindicationsJson.present
          ? data.melatoninContraindicationsJson.value
          : this.melatoninContraindicationsJson,
      lightPerception: data.lightPerception.present
          ? data.lightPerception.value
          : this.lightPerception,
      caffeineSensitive: data.caffeineSensitive.present
          ? data.caffeineSensitive.value
          : this.caffeineSensitive,
      pregnantOrNursing: data.pregnantOrNursing.present
          ? data.pregnantOrNursing.value
          : this.pregnantOrNursing,
      defaultUseMelatonin: data.defaultUseMelatonin.present
          ? data.defaultUseMelatonin.value
          : this.defaultUseMelatonin,
      melatoninConsentUtc: data.melatoninConsentUtc.present
          ? data.melatoninConsentUtc.value
          : this.melatoninConsentUtc,
      defaultUseCaffeine: data.defaultUseCaffeine.present
          ? data.defaultUseCaffeine.value
          : this.defaultUseCaffeine,
      defaultUsePreTravel: data.defaultUsePreTravel.present
          ? data.defaultUsePreTravel.value
          : this.defaultUsePreTravel,
      defaultUseNaps: data.defaultUseNaps.present ? data.defaultUseNaps.value : this.defaultUseNaps,
      displayTzMode: data.displayTzMode.present ? data.displayTzMode.value : this.displayTzMode,
      revision: data.revision.present ? data.revision.value : this.revision,
      updatedAtUtcMs: data.updatedAtUtcMs.present ? data.updatedAtUtcMs.value : this.updatedAtUtcMs,
    );
  }

  @override
  String toString() {
    return (StringBuffer('UserProfile(')
          ..write('id: $id, ')
          ..write('sleepStartMin: $sleepStartMin, ')
          ..write('sleepEndMin: $sleepEndMin, ')
          ..write('chronotype: $chronotype, ')
          ..write('ageYears: $ageYears, ')
          ..write('sex: $sex, ')
          ..write('caffeineMetabolism: $caffeineMetabolism, ')
          ..write('workSleepStartMin: $workSleepStartMin, ')
          ..write('workSleepEndMin: $workSleepEndMin, ')
          ..write('freeSleepStartMin: $freeSleepStartMin, ')
          ..write('freeSleepEndMin: $freeSleepEndMin, ')
          ..write('meqScore: $meqScore, ')
          ..write('bodyWeightKg: $bodyWeightKg, ')
          ..write('habitualCaffeineMg: $habitualCaffeineMg, ')
          ..write('bipolarHistory: $bipolarHistory, ')
          ..write('retinalDisease: $retinalDisease, ')
          ..write('photosensitizingMeds: $photosensitizingMeds, ')
          ..write('melatoninContraindicationsJson: $melatoninContraindicationsJson, ')
          ..write('lightPerception: $lightPerception, ')
          ..write('caffeineSensitive: $caffeineSensitive, ')
          ..write('pregnantOrNursing: $pregnantOrNursing, ')
          ..write('defaultUseMelatonin: $defaultUseMelatonin, ')
          ..write('melatoninConsentUtc: $melatoninConsentUtc, ')
          ..write('defaultUseCaffeine: $defaultUseCaffeine, ')
          ..write('defaultUsePreTravel: $defaultUsePreTravel, ')
          ..write('defaultUseNaps: $defaultUseNaps, ')
          ..write('displayTzMode: $displayTzMode, ')
          ..write('revision: $revision, ')
          ..write('updatedAtUtcMs: $updatedAtUtcMs')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hashAll([
    id,
    sleepStartMin,
    sleepEndMin,
    chronotype,
    ageYears,
    sex,
    caffeineMetabolism,
    workSleepStartMin,
    workSleepEndMin,
    freeSleepStartMin,
    freeSleepEndMin,
    meqScore,
    bodyWeightKg,
    habitualCaffeineMg,
    bipolarHistory,
    retinalDisease,
    photosensitizingMeds,
    melatoninContraindicationsJson,
    lightPerception,
    caffeineSensitive,
    pregnantOrNursing,
    defaultUseMelatonin,
    melatoninConsentUtc,
    defaultUseCaffeine,
    defaultUsePreTravel,
    defaultUseNaps,
    displayTzMode,
    revision,
    updatedAtUtcMs,
  ]);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is UserProfile &&
          other.id == this.id &&
          other.sleepStartMin == this.sleepStartMin &&
          other.sleepEndMin == this.sleepEndMin &&
          other.chronotype == this.chronotype &&
          other.ageYears == this.ageYears &&
          other.sex == this.sex &&
          other.caffeineMetabolism == this.caffeineMetabolism &&
          other.workSleepStartMin == this.workSleepStartMin &&
          other.workSleepEndMin == this.workSleepEndMin &&
          other.freeSleepStartMin == this.freeSleepStartMin &&
          other.freeSleepEndMin == this.freeSleepEndMin &&
          other.meqScore == this.meqScore &&
          other.bodyWeightKg == this.bodyWeightKg &&
          other.habitualCaffeineMg == this.habitualCaffeineMg &&
          other.bipolarHistory == this.bipolarHistory &&
          other.retinalDisease == this.retinalDisease &&
          other.photosensitizingMeds == this.photosensitizingMeds &&
          other.melatoninContraindicationsJson == this.melatoninContraindicationsJson &&
          other.lightPerception == this.lightPerception &&
          other.caffeineSensitive == this.caffeineSensitive &&
          other.pregnantOrNursing == this.pregnantOrNursing &&
          other.defaultUseMelatonin == this.defaultUseMelatonin &&
          other.melatoninConsentUtc == this.melatoninConsentUtc &&
          other.defaultUseCaffeine == this.defaultUseCaffeine &&
          other.defaultUsePreTravel == this.defaultUsePreTravel &&
          other.defaultUseNaps == this.defaultUseNaps &&
          other.displayTzMode == this.displayTzMode &&
          other.revision == this.revision &&
          other.updatedAtUtcMs == this.updatedAtUtcMs);
}

class UserProfilesCompanion extends UpdateCompanion<UserProfile> {
  final Value<String> id;
  final Value<int> sleepStartMin;
  final Value<int> sleepEndMin;
  final Value<String> chronotype;
  final Value<int> ageYears;
  final Value<String> sex;
  final Value<String> caffeineMetabolism;
  final Value<int?> workSleepStartMin;
  final Value<int?> workSleepEndMin;
  final Value<int?> freeSleepStartMin;
  final Value<int?> freeSleepEndMin;
  final Value<int?> meqScore;
  final Value<double> bodyWeightKg;
  final Value<double> habitualCaffeineMg;
  final Value<int> bipolarHistory;
  final Value<int> retinalDisease;
  final Value<int> photosensitizingMeds;
  final Value<String> melatoninContraindicationsJson;
  final Value<int> lightPerception;
  final Value<int> caffeineSensitive;
  final Value<int> pregnantOrNursing;
  final Value<int> defaultUseMelatonin;
  final Value<int?> melatoninConsentUtc;
  final Value<int> defaultUseCaffeine;
  final Value<int> defaultUsePreTravel;
  final Value<int> defaultUseNaps;
  final Value<String> displayTzMode;
  final Value<int> revision;
  final Value<int> updatedAtUtcMs;
  final Value<int> rowid;
  const UserProfilesCompanion({
    this.id = const Value.absent(),
    this.sleepStartMin = const Value.absent(),
    this.sleepEndMin = const Value.absent(),
    this.chronotype = const Value.absent(),
    this.ageYears = const Value.absent(),
    this.sex = const Value.absent(),
    this.caffeineMetabolism = const Value.absent(),
    this.workSleepStartMin = const Value.absent(),
    this.workSleepEndMin = const Value.absent(),
    this.freeSleepStartMin = const Value.absent(),
    this.freeSleepEndMin = const Value.absent(),
    this.meqScore = const Value.absent(),
    this.bodyWeightKg = const Value.absent(),
    this.habitualCaffeineMg = const Value.absent(),
    this.bipolarHistory = const Value.absent(),
    this.retinalDisease = const Value.absent(),
    this.photosensitizingMeds = const Value.absent(),
    this.melatoninContraindicationsJson = const Value.absent(),
    this.lightPerception = const Value.absent(),
    this.caffeineSensitive = const Value.absent(),
    this.pregnantOrNursing = const Value.absent(),
    this.defaultUseMelatonin = const Value.absent(),
    this.melatoninConsentUtc = const Value.absent(),
    this.defaultUseCaffeine = const Value.absent(),
    this.defaultUsePreTravel = const Value.absent(),
    this.defaultUseNaps = const Value.absent(),
    this.displayTzMode = const Value.absent(),
    this.revision = const Value.absent(),
    this.updatedAtUtcMs = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  UserProfilesCompanion.insert({
    required String id,
    required int sleepStartMin,
    required int sleepEndMin,
    required String chronotype,
    required int ageYears,
    required String sex,
    this.caffeineMetabolism = const Value.absent(),
    this.workSleepStartMin = const Value.absent(),
    this.workSleepEndMin = const Value.absent(),
    this.freeSleepStartMin = const Value.absent(),
    this.freeSleepEndMin = const Value.absent(),
    this.meqScore = const Value.absent(),
    this.bodyWeightKg = const Value.absent(),
    this.habitualCaffeineMg = const Value.absent(),
    this.bipolarHistory = const Value.absent(),
    this.retinalDisease = const Value.absent(),
    this.photosensitizingMeds = const Value.absent(),
    this.melatoninContraindicationsJson = const Value.absent(),
    this.lightPerception = const Value.absent(),
    this.caffeineSensitive = const Value.absent(),
    this.pregnantOrNursing = const Value.absent(),
    this.defaultUseMelatonin = const Value.absent(),
    this.melatoninConsentUtc = const Value.absent(),
    this.defaultUseCaffeine = const Value.absent(),
    this.defaultUsePreTravel = const Value.absent(),
    this.defaultUseNaps = const Value.absent(),
    this.displayTzMode = const Value.absent(),
    this.revision = const Value.absent(),
    required int updatedAtUtcMs,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       sleepStartMin = Value(sleepStartMin),
       sleepEndMin = Value(sleepEndMin),
       chronotype = Value(chronotype),
       ageYears = Value(ageYears),
       sex = Value(sex),
       updatedAtUtcMs = Value(updatedAtUtcMs);
  static Insertable<UserProfile> custom({
    Expression<String>? id,
    Expression<int>? sleepStartMin,
    Expression<int>? sleepEndMin,
    Expression<String>? chronotype,
    Expression<int>? ageYears,
    Expression<String>? sex,
    Expression<String>? caffeineMetabolism,
    Expression<int>? workSleepStartMin,
    Expression<int>? workSleepEndMin,
    Expression<int>? freeSleepStartMin,
    Expression<int>? freeSleepEndMin,
    Expression<int>? meqScore,
    Expression<double>? bodyWeightKg,
    Expression<double>? habitualCaffeineMg,
    Expression<int>? bipolarHistory,
    Expression<int>? retinalDisease,
    Expression<int>? photosensitizingMeds,
    Expression<String>? melatoninContraindicationsJson,
    Expression<int>? lightPerception,
    Expression<int>? caffeineSensitive,
    Expression<int>? pregnantOrNursing,
    Expression<int>? defaultUseMelatonin,
    Expression<int>? melatoninConsentUtc,
    Expression<int>? defaultUseCaffeine,
    Expression<int>? defaultUsePreTravel,
    Expression<int>? defaultUseNaps,
    Expression<String>? displayTzMode,
    Expression<int>? revision,
    Expression<int>? updatedAtUtcMs,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (sleepStartMin != null) 'sleep_start_min': sleepStartMin,
      if (sleepEndMin != null) 'sleep_end_min': sleepEndMin,
      if (chronotype != null) 'chronotype': chronotype,
      if (ageYears != null) 'age_years': ageYears,
      if (sex != null) 'sex': sex,
      if (caffeineMetabolism != null) 'caffeine_metabolism': caffeineMetabolism,
      if (workSleepStartMin != null) 'work_sleep_start_min': workSleepStartMin,
      if (workSleepEndMin != null) 'work_sleep_end_min': workSleepEndMin,
      if (freeSleepStartMin != null) 'free_sleep_start_min': freeSleepStartMin,
      if (freeSleepEndMin != null) 'free_sleep_end_min': freeSleepEndMin,
      if (meqScore != null) 'meq_score': meqScore,
      if (bodyWeightKg != null) 'body_weight_kg': bodyWeightKg,
      if (habitualCaffeineMg != null) 'habitual_caffeine_mg': habitualCaffeineMg,
      if (bipolarHistory != null) 'bipolar_history': bipolarHistory,
      if (retinalDisease != null) 'retinal_disease': retinalDisease,
      if (photosensitizingMeds != null) 'photosensitizing_meds': photosensitizingMeds,
      if (melatoninContraindicationsJson != null)
        'melatonin_contraindications_json': melatoninContraindicationsJson,
      if (lightPerception != null) 'light_perception': lightPerception,
      if (caffeineSensitive != null) 'caffeine_sensitive': caffeineSensitive,
      if (pregnantOrNursing != null) 'pregnant_or_nursing': pregnantOrNursing,
      if (defaultUseMelatonin != null) 'default_use_melatonin': defaultUseMelatonin,
      if (melatoninConsentUtc != null) 'melatonin_consent_utc': melatoninConsentUtc,
      if (defaultUseCaffeine != null) 'default_use_caffeine': defaultUseCaffeine,
      if (defaultUsePreTravel != null) 'default_use_pre_travel': defaultUsePreTravel,
      if (defaultUseNaps != null) 'default_use_naps': defaultUseNaps,
      if (displayTzMode != null) 'display_tz_mode': displayTzMode,
      if (revision != null) 'revision': revision,
      if (updatedAtUtcMs != null) 'updated_at_utc_ms': updatedAtUtcMs,
      if (rowid != null) 'rowid': rowid,
    });
  }

  UserProfilesCompanion copyWith({
    Value<String>? id,
    Value<int>? sleepStartMin,
    Value<int>? sleepEndMin,
    Value<String>? chronotype,
    Value<int>? ageYears,
    Value<String>? sex,
    Value<String>? caffeineMetabolism,
    Value<int?>? workSleepStartMin,
    Value<int?>? workSleepEndMin,
    Value<int?>? freeSleepStartMin,
    Value<int?>? freeSleepEndMin,
    Value<int?>? meqScore,
    Value<double>? bodyWeightKg,
    Value<double>? habitualCaffeineMg,
    Value<int>? bipolarHistory,
    Value<int>? retinalDisease,
    Value<int>? photosensitizingMeds,
    Value<String>? melatoninContraindicationsJson,
    Value<int>? lightPerception,
    Value<int>? caffeineSensitive,
    Value<int>? pregnantOrNursing,
    Value<int>? defaultUseMelatonin,
    Value<int?>? melatoninConsentUtc,
    Value<int>? defaultUseCaffeine,
    Value<int>? defaultUsePreTravel,
    Value<int>? defaultUseNaps,
    Value<String>? displayTzMode,
    Value<int>? revision,
    Value<int>? updatedAtUtcMs,
    Value<int>? rowid,
  }) {
    return UserProfilesCompanion(
      id: id ?? this.id,
      sleepStartMin: sleepStartMin ?? this.sleepStartMin,
      sleepEndMin: sleepEndMin ?? this.sleepEndMin,
      chronotype: chronotype ?? this.chronotype,
      ageYears: ageYears ?? this.ageYears,
      sex: sex ?? this.sex,
      caffeineMetabolism: caffeineMetabolism ?? this.caffeineMetabolism,
      workSleepStartMin: workSleepStartMin ?? this.workSleepStartMin,
      workSleepEndMin: workSleepEndMin ?? this.workSleepEndMin,
      freeSleepStartMin: freeSleepStartMin ?? this.freeSleepStartMin,
      freeSleepEndMin: freeSleepEndMin ?? this.freeSleepEndMin,
      meqScore: meqScore ?? this.meqScore,
      bodyWeightKg: bodyWeightKg ?? this.bodyWeightKg,
      habitualCaffeineMg: habitualCaffeineMg ?? this.habitualCaffeineMg,
      bipolarHistory: bipolarHistory ?? this.bipolarHistory,
      retinalDisease: retinalDisease ?? this.retinalDisease,
      photosensitizingMeds: photosensitizingMeds ?? this.photosensitizingMeds,
      melatoninContraindicationsJson:
          melatoninContraindicationsJson ?? this.melatoninContraindicationsJson,
      lightPerception: lightPerception ?? this.lightPerception,
      caffeineSensitive: caffeineSensitive ?? this.caffeineSensitive,
      pregnantOrNursing: pregnantOrNursing ?? this.pregnantOrNursing,
      defaultUseMelatonin: defaultUseMelatonin ?? this.defaultUseMelatonin,
      melatoninConsentUtc: melatoninConsentUtc ?? this.melatoninConsentUtc,
      defaultUseCaffeine: defaultUseCaffeine ?? this.defaultUseCaffeine,
      defaultUsePreTravel: defaultUsePreTravel ?? this.defaultUsePreTravel,
      defaultUseNaps: defaultUseNaps ?? this.defaultUseNaps,
      displayTzMode: displayTzMode ?? this.displayTzMode,
      revision: revision ?? this.revision,
      updatedAtUtcMs: updatedAtUtcMs ?? this.updatedAtUtcMs,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (sleepStartMin.present) {
      map['sleep_start_min'] = Variable<int>(sleepStartMin.value);
    }
    if (sleepEndMin.present) {
      map['sleep_end_min'] = Variable<int>(sleepEndMin.value);
    }
    if (chronotype.present) {
      map['chronotype'] = Variable<String>(chronotype.value);
    }
    if (ageYears.present) {
      map['age_years'] = Variable<int>(ageYears.value);
    }
    if (sex.present) {
      map['sex'] = Variable<String>(sex.value);
    }
    if (caffeineMetabolism.present) {
      map['caffeine_metabolism'] = Variable<String>(caffeineMetabolism.value);
    }
    if (workSleepStartMin.present) {
      map['work_sleep_start_min'] = Variable<int>(workSleepStartMin.value);
    }
    if (workSleepEndMin.present) {
      map['work_sleep_end_min'] = Variable<int>(workSleepEndMin.value);
    }
    if (freeSleepStartMin.present) {
      map['free_sleep_start_min'] = Variable<int>(freeSleepStartMin.value);
    }
    if (freeSleepEndMin.present) {
      map['free_sleep_end_min'] = Variable<int>(freeSleepEndMin.value);
    }
    if (meqScore.present) {
      map['meq_score'] = Variable<int>(meqScore.value);
    }
    if (bodyWeightKg.present) {
      map['body_weight_kg'] = Variable<double>(bodyWeightKg.value);
    }
    if (habitualCaffeineMg.present) {
      map['habitual_caffeine_mg'] = Variable<double>(habitualCaffeineMg.value);
    }
    if (bipolarHistory.present) {
      map['bipolar_history'] = Variable<int>(bipolarHistory.value);
    }
    if (retinalDisease.present) {
      map['retinal_disease'] = Variable<int>(retinalDisease.value);
    }
    if (photosensitizingMeds.present) {
      map['photosensitizing_meds'] = Variable<int>(photosensitizingMeds.value);
    }
    if (melatoninContraindicationsJson.present) {
      map['melatonin_contraindications_json'] = Variable<String>(
        melatoninContraindicationsJson.value,
      );
    }
    if (lightPerception.present) {
      map['light_perception'] = Variable<int>(lightPerception.value);
    }
    if (caffeineSensitive.present) {
      map['caffeine_sensitive'] = Variable<int>(caffeineSensitive.value);
    }
    if (pregnantOrNursing.present) {
      map['pregnant_or_nursing'] = Variable<int>(pregnantOrNursing.value);
    }
    if (defaultUseMelatonin.present) {
      map['default_use_melatonin'] = Variable<int>(defaultUseMelatonin.value);
    }
    if (melatoninConsentUtc.present) {
      map['melatonin_consent_utc'] = Variable<int>(melatoninConsentUtc.value);
    }
    if (defaultUseCaffeine.present) {
      map['default_use_caffeine'] = Variable<int>(defaultUseCaffeine.value);
    }
    if (defaultUsePreTravel.present) {
      map['default_use_pre_travel'] = Variable<int>(defaultUsePreTravel.value);
    }
    if (defaultUseNaps.present) {
      map['default_use_naps'] = Variable<int>(defaultUseNaps.value);
    }
    if (displayTzMode.present) {
      map['display_tz_mode'] = Variable<String>(displayTzMode.value);
    }
    if (revision.present) {
      map['revision'] = Variable<int>(revision.value);
    }
    if (updatedAtUtcMs.present) {
      map['updated_at_utc_ms'] = Variable<int>(updatedAtUtcMs.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('UserProfilesCompanion(')
          ..write('id: $id, ')
          ..write('sleepStartMin: $sleepStartMin, ')
          ..write('sleepEndMin: $sleepEndMin, ')
          ..write('chronotype: $chronotype, ')
          ..write('ageYears: $ageYears, ')
          ..write('sex: $sex, ')
          ..write('caffeineMetabolism: $caffeineMetabolism, ')
          ..write('workSleepStartMin: $workSleepStartMin, ')
          ..write('workSleepEndMin: $workSleepEndMin, ')
          ..write('freeSleepStartMin: $freeSleepStartMin, ')
          ..write('freeSleepEndMin: $freeSleepEndMin, ')
          ..write('meqScore: $meqScore, ')
          ..write('bodyWeightKg: $bodyWeightKg, ')
          ..write('habitualCaffeineMg: $habitualCaffeineMg, ')
          ..write('bipolarHistory: $bipolarHistory, ')
          ..write('retinalDisease: $retinalDisease, ')
          ..write('photosensitizingMeds: $photosensitizingMeds, ')
          ..write('melatoninContraindicationsJson: $melatoninContraindicationsJson, ')
          ..write('lightPerception: $lightPerception, ')
          ..write('caffeineSensitive: $caffeineSensitive, ')
          ..write('pregnantOrNursing: $pregnantOrNursing, ')
          ..write('defaultUseMelatonin: $defaultUseMelatonin, ')
          ..write('melatoninConsentUtc: $melatoninConsentUtc, ')
          ..write('defaultUseCaffeine: $defaultUseCaffeine, ')
          ..write('defaultUsePreTravel: $defaultUsePreTravel, ')
          ..write('defaultUseNaps: $defaultUseNaps, ')
          ..write('displayTzMode: $displayTzMode, ')
          ..write('revision: $revision, ')
          ..write('updatedAtUtcMs: $updatedAtUtcMs, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $TripsTable extends Trips with TableInfo<$TripsTable, Trip> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $TripsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _profileIdMeta = const VerificationMeta('profileId');
  @override
  late final GeneratedColumn<String> profileId = GeneratedColumn<String>(
    'profile_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES user_profiles (id)'),
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    check: () => status.isIn(const ['DRAFT', 'UPCOMING', 'ACTIVE', 'COMPLETED', 'ARCHIVED']),
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _homeIanaTzMeta = const VerificationMeta('homeIanaTz');
  @override
  late final GeneratedColumn<String> homeIanaTz = GeneratedColumn<String>(
    'home_iana_tz',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _revisionMeta = const VerificationMeta('revision');
  @override
  late final GeneratedColumn<int> revision = GeneratedColumn<int>(
    'revision',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(1),
  );
  static const VerificationMeta _createdAtUtcMsMeta = const VerificationMeta('createdAtUtcMs');
  @override
  late final GeneratedColumn<int> createdAtUtcMs = GeneratedColumn<int>(
    'created_at_utc_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtUtcMsMeta = const VerificationMeta('updatedAtUtcMs');
  @override
  late final GeneratedColumn<int> updatedAtUtcMs = GeneratedColumn<int>(
    'updated_at_utc_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _deletedAtUtcMsMeta = const VerificationMeta('deletedAtUtcMs');
  @override
  late final GeneratedColumn<int> deletedAtUtcMs = GeneratedColumn<int>(
    'deleted_at_utc_ms',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    profileId,
    title,
    status,
    homeIanaTz,
    revision,
    createdAtUtcMs,
    updatedAtUtcMs,
    deletedAtUtcMs,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'trips';
  @override
  VerificationContext validateIntegrity(Insertable<Trip> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('profile_id')) {
      context.handle(
        _profileIdMeta,
        profileId.isAcceptableOrUnknown(data['profile_id']!, _profileIdMeta),
      );
    } else if (isInserting) {
      context.missing(_profileIdMeta);
    }
    if (data.containsKey('title')) {
      context.handle(_titleMeta, title.isAcceptableOrUnknown(data['title']!, _titleMeta));
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('status')) {
      context.handle(_statusMeta, status.isAcceptableOrUnknown(data['status']!, _statusMeta));
    } else if (isInserting) {
      context.missing(_statusMeta);
    }
    if (data.containsKey('home_iana_tz')) {
      context.handle(
        _homeIanaTzMeta,
        homeIanaTz.isAcceptableOrUnknown(data['home_iana_tz']!, _homeIanaTzMeta),
      );
    } else if (isInserting) {
      context.missing(_homeIanaTzMeta);
    }
    if (data.containsKey('revision')) {
      context.handle(
        _revisionMeta,
        revision.isAcceptableOrUnknown(data['revision']!, _revisionMeta),
      );
    }
    if (data.containsKey('created_at_utc_ms')) {
      context.handle(
        _createdAtUtcMsMeta,
        createdAtUtcMs.isAcceptableOrUnknown(data['created_at_utc_ms']!, _createdAtUtcMsMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtUtcMsMeta);
    }
    if (data.containsKey('updated_at_utc_ms')) {
      context.handle(
        _updatedAtUtcMsMeta,
        updatedAtUtcMs.isAcceptableOrUnknown(data['updated_at_utc_ms']!, _updatedAtUtcMsMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtUtcMsMeta);
    }
    if (data.containsKey('deleted_at_utc_ms')) {
      context.handle(
        _deletedAtUtcMsMeta,
        deletedAtUtcMs.isAcceptableOrUnknown(data['deleted_at_utc_ms']!, _deletedAtUtcMsMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Trip map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Trip(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      profileId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}profile_id'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}status'],
      )!,
      homeIanaTz: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}home_iana_tz'],
      )!,
      revision: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}revision'],
      )!,
      createdAtUtcMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at_utc_ms'],
      )!,
      updatedAtUtcMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at_utc_ms'],
      )!,
      deletedAtUtcMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}deleted_at_utc_ms'],
      ),
    );
  }

  @override
  $TripsTable createAlias(String alias) {
    return $TripsTable(attachedDatabase, alias);
  }
}

class Trip extends DataClass implements Insertable<Trip> {
  final String id;
  final String profileId;
  final String title;
  final String status;
  final String homeIanaTz;
  final int revision;
  final int createdAtUtcMs;
  final int updatedAtUtcMs;
  final int? deletedAtUtcMs;
  const Trip({
    required this.id,
    required this.profileId,
    required this.title,
    required this.status,
    required this.homeIanaTz,
    required this.revision,
    required this.createdAtUtcMs,
    required this.updatedAtUtcMs,
    this.deletedAtUtcMs,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['profile_id'] = Variable<String>(profileId);
    map['title'] = Variable<String>(title);
    map['status'] = Variable<String>(status);
    map['home_iana_tz'] = Variable<String>(homeIanaTz);
    map['revision'] = Variable<int>(revision);
    map['created_at_utc_ms'] = Variable<int>(createdAtUtcMs);
    map['updated_at_utc_ms'] = Variable<int>(updatedAtUtcMs);
    if (!nullToAbsent || deletedAtUtcMs != null) {
      map['deleted_at_utc_ms'] = Variable<int>(deletedAtUtcMs);
    }
    return map;
  }

  TripsCompanion toCompanion(bool nullToAbsent) {
    return TripsCompanion(
      id: Value(id),
      profileId: Value(profileId),
      title: Value(title),
      status: Value(status),
      homeIanaTz: Value(homeIanaTz),
      revision: Value(revision),
      createdAtUtcMs: Value(createdAtUtcMs),
      updatedAtUtcMs: Value(updatedAtUtcMs),
      deletedAtUtcMs: deletedAtUtcMs == null && nullToAbsent
          ? const Value.absent()
          : Value(deletedAtUtcMs),
    );
  }

  factory Trip.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Trip(
      id: serializer.fromJson<String>(json['id']),
      profileId: serializer.fromJson<String>(json['profileId']),
      title: serializer.fromJson<String>(json['title']),
      status: serializer.fromJson<String>(json['status']),
      homeIanaTz: serializer.fromJson<String>(json['homeIanaTz']),
      revision: serializer.fromJson<int>(json['revision']),
      createdAtUtcMs: serializer.fromJson<int>(json['createdAtUtcMs']),
      updatedAtUtcMs: serializer.fromJson<int>(json['updatedAtUtcMs']),
      deletedAtUtcMs: serializer.fromJson<int?>(json['deletedAtUtcMs']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'profileId': serializer.toJson<String>(profileId),
      'title': serializer.toJson<String>(title),
      'status': serializer.toJson<String>(status),
      'homeIanaTz': serializer.toJson<String>(homeIanaTz),
      'revision': serializer.toJson<int>(revision),
      'createdAtUtcMs': serializer.toJson<int>(createdAtUtcMs),
      'updatedAtUtcMs': serializer.toJson<int>(updatedAtUtcMs),
      'deletedAtUtcMs': serializer.toJson<int?>(deletedAtUtcMs),
    };
  }

  Trip copyWith({
    String? id,
    String? profileId,
    String? title,
    String? status,
    String? homeIanaTz,
    int? revision,
    int? createdAtUtcMs,
    int? updatedAtUtcMs,
    Value<int?> deletedAtUtcMs = const Value.absent(),
  }) => Trip(
    id: id ?? this.id,
    profileId: profileId ?? this.profileId,
    title: title ?? this.title,
    status: status ?? this.status,
    homeIanaTz: homeIanaTz ?? this.homeIanaTz,
    revision: revision ?? this.revision,
    createdAtUtcMs: createdAtUtcMs ?? this.createdAtUtcMs,
    updatedAtUtcMs: updatedAtUtcMs ?? this.updatedAtUtcMs,
    deletedAtUtcMs: deletedAtUtcMs.present ? deletedAtUtcMs.value : this.deletedAtUtcMs,
  );
  Trip copyWithCompanion(TripsCompanion data) {
    return Trip(
      id: data.id.present ? data.id.value : this.id,
      profileId: data.profileId.present ? data.profileId.value : this.profileId,
      title: data.title.present ? data.title.value : this.title,
      status: data.status.present ? data.status.value : this.status,
      homeIanaTz: data.homeIanaTz.present ? data.homeIanaTz.value : this.homeIanaTz,
      revision: data.revision.present ? data.revision.value : this.revision,
      createdAtUtcMs: data.createdAtUtcMs.present ? data.createdAtUtcMs.value : this.createdAtUtcMs,
      updatedAtUtcMs: data.updatedAtUtcMs.present ? data.updatedAtUtcMs.value : this.updatedAtUtcMs,
      deletedAtUtcMs: data.deletedAtUtcMs.present ? data.deletedAtUtcMs.value : this.deletedAtUtcMs,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Trip(')
          ..write('id: $id, ')
          ..write('profileId: $profileId, ')
          ..write('title: $title, ')
          ..write('status: $status, ')
          ..write('homeIanaTz: $homeIanaTz, ')
          ..write('revision: $revision, ')
          ..write('createdAtUtcMs: $createdAtUtcMs, ')
          ..write('updatedAtUtcMs: $updatedAtUtcMs, ')
          ..write('deletedAtUtcMs: $deletedAtUtcMs')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    profileId,
    title,
    status,
    homeIanaTz,
    revision,
    createdAtUtcMs,
    updatedAtUtcMs,
    deletedAtUtcMs,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Trip &&
          other.id == this.id &&
          other.profileId == this.profileId &&
          other.title == this.title &&
          other.status == this.status &&
          other.homeIanaTz == this.homeIanaTz &&
          other.revision == this.revision &&
          other.createdAtUtcMs == this.createdAtUtcMs &&
          other.updatedAtUtcMs == this.updatedAtUtcMs &&
          other.deletedAtUtcMs == this.deletedAtUtcMs);
}

class TripsCompanion extends UpdateCompanion<Trip> {
  final Value<String> id;
  final Value<String> profileId;
  final Value<String> title;
  final Value<String> status;
  final Value<String> homeIanaTz;
  final Value<int> revision;
  final Value<int> createdAtUtcMs;
  final Value<int> updatedAtUtcMs;
  final Value<int?> deletedAtUtcMs;
  final Value<int> rowid;
  const TripsCompanion({
    this.id = const Value.absent(),
    this.profileId = const Value.absent(),
    this.title = const Value.absent(),
    this.status = const Value.absent(),
    this.homeIanaTz = const Value.absent(),
    this.revision = const Value.absent(),
    this.createdAtUtcMs = const Value.absent(),
    this.updatedAtUtcMs = const Value.absent(),
    this.deletedAtUtcMs = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  TripsCompanion.insert({
    required String id,
    required String profileId,
    required String title,
    required String status,
    required String homeIanaTz,
    this.revision = const Value.absent(),
    required int createdAtUtcMs,
    required int updatedAtUtcMs,
    this.deletedAtUtcMs = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       profileId = Value(profileId),
       title = Value(title),
       status = Value(status),
       homeIanaTz = Value(homeIanaTz),
       createdAtUtcMs = Value(createdAtUtcMs),
       updatedAtUtcMs = Value(updatedAtUtcMs);
  static Insertable<Trip> custom({
    Expression<String>? id,
    Expression<String>? profileId,
    Expression<String>? title,
    Expression<String>? status,
    Expression<String>? homeIanaTz,
    Expression<int>? revision,
    Expression<int>? createdAtUtcMs,
    Expression<int>? updatedAtUtcMs,
    Expression<int>? deletedAtUtcMs,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (profileId != null) 'profile_id': profileId,
      if (title != null) 'title': title,
      if (status != null) 'status': status,
      if (homeIanaTz != null) 'home_iana_tz': homeIanaTz,
      if (revision != null) 'revision': revision,
      if (createdAtUtcMs != null) 'created_at_utc_ms': createdAtUtcMs,
      if (updatedAtUtcMs != null) 'updated_at_utc_ms': updatedAtUtcMs,
      if (deletedAtUtcMs != null) 'deleted_at_utc_ms': deletedAtUtcMs,
      if (rowid != null) 'rowid': rowid,
    });
  }

  TripsCompanion copyWith({
    Value<String>? id,
    Value<String>? profileId,
    Value<String>? title,
    Value<String>? status,
    Value<String>? homeIanaTz,
    Value<int>? revision,
    Value<int>? createdAtUtcMs,
    Value<int>? updatedAtUtcMs,
    Value<int?>? deletedAtUtcMs,
    Value<int>? rowid,
  }) {
    return TripsCompanion(
      id: id ?? this.id,
      profileId: profileId ?? this.profileId,
      title: title ?? this.title,
      status: status ?? this.status,
      homeIanaTz: homeIanaTz ?? this.homeIanaTz,
      revision: revision ?? this.revision,
      createdAtUtcMs: createdAtUtcMs ?? this.createdAtUtcMs,
      updatedAtUtcMs: updatedAtUtcMs ?? this.updatedAtUtcMs,
      deletedAtUtcMs: deletedAtUtcMs ?? this.deletedAtUtcMs,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (profileId.present) {
      map['profile_id'] = Variable<String>(profileId.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (homeIanaTz.present) {
      map['home_iana_tz'] = Variable<String>(homeIanaTz.value);
    }
    if (revision.present) {
      map['revision'] = Variable<int>(revision.value);
    }
    if (createdAtUtcMs.present) {
      map['created_at_utc_ms'] = Variable<int>(createdAtUtcMs.value);
    }
    if (updatedAtUtcMs.present) {
      map['updated_at_utc_ms'] = Variable<int>(updatedAtUtcMs.value);
    }
    if (deletedAtUtcMs.present) {
      map['deleted_at_utc_ms'] = Variable<int>(deletedAtUtcMs.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('TripsCompanion(')
          ..write('id: $id, ')
          ..write('profileId: $profileId, ')
          ..write('title: $title, ')
          ..write('status: $status, ')
          ..write('homeIanaTz: $homeIanaTz, ')
          ..write('revision: $revision, ')
          ..write('createdAtUtcMs: $createdAtUtcMs, ')
          ..write('updatedAtUtcMs: $updatedAtUtcMs, ')
          ..write('deletedAtUtcMs: $deletedAtUtcMs, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $FlightLegsTable extends FlightLegs with TableInfo<$FlightLegsTable, FlightLeg> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $FlightLegsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _tripIdMeta = const VerificationMeta('tripId');
  @override
  late final GeneratedColumn<String> tripId = GeneratedColumn<String>(
    'trip_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES trips (id) ON DELETE CASCADE',
    ),
  );
  static const VerificationMeta _legOrderMeta = const VerificationMeta('legOrder');
  @override
  late final GeneratedColumn<int> legOrder = GeneratedColumn<int>(
    'leg_order',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _carrierIataMeta = const VerificationMeta('carrierIata');
  @override
  late final GeneratedColumn<String> carrierIata = GeneratedColumn<String>(
    'carrier_iata',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _flightNumberMeta = const VerificationMeta('flightNumber');
  @override
  late final GeneratedColumn<String> flightNumber = GeneratedColumn<String>(
    'flight_number',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _originIataMeta = const VerificationMeta('originIata');
  @override
  late final GeneratedColumn<String> originIata = GeneratedColumn<String>(
    'origin_iata',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(origin_iata) = 3)',
  );
  static const VerificationMeta _destIataMeta = const VerificationMeta('destIata');
  @override
  late final GeneratedColumn<String> destIata = GeneratedColumn<String>(
    'dest_iata',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(dest_iata) = 3)',
  );
  static const VerificationMeta _depLocalWallMeta = const VerificationMeta('depLocalWall');
  @override
  late final GeneratedColumn<String> depLocalWall = GeneratedColumn<String>(
    'dep_local_wall',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _arrLocalWallMeta = const VerificationMeta('arrLocalWall');
  @override
  late final GeneratedColumn<String> arrLocalWall = GeneratedColumn<String>(
    'arr_local_wall',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _depUtcMsMeta = const VerificationMeta('depUtcMs');
  @override
  late final GeneratedColumn<int> depUtcMs = GeneratedColumn<int>(
    'dep_utc_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _arrUtcMsMeta = const VerificationMeta('arrUtcMs');
  @override
  late final GeneratedColumn<int> arrUtcMs = GeneratedColumn<int>(
    'arr_utc_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _depTzOffsetMinMeta = const VerificationMeta('depTzOffsetMin');
  @override
  late final GeneratedColumn<int> depTzOffsetMin = GeneratedColumn<int>(
    'dep_tz_offset_min',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _arrTzOffsetMinMeta = const VerificationMeta('arrTzOffsetMin');
  @override
  late final GeneratedColumn<int> arrTzOffsetMin = GeneratedColumn<int>(
    'arr_tz_offset_min',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _tzdataVersionMeta = const VerificationMeta('tzdataVersion');
  @override
  late final GeneratedColumn<String> tzdataVersion = GeneratedColumn<String>(
    'tzdata_version',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    check: () => status.isIn(const ['SCHEDULED', 'DELAYED', 'CANCELED']),
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('SCHEDULED'),
  );
  static const VerificationMeta _updatedAtUtcMsMeta = const VerificationMeta('updatedAtUtcMs');
  @override
  late final GeneratedColumn<int> updatedAtUtcMs = GeneratedColumn<int>(
    'updated_at_utc_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    tripId,
    legOrder,
    carrierIata,
    flightNumber,
    originIata,
    destIata,
    depLocalWall,
    arrLocalWall,
    depUtcMs,
    arrUtcMs,
    depTzOffsetMin,
    arrTzOffsetMin,
    tzdataVersion,
    status,
    updatedAtUtcMs,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'flight_legs';
  @override
  VerificationContext validateIntegrity(
    Insertable<FlightLeg> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('trip_id')) {
      context.handle(_tripIdMeta, tripId.isAcceptableOrUnknown(data['trip_id']!, _tripIdMeta));
    } else if (isInserting) {
      context.missing(_tripIdMeta);
    }
    if (data.containsKey('leg_order')) {
      context.handle(
        _legOrderMeta,
        legOrder.isAcceptableOrUnknown(data['leg_order']!, _legOrderMeta),
      );
    } else if (isInserting) {
      context.missing(_legOrderMeta);
    }
    if (data.containsKey('carrier_iata')) {
      context.handle(
        _carrierIataMeta,
        carrierIata.isAcceptableOrUnknown(data['carrier_iata']!, _carrierIataMeta),
      );
    }
    if (data.containsKey('flight_number')) {
      context.handle(
        _flightNumberMeta,
        flightNumber.isAcceptableOrUnknown(data['flight_number']!, _flightNumberMeta),
      );
    }
    if (data.containsKey('origin_iata')) {
      context.handle(
        _originIataMeta,
        originIata.isAcceptableOrUnknown(data['origin_iata']!, _originIataMeta),
      );
    } else if (isInserting) {
      context.missing(_originIataMeta);
    }
    if (data.containsKey('dest_iata')) {
      context.handle(
        _destIataMeta,
        destIata.isAcceptableOrUnknown(data['dest_iata']!, _destIataMeta),
      );
    } else if (isInserting) {
      context.missing(_destIataMeta);
    }
    if (data.containsKey('dep_local_wall')) {
      context.handle(
        _depLocalWallMeta,
        depLocalWall.isAcceptableOrUnknown(data['dep_local_wall']!, _depLocalWallMeta),
      );
    } else if (isInserting) {
      context.missing(_depLocalWallMeta);
    }
    if (data.containsKey('arr_local_wall')) {
      context.handle(
        _arrLocalWallMeta,
        arrLocalWall.isAcceptableOrUnknown(data['arr_local_wall']!, _arrLocalWallMeta),
      );
    } else if (isInserting) {
      context.missing(_arrLocalWallMeta);
    }
    if (data.containsKey('dep_utc_ms')) {
      context.handle(
        _depUtcMsMeta,
        depUtcMs.isAcceptableOrUnknown(data['dep_utc_ms']!, _depUtcMsMeta),
      );
    } else if (isInserting) {
      context.missing(_depUtcMsMeta);
    }
    if (data.containsKey('arr_utc_ms')) {
      context.handle(
        _arrUtcMsMeta,
        arrUtcMs.isAcceptableOrUnknown(data['arr_utc_ms']!, _arrUtcMsMeta),
      );
    } else if (isInserting) {
      context.missing(_arrUtcMsMeta);
    }
    if (data.containsKey('dep_tz_offset_min')) {
      context.handle(
        _depTzOffsetMinMeta,
        depTzOffsetMin.isAcceptableOrUnknown(data['dep_tz_offset_min']!, _depTzOffsetMinMeta),
      );
    } else if (isInserting) {
      context.missing(_depTzOffsetMinMeta);
    }
    if (data.containsKey('arr_tz_offset_min')) {
      context.handle(
        _arrTzOffsetMinMeta,
        arrTzOffsetMin.isAcceptableOrUnknown(data['arr_tz_offset_min']!, _arrTzOffsetMinMeta),
      );
    } else if (isInserting) {
      context.missing(_arrTzOffsetMinMeta);
    }
    if (data.containsKey('tzdata_version')) {
      context.handle(
        _tzdataVersionMeta,
        tzdataVersion.isAcceptableOrUnknown(data['tzdata_version']!, _tzdataVersionMeta),
      );
    } else if (isInserting) {
      context.missing(_tzdataVersionMeta);
    }
    if (data.containsKey('status')) {
      context.handle(_statusMeta, status.isAcceptableOrUnknown(data['status']!, _statusMeta));
    }
    if (data.containsKey('updated_at_utc_ms')) {
      context.handle(
        _updatedAtUtcMsMeta,
        updatedAtUtcMs.isAcceptableOrUnknown(data['updated_at_utc_ms']!, _updatedAtUtcMsMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtUtcMsMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  FlightLeg map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return FlightLeg(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      tripId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}trip_id'],
      )!,
      legOrder: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}leg_order'],
      )!,
      carrierIata: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}carrier_iata'],
      ),
      flightNumber: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}flight_number'],
      ),
      originIata: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}origin_iata'],
      )!,
      destIata: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}dest_iata'],
      )!,
      depLocalWall: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}dep_local_wall'],
      )!,
      arrLocalWall: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}arr_local_wall'],
      )!,
      depUtcMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}dep_utc_ms'],
      )!,
      arrUtcMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}arr_utc_ms'],
      )!,
      depTzOffsetMin: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}dep_tz_offset_min'],
      )!,
      arrTzOffsetMin: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}arr_tz_offset_min'],
      )!,
      tzdataVersion: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}tzdata_version'],
      )!,
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}status'],
      )!,
      updatedAtUtcMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at_utc_ms'],
      )!,
    );
  }

  @override
  $FlightLegsTable createAlias(String alias) {
    return $FlightLegsTable(attachedDatabase, alias);
  }
}

class FlightLeg extends DataClass implements Insertable<FlightLeg> {
  final String id;
  final String tripId;
  final int legOrder;
  final String? carrierIata;
  final String? flightNumber;
  final String originIata;
  final String destIata;

  /// Authoritative wall-clock strings (`YYYY-MM-DDTHH:mm`, no offset).
  final String depLocalWall;
  final String arrLocalWall;
  final int depUtcMs;
  final int arrUtcMs;
  final int depTzOffsetMin;
  final int arrTzOffsetMin;
  final String tzdataVersion;
  final String status;
  final int updatedAtUtcMs;
  const FlightLeg({
    required this.id,
    required this.tripId,
    required this.legOrder,
    this.carrierIata,
    this.flightNumber,
    required this.originIata,
    required this.destIata,
    required this.depLocalWall,
    required this.arrLocalWall,
    required this.depUtcMs,
    required this.arrUtcMs,
    required this.depTzOffsetMin,
    required this.arrTzOffsetMin,
    required this.tzdataVersion,
    required this.status,
    required this.updatedAtUtcMs,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['trip_id'] = Variable<String>(tripId);
    map['leg_order'] = Variable<int>(legOrder);
    if (!nullToAbsent || carrierIata != null) {
      map['carrier_iata'] = Variable<String>(carrierIata);
    }
    if (!nullToAbsent || flightNumber != null) {
      map['flight_number'] = Variable<String>(flightNumber);
    }
    map['origin_iata'] = Variable<String>(originIata);
    map['dest_iata'] = Variable<String>(destIata);
    map['dep_local_wall'] = Variable<String>(depLocalWall);
    map['arr_local_wall'] = Variable<String>(arrLocalWall);
    map['dep_utc_ms'] = Variable<int>(depUtcMs);
    map['arr_utc_ms'] = Variable<int>(arrUtcMs);
    map['dep_tz_offset_min'] = Variable<int>(depTzOffsetMin);
    map['arr_tz_offset_min'] = Variable<int>(arrTzOffsetMin);
    map['tzdata_version'] = Variable<String>(tzdataVersion);
    map['status'] = Variable<String>(status);
    map['updated_at_utc_ms'] = Variable<int>(updatedAtUtcMs);
    return map;
  }

  FlightLegsCompanion toCompanion(bool nullToAbsent) {
    return FlightLegsCompanion(
      id: Value(id),
      tripId: Value(tripId),
      legOrder: Value(legOrder),
      carrierIata: carrierIata == null && nullToAbsent ? const Value.absent() : Value(carrierIata),
      flightNumber: flightNumber == null && nullToAbsent
          ? const Value.absent()
          : Value(flightNumber),
      originIata: Value(originIata),
      destIata: Value(destIata),
      depLocalWall: Value(depLocalWall),
      arrLocalWall: Value(arrLocalWall),
      depUtcMs: Value(depUtcMs),
      arrUtcMs: Value(arrUtcMs),
      depTzOffsetMin: Value(depTzOffsetMin),
      arrTzOffsetMin: Value(arrTzOffsetMin),
      tzdataVersion: Value(tzdataVersion),
      status: Value(status),
      updatedAtUtcMs: Value(updatedAtUtcMs),
    );
  }

  factory FlightLeg.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return FlightLeg(
      id: serializer.fromJson<String>(json['id']),
      tripId: serializer.fromJson<String>(json['tripId']),
      legOrder: serializer.fromJson<int>(json['legOrder']),
      carrierIata: serializer.fromJson<String?>(json['carrierIata']),
      flightNumber: serializer.fromJson<String?>(json['flightNumber']),
      originIata: serializer.fromJson<String>(json['originIata']),
      destIata: serializer.fromJson<String>(json['destIata']),
      depLocalWall: serializer.fromJson<String>(json['depLocalWall']),
      arrLocalWall: serializer.fromJson<String>(json['arrLocalWall']),
      depUtcMs: serializer.fromJson<int>(json['depUtcMs']),
      arrUtcMs: serializer.fromJson<int>(json['arrUtcMs']),
      depTzOffsetMin: serializer.fromJson<int>(json['depTzOffsetMin']),
      arrTzOffsetMin: serializer.fromJson<int>(json['arrTzOffsetMin']),
      tzdataVersion: serializer.fromJson<String>(json['tzdataVersion']),
      status: serializer.fromJson<String>(json['status']),
      updatedAtUtcMs: serializer.fromJson<int>(json['updatedAtUtcMs']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'tripId': serializer.toJson<String>(tripId),
      'legOrder': serializer.toJson<int>(legOrder),
      'carrierIata': serializer.toJson<String?>(carrierIata),
      'flightNumber': serializer.toJson<String?>(flightNumber),
      'originIata': serializer.toJson<String>(originIata),
      'destIata': serializer.toJson<String>(destIata),
      'depLocalWall': serializer.toJson<String>(depLocalWall),
      'arrLocalWall': serializer.toJson<String>(arrLocalWall),
      'depUtcMs': serializer.toJson<int>(depUtcMs),
      'arrUtcMs': serializer.toJson<int>(arrUtcMs),
      'depTzOffsetMin': serializer.toJson<int>(depTzOffsetMin),
      'arrTzOffsetMin': serializer.toJson<int>(arrTzOffsetMin),
      'tzdataVersion': serializer.toJson<String>(tzdataVersion),
      'status': serializer.toJson<String>(status),
      'updatedAtUtcMs': serializer.toJson<int>(updatedAtUtcMs),
    };
  }

  FlightLeg copyWith({
    String? id,
    String? tripId,
    int? legOrder,
    Value<String?> carrierIata = const Value.absent(),
    Value<String?> flightNumber = const Value.absent(),
    String? originIata,
    String? destIata,
    String? depLocalWall,
    String? arrLocalWall,
    int? depUtcMs,
    int? arrUtcMs,
    int? depTzOffsetMin,
    int? arrTzOffsetMin,
    String? tzdataVersion,
    String? status,
    int? updatedAtUtcMs,
  }) => FlightLeg(
    id: id ?? this.id,
    tripId: tripId ?? this.tripId,
    legOrder: legOrder ?? this.legOrder,
    carrierIata: carrierIata.present ? carrierIata.value : this.carrierIata,
    flightNumber: flightNumber.present ? flightNumber.value : this.flightNumber,
    originIata: originIata ?? this.originIata,
    destIata: destIata ?? this.destIata,
    depLocalWall: depLocalWall ?? this.depLocalWall,
    arrLocalWall: arrLocalWall ?? this.arrLocalWall,
    depUtcMs: depUtcMs ?? this.depUtcMs,
    arrUtcMs: arrUtcMs ?? this.arrUtcMs,
    depTzOffsetMin: depTzOffsetMin ?? this.depTzOffsetMin,
    arrTzOffsetMin: arrTzOffsetMin ?? this.arrTzOffsetMin,
    tzdataVersion: tzdataVersion ?? this.tzdataVersion,
    status: status ?? this.status,
    updatedAtUtcMs: updatedAtUtcMs ?? this.updatedAtUtcMs,
  );
  FlightLeg copyWithCompanion(FlightLegsCompanion data) {
    return FlightLeg(
      id: data.id.present ? data.id.value : this.id,
      tripId: data.tripId.present ? data.tripId.value : this.tripId,
      legOrder: data.legOrder.present ? data.legOrder.value : this.legOrder,
      carrierIata: data.carrierIata.present ? data.carrierIata.value : this.carrierIata,
      flightNumber: data.flightNumber.present ? data.flightNumber.value : this.flightNumber,
      originIata: data.originIata.present ? data.originIata.value : this.originIata,
      destIata: data.destIata.present ? data.destIata.value : this.destIata,
      depLocalWall: data.depLocalWall.present ? data.depLocalWall.value : this.depLocalWall,
      arrLocalWall: data.arrLocalWall.present ? data.arrLocalWall.value : this.arrLocalWall,
      depUtcMs: data.depUtcMs.present ? data.depUtcMs.value : this.depUtcMs,
      arrUtcMs: data.arrUtcMs.present ? data.arrUtcMs.value : this.arrUtcMs,
      depTzOffsetMin: data.depTzOffsetMin.present ? data.depTzOffsetMin.value : this.depTzOffsetMin,
      arrTzOffsetMin: data.arrTzOffsetMin.present ? data.arrTzOffsetMin.value : this.arrTzOffsetMin,
      tzdataVersion: data.tzdataVersion.present ? data.tzdataVersion.value : this.tzdataVersion,
      status: data.status.present ? data.status.value : this.status,
      updatedAtUtcMs: data.updatedAtUtcMs.present ? data.updatedAtUtcMs.value : this.updatedAtUtcMs,
    );
  }

  @override
  String toString() {
    return (StringBuffer('FlightLeg(')
          ..write('id: $id, ')
          ..write('tripId: $tripId, ')
          ..write('legOrder: $legOrder, ')
          ..write('carrierIata: $carrierIata, ')
          ..write('flightNumber: $flightNumber, ')
          ..write('originIata: $originIata, ')
          ..write('destIata: $destIata, ')
          ..write('depLocalWall: $depLocalWall, ')
          ..write('arrLocalWall: $arrLocalWall, ')
          ..write('depUtcMs: $depUtcMs, ')
          ..write('arrUtcMs: $arrUtcMs, ')
          ..write('depTzOffsetMin: $depTzOffsetMin, ')
          ..write('arrTzOffsetMin: $arrTzOffsetMin, ')
          ..write('tzdataVersion: $tzdataVersion, ')
          ..write('status: $status, ')
          ..write('updatedAtUtcMs: $updatedAtUtcMs')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    tripId,
    legOrder,
    carrierIata,
    flightNumber,
    originIata,
    destIata,
    depLocalWall,
    arrLocalWall,
    depUtcMs,
    arrUtcMs,
    depTzOffsetMin,
    arrTzOffsetMin,
    tzdataVersion,
    status,
    updatedAtUtcMs,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is FlightLeg &&
          other.id == this.id &&
          other.tripId == this.tripId &&
          other.legOrder == this.legOrder &&
          other.carrierIata == this.carrierIata &&
          other.flightNumber == this.flightNumber &&
          other.originIata == this.originIata &&
          other.destIata == this.destIata &&
          other.depLocalWall == this.depLocalWall &&
          other.arrLocalWall == this.arrLocalWall &&
          other.depUtcMs == this.depUtcMs &&
          other.arrUtcMs == this.arrUtcMs &&
          other.depTzOffsetMin == this.depTzOffsetMin &&
          other.arrTzOffsetMin == this.arrTzOffsetMin &&
          other.tzdataVersion == this.tzdataVersion &&
          other.status == this.status &&
          other.updatedAtUtcMs == this.updatedAtUtcMs);
}

class FlightLegsCompanion extends UpdateCompanion<FlightLeg> {
  final Value<String> id;
  final Value<String> tripId;
  final Value<int> legOrder;
  final Value<String?> carrierIata;
  final Value<String?> flightNumber;
  final Value<String> originIata;
  final Value<String> destIata;
  final Value<String> depLocalWall;
  final Value<String> arrLocalWall;
  final Value<int> depUtcMs;
  final Value<int> arrUtcMs;
  final Value<int> depTzOffsetMin;
  final Value<int> arrTzOffsetMin;
  final Value<String> tzdataVersion;
  final Value<String> status;
  final Value<int> updatedAtUtcMs;
  final Value<int> rowid;
  const FlightLegsCompanion({
    this.id = const Value.absent(),
    this.tripId = const Value.absent(),
    this.legOrder = const Value.absent(),
    this.carrierIata = const Value.absent(),
    this.flightNumber = const Value.absent(),
    this.originIata = const Value.absent(),
    this.destIata = const Value.absent(),
    this.depLocalWall = const Value.absent(),
    this.arrLocalWall = const Value.absent(),
    this.depUtcMs = const Value.absent(),
    this.arrUtcMs = const Value.absent(),
    this.depTzOffsetMin = const Value.absent(),
    this.arrTzOffsetMin = const Value.absent(),
    this.tzdataVersion = const Value.absent(),
    this.status = const Value.absent(),
    this.updatedAtUtcMs = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  FlightLegsCompanion.insert({
    required String id,
    required String tripId,
    required int legOrder,
    this.carrierIata = const Value.absent(),
    this.flightNumber = const Value.absent(),
    required String originIata,
    required String destIata,
    required String depLocalWall,
    required String arrLocalWall,
    required int depUtcMs,
    required int arrUtcMs,
    required int depTzOffsetMin,
    required int arrTzOffsetMin,
    required String tzdataVersion,
    this.status = const Value.absent(),
    required int updatedAtUtcMs,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       tripId = Value(tripId),
       legOrder = Value(legOrder),
       originIata = Value(originIata),
       destIata = Value(destIata),
       depLocalWall = Value(depLocalWall),
       arrLocalWall = Value(arrLocalWall),
       depUtcMs = Value(depUtcMs),
       arrUtcMs = Value(arrUtcMs),
       depTzOffsetMin = Value(depTzOffsetMin),
       arrTzOffsetMin = Value(arrTzOffsetMin),
       tzdataVersion = Value(tzdataVersion),
       updatedAtUtcMs = Value(updatedAtUtcMs);
  static Insertable<FlightLeg> custom({
    Expression<String>? id,
    Expression<String>? tripId,
    Expression<int>? legOrder,
    Expression<String>? carrierIata,
    Expression<String>? flightNumber,
    Expression<String>? originIata,
    Expression<String>? destIata,
    Expression<String>? depLocalWall,
    Expression<String>? arrLocalWall,
    Expression<int>? depUtcMs,
    Expression<int>? arrUtcMs,
    Expression<int>? depTzOffsetMin,
    Expression<int>? arrTzOffsetMin,
    Expression<String>? tzdataVersion,
    Expression<String>? status,
    Expression<int>? updatedAtUtcMs,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (tripId != null) 'trip_id': tripId,
      if (legOrder != null) 'leg_order': legOrder,
      if (carrierIata != null) 'carrier_iata': carrierIata,
      if (flightNumber != null) 'flight_number': flightNumber,
      if (originIata != null) 'origin_iata': originIata,
      if (destIata != null) 'dest_iata': destIata,
      if (depLocalWall != null) 'dep_local_wall': depLocalWall,
      if (arrLocalWall != null) 'arr_local_wall': arrLocalWall,
      if (depUtcMs != null) 'dep_utc_ms': depUtcMs,
      if (arrUtcMs != null) 'arr_utc_ms': arrUtcMs,
      if (depTzOffsetMin != null) 'dep_tz_offset_min': depTzOffsetMin,
      if (arrTzOffsetMin != null) 'arr_tz_offset_min': arrTzOffsetMin,
      if (tzdataVersion != null) 'tzdata_version': tzdataVersion,
      if (status != null) 'status': status,
      if (updatedAtUtcMs != null) 'updated_at_utc_ms': updatedAtUtcMs,
      if (rowid != null) 'rowid': rowid,
    });
  }

  FlightLegsCompanion copyWith({
    Value<String>? id,
    Value<String>? tripId,
    Value<int>? legOrder,
    Value<String?>? carrierIata,
    Value<String?>? flightNumber,
    Value<String>? originIata,
    Value<String>? destIata,
    Value<String>? depLocalWall,
    Value<String>? arrLocalWall,
    Value<int>? depUtcMs,
    Value<int>? arrUtcMs,
    Value<int>? depTzOffsetMin,
    Value<int>? arrTzOffsetMin,
    Value<String>? tzdataVersion,
    Value<String>? status,
    Value<int>? updatedAtUtcMs,
    Value<int>? rowid,
  }) {
    return FlightLegsCompanion(
      id: id ?? this.id,
      tripId: tripId ?? this.tripId,
      legOrder: legOrder ?? this.legOrder,
      carrierIata: carrierIata ?? this.carrierIata,
      flightNumber: flightNumber ?? this.flightNumber,
      originIata: originIata ?? this.originIata,
      destIata: destIata ?? this.destIata,
      depLocalWall: depLocalWall ?? this.depLocalWall,
      arrLocalWall: arrLocalWall ?? this.arrLocalWall,
      depUtcMs: depUtcMs ?? this.depUtcMs,
      arrUtcMs: arrUtcMs ?? this.arrUtcMs,
      depTzOffsetMin: depTzOffsetMin ?? this.depTzOffsetMin,
      arrTzOffsetMin: arrTzOffsetMin ?? this.arrTzOffsetMin,
      tzdataVersion: tzdataVersion ?? this.tzdataVersion,
      status: status ?? this.status,
      updatedAtUtcMs: updatedAtUtcMs ?? this.updatedAtUtcMs,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (tripId.present) {
      map['trip_id'] = Variable<String>(tripId.value);
    }
    if (legOrder.present) {
      map['leg_order'] = Variable<int>(legOrder.value);
    }
    if (carrierIata.present) {
      map['carrier_iata'] = Variable<String>(carrierIata.value);
    }
    if (flightNumber.present) {
      map['flight_number'] = Variable<String>(flightNumber.value);
    }
    if (originIata.present) {
      map['origin_iata'] = Variable<String>(originIata.value);
    }
    if (destIata.present) {
      map['dest_iata'] = Variable<String>(destIata.value);
    }
    if (depLocalWall.present) {
      map['dep_local_wall'] = Variable<String>(depLocalWall.value);
    }
    if (arrLocalWall.present) {
      map['arr_local_wall'] = Variable<String>(arrLocalWall.value);
    }
    if (depUtcMs.present) {
      map['dep_utc_ms'] = Variable<int>(depUtcMs.value);
    }
    if (arrUtcMs.present) {
      map['arr_utc_ms'] = Variable<int>(arrUtcMs.value);
    }
    if (depTzOffsetMin.present) {
      map['dep_tz_offset_min'] = Variable<int>(depTzOffsetMin.value);
    }
    if (arrTzOffsetMin.present) {
      map['arr_tz_offset_min'] = Variable<int>(arrTzOffsetMin.value);
    }
    if (tzdataVersion.present) {
      map['tzdata_version'] = Variable<String>(tzdataVersion.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (updatedAtUtcMs.present) {
      map['updated_at_utc_ms'] = Variable<int>(updatedAtUtcMs.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('FlightLegsCompanion(')
          ..write('id: $id, ')
          ..write('tripId: $tripId, ')
          ..write('legOrder: $legOrder, ')
          ..write('carrierIata: $carrierIata, ')
          ..write('flightNumber: $flightNumber, ')
          ..write('originIata: $originIata, ')
          ..write('destIata: $destIata, ')
          ..write('depLocalWall: $depLocalWall, ')
          ..write('arrLocalWall: $arrLocalWall, ')
          ..write('depUtcMs: $depUtcMs, ')
          ..write('arrUtcMs: $arrUtcMs, ')
          ..write('depTzOffsetMin: $depTzOffsetMin, ')
          ..write('arrTzOffsetMin: $arrTzOffsetMin, ')
          ..write('tzdataVersion: $tzdataVersion, ')
          ..write('status: $status, ')
          ..write('updatedAtUtcMs: $updatedAtUtcMs, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $CircadianPlansTable extends CircadianPlans
    with TableInfo<$CircadianPlansTable, CircadianPlan> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $CircadianPlansTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _tripIdMeta = const VerificationMeta('tripId');
  @override
  late final GeneratedColumn<String> tripId = GeneratedColumn<String>(
    'trip_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES trips (id) ON DELETE CASCADE',
    ),
  );
  static const VerificationMeta _segmentTypeMeta = const VerificationMeta('segmentType');
  @override
  late final GeneratedColumn<String> segmentType = GeneratedColumn<String>(
    'segment_type',
    aliasedName,
    false,
    check: () => segmentType.isIn(const ['OUTBOUND', 'STOPOVER', 'HOMEBOUND']),
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _strategyMeta = const VerificationMeta('strategy');
  @override
  late final GeneratedColumn<String> strategy = GeneratedColumn<String>(
    'strategy',
    aliasedName,
    false,
    check: () => strategy.isIn(const ['SHIFT_ADVANCE', 'SHIFT_DELAY', 'QUICK_TURNAROUND_ANCHOR']),
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _engineVersionMeta = const VerificationMeta('engineVersion');
  @override
  late final GeneratedColumn<String> engineVersion = GeneratedColumn<String>(
    'engine_version',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _settingsLockedMeta = const VerificationMeta('settingsLocked');
  @override
  late final GeneratedColumn<int> settingsLocked = GeneratedColumn<int>(
    'settings_locked',
    aliasedName,
    false,
    check: () => settingsLocked.isIn(const [0, 1]),
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _profileSnapshotJsonMeta = const VerificationMeta(
    'profileSnapshotJson',
  );
  @override
  late final GeneratedColumn<String> profileSnapshotJson = GeneratedColumn<String>(
    'profile_snapshot_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _horizonStartUtcMsMeta = const VerificationMeta(
    'horizonStartUtcMs',
  );
  @override
  late final GeneratedColumn<int> horizonStartUtcMs = GeneratedColumn<int>(
    'horizon_start_utc_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _horizonEndUtcMsMeta = const VerificationMeta('horizonEndUtcMs');
  @override
  late final GeneratedColumn<int> horizonEndUtcMs = GeneratedColumn<int>(
    'horizon_end_utc_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _generatedAtUtcMsMeta = const VerificationMeta('generatedAtUtcMs');
  @override
  late final GeneratedColumn<int> generatedAtUtcMs = GeneratedColumn<int>(
    'generated_at_utc_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _isCurrentMeta = const VerificationMeta('isCurrent');
  @override
  late final GeneratedColumn<int> isCurrent = GeneratedColumn<int>(
    'is_current',
    aliasedName,
    false,
    check: () => isCurrent.isIn(const [0, 1]),
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(1),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    tripId,
    segmentType,
    strategy,
    engineVersion,
    settingsLocked,
    profileSnapshotJson,
    horizonStartUtcMs,
    horizonEndUtcMs,
    generatedAtUtcMs,
    isCurrent,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'circadian_plans';
  @override
  VerificationContext validateIntegrity(
    Insertable<CircadianPlan> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('trip_id')) {
      context.handle(_tripIdMeta, tripId.isAcceptableOrUnknown(data['trip_id']!, _tripIdMeta));
    } else if (isInserting) {
      context.missing(_tripIdMeta);
    }
    if (data.containsKey('segment_type')) {
      context.handle(
        _segmentTypeMeta,
        segmentType.isAcceptableOrUnknown(data['segment_type']!, _segmentTypeMeta),
      );
    } else if (isInserting) {
      context.missing(_segmentTypeMeta);
    }
    if (data.containsKey('strategy')) {
      context.handle(
        _strategyMeta,
        strategy.isAcceptableOrUnknown(data['strategy']!, _strategyMeta),
      );
    } else if (isInserting) {
      context.missing(_strategyMeta);
    }
    if (data.containsKey('engine_version')) {
      context.handle(
        _engineVersionMeta,
        engineVersion.isAcceptableOrUnknown(data['engine_version']!, _engineVersionMeta),
      );
    } else if (isInserting) {
      context.missing(_engineVersionMeta);
    }
    if (data.containsKey('settings_locked')) {
      context.handle(
        _settingsLockedMeta,
        settingsLocked.isAcceptableOrUnknown(data['settings_locked']!, _settingsLockedMeta),
      );
    }
    if (data.containsKey('profile_snapshot_json')) {
      context.handle(
        _profileSnapshotJsonMeta,
        profileSnapshotJson.isAcceptableOrUnknown(
          data['profile_snapshot_json']!,
          _profileSnapshotJsonMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_profileSnapshotJsonMeta);
    }
    if (data.containsKey('horizon_start_utc_ms')) {
      context.handle(
        _horizonStartUtcMsMeta,
        horizonStartUtcMs.isAcceptableOrUnknown(
          data['horizon_start_utc_ms']!,
          _horizonStartUtcMsMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_horizonStartUtcMsMeta);
    }
    if (data.containsKey('horizon_end_utc_ms')) {
      context.handle(
        _horizonEndUtcMsMeta,
        horizonEndUtcMs.isAcceptableOrUnknown(data['horizon_end_utc_ms']!, _horizonEndUtcMsMeta),
      );
    } else if (isInserting) {
      context.missing(_horizonEndUtcMsMeta);
    }
    if (data.containsKey('generated_at_utc_ms')) {
      context.handle(
        _generatedAtUtcMsMeta,
        generatedAtUtcMs.isAcceptableOrUnknown(data['generated_at_utc_ms']!, _generatedAtUtcMsMeta),
      );
    } else if (isInserting) {
      context.missing(_generatedAtUtcMsMeta);
    }
    if (data.containsKey('is_current')) {
      context.handle(
        _isCurrentMeta,
        isCurrent.isAcceptableOrUnknown(data['is_current']!, _isCurrentMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  CircadianPlan map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return CircadianPlan(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      tripId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}trip_id'],
      )!,
      segmentType: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}segment_type'],
      )!,
      strategy: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}strategy'],
      )!,
      engineVersion: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}engine_version'],
      )!,
      settingsLocked: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}settings_locked'],
      )!,
      profileSnapshotJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}profile_snapshot_json'],
      )!,
      horizonStartUtcMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}horizon_start_utc_ms'],
      )!,
      horizonEndUtcMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}horizon_end_utc_ms'],
      )!,
      generatedAtUtcMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}generated_at_utc_ms'],
      )!,
      isCurrent: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}is_current'],
      )!,
    );
  }

  @override
  $CircadianPlansTable createAlias(String alias) {
    return $CircadianPlansTable(attachedDatabase, alias);
  }
}

class CircadianPlan extends DataClass implements Insertable<CircadianPlan> {
  final String id;
  final String tripId;
  final String segmentType;
  final String strategy;
  final String engineVersion;
  final int settingsLocked;

  /// Immutable JSON snapshot of profile + toggles at generation time (FR-02).
  final String profileSnapshotJson;
  final int horizonStartUtcMs;
  final int horizonEndUtcMs;
  final int generatedAtUtcMs;
  final int isCurrent;
  const CircadianPlan({
    required this.id,
    required this.tripId,
    required this.segmentType,
    required this.strategy,
    required this.engineVersion,
    required this.settingsLocked,
    required this.profileSnapshotJson,
    required this.horizonStartUtcMs,
    required this.horizonEndUtcMs,
    required this.generatedAtUtcMs,
    required this.isCurrent,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['trip_id'] = Variable<String>(tripId);
    map['segment_type'] = Variable<String>(segmentType);
    map['strategy'] = Variable<String>(strategy);
    map['engine_version'] = Variable<String>(engineVersion);
    map['settings_locked'] = Variable<int>(settingsLocked);
    map['profile_snapshot_json'] = Variable<String>(profileSnapshotJson);
    map['horizon_start_utc_ms'] = Variable<int>(horizonStartUtcMs);
    map['horizon_end_utc_ms'] = Variable<int>(horizonEndUtcMs);
    map['generated_at_utc_ms'] = Variable<int>(generatedAtUtcMs);
    map['is_current'] = Variable<int>(isCurrent);
    return map;
  }

  CircadianPlansCompanion toCompanion(bool nullToAbsent) {
    return CircadianPlansCompanion(
      id: Value(id),
      tripId: Value(tripId),
      segmentType: Value(segmentType),
      strategy: Value(strategy),
      engineVersion: Value(engineVersion),
      settingsLocked: Value(settingsLocked),
      profileSnapshotJson: Value(profileSnapshotJson),
      horizonStartUtcMs: Value(horizonStartUtcMs),
      horizonEndUtcMs: Value(horizonEndUtcMs),
      generatedAtUtcMs: Value(generatedAtUtcMs),
      isCurrent: Value(isCurrent),
    );
  }

  factory CircadianPlan.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return CircadianPlan(
      id: serializer.fromJson<String>(json['id']),
      tripId: serializer.fromJson<String>(json['tripId']),
      segmentType: serializer.fromJson<String>(json['segmentType']),
      strategy: serializer.fromJson<String>(json['strategy']),
      engineVersion: serializer.fromJson<String>(json['engineVersion']),
      settingsLocked: serializer.fromJson<int>(json['settingsLocked']),
      profileSnapshotJson: serializer.fromJson<String>(json['profileSnapshotJson']),
      horizonStartUtcMs: serializer.fromJson<int>(json['horizonStartUtcMs']),
      horizonEndUtcMs: serializer.fromJson<int>(json['horizonEndUtcMs']),
      generatedAtUtcMs: serializer.fromJson<int>(json['generatedAtUtcMs']),
      isCurrent: serializer.fromJson<int>(json['isCurrent']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'tripId': serializer.toJson<String>(tripId),
      'segmentType': serializer.toJson<String>(segmentType),
      'strategy': serializer.toJson<String>(strategy),
      'engineVersion': serializer.toJson<String>(engineVersion),
      'settingsLocked': serializer.toJson<int>(settingsLocked),
      'profileSnapshotJson': serializer.toJson<String>(profileSnapshotJson),
      'horizonStartUtcMs': serializer.toJson<int>(horizonStartUtcMs),
      'horizonEndUtcMs': serializer.toJson<int>(horizonEndUtcMs),
      'generatedAtUtcMs': serializer.toJson<int>(generatedAtUtcMs),
      'isCurrent': serializer.toJson<int>(isCurrent),
    };
  }

  CircadianPlan copyWith({
    String? id,
    String? tripId,
    String? segmentType,
    String? strategy,
    String? engineVersion,
    int? settingsLocked,
    String? profileSnapshotJson,
    int? horizonStartUtcMs,
    int? horizonEndUtcMs,
    int? generatedAtUtcMs,
    int? isCurrent,
  }) => CircadianPlan(
    id: id ?? this.id,
    tripId: tripId ?? this.tripId,
    segmentType: segmentType ?? this.segmentType,
    strategy: strategy ?? this.strategy,
    engineVersion: engineVersion ?? this.engineVersion,
    settingsLocked: settingsLocked ?? this.settingsLocked,
    profileSnapshotJson: profileSnapshotJson ?? this.profileSnapshotJson,
    horizonStartUtcMs: horizonStartUtcMs ?? this.horizonStartUtcMs,
    horizonEndUtcMs: horizonEndUtcMs ?? this.horizonEndUtcMs,
    generatedAtUtcMs: generatedAtUtcMs ?? this.generatedAtUtcMs,
    isCurrent: isCurrent ?? this.isCurrent,
  );
  CircadianPlan copyWithCompanion(CircadianPlansCompanion data) {
    return CircadianPlan(
      id: data.id.present ? data.id.value : this.id,
      tripId: data.tripId.present ? data.tripId.value : this.tripId,
      segmentType: data.segmentType.present ? data.segmentType.value : this.segmentType,
      strategy: data.strategy.present ? data.strategy.value : this.strategy,
      engineVersion: data.engineVersion.present ? data.engineVersion.value : this.engineVersion,
      settingsLocked: data.settingsLocked.present ? data.settingsLocked.value : this.settingsLocked,
      profileSnapshotJson: data.profileSnapshotJson.present
          ? data.profileSnapshotJson.value
          : this.profileSnapshotJson,
      horizonStartUtcMs: data.horizonStartUtcMs.present
          ? data.horizonStartUtcMs.value
          : this.horizonStartUtcMs,
      horizonEndUtcMs: data.horizonEndUtcMs.present
          ? data.horizonEndUtcMs.value
          : this.horizonEndUtcMs,
      generatedAtUtcMs: data.generatedAtUtcMs.present
          ? data.generatedAtUtcMs.value
          : this.generatedAtUtcMs,
      isCurrent: data.isCurrent.present ? data.isCurrent.value : this.isCurrent,
    );
  }

  @override
  String toString() {
    return (StringBuffer('CircadianPlan(')
          ..write('id: $id, ')
          ..write('tripId: $tripId, ')
          ..write('segmentType: $segmentType, ')
          ..write('strategy: $strategy, ')
          ..write('engineVersion: $engineVersion, ')
          ..write('settingsLocked: $settingsLocked, ')
          ..write('profileSnapshotJson: $profileSnapshotJson, ')
          ..write('horizonStartUtcMs: $horizonStartUtcMs, ')
          ..write('horizonEndUtcMs: $horizonEndUtcMs, ')
          ..write('generatedAtUtcMs: $generatedAtUtcMs, ')
          ..write('isCurrent: $isCurrent')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    tripId,
    segmentType,
    strategy,
    engineVersion,
    settingsLocked,
    profileSnapshotJson,
    horizonStartUtcMs,
    horizonEndUtcMs,
    generatedAtUtcMs,
    isCurrent,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CircadianPlan &&
          other.id == this.id &&
          other.tripId == this.tripId &&
          other.segmentType == this.segmentType &&
          other.strategy == this.strategy &&
          other.engineVersion == this.engineVersion &&
          other.settingsLocked == this.settingsLocked &&
          other.profileSnapshotJson == this.profileSnapshotJson &&
          other.horizonStartUtcMs == this.horizonStartUtcMs &&
          other.horizonEndUtcMs == this.horizonEndUtcMs &&
          other.generatedAtUtcMs == this.generatedAtUtcMs &&
          other.isCurrent == this.isCurrent);
}

class CircadianPlansCompanion extends UpdateCompanion<CircadianPlan> {
  final Value<String> id;
  final Value<String> tripId;
  final Value<String> segmentType;
  final Value<String> strategy;
  final Value<String> engineVersion;
  final Value<int> settingsLocked;
  final Value<String> profileSnapshotJson;
  final Value<int> horizonStartUtcMs;
  final Value<int> horizonEndUtcMs;
  final Value<int> generatedAtUtcMs;
  final Value<int> isCurrent;
  final Value<int> rowid;
  const CircadianPlansCompanion({
    this.id = const Value.absent(),
    this.tripId = const Value.absent(),
    this.segmentType = const Value.absent(),
    this.strategy = const Value.absent(),
    this.engineVersion = const Value.absent(),
    this.settingsLocked = const Value.absent(),
    this.profileSnapshotJson = const Value.absent(),
    this.horizonStartUtcMs = const Value.absent(),
    this.horizonEndUtcMs = const Value.absent(),
    this.generatedAtUtcMs = const Value.absent(),
    this.isCurrent = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  CircadianPlansCompanion.insert({
    required String id,
    required String tripId,
    required String segmentType,
    required String strategy,
    required String engineVersion,
    this.settingsLocked = const Value.absent(),
    required String profileSnapshotJson,
    required int horizonStartUtcMs,
    required int horizonEndUtcMs,
    required int generatedAtUtcMs,
    this.isCurrent = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       tripId = Value(tripId),
       segmentType = Value(segmentType),
       strategy = Value(strategy),
       engineVersion = Value(engineVersion),
       profileSnapshotJson = Value(profileSnapshotJson),
       horizonStartUtcMs = Value(horizonStartUtcMs),
       horizonEndUtcMs = Value(horizonEndUtcMs),
       generatedAtUtcMs = Value(generatedAtUtcMs);
  static Insertable<CircadianPlan> custom({
    Expression<String>? id,
    Expression<String>? tripId,
    Expression<String>? segmentType,
    Expression<String>? strategy,
    Expression<String>? engineVersion,
    Expression<int>? settingsLocked,
    Expression<String>? profileSnapshotJson,
    Expression<int>? horizonStartUtcMs,
    Expression<int>? horizonEndUtcMs,
    Expression<int>? generatedAtUtcMs,
    Expression<int>? isCurrent,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (tripId != null) 'trip_id': tripId,
      if (segmentType != null) 'segment_type': segmentType,
      if (strategy != null) 'strategy': strategy,
      if (engineVersion != null) 'engine_version': engineVersion,
      if (settingsLocked != null) 'settings_locked': settingsLocked,
      if (profileSnapshotJson != null) 'profile_snapshot_json': profileSnapshotJson,
      if (horizonStartUtcMs != null) 'horizon_start_utc_ms': horizonStartUtcMs,
      if (horizonEndUtcMs != null) 'horizon_end_utc_ms': horizonEndUtcMs,
      if (generatedAtUtcMs != null) 'generated_at_utc_ms': generatedAtUtcMs,
      if (isCurrent != null) 'is_current': isCurrent,
      if (rowid != null) 'rowid': rowid,
    });
  }

  CircadianPlansCompanion copyWith({
    Value<String>? id,
    Value<String>? tripId,
    Value<String>? segmentType,
    Value<String>? strategy,
    Value<String>? engineVersion,
    Value<int>? settingsLocked,
    Value<String>? profileSnapshotJson,
    Value<int>? horizonStartUtcMs,
    Value<int>? horizonEndUtcMs,
    Value<int>? generatedAtUtcMs,
    Value<int>? isCurrent,
    Value<int>? rowid,
  }) {
    return CircadianPlansCompanion(
      id: id ?? this.id,
      tripId: tripId ?? this.tripId,
      segmentType: segmentType ?? this.segmentType,
      strategy: strategy ?? this.strategy,
      engineVersion: engineVersion ?? this.engineVersion,
      settingsLocked: settingsLocked ?? this.settingsLocked,
      profileSnapshotJson: profileSnapshotJson ?? this.profileSnapshotJson,
      horizonStartUtcMs: horizonStartUtcMs ?? this.horizonStartUtcMs,
      horizonEndUtcMs: horizonEndUtcMs ?? this.horizonEndUtcMs,
      generatedAtUtcMs: generatedAtUtcMs ?? this.generatedAtUtcMs,
      isCurrent: isCurrent ?? this.isCurrent,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (tripId.present) {
      map['trip_id'] = Variable<String>(tripId.value);
    }
    if (segmentType.present) {
      map['segment_type'] = Variable<String>(segmentType.value);
    }
    if (strategy.present) {
      map['strategy'] = Variable<String>(strategy.value);
    }
    if (engineVersion.present) {
      map['engine_version'] = Variable<String>(engineVersion.value);
    }
    if (settingsLocked.present) {
      map['settings_locked'] = Variable<int>(settingsLocked.value);
    }
    if (profileSnapshotJson.present) {
      map['profile_snapshot_json'] = Variable<String>(profileSnapshotJson.value);
    }
    if (horizonStartUtcMs.present) {
      map['horizon_start_utc_ms'] = Variable<int>(horizonStartUtcMs.value);
    }
    if (horizonEndUtcMs.present) {
      map['horizon_end_utc_ms'] = Variable<int>(horizonEndUtcMs.value);
    }
    if (generatedAtUtcMs.present) {
      map['generated_at_utc_ms'] = Variable<int>(generatedAtUtcMs.value);
    }
    if (isCurrent.present) {
      map['is_current'] = Variable<int>(isCurrent.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CircadianPlansCompanion(')
          ..write('id: $id, ')
          ..write('tripId: $tripId, ')
          ..write('segmentType: $segmentType, ')
          ..write('strategy: $strategy, ')
          ..write('engineVersion: $engineVersion, ')
          ..write('settingsLocked: $settingsLocked, ')
          ..write('profileSnapshotJson: $profileSnapshotJson, ')
          ..write('horizonStartUtcMs: $horizonStartUtcMs, ')
          ..write('horizonEndUtcMs: $horizonEndUtcMs, ')
          ..write('generatedAtUtcMs: $generatedAtUtcMs, ')
          ..write('isCurrent: $isCurrent, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ActionBlocksTable extends ActionBlocks with TableInfo<$ActionBlocksTable, ActionBlock> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ActionBlocksTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _planIdMeta = const VerificationMeta('planId');
  @override
  late final GeneratedColumn<String> planId = GeneratedColumn<String>(
    'plan_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES circadian_plans (id) ON DELETE CASCADE',
    ),
  );
  static const VerificationMeta _startUtcMsMeta = const VerificationMeta('startUtcMs');
  @override
  late final GeneratedColumn<int> startUtcMs = GeneratedColumn<int>(
    'start_utc_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _endUtcMsMeta = const VerificationMeta('endUtcMs');
  @override
  late final GeneratedColumn<int> endUtcMs = GeneratedColumn<int>(
    'end_utc_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _actionTypeMeta = const VerificationMeta('actionType');
  @override
  late final GeneratedColumn<String> actionType = GeneratedColumn<String>(
    'action_type',
    aliasedName,
    false,
    check: () => actionType.isIn(const [
      'SEEK_LIGHT',
      'AVOID_LIGHT',
      'SLEEP',
      'NAP',
      'MELATONIN',
      'CAFFEINE_OK',
      'CAFFEINE_CUTOFF',
      'PEAK_FATIGUE',
      'NEUTRAL',
    ]),
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _priorityMeta = const VerificationMeta('priority');
  @override
  late final GeneratedColumn<int> priority = GeneratedColumn<int>(
    'priority',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(1),
  );
  static const VerificationMeta _targetLuxMinMeta = const VerificationMeta('targetLuxMin');
  @override
  late final GeneratedColumn<int> targetLuxMin = GeneratedColumn<int>(
    'target_lux_min',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _targetLuxMaxMeta = const VerificationMeta('targetLuxMax');
  @override
  late final GeneratedColumn<int> targetLuxMax = GeneratedColumn<int>(
    'target_lux_max',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _doseMgMinMeta = const VerificationMeta('doseMgMin');
  @override
  late final GeneratedColumn<double> doseMgMin = GeneratedColumn<double>(
    'dose_mg_min',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _doseMgMaxMeta = const VerificationMeta('doseMgMax');
  @override
  late final GeneratedColumn<double> doseMgMax = GeneratedColumn<double>(
    'dose_mg_max',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _eyewearModeMeta = const VerificationMeta('eyewearMode');
  @override
  late final GeneratedColumn<String> eyewearMode = GeneratedColumn<String>(
    'eyewear_mode',
    aliasedName,
    true,
    check: () =>
        eyewearMode.isIn(const ['NONE', 'CAT3_DRIVING', 'AMBER_INDOOR_530NM', 'BLACKOUT_MASK']),
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _melatoninModeMeta = const VerificationMeta('melatoninMode');
  @override
  late final GeneratedColumn<String> melatoninMode = GeneratedColumn<String>(
    'melatonin_mode',
    aliasedName,
    true,
    check: () => melatoninMode.isIn(const ['CHRONOBIOTIC', 'COMBINED', 'SOPORIFIC']),
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _napTierMeta = const VerificationMeta('napTier');
  @override
  late final GeneratedColumn<String> napTier = GeneratedColumn<String>(
    'nap_tier',
    aliasedName,
    true,
    check: () => napTier.isIn(const ['POWER_15_MIN', 'RECOVERY_75_MIN']),
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _contextEnvMeta = const VerificationMeta('contextEnv');
  @override
  late final GeneratedColumn<String> contextEnv = GeneratedColumn<String>(
    'context_env',
    aliasedName,
    false,
    check: () => contextEnv.isIn(const [
      'GROUND_DAY',
      'GROUND_NIGHT',
      'AIRPORT_TRANSIT',
      'IN_FLIGHT',
      'TAKEOFF_LANDING',
    ]),
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _guidanceCodeMeta = const VerificationMeta('guidanceCode');
  @override
  late final GeneratedColumn<String> guidanceCode = GeneratedColumn<String>(
    'guidance_code',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _adherenceStatusMeta = const VerificationMeta('adherenceStatus');
  @override
  late final GeneratedColumn<String> adherenceStatus = GeneratedColumn<String>(
    'adherence_status',
    aliasedName,
    true,
    check: () => adherenceStatus.isIn(const ['FOLLOWED', 'PARTIAL', 'SKIPPED']),
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _adherenceLoggedMsMeta = const VerificationMeta(
    'adherenceLoggedMs',
  );
  @override
  late final GeneratedColumn<int> adherenceLoggedMs = GeneratedColumn<int>(
    'adherence_logged_ms',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    planId,
    startUtcMs,
    endUtcMs,
    actionType,
    priority,
    targetLuxMin,
    targetLuxMax,
    doseMgMin,
    doseMgMax,
    eyewearMode,
    melatoninMode,
    napTier,
    contextEnv,
    guidanceCode,
    adherenceStatus,
    adherenceLoggedMs,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'action_blocks';
  @override
  VerificationContext validateIntegrity(
    Insertable<ActionBlock> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('plan_id')) {
      context.handle(_planIdMeta, planId.isAcceptableOrUnknown(data['plan_id']!, _planIdMeta));
    } else if (isInserting) {
      context.missing(_planIdMeta);
    }
    if (data.containsKey('start_utc_ms')) {
      context.handle(
        _startUtcMsMeta,
        startUtcMs.isAcceptableOrUnknown(data['start_utc_ms']!, _startUtcMsMeta),
      );
    } else if (isInserting) {
      context.missing(_startUtcMsMeta);
    }
    if (data.containsKey('end_utc_ms')) {
      context.handle(
        _endUtcMsMeta,
        endUtcMs.isAcceptableOrUnknown(data['end_utc_ms']!, _endUtcMsMeta),
      );
    } else if (isInserting) {
      context.missing(_endUtcMsMeta);
    }
    if (data.containsKey('action_type')) {
      context.handle(
        _actionTypeMeta,
        actionType.isAcceptableOrUnknown(data['action_type']!, _actionTypeMeta),
      );
    } else if (isInserting) {
      context.missing(_actionTypeMeta);
    }
    if (data.containsKey('priority')) {
      context.handle(
        _priorityMeta,
        priority.isAcceptableOrUnknown(data['priority']!, _priorityMeta),
      );
    }
    if (data.containsKey('target_lux_min')) {
      context.handle(
        _targetLuxMinMeta,
        targetLuxMin.isAcceptableOrUnknown(data['target_lux_min']!, _targetLuxMinMeta),
      );
    }
    if (data.containsKey('target_lux_max')) {
      context.handle(
        _targetLuxMaxMeta,
        targetLuxMax.isAcceptableOrUnknown(data['target_lux_max']!, _targetLuxMaxMeta),
      );
    }
    if (data.containsKey('dose_mg_min')) {
      context.handle(
        _doseMgMinMeta,
        doseMgMin.isAcceptableOrUnknown(data['dose_mg_min']!, _doseMgMinMeta),
      );
    }
    if (data.containsKey('dose_mg_max')) {
      context.handle(
        _doseMgMaxMeta,
        doseMgMax.isAcceptableOrUnknown(data['dose_mg_max']!, _doseMgMaxMeta),
      );
    }
    if (data.containsKey('eyewear_mode')) {
      context.handle(
        _eyewearModeMeta,
        eyewearMode.isAcceptableOrUnknown(data['eyewear_mode']!, _eyewearModeMeta),
      );
    }
    if (data.containsKey('melatonin_mode')) {
      context.handle(
        _melatoninModeMeta,
        melatoninMode.isAcceptableOrUnknown(data['melatonin_mode']!, _melatoninModeMeta),
      );
    }
    if (data.containsKey('nap_tier')) {
      context.handle(_napTierMeta, napTier.isAcceptableOrUnknown(data['nap_tier']!, _napTierMeta));
    }
    if (data.containsKey('context_env')) {
      context.handle(
        _contextEnvMeta,
        contextEnv.isAcceptableOrUnknown(data['context_env']!, _contextEnvMeta),
      );
    } else if (isInserting) {
      context.missing(_contextEnvMeta);
    }
    if (data.containsKey('guidance_code')) {
      context.handle(
        _guidanceCodeMeta,
        guidanceCode.isAcceptableOrUnknown(data['guidance_code']!, _guidanceCodeMeta),
      );
    } else if (isInserting) {
      context.missing(_guidanceCodeMeta);
    }
    if (data.containsKey('adherence_status')) {
      context.handle(
        _adherenceStatusMeta,
        adherenceStatus.isAcceptableOrUnknown(data['adherence_status']!, _adherenceStatusMeta),
      );
    }
    if (data.containsKey('adherence_logged_ms')) {
      context.handle(
        _adherenceLoggedMsMeta,
        adherenceLoggedMs.isAcceptableOrUnknown(
          data['adherence_logged_ms']!,
          _adherenceLoggedMsMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ActionBlock map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ActionBlock(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      planId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}plan_id'],
      )!,
      startUtcMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}start_utc_ms'],
      )!,
      endUtcMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}end_utc_ms'],
      )!,
      actionType: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}action_type'],
      )!,
      priority: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}priority'],
      )!,
      targetLuxMin: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}target_lux_min'],
      ),
      targetLuxMax: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}target_lux_max'],
      ),
      doseMgMin: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}dose_mg_min'],
      ),
      doseMgMax: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}dose_mg_max'],
      ),
      eyewearMode: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}eyewear_mode'],
      ),
      melatoninMode: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}melatonin_mode'],
      ),
      napTier: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}nap_tier'],
      ),
      contextEnv: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}context_env'],
      )!,
      guidanceCode: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}guidance_code'],
      )!,
      adherenceStatus: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}adherence_status'],
      ),
      adherenceLoggedMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}adherence_logged_ms'],
      ),
    );
  }

  @override
  $ActionBlocksTable createAlias(String alias) {
    return $ActionBlocksTable(attachedDatabase, alias);
  }
}

class ActionBlock extends DataClass implements Insertable<ActionBlock> {
  final String id;
  final String planId;
  final int startUtcMs;
  final int endUtcMs;
  final String actionType;

  /// 1 = primary photic/sleep layer, 2 = melatonin/caffeine overlay.
  final int priority;
  final int? targetLuxMin;
  final int? targetLuxMax;
  final double? doseMgMin;
  final double? doseMgMax;

  /// Clinical metadata emitted by the v1 solver (lens safety, melatonin dosing
  /// mode, nap tier), persisted so the UI can render the exact prescription.
  final String? eyewearMode;
  final String? melatoninMode;
  final String? napTier;
  final String contextEnv;

  /// Maps to a localized UI guidance card (assets/copy/guidance_cards_en.json).
  final String guidanceCode;
  final String? adherenceStatus;
  final int? adherenceLoggedMs;
  const ActionBlock({
    required this.id,
    required this.planId,
    required this.startUtcMs,
    required this.endUtcMs,
    required this.actionType,
    required this.priority,
    this.targetLuxMin,
    this.targetLuxMax,
    this.doseMgMin,
    this.doseMgMax,
    this.eyewearMode,
    this.melatoninMode,
    this.napTier,
    required this.contextEnv,
    required this.guidanceCode,
    this.adherenceStatus,
    this.adherenceLoggedMs,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['plan_id'] = Variable<String>(planId);
    map['start_utc_ms'] = Variable<int>(startUtcMs);
    map['end_utc_ms'] = Variable<int>(endUtcMs);
    map['action_type'] = Variable<String>(actionType);
    map['priority'] = Variable<int>(priority);
    if (!nullToAbsent || targetLuxMin != null) {
      map['target_lux_min'] = Variable<int>(targetLuxMin);
    }
    if (!nullToAbsent || targetLuxMax != null) {
      map['target_lux_max'] = Variable<int>(targetLuxMax);
    }
    if (!nullToAbsent || doseMgMin != null) {
      map['dose_mg_min'] = Variable<double>(doseMgMin);
    }
    if (!nullToAbsent || doseMgMax != null) {
      map['dose_mg_max'] = Variable<double>(doseMgMax);
    }
    if (!nullToAbsent || eyewearMode != null) {
      map['eyewear_mode'] = Variable<String>(eyewearMode);
    }
    if (!nullToAbsent || melatoninMode != null) {
      map['melatonin_mode'] = Variable<String>(melatoninMode);
    }
    if (!nullToAbsent || napTier != null) {
      map['nap_tier'] = Variable<String>(napTier);
    }
    map['context_env'] = Variable<String>(contextEnv);
    map['guidance_code'] = Variable<String>(guidanceCode);
    if (!nullToAbsent || adherenceStatus != null) {
      map['adherence_status'] = Variable<String>(adherenceStatus);
    }
    if (!nullToAbsent || adherenceLoggedMs != null) {
      map['adherence_logged_ms'] = Variable<int>(adherenceLoggedMs);
    }
    return map;
  }

  ActionBlocksCompanion toCompanion(bool nullToAbsent) {
    return ActionBlocksCompanion(
      id: Value(id),
      planId: Value(planId),
      startUtcMs: Value(startUtcMs),
      endUtcMs: Value(endUtcMs),
      actionType: Value(actionType),
      priority: Value(priority),
      targetLuxMin: targetLuxMin == null && nullToAbsent
          ? const Value.absent()
          : Value(targetLuxMin),
      targetLuxMax: targetLuxMax == null && nullToAbsent
          ? const Value.absent()
          : Value(targetLuxMax),
      doseMgMin: doseMgMin == null && nullToAbsent ? const Value.absent() : Value(doseMgMin),
      doseMgMax: doseMgMax == null && nullToAbsent ? const Value.absent() : Value(doseMgMax),
      eyewearMode: eyewearMode == null && nullToAbsent ? const Value.absent() : Value(eyewearMode),
      melatoninMode: melatoninMode == null && nullToAbsent
          ? const Value.absent()
          : Value(melatoninMode),
      napTier: napTier == null && nullToAbsent ? const Value.absent() : Value(napTier),
      contextEnv: Value(contextEnv),
      guidanceCode: Value(guidanceCode),
      adherenceStatus: adherenceStatus == null && nullToAbsent
          ? const Value.absent()
          : Value(adherenceStatus),
      adherenceLoggedMs: adherenceLoggedMs == null && nullToAbsent
          ? const Value.absent()
          : Value(adherenceLoggedMs),
    );
  }

  factory ActionBlock.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ActionBlock(
      id: serializer.fromJson<String>(json['id']),
      planId: serializer.fromJson<String>(json['planId']),
      startUtcMs: serializer.fromJson<int>(json['startUtcMs']),
      endUtcMs: serializer.fromJson<int>(json['endUtcMs']),
      actionType: serializer.fromJson<String>(json['actionType']),
      priority: serializer.fromJson<int>(json['priority']),
      targetLuxMin: serializer.fromJson<int?>(json['targetLuxMin']),
      targetLuxMax: serializer.fromJson<int?>(json['targetLuxMax']),
      doseMgMin: serializer.fromJson<double?>(json['doseMgMin']),
      doseMgMax: serializer.fromJson<double?>(json['doseMgMax']),
      eyewearMode: serializer.fromJson<String?>(json['eyewearMode']),
      melatoninMode: serializer.fromJson<String?>(json['melatoninMode']),
      napTier: serializer.fromJson<String?>(json['napTier']),
      contextEnv: serializer.fromJson<String>(json['contextEnv']),
      guidanceCode: serializer.fromJson<String>(json['guidanceCode']),
      adherenceStatus: serializer.fromJson<String?>(json['adherenceStatus']),
      adherenceLoggedMs: serializer.fromJson<int?>(json['adherenceLoggedMs']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'planId': serializer.toJson<String>(planId),
      'startUtcMs': serializer.toJson<int>(startUtcMs),
      'endUtcMs': serializer.toJson<int>(endUtcMs),
      'actionType': serializer.toJson<String>(actionType),
      'priority': serializer.toJson<int>(priority),
      'targetLuxMin': serializer.toJson<int?>(targetLuxMin),
      'targetLuxMax': serializer.toJson<int?>(targetLuxMax),
      'doseMgMin': serializer.toJson<double?>(doseMgMin),
      'doseMgMax': serializer.toJson<double?>(doseMgMax),
      'eyewearMode': serializer.toJson<String?>(eyewearMode),
      'melatoninMode': serializer.toJson<String?>(melatoninMode),
      'napTier': serializer.toJson<String?>(napTier),
      'contextEnv': serializer.toJson<String>(contextEnv),
      'guidanceCode': serializer.toJson<String>(guidanceCode),
      'adherenceStatus': serializer.toJson<String?>(adherenceStatus),
      'adherenceLoggedMs': serializer.toJson<int?>(adherenceLoggedMs),
    };
  }

  ActionBlock copyWith({
    String? id,
    String? planId,
    int? startUtcMs,
    int? endUtcMs,
    String? actionType,
    int? priority,
    Value<int?> targetLuxMin = const Value.absent(),
    Value<int?> targetLuxMax = const Value.absent(),
    Value<double?> doseMgMin = const Value.absent(),
    Value<double?> doseMgMax = const Value.absent(),
    Value<String?> eyewearMode = const Value.absent(),
    Value<String?> melatoninMode = const Value.absent(),
    Value<String?> napTier = const Value.absent(),
    String? contextEnv,
    String? guidanceCode,
    Value<String?> adherenceStatus = const Value.absent(),
    Value<int?> adherenceLoggedMs = const Value.absent(),
  }) => ActionBlock(
    id: id ?? this.id,
    planId: planId ?? this.planId,
    startUtcMs: startUtcMs ?? this.startUtcMs,
    endUtcMs: endUtcMs ?? this.endUtcMs,
    actionType: actionType ?? this.actionType,
    priority: priority ?? this.priority,
    targetLuxMin: targetLuxMin.present ? targetLuxMin.value : this.targetLuxMin,
    targetLuxMax: targetLuxMax.present ? targetLuxMax.value : this.targetLuxMax,
    doseMgMin: doseMgMin.present ? doseMgMin.value : this.doseMgMin,
    doseMgMax: doseMgMax.present ? doseMgMax.value : this.doseMgMax,
    eyewearMode: eyewearMode.present ? eyewearMode.value : this.eyewearMode,
    melatoninMode: melatoninMode.present ? melatoninMode.value : this.melatoninMode,
    napTier: napTier.present ? napTier.value : this.napTier,
    contextEnv: contextEnv ?? this.contextEnv,
    guidanceCode: guidanceCode ?? this.guidanceCode,
    adherenceStatus: adherenceStatus.present ? adherenceStatus.value : this.adherenceStatus,
    adherenceLoggedMs: adherenceLoggedMs.present ? adherenceLoggedMs.value : this.adherenceLoggedMs,
  );
  ActionBlock copyWithCompanion(ActionBlocksCompanion data) {
    return ActionBlock(
      id: data.id.present ? data.id.value : this.id,
      planId: data.planId.present ? data.planId.value : this.planId,
      startUtcMs: data.startUtcMs.present ? data.startUtcMs.value : this.startUtcMs,
      endUtcMs: data.endUtcMs.present ? data.endUtcMs.value : this.endUtcMs,
      actionType: data.actionType.present ? data.actionType.value : this.actionType,
      priority: data.priority.present ? data.priority.value : this.priority,
      targetLuxMin: data.targetLuxMin.present ? data.targetLuxMin.value : this.targetLuxMin,
      targetLuxMax: data.targetLuxMax.present ? data.targetLuxMax.value : this.targetLuxMax,
      doseMgMin: data.doseMgMin.present ? data.doseMgMin.value : this.doseMgMin,
      doseMgMax: data.doseMgMax.present ? data.doseMgMax.value : this.doseMgMax,
      eyewearMode: data.eyewearMode.present ? data.eyewearMode.value : this.eyewearMode,
      melatoninMode: data.melatoninMode.present ? data.melatoninMode.value : this.melatoninMode,
      napTier: data.napTier.present ? data.napTier.value : this.napTier,
      contextEnv: data.contextEnv.present ? data.contextEnv.value : this.contextEnv,
      guidanceCode: data.guidanceCode.present ? data.guidanceCode.value : this.guidanceCode,
      adherenceStatus: data.adherenceStatus.present
          ? data.adherenceStatus.value
          : this.adherenceStatus,
      adherenceLoggedMs: data.adherenceLoggedMs.present
          ? data.adherenceLoggedMs.value
          : this.adherenceLoggedMs,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ActionBlock(')
          ..write('id: $id, ')
          ..write('planId: $planId, ')
          ..write('startUtcMs: $startUtcMs, ')
          ..write('endUtcMs: $endUtcMs, ')
          ..write('actionType: $actionType, ')
          ..write('priority: $priority, ')
          ..write('targetLuxMin: $targetLuxMin, ')
          ..write('targetLuxMax: $targetLuxMax, ')
          ..write('doseMgMin: $doseMgMin, ')
          ..write('doseMgMax: $doseMgMax, ')
          ..write('eyewearMode: $eyewearMode, ')
          ..write('melatoninMode: $melatoninMode, ')
          ..write('napTier: $napTier, ')
          ..write('contextEnv: $contextEnv, ')
          ..write('guidanceCode: $guidanceCode, ')
          ..write('adherenceStatus: $adherenceStatus, ')
          ..write('adherenceLoggedMs: $adherenceLoggedMs')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    planId,
    startUtcMs,
    endUtcMs,
    actionType,
    priority,
    targetLuxMin,
    targetLuxMax,
    doseMgMin,
    doseMgMax,
    eyewearMode,
    melatoninMode,
    napTier,
    contextEnv,
    guidanceCode,
    adherenceStatus,
    adherenceLoggedMs,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ActionBlock &&
          other.id == this.id &&
          other.planId == this.planId &&
          other.startUtcMs == this.startUtcMs &&
          other.endUtcMs == this.endUtcMs &&
          other.actionType == this.actionType &&
          other.priority == this.priority &&
          other.targetLuxMin == this.targetLuxMin &&
          other.targetLuxMax == this.targetLuxMax &&
          other.doseMgMin == this.doseMgMin &&
          other.doseMgMax == this.doseMgMax &&
          other.eyewearMode == this.eyewearMode &&
          other.melatoninMode == this.melatoninMode &&
          other.napTier == this.napTier &&
          other.contextEnv == this.contextEnv &&
          other.guidanceCode == this.guidanceCode &&
          other.adherenceStatus == this.adherenceStatus &&
          other.adherenceLoggedMs == this.adherenceLoggedMs);
}

class ActionBlocksCompanion extends UpdateCompanion<ActionBlock> {
  final Value<String> id;
  final Value<String> planId;
  final Value<int> startUtcMs;
  final Value<int> endUtcMs;
  final Value<String> actionType;
  final Value<int> priority;
  final Value<int?> targetLuxMin;
  final Value<int?> targetLuxMax;
  final Value<double?> doseMgMin;
  final Value<double?> doseMgMax;
  final Value<String?> eyewearMode;
  final Value<String?> melatoninMode;
  final Value<String?> napTier;
  final Value<String> contextEnv;
  final Value<String> guidanceCode;
  final Value<String?> adherenceStatus;
  final Value<int?> adherenceLoggedMs;
  final Value<int> rowid;
  const ActionBlocksCompanion({
    this.id = const Value.absent(),
    this.planId = const Value.absent(),
    this.startUtcMs = const Value.absent(),
    this.endUtcMs = const Value.absent(),
    this.actionType = const Value.absent(),
    this.priority = const Value.absent(),
    this.targetLuxMin = const Value.absent(),
    this.targetLuxMax = const Value.absent(),
    this.doseMgMin = const Value.absent(),
    this.doseMgMax = const Value.absent(),
    this.eyewearMode = const Value.absent(),
    this.melatoninMode = const Value.absent(),
    this.napTier = const Value.absent(),
    this.contextEnv = const Value.absent(),
    this.guidanceCode = const Value.absent(),
    this.adherenceStatus = const Value.absent(),
    this.adherenceLoggedMs = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ActionBlocksCompanion.insert({
    required String id,
    required String planId,
    required int startUtcMs,
    required int endUtcMs,
    required String actionType,
    this.priority = const Value.absent(),
    this.targetLuxMin = const Value.absent(),
    this.targetLuxMax = const Value.absent(),
    this.doseMgMin = const Value.absent(),
    this.doseMgMax = const Value.absent(),
    this.eyewearMode = const Value.absent(),
    this.melatoninMode = const Value.absent(),
    this.napTier = const Value.absent(),
    required String contextEnv,
    required String guidanceCode,
    this.adherenceStatus = const Value.absent(),
    this.adherenceLoggedMs = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       planId = Value(planId),
       startUtcMs = Value(startUtcMs),
       endUtcMs = Value(endUtcMs),
       actionType = Value(actionType),
       contextEnv = Value(contextEnv),
       guidanceCode = Value(guidanceCode);
  static Insertable<ActionBlock> custom({
    Expression<String>? id,
    Expression<String>? planId,
    Expression<int>? startUtcMs,
    Expression<int>? endUtcMs,
    Expression<String>? actionType,
    Expression<int>? priority,
    Expression<int>? targetLuxMin,
    Expression<int>? targetLuxMax,
    Expression<double>? doseMgMin,
    Expression<double>? doseMgMax,
    Expression<String>? eyewearMode,
    Expression<String>? melatoninMode,
    Expression<String>? napTier,
    Expression<String>? contextEnv,
    Expression<String>? guidanceCode,
    Expression<String>? adherenceStatus,
    Expression<int>? adherenceLoggedMs,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (planId != null) 'plan_id': planId,
      if (startUtcMs != null) 'start_utc_ms': startUtcMs,
      if (endUtcMs != null) 'end_utc_ms': endUtcMs,
      if (actionType != null) 'action_type': actionType,
      if (priority != null) 'priority': priority,
      if (targetLuxMin != null) 'target_lux_min': targetLuxMin,
      if (targetLuxMax != null) 'target_lux_max': targetLuxMax,
      if (doseMgMin != null) 'dose_mg_min': doseMgMin,
      if (doseMgMax != null) 'dose_mg_max': doseMgMax,
      if (eyewearMode != null) 'eyewear_mode': eyewearMode,
      if (melatoninMode != null) 'melatonin_mode': melatoninMode,
      if (napTier != null) 'nap_tier': napTier,
      if (contextEnv != null) 'context_env': contextEnv,
      if (guidanceCode != null) 'guidance_code': guidanceCode,
      if (adherenceStatus != null) 'adherence_status': adherenceStatus,
      if (adherenceLoggedMs != null) 'adherence_logged_ms': adherenceLoggedMs,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ActionBlocksCompanion copyWith({
    Value<String>? id,
    Value<String>? planId,
    Value<int>? startUtcMs,
    Value<int>? endUtcMs,
    Value<String>? actionType,
    Value<int>? priority,
    Value<int?>? targetLuxMin,
    Value<int?>? targetLuxMax,
    Value<double?>? doseMgMin,
    Value<double?>? doseMgMax,
    Value<String?>? eyewearMode,
    Value<String?>? melatoninMode,
    Value<String?>? napTier,
    Value<String>? contextEnv,
    Value<String>? guidanceCode,
    Value<String?>? adherenceStatus,
    Value<int?>? adherenceLoggedMs,
    Value<int>? rowid,
  }) {
    return ActionBlocksCompanion(
      id: id ?? this.id,
      planId: planId ?? this.planId,
      startUtcMs: startUtcMs ?? this.startUtcMs,
      endUtcMs: endUtcMs ?? this.endUtcMs,
      actionType: actionType ?? this.actionType,
      priority: priority ?? this.priority,
      targetLuxMin: targetLuxMin ?? this.targetLuxMin,
      targetLuxMax: targetLuxMax ?? this.targetLuxMax,
      doseMgMin: doseMgMin ?? this.doseMgMin,
      doseMgMax: doseMgMax ?? this.doseMgMax,
      eyewearMode: eyewearMode ?? this.eyewearMode,
      melatoninMode: melatoninMode ?? this.melatoninMode,
      napTier: napTier ?? this.napTier,
      contextEnv: contextEnv ?? this.contextEnv,
      guidanceCode: guidanceCode ?? this.guidanceCode,
      adherenceStatus: adherenceStatus ?? this.adherenceStatus,
      adherenceLoggedMs: adherenceLoggedMs ?? this.adherenceLoggedMs,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (planId.present) {
      map['plan_id'] = Variable<String>(planId.value);
    }
    if (startUtcMs.present) {
      map['start_utc_ms'] = Variable<int>(startUtcMs.value);
    }
    if (endUtcMs.present) {
      map['end_utc_ms'] = Variable<int>(endUtcMs.value);
    }
    if (actionType.present) {
      map['action_type'] = Variable<String>(actionType.value);
    }
    if (priority.present) {
      map['priority'] = Variable<int>(priority.value);
    }
    if (targetLuxMin.present) {
      map['target_lux_min'] = Variable<int>(targetLuxMin.value);
    }
    if (targetLuxMax.present) {
      map['target_lux_max'] = Variable<int>(targetLuxMax.value);
    }
    if (doseMgMin.present) {
      map['dose_mg_min'] = Variable<double>(doseMgMin.value);
    }
    if (doseMgMax.present) {
      map['dose_mg_max'] = Variable<double>(doseMgMax.value);
    }
    if (eyewearMode.present) {
      map['eyewear_mode'] = Variable<String>(eyewearMode.value);
    }
    if (melatoninMode.present) {
      map['melatonin_mode'] = Variable<String>(melatoninMode.value);
    }
    if (napTier.present) {
      map['nap_tier'] = Variable<String>(napTier.value);
    }
    if (contextEnv.present) {
      map['context_env'] = Variable<String>(contextEnv.value);
    }
    if (guidanceCode.present) {
      map['guidance_code'] = Variable<String>(guidanceCode.value);
    }
    if (adherenceStatus.present) {
      map['adherence_status'] = Variable<String>(adherenceStatus.value);
    }
    if (adherenceLoggedMs.present) {
      map['adherence_logged_ms'] = Variable<int>(adherenceLoggedMs.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ActionBlocksCompanion(')
          ..write('id: $id, ')
          ..write('planId: $planId, ')
          ..write('startUtcMs: $startUtcMs, ')
          ..write('endUtcMs: $endUtcMs, ')
          ..write('actionType: $actionType, ')
          ..write('priority: $priority, ')
          ..write('targetLuxMin: $targetLuxMin, ')
          ..write('targetLuxMax: $targetLuxMax, ')
          ..write('doseMgMin: $doseMgMin, ')
          ..write('doseMgMax: $doseMgMax, ')
          ..write('eyewearMode: $eyewearMode, ')
          ..write('melatoninMode: $melatoninMode, ')
          ..write('napTier: $napTier, ')
          ..write('contextEnv: $contextEnv, ')
          ..write('guidanceCode: $guidanceCode, ')
          ..write('adherenceStatus: $adherenceStatus, ')
          ..write('adherenceLoggedMs: $adherenceLoggedMs, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $CircadianStateCheckpointsTable extends CircadianStateCheckpoints
    with TableInfo<$CircadianStateCheckpointsTable, CircadianStateCheckpoint> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $CircadianStateCheckpointsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _planIdMeta = const VerificationMeta('planId');
  @override
  late final GeneratedColumn<String> planId = GeneratedColumn<String>(
    'plan_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES circadian_plans (id) ON DELETE CASCADE',
    ),
  );
  static const VerificationMeta _timestampUtcMsMeta = const VerificationMeta('timestampUtcMs');
  @override
  late final GeneratedColumn<int> timestampUtcMs = GeneratedColumn<int>(
    'timestamp_utc_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _oscXMeta = const VerificationMeta('oscX');
  @override
  late final GeneratedColumn<double> oscX = GeneratedColumn<double>(
    'osc_x',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _oscXcMeta = const VerificationMeta('oscXc');
  @override
  late final GeneratedColumn<double> oscXc = GeneratedColumn<double>(
    'osc_xc',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _photoreceptorNMeta = const VerificationMeta('photoreceptorN');
  @override
  late final GeneratedColumn<double> photoreceptorN = GeneratedColumn<double>(
    'photoreceptor_n',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sleepPressureSMeta = const VerificationMeta('sleepPressureS');
  @override
  late final GeneratedColumn<double> sleepPressureS = GeneratedColumn<double>(
    'sleep_pressure_s',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _caffeinePlasmaCMeta = const VerificationMeta('caffeinePlasmaC');
  @override
  late final GeneratedColumn<double> caffeinePlasmaC = GeneratedColumn<double>(
    'caffeine_plasma_c',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _predictedCbtminMsMeta = const VerificationMeta(
    'predictedCbtminMs',
  );
  @override
  late final GeneratedColumn<int> predictedCbtminMs = GeneratedColumn<int>(
    'predicted_cbtmin_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sleepInertiaWMeta = const VerificationMeta('sleepInertiaW');
  @override
  late final GeneratedColumn<double> sleepInertiaW = GeneratedColumn<double>(
    'sleep_inertia_w',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _phaseSigmaHMeta = const VerificationMeta('phaseSigmaH');
  @override
  late final GeneratedColumn<double> phaseSigmaH = GeneratedColumn<double>(
    'phase_sigma_h',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(1.5),
  );
  static const VerificationMeta _melatoninH1Meta = const VerificationMeta('melatoninH1');
  @override
  late final GeneratedColumn<double> melatoninH1 = GeneratedColumn<double>(
    'melatonin_h1',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _melatoninH2Meta = const VerificationMeta('melatoninH2');
  @override
  late final GeneratedColumn<double> melatoninH2 = GeneratedColumn<double>(
    'melatonin_h2',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _melatoninH3Meta = const VerificationMeta('melatoninH3');
  @override
  late final GeneratedColumn<double> melatoninH3 = GeneratedColumn<double>(
    'melatonin_h3',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  @override
  List<GeneratedColumn> get $columns => [
    planId,
    timestampUtcMs,
    oscX,
    oscXc,
    photoreceptorN,
    sleepPressureS,
    caffeinePlasmaC,
    predictedCbtminMs,
    sleepInertiaW,
    phaseSigmaH,
    melatoninH1,
    melatoninH2,
    melatoninH3,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'circadian_state_checkpoints';
  @override
  VerificationContext validateIntegrity(
    Insertable<CircadianStateCheckpoint> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('plan_id')) {
      context.handle(_planIdMeta, planId.isAcceptableOrUnknown(data['plan_id']!, _planIdMeta));
    } else if (isInserting) {
      context.missing(_planIdMeta);
    }
    if (data.containsKey('timestamp_utc_ms')) {
      context.handle(
        _timestampUtcMsMeta,
        timestampUtcMs.isAcceptableOrUnknown(data['timestamp_utc_ms']!, _timestampUtcMsMeta),
      );
    } else if (isInserting) {
      context.missing(_timestampUtcMsMeta);
    }
    if (data.containsKey('osc_x')) {
      context.handle(_oscXMeta, oscX.isAcceptableOrUnknown(data['osc_x']!, _oscXMeta));
    } else if (isInserting) {
      context.missing(_oscXMeta);
    }
    if (data.containsKey('osc_xc')) {
      context.handle(_oscXcMeta, oscXc.isAcceptableOrUnknown(data['osc_xc']!, _oscXcMeta));
    } else if (isInserting) {
      context.missing(_oscXcMeta);
    }
    if (data.containsKey('photoreceptor_n')) {
      context.handle(
        _photoreceptorNMeta,
        photoreceptorN.isAcceptableOrUnknown(data['photoreceptor_n']!, _photoreceptorNMeta),
      );
    } else if (isInserting) {
      context.missing(_photoreceptorNMeta);
    }
    if (data.containsKey('sleep_pressure_s')) {
      context.handle(
        _sleepPressureSMeta,
        sleepPressureS.isAcceptableOrUnknown(data['sleep_pressure_s']!, _sleepPressureSMeta),
      );
    } else if (isInserting) {
      context.missing(_sleepPressureSMeta);
    }
    if (data.containsKey('caffeine_plasma_c')) {
      context.handle(
        _caffeinePlasmaCMeta,
        caffeinePlasmaC.isAcceptableOrUnknown(data['caffeine_plasma_c']!, _caffeinePlasmaCMeta),
      );
    } else if (isInserting) {
      context.missing(_caffeinePlasmaCMeta);
    }
    if (data.containsKey('predicted_cbtmin_ms')) {
      context.handle(
        _predictedCbtminMsMeta,
        predictedCbtminMs.isAcceptableOrUnknown(
          data['predicted_cbtmin_ms']!,
          _predictedCbtminMsMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_predictedCbtminMsMeta);
    }
    if (data.containsKey('sleep_inertia_w')) {
      context.handle(
        _sleepInertiaWMeta,
        sleepInertiaW.isAcceptableOrUnknown(data['sleep_inertia_w']!, _sleepInertiaWMeta),
      );
    }
    if (data.containsKey('phase_sigma_h')) {
      context.handle(
        _phaseSigmaHMeta,
        phaseSigmaH.isAcceptableOrUnknown(data['phase_sigma_h']!, _phaseSigmaHMeta),
      );
    }
    if (data.containsKey('melatonin_h1')) {
      context.handle(
        _melatoninH1Meta,
        melatoninH1.isAcceptableOrUnknown(data['melatonin_h1']!, _melatoninH1Meta),
      );
    }
    if (data.containsKey('melatonin_h2')) {
      context.handle(
        _melatoninH2Meta,
        melatoninH2.isAcceptableOrUnknown(data['melatonin_h2']!, _melatoninH2Meta),
      );
    }
    if (data.containsKey('melatonin_h3')) {
      context.handle(
        _melatoninH3Meta,
        melatoninH3.isAcceptableOrUnknown(data['melatonin_h3']!, _melatoninH3Meta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {planId, timestampUtcMs};
  @override
  CircadianStateCheckpoint map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return CircadianStateCheckpoint(
      planId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}plan_id'],
      )!,
      timestampUtcMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}timestamp_utc_ms'],
      )!,
      oscX: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}osc_x'],
      )!,
      oscXc: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}osc_xc'],
      )!,
      photoreceptorN: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}photoreceptor_n'],
      )!,
      sleepPressureS: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}sleep_pressure_s'],
      )!,
      caffeinePlasmaC: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}caffeine_plasma_c'],
      )!,
      predictedCbtminMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}predicted_cbtmin_ms'],
      )!,
      sleepInertiaW: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}sleep_inertia_w'],
      )!,
      phaseSigmaH: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}phase_sigma_h'],
      )!,
      melatoninH1: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}melatonin_h1'],
      )!,
      melatoninH2: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}melatonin_h2'],
      )!,
      melatoninH3: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}melatonin_h3'],
      )!,
    );
  }

  @override
  $CircadianStateCheckpointsTable createAlias(String alias) {
    return $CircadianStateCheckpointsTable(attachedDatabase, alias);
  }
}

class CircadianStateCheckpoint extends DataClass implements Insertable<CircadianStateCheckpoint> {
  final String planId;
  final int timestampUtcMs;
  final double oscX;
  final double oscXc;
  final double photoreceptorN;
  final double sleepPressureS;
  final double caffeinePlasmaC;
  final int predictedCbtminMs;
  final double sleepInertiaW;
  final double phaseSigmaH;
  final double melatoninH1;
  final double melatoninH2;
  final double melatoninH3;
  const CircadianStateCheckpoint({
    required this.planId,
    required this.timestampUtcMs,
    required this.oscX,
    required this.oscXc,
    required this.photoreceptorN,
    required this.sleepPressureS,
    required this.caffeinePlasmaC,
    required this.predictedCbtminMs,
    required this.sleepInertiaW,
    required this.phaseSigmaH,
    required this.melatoninH1,
    required this.melatoninH2,
    required this.melatoninH3,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['plan_id'] = Variable<String>(planId);
    map['timestamp_utc_ms'] = Variable<int>(timestampUtcMs);
    map['osc_x'] = Variable<double>(oscX);
    map['osc_xc'] = Variable<double>(oscXc);
    map['photoreceptor_n'] = Variable<double>(photoreceptorN);
    map['sleep_pressure_s'] = Variable<double>(sleepPressureS);
    map['caffeine_plasma_c'] = Variable<double>(caffeinePlasmaC);
    map['predicted_cbtmin_ms'] = Variable<int>(predictedCbtminMs);
    map['sleep_inertia_w'] = Variable<double>(sleepInertiaW);
    map['phase_sigma_h'] = Variable<double>(phaseSigmaH);
    map['melatonin_h1'] = Variable<double>(melatoninH1);
    map['melatonin_h2'] = Variable<double>(melatoninH2);
    map['melatonin_h3'] = Variable<double>(melatoninH3);
    return map;
  }

  CircadianStateCheckpointsCompanion toCompanion(bool nullToAbsent) {
    return CircadianStateCheckpointsCompanion(
      planId: Value(planId),
      timestampUtcMs: Value(timestampUtcMs),
      oscX: Value(oscX),
      oscXc: Value(oscXc),
      photoreceptorN: Value(photoreceptorN),
      sleepPressureS: Value(sleepPressureS),
      caffeinePlasmaC: Value(caffeinePlasmaC),
      predictedCbtminMs: Value(predictedCbtminMs),
      sleepInertiaW: Value(sleepInertiaW),
      phaseSigmaH: Value(phaseSigmaH),
      melatoninH1: Value(melatoninH1),
      melatoninH2: Value(melatoninH2),
      melatoninH3: Value(melatoninH3),
    );
  }

  factory CircadianStateCheckpoint.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return CircadianStateCheckpoint(
      planId: serializer.fromJson<String>(json['planId']),
      timestampUtcMs: serializer.fromJson<int>(json['timestampUtcMs']),
      oscX: serializer.fromJson<double>(json['oscX']),
      oscXc: serializer.fromJson<double>(json['oscXc']),
      photoreceptorN: serializer.fromJson<double>(json['photoreceptorN']),
      sleepPressureS: serializer.fromJson<double>(json['sleepPressureS']),
      caffeinePlasmaC: serializer.fromJson<double>(json['caffeinePlasmaC']),
      predictedCbtminMs: serializer.fromJson<int>(json['predictedCbtminMs']),
      sleepInertiaW: serializer.fromJson<double>(json['sleepInertiaW']),
      phaseSigmaH: serializer.fromJson<double>(json['phaseSigmaH']),
      melatoninH1: serializer.fromJson<double>(json['melatoninH1']),
      melatoninH2: serializer.fromJson<double>(json['melatoninH2']),
      melatoninH3: serializer.fromJson<double>(json['melatoninH3']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'planId': serializer.toJson<String>(planId),
      'timestampUtcMs': serializer.toJson<int>(timestampUtcMs),
      'oscX': serializer.toJson<double>(oscX),
      'oscXc': serializer.toJson<double>(oscXc),
      'photoreceptorN': serializer.toJson<double>(photoreceptorN),
      'sleepPressureS': serializer.toJson<double>(sleepPressureS),
      'caffeinePlasmaC': serializer.toJson<double>(caffeinePlasmaC),
      'predictedCbtminMs': serializer.toJson<int>(predictedCbtminMs),
      'sleepInertiaW': serializer.toJson<double>(sleepInertiaW),
      'phaseSigmaH': serializer.toJson<double>(phaseSigmaH),
      'melatoninH1': serializer.toJson<double>(melatoninH1),
      'melatoninH2': serializer.toJson<double>(melatoninH2),
      'melatoninH3': serializer.toJson<double>(melatoninH3),
    };
  }

  CircadianStateCheckpoint copyWith({
    String? planId,
    int? timestampUtcMs,
    double? oscX,
    double? oscXc,
    double? photoreceptorN,
    double? sleepPressureS,
    double? caffeinePlasmaC,
    int? predictedCbtminMs,
    double? sleepInertiaW,
    double? phaseSigmaH,
    double? melatoninH1,
    double? melatoninH2,
    double? melatoninH3,
  }) => CircadianStateCheckpoint(
    planId: planId ?? this.planId,
    timestampUtcMs: timestampUtcMs ?? this.timestampUtcMs,
    oscX: oscX ?? this.oscX,
    oscXc: oscXc ?? this.oscXc,
    photoreceptorN: photoreceptorN ?? this.photoreceptorN,
    sleepPressureS: sleepPressureS ?? this.sleepPressureS,
    caffeinePlasmaC: caffeinePlasmaC ?? this.caffeinePlasmaC,
    predictedCbtminMs: predictedCbtminMs ?? this.predictedCbtminMs,
    sleepInertiaW: sleepInertiaW ?? this.sleepInertiaW,
    phaseSigmaH: phaseSigmaH ?? this.phaseSigmaH,
    melatoninH1: melatoninH1 ?? this.melatoninH1,
    melatoninH2: melatoninH2 ?? this.melatoninH2,
    melatoninH3: melatoninH3 ?? this.melatoninH3,
  );
  CircadianStateCheckpoint copyWithCompanion(CircadianStateCheckpointsCompanion data) {
    return CircadianStateCheckpoint(
      planId: data.planId.present ? data.planId.value : this.planId,
      timestampUtcMs: data.timestampUtcMs.present ? data.timestampUtcMs.value : this.timestampUtcMs,
      oscX: data.oscX.present ? data.oscX.value : this.oscX,
      oscXc: data.oscXc.present ? data.oscXc.value : this.oscXc,
      photoreceptorN: data.photoreceptorN.present ? data.photoreceptorN.value : this.photoreceptorN,
      sleepPressureS: data.sleepPressureS.present ? data.sleepPressureS.value : this.sleepPressureS,
      caffeinePlasmaC: data.caffeinePlasmaC.present
          ? data.caffeinePlasmaC.value
          : this.caffeinePlasmaC,
      predictedCbtminMs: data.predictedCbtminMs.present
          ? data.predictedCbtminMs.value
          : this.predictedCbtminMs,
      sleepInertiaW: data.sleepInertiaW.present ? data.sleepInertiaW.value : this.sleepInertiaW,
      phaseSigmaH: data.phaseSigmaH.present ? data.phaseSigmaH.value : this.phaseSigmaH,
      melatoninH1: data.melatoninH1.present ? data.melatoninH1.value : this.melatoninH1,
      melatoninH2: data.melatoninH2.present ? data.melatoninH2.value : this.melatoninH2,
      melatoninH3: data.melatoninH3.present ? data.melatoninH3.value : this.melatoninH3,
    );
  }

  @override
  String toString() {
    return (StringBuffer('CircadianStateCheckpoint(')
          ..write('planId: $planId, ')
          ..write('timestampUtcMs: $timestampUtcMs, ')
          ..write('oscX: $oscX, ')
          ..write('oscXc: $oscXc, ')
          ..write('photoreceptorN: $photoreceptorN, ')
          ..write('sleepPressureS: $sleepPressureS, ')
          ..write('caffeinePlasmaC: $caffeinePlasmaC, ')
          ..write('predictedCbtminMs: $predictedCbtminMs, ')
          ..write('sleepInertiaW: $sleepInertiaW, ')
          ..write('phaseSigmaH: $phaseSigmaH, ')
          ..write('melatoninH1: $melatoninH1, ')
          ..write('melatoninH2: $melatoninH2, ')
          ..write('melatoninH3: $melatoninH3')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    planId,
    timestampUtcMs,
    oscX,
    oscXc,
    photoreceptorN,
    sleepPressureS,
    caffeinePlasmaC,
    predictedCbtminMs,
    sleepInertiaW,
    phaseSigmaH,
    melatoninH1,
    melatoninH2,
    melatoninH3,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CircadianStateCheckpoint &&
          other.planId == this.planId &&
          other.timestampUtcMs == this.timestampUtcMs &&
          other.oscX == this.oscX &&
          other.oscXc == this.oscXc &&
          other.photoreceptorN == this.photoreceptorN &&
          other.sleepPressureS == this.sleepPressureS &&
          other.caffeinePlasmaC == this.caffeinePlasmaC &&
          other.predictedCbtminMs == this.predictedCbtminMs &&
          other.sleepInertiaW == this.sleepInertiaW &&
          other.phaseSigmaH == this.phaseSigmaH &&
          other.melatoninH1 == this.melatoninH1 &&
          other.melatoninH2 == this.melatoninH2 &&
          other.melatoninH3 == this.melatoninH3);
}

class CircadianStateCheckpointsCompanion extends UpdateCompanion<CircadianStateCheckpoint> {
  final Value<String> planId;
  final Value<int> timestampUtcMs;
  final Value<double> oscX;
  final Value<double> oscXc;
  final Value<double> photoreceptorN;
  final Value<double> sleepPressureS;
  final Value<double> caffeinePlasmaC;
  final Value<int> predictedCbtminMs;
  final Value<double> sleepInertiaW;
  final Value<double> phaseSigmaH;
  final Value<double> melatoninH1;
  final Value<double> melatoninH2;
  final Value<double> melatoninH3;
  final Value<int> rowid;
  const CircadianStateCheckpointsCompanion({
    this.planId = const Value.absent(),
    this.timestampUtcMs = const Value.absent(),
    this.oscX = const Value.absent(),
    this.oscXc = const Value.absent(),
    this.photoreceptorN = const Value.absent(),
    this.sleepPressureS = const Value.absent(),
    this.caffeinePlasmaC = const Value.absent(),
    this.predictedCbtminMs = const Value.absent(),
    this.sleepInertiaW = const Value.absent(),
    this.phaseSigmaH = const Value.absent(),
    this.melatoninH1 = const Value.absent(),
    this.melatoninH2 = const Value.absent(),
    this.melatoninH3 = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  CircadianStateCheckpointsCompanion.insert({
    required String planId,
    required int timestampUtcMs,
    required double oscX,
    required double oscXc,
    required double photoreceptorN,
    required double sleepPressureS,
    required double caffeinePlasmaC,
    required int predictedCbtminMs,
    this.sleepInertiaW = const Value.absent(),
    this.phaseSigmaH = const Value.absent(),
    this.melatoninH1 = const Value.absent(),
    this.melatoninH2 = const Value.absent(),
    this.melatoninH3 = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : planId = Value(planId),
       timestampUtcMs = Value(timestampUtcMs),
       oscX = Value(oscX),
       oscXc = Value(oscXc),
       photoreceptorN = Value(photoreceptorN),
       sleepPressureS = Value(sleepPressureS),
       caffeinePlasmaC = Value(caffeinePlasmaC),
       predictedCbtminMs = Value(predictedCbtminMs);
  static Insertable<CircadianStateCheckpoint> custom({
    Expression<String>? planId,
    Expression<int>? timestampUtcMs,
    Expression<double>? oscX,
    Expression<double>? oscXc,
    Expression<double>? photoreceptorN,
    Expression<double>? sleepPressureS,
    Expression<double>? caffeinePlasmaC,
    Expression<int>? predictedCbtminMs,
    Expression<double>? sleepInertiaW,
    Expression<double>? phaseSigmaH,
    Expression<double>? melatoninH1,
    Expression<double>? melatoninH2,
    Expression<double>? melatoninH3,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (planId != null) 'plan_id': planId,
      if (timestampUtcMs != null) 'timestamp_utc_ms': timestampUtcMs,
      if (oscX != null) 'osc_x': oscX,
      if (oscXc != null) 'osc_xc': oscXc,
      if (photoreceptorN != null) 'photoreceptor_n': photoreceptorN,
      if (sleepPressureS != null) 'sleep_pressure_s': sleepPressureS,
      if (caffeinePlasmaC != null) 'caffeine_plasma_c': caffeinePlasmaC,
      if (predictedCbtminMs != null) 'predicted_cbtmin_ms': predictedCbtminMs,
      if (sleepInertiaW != null) 'sleep_inertia_w': sleepInertiaW,
      if (phaseSigmaH != null) 'phase_sigma_h': phaseSigmaH,
      if (melatoninH1 != null) 'melatonin_h1': melatoninH1,
      if (melatoninH2 != null) 'melatonin_h2': melatoninH2,
      if (melatoninH3 != null) 'melatonin_h3': melatoninH3,
      if (rowid != null) 'rowid': rowid,
    });
  }

  CircadianStateCheckpointsCompanion copyWith({
    Value<String>? planId,
    Value<int>? timestampUtcMs,
    Value<double>? oscX,
    Value<double>? oscXc,
    Value<double>? photoreceptorN,
    Value<double>? sleepPressureS,
    Value<double>? caffeinePlasmaC,
    Value<int>? predictedCbtminMs,
    Value<double>? sleepInertiaW,
    Value<double>? phaseSigmaH,
    Value<double>? melatoninH1,
    Value<double>? melatoninH2,
    Value<double>? melatoninH3,
    Value<int>? rowid,
  }) {
    return CircadianStateCheckpointsCompanion(
      planId: planId ?? this.planId,
      timestampUtcMs: timestampUtcMs ?? this.timestampUtcMs,
      oscX: oscX ?? this.oscX,
      oscXc: oscXc ?? this.oscXc,
      photoreceptorN: photoreceptorN ?? this.photoreceptorN,
      sleepPressureS: sleepPressureS ?? this.sleepPressureS,
      caffeinePlasmaC: caffeinePlasmaC ?? this.caffeinePlasmaC,
      predictedCbtminMs: predictedCbtminMs ?? this.predictedCbtminMs,
      sleepInertiaW: sleepInertiaW ?? this.sleepInertiaW,
      phaseSigmaH: phaseSigmaH ?? this.phaseSigmaH,
      melatoninH1: melatoninH1 ?? this.melatoninH1,
      melatoninH2: melatoninH2 ?? this.melatoninH2,
      melatoninH3: melatoninH3 ?? this.melatoninH3,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (planId.present) {
      map['plan_id'] = Variable<String>(planId.value);
    }
    if (timestampUtcMs.present) {
      map['timestamp_utc_ms'] = Variable<int>(timestampUtcMs.value);
    }
    if (oscX.present) {
      map['osc_x'] = Variable<double>(oscX.value);
    }
    if (oscXc.present) {
      map['osc_xc'] = Variable<double>(oscXc.value);
    }
    if (photoreceptorN.present) {
      map['photoreceptor_n'] = Variable<double>(photoreceptorN.value);
    }
    if (sleepPressureS.present) {
      map['sleep_pressure_s'] = Variable<double>(sleepPressureS.value);
    }
    if (caffeinePlasmaC.present) {
      map['caffeine_plasma_c'] = Variable<double>(caffeinePlasmaC.value);
    }
    if (predictedCbtminMs.present) {
      map['predicted_cbtmin_ms'] = Variable<int>(predictedCbtminMs.value);
    }
    if (sleepInertiaW.present) {
      map['sleep_inertia_w'] = Variable<double>(sleepInertiaW.value);
    }
    if (phaseSigmaH.present) {
      map['phase_sigma_h'] = Variable<double>(phaseSigmaH.value);
    }
    if (melatoninH1.present) {
      map['melatonin_h1'] = Variable<double>(melatoninH1.value);
    }
    if (melatoninH2.present) {
      map['melatonin_h2'] = Variable<double>(melatoninH2.value);
    }
    if (melatoninH3.present) {
      map['melatonin_h3'] = Variable<double>(melatoninH3.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CircadianStateCheckpointsCompanion(')
          ..write('planId: $planId, ')
          ..write('timestampUtcMs: $timestampUtcMs, ')
          ..write('oscX: $oscX, ')
          ..write('oscXc: $oscXc, ')
          ..write('photoreceptorN: $photoreceptorN, ')
          ..write('sleepPressureS: $sleepPressureS, ')
          ..write('caffeinePlasmaC: $caffeinePlasmaC, ')
          ..write('predictedCbtminMs: $predictedCbtminMs, ')
          ..write('sleepInertiaW: $sleepInertiaW, ')
          ..write('phaseSigmaH: $phaseSigmaH, ')
          ..write('melatoninH1: $melatoninH1, ')
          ..write('melatoninH2: $melatoninH2, ')
          ..write('melatoninH3: $melatoninH3, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $PostTripSurveysTable extends PostTripSurveys
    with TableInfo<$PostTripSurveysTable, PostTripSurvey> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PostTripSurveysTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _planIdMeta = const VerificationMeta('planId');
  @override
  late final GeneratedColumn<String> planId = GeneratedColumn<String>(
    'plan_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES circadian_plans (id) ON DELETE CASCADE',
    ),
  );
  static const VerificationMeta _jetLagSeverityMeta = const VerificationMeta('jetLagSeverity');
  @override
  late final GeneratedColumn<int> jetLagSeverity = GeneratedColumn<int>(
    'jet_lag_severity',
    aliasedName,
    false,
    check: () => ComparableExpr(jetLagSeverity).isBetweenValues(1, 5),
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _selfAdherencePctMeta = const VerificationMeta('selfAdherencePct');
  @override
  late final GeneratedColumn<int> selfAdherencePct = GeneratedColumn<int>(
    'self_adherence_pct',
    aliasedName,
    false,
    check: () => ComparableExpr(selfAdherencePct).isBetweenValues(0, 100),
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _usedMelatoninMeta = const VerificationMeta('usedMelatonin');
  @override
  late final GeneratedColumn<int> usedMelatonin = GeneratedColumn<int>(
    'used_melatonin',
    aliasedName,
    false,
    check: () => usedMelatonin.isIn(const [0, 1]),
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _notesMeta = const VerificationMeta('notes');
  @override
  late final GeneratedColumn<String> notes = GeneratedColumn<String>(
    'notes',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _submittedAtUtcMsMeta = const VerificationMeta('submittedAtUtcMs');
  @override
  late final GeneratedColumn<int> submittedAtUtcMs = GeneratedColumn<int>(
    'submitted_at_utc_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    planId,
    jetLagSeverity,
    selfAdherencePct,
    usedMelatonin,
    notes,
    submittedAtUtcMs,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'post_trip_surveys';
  @override
  VerificationContext validateIntegrity(
    Insertable<PostTripSurvey> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('plan_id')) {
      context.handle(_planIdMeta, planId.isAcceptableOrUnknown(data['plan_id']!, _planIdMeta));
    } else if (isInserting) {
      context.missing(_planIdMeta);
    }
    if (data.containsKey('jet_lag_severity')) {
      context.handle(
        _jetLagSeverityMeta,
        jetLagSeverity.isAcceptableOrUnknown(data['jet_lag_severity']!, _jetLagSeverityMeta),
      );
    } else if (isInserting) {
      context.missing(_jetLagSeverityMeta);
    }
    if (data.containsKey('self_adherence_pct')) {
      context.handle(
        _selfAdherencePctMeta,
        selfAdherencePct.isAcceptableOrUnknown(data['self_adherence_pct']!, _selfAdherencePctMeta),
      );
    } else if (isInserting) {
      context.missing(_selfAdherencePctMeta);
    }
    if (data.containsKey('used_melatonin')) {
      context.handle(
        _usedMelatoninMeta,
        usedMelatonin.isAcceptableOrUnknown(data['used_melatonin']!, _usedMelatoninMeta),
      );
    } else if (isInserting) {
      context.missing(_usedMelatoninMeta);
    }
    if (data.containsKey('notes')) {
      context.handle(_notesMeta, notes.isAcceptableOrUnknown(data['notes']!, _notesMeta));
    }
    if (data.containsKey('submitted_at_utc_ms')) {
      context.handle(
        _submittedAtUtcMsMeta,
        submittedAtUtcMs.isAcceptableOrUnknown(data['submitted_at_utc_ms']!, _submittedAtUtcMsMeta),
      );
    } else if (isInserting) {
      context.missing(_submittedAtUtcMsMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  PostTripSurvey map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PostTripSurvey(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      planId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}plan_id'],
      )!,
      jetLagSeverity: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}jet_lag_severity'],
      )!,
      selfAdherencePct: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}self_adherence_pct'],
      )!,
      usedMelatonin: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}used_melatonin'],
      )!,
      notes: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}notes'],
      ),
      submittedAtUtcMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}submitted_at_utc_ms'],
      )!,
    );
  }

  @override
  $PostTripSurveysTable createAlias(String alias) {
    return $PostTripSurveysTable(attachedDatabase, alias);
  }
}

class PostTripSurvey extends DataClass implements Insertable<PostTripSurvey> {
  final String id;
  final String planId;
  final int jetLagSeverity;
  final int selfAdherencePct;
  final int usedMelatonin;
  final String? notes;
  final int submittedAtUtcMs;
  const PostTripSurvey({
    required this.id,
    required this.planId,
    required this.jetLagSeverity,
    required this.selfAdherencePct,
    required this.usedMelatonin,
    this.notes,
    required this.submittedAtUtcMs,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['plan_id'] = Variable<String>(planId);
    map['jet_lag_severity'] = Variable<int>(jetLagSeverity);
    map['self_adherence_pct'] = Variable<int>(selfAdherencePct);
    map['used_melatonin'] = Variable<int>(usedMelatonin);
    if (!nullToAbsent || notes != null) {
      map['notes'] = Variable<String>(notes);
    }
    map['submitted_at_utc_ms'] = Variable<int>(submittedAtUtcMs);
    return map;
  }

  PostTripSurveysCompanion toCompanion(bool nullToAbsent) {
    return PostTripSurveysCompanion(
      id: Value(id),
      planId: Value(planId),
      jetLagSeverity: Value(jetLagSeverity),
      selfAdherencePct: Value(selfAdherencePct),
      usedMelatonin: Value(usedMelatonin),
      notes: notes == null && nullToAbsent ? const Value.absent() : Value(notes),
      submittedAtUtcMs: Value(submittedAtUtcMs),
    );
  }

  factory PostTripSurvey.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PostTripSurvey(
      id: serializer.fromJson<String>(json['id']),
      planId: serializer.fromJson<String>(json['planId']),
      jetLagSeverity: serializer.fromJson<int>(json['jetLagSeverity']),
      selfAdherencePct: serializer.fromJson<int>(json['selfAdherencePct']),
      usedMelatonin: serializer.fromJson<int>(json['usedMelatonin']),
      notes: serializer.fromJson<String?>(json['notes']),
      submittedAtUtcMs: serializer.fromJson<int>(json['submittedAtUtcMs']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'planId': serializer.toJson<String>(planId),
      'jetLagSeverity': serializer.toJson<int>(jetLagSeverity),
      'selfAdherencePct': serializer.toJson<int>(selfAdherencePct),
      'usedMelatonin': serializer.toJson<int>(usedMelatonin),
      'notes': serializer.toJson<String?>(notes),
      'submittedAtUtcMs': serializer.toJson<int>(submittedAtUtcMs),
    };
  }

  PostTripSurvey copyWith({
    String? id,
    String? planId,
    int? jetLagSeverity,
    int? selfAdherencePct,
    int? usedMelatonin,
    Value<String?> notes = const Value.absent(),
    int? submittedAtUtcMs,
  }) => PostTripSurvey(
    id: id ?? this.id,
    planId: planId ?? this.planId,
    jetLagSeverity: jetLagSeverity ?? this.jetLagSeverity,
    selfAdherencePct: selfAdherencePct ?? this.selfAdherencePct,
    usedMelatonin: usedMelatonin ?? this.usedMelatonin,
    notes: notes.present ? notes.value : this.notes,
    submittedAtUtcMs: submittedAtUtcMs ?? this.submittedAtUtcMs,
  );
  PostTripSurvey copyWithCompanion(PostTripSurveysCompanion data) {
    return PostTripSurvey(
      id: data.id.present ? data.id.value : this.id,
      planId: data.planId.present ? data.planId.value : this.planId,
      jetLagSeverity: data.jetLagSeverity.present ? data.jetLagSeverity.value : this.jetLagSeverity,
      selfAdherencePct: data.selfAdherencePct.present
          ? data.selfAdherencePct.value
          : this.selfAdherencePct,
      usedMelatonin: data.usedMelatonin.present ? data.usedMelatonin.value : this.usedMelatonin,
      notes: data.notes.present ? data.notes.value : this.notes,
      submittedAtUtcMs: data.submittedAtUtcMs.present
          ? data.submittedAtUtcMs.value
          : this.submittedAtUtcMs,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PostTripSurvey(')
          ..write('id: $id, ')
          ..write('planId: $planId, ')
          ..write('jetLagSeverity: $jetLagSeverity, ')
          ..write('selfAdherencePct: $selfAdherencePct, ')
          ..write('usedMelatonin: $usedMelatonin, ')
          ..write('notes: $notes, ')
          ..write('submittedAtUtcMs: $submittedAtUtcMs')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    planId,
    jetLagSeverity,
    selfAdherencePct,
    usedMelatonin,
    notes,
    submittedAtUtcMs,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PostTripSurvey &&
          other.id == this.id &&
          other.planId == this.planId &&
          other.jetLagSeverity == this.jetLagSeverity &&
          other.selfAdherencePct == this.selfAdherencePct &&
          other.usedMelatonin == this.usedMelatonin &&
          other.notes == this.notes &&
          other.submittedAtUtcMs == this.submittedAtUtcMs);
}

class PostTripSurveysCompanion extends UpdateCompanion<PostTripSurvey> {
  final Value<String> id;
  final Value<String> planId;
  final Value<int> jetLagSeverity;
  final Value<int> selfAdherencePct;
  final Value<int> usedMelatonin;
  final Value<String?> notes;
  final Value<int> submittedAtUtcMs;
  final Value<int> rowid;
  const PostTripSurveysCompanion({
    this.id = const Value.absent(),
    this.planId = const Value.absent(),
    this.jetLagSeverity = const Value.absent(),
    this.selfAdherencePct = const Value.absent(),
    this.usedMelatonin = const Value.absent(),
    this.notes = const Value.absent(),
    this.submittedAtUtcMs = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PostTripSurveysCompanion.insert({
    required String id,
    required String planId,
    required int jetLagSeverity,
    required int selfAdherencePct,
    required int usedMelatonin,
    this.notes = const Value.absent(),
    required int submittedAtUtcMs,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       planId = Value(planId),
       jetLagSeverity = Value(jetLagSeverity),
       selfAdherencePct = Value(selfAdherencePct),
       usedMelatonin = Value(usedMelatonin),
       submittedAtUtcMs = Value(submittedAtUtcMs);
  static Insertable<PostTripSurvey> custom({
    Expression<String>? id,
    Expression<String>? planId,
    Expression<int>? jetLagSeverity,
    Expression<int>? selfAdherencePct,
    Expression<int>? usedMelatonin,
    Expression<String>? notes,
    Expression<int>? submittedAtUtcMs,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (planId != null) 'plan_id': planId,
      if (jetLagSeverity != null) 'jet_lag_severity': jetLagSeverity,
      if (selfAdherencePct != null) 'self_adherence_pct': selfAdherencePct,
      if (usedMelatonin != null) 'used_melatonin': usedMelatonin,
      if (notes != null) 'notes': notes,
      if (submittedAtUtcMs != null) 'submitted_at_utc_ms': submittedAtUtcMs,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PostTripSurveysCompanion copyWith({
    Value<String>? id,
    Value<String>? planId,
    Value<int>? jetLagSeverity,
    Value<int>? selfAdherencePct,
    Value<int>? usedMelatonin,
    Value<String?>? notes,
    Value<int>? submittedAtUtcMs,
    Value<int>? rowid,
  }) {
    return PostTripSurveysCompanion(
      id: id ?? this.id,
      planId: planId ?? this.planId,
      jetLagSeverity: jetLagSeverity ?? this.jetLagSeverity,
      selfAdherencePct: selfAdherencePct ?? this.selfAdherencePct,
      usedMelatonin: usedMelatonin ?? this.usedMelatonin,
      notes: notes ?? this.notes,
      submittedAtUtcMs: submittedAtUtcMs ?? this.submittedAtUtcMs,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (planId.present) {
      map['plan_id'] = Variable<String>(planId.value);
    }
    if (jetLagSeverity.present) {
      map['jet_lag_severity'] = Variable<int>(jetLagSeverity.value);
    }
    if (selfAdherencePct.present) {
      map['self_adherence_pct'] = Variable<int>(selfAdherencePct.value);
    }
    if (usedMelatonin.present) {
      map['used_melatonin'] = Variable<int>(usedMelatonin.value);
    }
    if (notes.present) {
      map['notes'] = Variable<String>(notes.value);
    }
    if (submittedAtUtcMs.present) {
      map['submitted_at_utc_ms'] = Variable<int>(submittedAtUtcMs.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PostTripSurveysCompanion(')
          ..write('id: $id, ')
          ..write('planId: $planId, ')
          ..write('jetLagSeverity: $jetLagSeverity, ')
          ..write('selfAdherencePct: $selfAdherencePct, ')
          ..write('usedMelatonin: $usedMelatonin, ')
          ..write('notes: $notes, ')
          ..write('submittedAtUtcMs: $submittedAtUtcMs, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ScheduledNotificationsTable extends ScheduledNotifications
    with TableInfo<$ScheduledNotificationsTable, ScheduledNotification> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ScheduledNotificationsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _osNotifIdMeta = const VerificationMeta('osNotifId');
  @override
  late final GeneratedColumn<int> osNotifId = GeneratedColumn<int>(
    'os_notif_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _planIdMeta = const VerificationMeta('planId');
  @override
  late final GeneratedColumn<String> planId = GeneratedColumn<String>(
    'plan_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES circadian_plans (id) ON DELETE CASCADE',
    ),
  );
  static const VerificationMeta _blockIdMeta = const VerificationMeta('blockId');
  @override
  late final GeneratedColumn<String> blockId = GeneratedColumn<String>(
    'block_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES action_blocks (id) ON DELETE CASCADE',
    ),
  );
  static const VerificationMeta _notifKindMeta = const VerificationMeta('notifKind');
  @override
  late final GeneratedColumn<String> notifKind = GeneratedColumn<String>(
    'notif_kind',
    aliasedName,
    false,
    check: () => notifKind.isIn(const ['PRE_ALERT', 'START', 'SENTINEL', 'WAKE']),
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _triggerUtcMsMeta = const VerificationMeta('triggerUtcMs');
  @override
  late final GeneratedColumn<int> triggerUtcMs = GeneratedColumn<int>(
    'trigger_utc_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    check: () => status.isIn(const ['PENDING', 'FIRED', 'CANCELED']),
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    osNotifId,
    planId,
    blockId,
    notifKind,
    triggerUtcMs,
    status,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'scheduled_notifications';
  @override
  VerificationContext validateIntegrity(
    Insertable<ScheduledNotification> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('os_notif_id')) {
      context.handle(
        _osNotifIdMeta,
        osNotifId.isAcceptableOrUnknown(data['os_notif_id']!, _osNotifIdMeta),
      );
    }
    if (data.containsKey('plan_id')) {
      context.handle(_planIdMeta, planId.isAcceptableOrUnknown(data['plan_id']!, _planIdMeta));
    } else if (isInserting) {
      context.missing(_planIdMeta);
    }
    if (data.containsKey('block_id')) {
      context.handle(_blockIdMeta, blockId.isAcceptableOrUnknown(data['block_id']!, _blockIdMeta));
    }
    if (data.containsKey('notif_kind')) {
      context.handle(
        _notifKindMeta,
        notifKind.isAcceptableOrUnknown(data['notif_kind']!, _notifKindMeta),
      );
    } else if (isInserting) {
      context.missing(_notifKindMeta);
    }
    if (data.containsKey('trigger_utc_ms')) {
      context.handle(
        _triggerUtcMsMeta,
        triggerUtcMs.isAcceptableOrUnknown(data['trigger_utc_ms']!, _triggerUtcMsMeta),
      );
    } else if (isInserting) {
      context.missing(_triggerUtcMsMeta);
    }
    if (data.containsKey('status')) {
      context.handle(_statusMeta, status.isAcceptableOrUnknown(data['status']!, _statusMeta));
    } else if (isInserting) {
      context.missing(_statusMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {osNotifId};
  @override
  ScheduledNotification map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ScheduledNotification(
      osNotifId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}os_notif_id'],
      )!,
      planId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}plan_id'],
      )!,
      blockId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}block_id'],
      ),
      notifKind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}notif_kind'],
      )!,
      triggerUtcMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}trigger_utc_ms'],
      )!,
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}status'],
      )!,
    );
  }

  @override
  $ScheduledNotificationsTable createAlias(String alias) {
    return $ScheduledNotificationsTable(attachedDatabase, alias);
  }
}

class ScheduledNotification extends DataClass implements Insertable<ScheduledNotification> {
  /// 32-bit int required by Android/iOS notification APIs.
  final int osNotifId;
  final String planId;

  /// NULL for the rolling-scheduler sentinel.
  final String? blockId;
  final String notifKind;
  final int triggerUtcMs;
  final String status;
  const ScheduledNotification({
    required this.osNotifId,
    required this.planId,
    this.blockId,
    required this.notifKind,
    required this.triggerUtcMs,
    required this.status,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['os_notif_id'] = Variable<int>(osNotifId);
    map['plan_id'] = Variable<String>(planId);
    if (!nullToAbsent || blockId != null) {
      map['block_id'] = Variable<String>(blockId);
    }
    map['notif_kind'] = Variable<String>(notifKind);
    map['trigger_utc_ms'] = Variable<int>(triggerUtcMs);
    map['status'] = Variable<String>(status);
    return map;
  }

  ScheduledNotificationsCompanion toCompanion(bool nullToAbsent) {
    return ScheduledNotificationsCompanion(
      osNotifId: Value(osNotifId),
      planId: Value(planId),
      blockId: blockId == null && nullToAbsent ? const Value.absent() : Value(blockId),
      notifKind: Value(notifKind),
      triggerUtcMs: Value(triggerUtcMs),
      status: Value(status),
    );
  }

  factory ScheduledNotification.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ScheduledNotification(
      osNotifId: serializer.fromJson<int>(json['osNotifId']),
      planId: serializer.fromJson<String>(json['planId']),
      blockId: serializer.fromJson<String?>(json['blockId']),
      notifKind: serializer.fromJson<String>(json['notifKind']),
      triggerUtcMs: serializer.fromJson<int>(json['triggerUtcMs']),
      status: serializer.fromJson<String>(json['status']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'osNotifId': serializer.toJson<int>(osNotifId),
      'planId': serializer.toJson<String>(planId),
      'blockId': serializer.toJson<String?>(blockId),
      'notifKind': serializer.toJson<String>(notifKind),
      'triggerUtcMs': serializer.toJson<int>(triggerUtcMs),
      'status': serializer.toJson<String>(status),
    };
  }

  ScheduledNotification copyWith({
    int? osNotifId,
    String? planId,
    Value<String?> blockId = const Value.absent(),
    String? notifKind,
    int? triggerUtcMs,
    String? status,
  }) => ScheduledNotification(
    osNotifId: osNotifId ?? this.osNotifId,
    planId: planId ?? this.planId,
    blockId: blockId.present ? blockId.value : this.blockId,
    notifKind: notifKind ?? this.notifKind,
    triggerUtcMs: triggerUtcMs ?? this.triggerUtcMs,
    status: status ?? this.status,
  );
  ScheduledNotification copyWithCompanion(ScheduledNotificationsCompanion data) {
    return ScheduledNotification(
      osNotifId: data.osNotifId.present ? data.osNotifId.value : this.osNotifId,
      planId: data.planId.present ? data.planId.value : this.planId,
      blockId: data.blockId.present ? data.blockId.value : this.blockId,
      notifKind: data.notifKind.present ? data.notifKind.value : this.notifKind,
      triggerUtcMs: data.triggerUtcMs.present ? data.triggerUtcMs.value : this.triggerUtcMs,
      status: data.status.present ? data.status.value : this.status,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ScheduledNotification(')
          ..write('osNotifId: $osNotifId, ')
          ..write('planId: $planId, ')
          ..write('blockId: $blockId, ')
          ..write('notifKind: $notifKind, ')
          ..write('triggerUtcMs: $triggerUtcMs, ')
          ..write('status: $status')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(osNotifId, planId, blockId, notifKind, triggerUtcMs, status);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ScheduledNotification &&
          other.osNotifId == this.osNotifId &&
          other.planId == this.planId &&
          other.blockId == this.blockId &&
          other.notifKind == this.notifKind &&
          other.triggerUtcMs == this.triggerUtcMs &&
          other.status == this.status);
}

class ScheduledNotificationsCompanion extends UpdateCompanion<ScheduledNotification> {
  final Value<int> osNotifId;
  final Value<String> planId;
  final Value<String?> blockId;
  final Value<String> notifKind;
  final Value<int> triggerUtcMs;
  final Value<String> status;
  const ScheduledNotificationsCompanion({
    this.osNotifId = const Value.absent(),
    this.planId = const Value.absent(),
    this.blockId = const Value.absent(),
    this.notifKind = const Value.absent(),
    this.triggerUtcMs = const Value.absent(),
    this.status = const Value.absent(),
  });
  ScheduledNotificationsCompanion.insert({
    this.osNotifId = const Value.absent(),
    required String planId,
    this.blockId = const Value.absent(),
    required String notifKind,
    required int triggerUtcMs,
    required String status,
  }) : planId = Value(planId),
       notifKind = Value(notifKind),
       triggerUtcMs = Value(triggerUtcMs),
       status = Value(status);
  static Insertable<ScheduledNotification> custom({
    Expression<int>? osNotifId,
    Expression<String>? planId,
    Expression<String>? blockId,
    Expression<String>? notifKind,
    Expression<int>? triggerUtcMs,
    Expression<String>? status,
  }) {
    return RawValuesInsertable({
      if (osNotifId != null) 'os_notif_id': osNotifId,
      if (planId != null) 'plan_id': planId,
      if (blockId != null) 'block_id': blockId,
      if (notifKind != null) 'notif_kind': notifKind,
      if (triggerUtcMs != null) 'trigger_utc_ms': triggerUtcMs,
      if (status != null) 'status': status,
    });
  }

  ScheduledNotificationsCompanion copyWith({
    Value<int>? osNotifId,
    Value<String>? planId,
    Value<String?>? blockId,
    Value<String>? notifKind,
    Value<int>? triggerUtcMs,
    Value<String>? status,
  }) {
    return ScheduledNotificationsCompanion(
      osNotifId: osNotifId ?? this.osNotifId,
      planId: planId ?? this.planId,
      blockId: blockId ?? this.blockId,
      notifKind: notifKind ?? this.notifKind,
      triggerUtcMs: triggerUtcMs ?? this.triggerUtcMs,
      status: status ?? this.status,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (osNotifId.present) {
      map['os_notif_id'] = Variable<int>(osNotifId.value);
    }
    if (planId.present) {
      map['plan_id'] = Variable<String>(planId.value);
    }
    if (blockId.present) {
      map['block_id'] = Variable<String>(blockId.value);
    }
    if (notifKind.present) {
      map['notif_kind'] = Variable<String>(notifKind.value);
    }
    if (triggerUtcMs.present) {
      map['trigger_utc_ms'] = Variable<int>(triggerUtcMs.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ScheduledNotificationsCompanion(')
          ..write('osNotifId: $osNotifId, ')
          ..write('planId: $planId, ')
          ..write('blockId: $blockId, ')
          ..write('notifKind: $notifKind, ')
          ..write('triggerUtcMs: $triggerUtcMs, ')
          ..write('status: $status')
          ..write(')'))
        .toString();
  }
}

class $ClockAnchorsTable extends ClockAnchors with TableInfo<$ClockAnchorsTable, ClockAnchor> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ClockAnchorsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: 'NOT NULL CHECK (id = 1)',
  );
  static const VerificationMeta _lastTrustedUtcMsMeta = const VerificationMeta('lastTrustedUtcMs');
  @override
  late final GeneratedColumn<int> lastTrustedUtcMs = GeneratedColumn<int>(
    'last_trusted_utc_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _monotonicUptimeMsMeta = const VerificationMeta(
    'monotonicUptimeMs',
  );
  @override
  late final GeneratedColumn<int> monotonicUptimeMs = GeneratedColumn<int>(
    'monotonic_uptime_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _bootSessionIdMeta = const VerificationMeta('bootSessionId');
  @override
  late final GeneratedColumn<String> bootSessionId = GeneratedColumn<String>(
    'boot_session_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, lastTrustedUtcMs, monotonicUptimeMs, bootSessionId];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'clock_anchors';
  @override
  VerificationContext validateIntegrity(
    Insertable<ClockAnchor> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('last_trusted_utc_ms')) {
      context.handle(
        _lastTrustedUtcMsMeta,
        lastTrustedUtcMs.isAcceptableOrUnknown(data['last_trusted_utc_ms']!, _lastTrustedUtcMsMeta),
      );
    } else if (isInserting) {
      context.missing(_lastTrustedUtcMsMeta);
    }
    if (data.containsKey('monotonic_uptime_ms')) {
      context.handle(
        _monotonicUptimeMsMeta,
        monotonicUptimeMs.isAcceptableOrUnknown(
          data['monotonic_uptime_ms']!,
          _monotonicUptimeMsMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_monotonicUptimeMsMeta);
    }
    if (data.containsKey('boot_session_id')) {
      context.handle(
        _bootSessionIdMeta,
        bootSessionId.isAcceptableOrUnknown(data['boot_session_id']!, _bootSessionIdMeta),
      );
    } else if (isInserting) {
      context.missing(_bootSessionIdMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ClockAnchor map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ClockAnchor(
      id: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}id'])!,
      lastTrustedUtcMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}last_trusted_utc_ms'],
      )!,
      monotonicUptimeMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}monotonic_uptime_ms'],
      )!,
      bootSessionId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}boot_session_id'],
      )!,
    );
  }

  @override
  $ClockAnchorsTable createAlias(String alias) {
    return $ClockAnchorsTable(attachedDatabase, alias);
  }
}

class ClockAnchor extends DataClass implements Insertable<ClockAnchor> {
  final int id;
  final int lastTrustedUtcMs;
  final int monotonicUptimeMs;

  /// Detects reboots where the monotonic counter resets.
  final String bootSessionId;
  const ClockAnchor({
    required this.id,
    required this.lastTrustedUtcMs,
    required this.monotonicUptimeMs,
    required this.bootSessionId,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['last_trusted_utc_ms'] = Variable<int>(lastTrustedUtcMs);
    map['monotonic_uptime_ms'] = Variable<int>(monotonicUptimeMs);
    map['boot_session_id'] = Variable<String>(bootSessionId);
    return map;
  }

  ClockAnchorsCompanion toCompanion(bool nullToAbsent) {
    return ClockAnchorsCompanion(
      id: Value(id),
      lastTrustedUtcMs: Value(lastTrustedUtcMs),
      monotonicUptimeMs: Value(monotonicUptimeMs),
      bootSessionId: Value(bootSessionId),
    );
  }

  factory ClockAnchor.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ClockAnchor(
      id: serializer.fromJson<int>(json['id']),
      lastTrustedUtcMs: serializer.fromJson<int>(json['lastTrustedUtcMs']),
      monotonicUptimeMs: serializer.fromJson<int>(json['monotonicUptimeMs']),
      bootSessionId: serializer.fromJson<String>(json['bootSessionId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'lastTrustedUtcMs': serializer.toJson<int>(lastTrustedUtcMs),
      'monotonicUptimeMs': serializer.toJson<int>(monotonicUptimeMs),
      'bootSessionId': serializer.toJson<String>(bootSessionId),
    };
  }

  ClockAnchor copyWith({
    int? id,
    int? lastTrustedUtcMs,
    int? monotonicUptimeMs,
    String? bootSessionId,
  }) => ClockAnchor(
    id: id ?? this.id,
    lastTrustedUtcMs: lastTrustedUtcMs ?? this.lastTrustedUtcMs,
    monotonicUptimeMs: monotonicUptimeMs ?? this.monotonicUptimeMs,
    bootSessionId: bootSessionId ?? this.bootSessionId,
  );
  ClockAnchor copyWithCompanion(ClockAnchorsCompanion data) {
    return ClockAnchor(
      id: data.id.present ? data.id.value : this.id,
      lastTrustedUtcMs: data.lastTrustedUtcMs.present
          ? data.lastTrustedUtcMs.value
          : this.lastTrustedUtcMs,
      monotonicUptimeMs: data.monotonicUptimeMs.present
          ? data.monotonicUptimeMs.value
          : this.monotonicUptimeMs,
      bootSessionId: data.bootSessionId.present ? data.bootSessionId.value : this.bootSessionId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ClockAnchor(')
          ..write('id: $id, ')
          ..write('lastTrustedUtcMs: $lastTrustedUtcMs, ')
          ..write('monotonicUptimeMs: $monotonicUptimeMs, ')
          ..write('bootSessionId: $bootSessionId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, lastTrustedUtcMs, monotonicUptimeMs, bootSessionId);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ClockAnchor &&
          other.id == this.id &&
          other.lastTrustedUtcMs == this.lastTrustedUtcMs &&
          other.monotonicUptimeMs == this.monotonicUptimeMs &&
          other.bootSessionId == this.bootSessionId);
}

class ClockAnchorsCompanion extends UpdateCompanion<ClockAnchor> {
  final Value<int> id;
  final Value<int> lastTrustedUtcMs;
  final Value<int> monotonicUptimeMs;
  final Value<String> bootSessionId;
  const ClockAnchorsCompanion({
    this.id = const Value.absent(),
    this.lastTrustedUtcMs = const Value.absent(),
    this.monotonicUptimeMs = const Value.absent(),
    this.bootSessionId = const Value.absent(),
  });
  ClockAnchorsCompanion.insert({
    this.id = const Value.absent(),
    required int lastTrustedUtcMs,
    required int monotonicUptimeMs,
    required String bootSessionId,
  }) : lastTrustedUtcMs = Value(lastTrustedUtcMs),
       monotonicUptimeMs = Value(monotonicUptimeMs),
       bootSessionId = Value(bootSessionId);
  static Insertable<ClockAnchor> custom({
    Expression<int>? id,
    Expression<int>? lastTrustedUtcMs,
    Expression<int>? monotonicUptimeMs,
    Expression<String>? bootSessionId,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (lastTrustedUtcMs != null) 'last_trusted_utc_ms': lastTrustedUtcMs,
      if (monotonicUptimeMs != null) 'monotonic_uptime_ms': monotonicUptimeMs,
      if (bootSessionId != null) 'boot_session_id': bootSessionId,
    });
  }

  ClockAnchorsCompanion copyWith({
    Value<int>? id,
    Value<int>? lastTrustedUtcMs,
    Value<int>? monotonicUptimeMs,
    Value<String>? bootSessionId,
  }) {
    return ClockAnchorsCompanion(
      id: id ?? this.id,
      lastTrustedUtcMs: lastTrustedUtcMs ?? this.lastTrustedUtcMs,
      monotonicUptimeMs: monotonicUptimeMs ?? this.monotonicUptimeMs,
      bootSessionId: bootSessionId ?? this.bootSessionId,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (lastTrustedUtcMs.present) {
      map['last_trusted_utc_ms'] = Variable<int>(lastTrustedUtcMs.value);
    }
    if (monotonicUptimeMs.present) {
      map['monotonic_uptime_ms'] = Variable<int>(monotonicUptimeMs.value);
    }
    if (bootSessionId.present) {
      map['boot_session_id'] = Variable<String>(bootSessionId.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ClockAnchorsCompanion(')
          ..write('id: $id, ')
          ..write('lastTrustedUtcMs: $lastTrustedUtcMs, ')
          ..write('monotonicUptimeMs: $monotonicUptimeMs, ')
          ..write('bootSessionId: $bootSessionId')
          ..write(')'))
        .toString();
  }
}

class $SyncOutboxTable extends SyncOutbox with TableInfo<$SyncOutboxTable, SyncOutboxData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SyncOutboxTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _entityTypeMeta = const VerificationMeta('entityType');
  @override
  late final GeneratedColumn<String> entityType = GeneratedColumn<String>(
    'entity_type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _entityIdMeta = const VerificationMeta('entityId');
  @override
  late final GeneratedColumn<String> entityId = GeneratedColumn<String>(
    'entity_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _operationMeta = const VerificationMeta('operation');
  @override
  late final GeneratedColumn<String> operation = GeneratedColumn<String>(
    'operation',
    aliasedName,
    false,
    check: () => operation.isIn(const ['UPSERT', 'DELETE']),
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _payloadJsonMeta = const VerificationMeta('payloadJson');
  @override
  late final GeneratedColumn<String> payloadJson = GeneratedColumn<String>(
    'payload_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _createdAtUtcMsMeta = const VerificationMeta('createdAtUtcMs');
  @override
  late final GeneratedColumn<int> createdAtUtcMs = GeneratedColumn<int>(
    'created_at_utc_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _retryCountMeta = const VerificationMeta('retryCount');
  @override
  late final GeneratedColumn<int> retryCount = GeneratedColumn<int>(
    'retry_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _nextRetryUtcMsMeta = const VerificationMeta('nextRetryUtcMs');
  @override
  late final GeneratedColumn<int> nextRetryUtcMs = GeneratedColumn<int>(
    'next_retry_utc_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    entityType,
    entityId,
    operation,
    payloadJson,
    createdAtUtcMs,
    retryCount,
    nextRetryUtcMs,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'sync_outbox';
  @override
  VerificationContext validateIntegrity(
    Insertable<SyncOutboxData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('entity_type')) {
      context.handle(
        _entityTypeMeta,
        entityType.isAcceptableOrUnknown(data['entity_type']!, _entityTypeMeta),
      );
    } else if (isInserting) {
      context.missing(_entityTypeMeta);
    }
    if (data.containsKey('entity_id')) {
      context.handle(
        _entityIdMeta,
        entityId.isAcceptableOrUnknown(data['entity_id']!, _entityIdMeta),
      );
    } else if (isInserting) {
      context.missing(_entityIdMeta);
    }
    if (data.containsKey('operation')) {
      context.handle(
        _operationMeta,
        operation.isAcceptableOrUnknown(data['operation']!, _operationMeta),
      );
    } else if (isInserting) {
      context.missing(_operationMeta);
    }
    if (data.containsKey('payload_json')) {
      context.handle(
        _payloadJsonMeta,
        payloadJson.isAcceptableOrUnknown(data['payload_json']!, _payloadJsonMeta),
      );
    } else if (isInserting) {
      context.missing(_payloadJsonMeta);
    }
    if (data.containsKey('created_at_utc_ms')) {
      context.handle(
        _createdAtUtcMsMeta,
        createdAtUtcMs.isAcceptableOrUnknown(data['created_at_utc_ms']!, _createdAtUtcMsMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtUtcMsMeta);
    }
    if (data.containsKey('retry_count')) {
      context.handle(
        _retryCountMeta,
        retryCount.isAcceptableOrUnknown(data['retry_count']!, _retryCountMeta),
      );
    }
    if (data.containsKey('next_retry_utc_ms')) {
      context.handle(
        _nextRetryUtcMsMeta,
        nextRetryUtcMs.isAcceptableOrUnknown(data['next_retry_utc_ms']!, _nextRetryUtcMsMeta),
      );
    } else if (isInserting) {
      context.missing(_nextRetryUtcMsMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  SyncOutboxData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SyncOutboxData(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      entityType: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}entity_type'],
      )!,
      entityId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}entity_id'],
      )!,
      operation: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}operation'],
      )!,
      payloadJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}payload_json'],
      )!,
      createdAtUtcMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at_utc_ms'],
      )!,
      retryCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}retry_count'],
      )!,
      nextRetryUtcMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}next_retry_utc_ms'],
      )!,
    );
  }

  @override
  $SyncOutboxTable createAlias(String alias) {
    return $SyncOutboxTable(attachedDatabase, alias);
  }
}

class SyncOutboxData extends DataClass implements Insertable<SyncOutboxData> {
  /// UUIDv7, also used as the sync Idempotency-Key.
  final String id;
  final String entityType;
  final String entityId;
  final String operation;
  final String payloadJson;
  final int createdAtUtcMs;
  final int retryCount;
  final int nextRetryUtcMs;
  const SyncOutboxData({
    required this.id,
    required this.entityType,
    required this.entityId,
    required this.operation,
    required this.payloadJson,
    required this.createdAtUtcMs,
    required this.retryCount,
    required this.nextRetryUtcMs,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['entity_type'] = Variable<String>(entityType);
    map['entity_id'] = Variable<String>(entityId);
    map['operation'] = Variable<String>(operation);
    map['payload_json'] = Variable<String>(payloadJson);
    map['created_at_utc_ms'] = Variable<int>(createdAtUtcMs);
    map['retry_count'] = Variable<int>(retryCount);
    map['next_retry_utc_ms'] = Variable<int>(nextRetryUtcMs);
    return map;
  }

  SyncOutboxCompanion toCompanion(bool nullToAbsent) {
    return SyncOutboxCompanion(
      id: Value(id),
      entityType: Value(entityType),
      entityId: Value(entityId),
      operation: Value(operation),
      payloadJson: Value(payloadJson),
      createdAtUtcMs: Value(createdAtUtcMs),
      retryCount: Value(retryCount),
      nextRetryUtcMs: Value(nextRetryUtcMs),
    );
  }

  factory SyncOutboxData.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SyncOutboxData(
      id: serializer.fromJson<String>(json['id']),
      entityType: serializer.fromJson<String>(json['entityType']),
      entityId: serializer.fromJson<String>(json['entityId']),
      operation: serializer.fromJson<String>(json['operation']),
      payloadJson: serializer.fromJson<String>(json['payloadJson']),
      createdAtUtcMs: serializer.fromJson<int>(json['createdAtUtcMs']),
      retryCount: serializer.fromJson<int>(json['retryCount']),
      nextRetryUtcMs: serializer.fromJson<int>(json['nextRetryUtcMs']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'entityType': serializer.toJson<String>(entityType),
      'entityId': serializer.toJson<String>(entityId),
      'operation': serializer.toJson<String>(operation),
      'payloadJson': serializer.toJson<String>(payloadJson),
      'createdAtUtcMs': serializer.toJson<int>(createdAtUtcMs),
      'retryCount': serializer.toJson<int>(retryCount),
      'nextRetryUtcMs': serializer.toJson<int>(nextRetryUtcMs),
    };
  }

  SyncOutboxData copyWith({
    String? id,
    String? entityType,
    String? entityId,
    String? operation,
    String? payloadJson,
    int? createdAtUtcMs,
    int? retryCount,
    int? nextRetryUtcMs,
  }) => SyncOutboxData(
    id: id ?? this.id,
    entityType: entityType ?? this.entityType,
    entityId: entityId ?? this.entityId,
    operation: operation ?? this.operation,
    payloadJson: payloadJson ?? this.payloadJson,
    createdAtUtcMs: createdAtUtcMs ?? this.createdAtUtcMs,
    retryCount: retryCount ?? this.retryCount,
    nextRetryUtcMs: nextRetryUtcMs ?? this.nextRetryUtcMs,
  );
  SyncOutboxData copyWithCompanion(SyncOutboxCompanion data) {
    return SyncOutboxData(
      id: data.id.present ? data.id.value : this.id,
      entityType: data.entityType.present ? data.entityType.value : this.entityType,
      entityId: data.entityId.present ? data.entityId.value : this.entityId,
      operation: data.operation.present ? data.operation.value : this.operation,
      payloadJson: data.payloadJson.present ? data.payloadJson.value : this.payloadJson,
      createdAtUtcMs: data.createdAtUtcMs.present ? data.createdAtUtcMs.value : this.createdAtUtcMs,
      retryCount: data.retryCount.present ? data.retryCount.value : this.retryCount,
      nextRetryUtcMs: data.nextRetryUtcMs.present ? data.nextRetryUtcMs.value : this.nextRetryUtcMs,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SyncOutboxData(')
          ..write('id: $id, ')
          ..write('entityType: $entityType, ')
          ..write('entityId: $entityId, ')
          ..write('operation: $operation, ')
          ..write('payloadJson: $payloadJson, ')
          ..write('createdAtUtcMs: $createdAtUtcMs, ')
          ..write('retryCount: $retryCount, ')
          ..write('nextRetryUtcMs: $nextRetryUtcMs')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    entityType,
    entityId,
    operation,
    payloadJson,
    createdAtUtcMs,
    retryCount,
    nextRetryUtcMs,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SyncOutboxData &&
          other.id == this.id &&
          other.entityType == this.entityType &&
          other.entityId == this.entityId &&
          other.operation == this.operation &&
          other.payloadJson == this.payloadJson &&
          other.createdAtUtcMs == this.createdAtUtcMs &&
          other.retryCount == this.retryCount &&
          other.nextRetryUtcMs == this.nextRetryUtcMs);
}

class SyncOutboxCompanion extends UpdateCompanion<SyncOutboxData> {
  final Value<String> id;
  final Value<String> entityType;
  final Value<String> entityId;
  final Value<String> operation;
  final Value<String> payloadJson;
  final Value<int> createdAtUtcMs;
  final Value<int> retryCount;
  final Value<int> nextRetryUtcMs;
  final Value<int> rowid;
  const SyncOutboxCompanion({
    this.id = const Value.absent(),
    this.entityType = const Value.absent(),
    this.entityId = const Value.absent(),
    this.operation = const Value.absent(),
    this.payloadJson = const Value.absent(),
    this.createdAtUtcMs = const Value.absent(),
    this.retryCount = const Value.absent(),
    this.nextRetryUtcMs = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SyncOutboxCompanion.insert({
    required String id,
    required String entityType,
    required String entityId,
    required String operation,
    required String payloadJson,
    required int createdAtUtcMs,
    this.retryCount = const Value.absent(),
    required int nextRetryUtcMs,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       entityType = Value(entityType),
       entityId = Value(entityId),
       operation = Value(operation),
       payloadJson = Value(payloadJson),
       createdAtUtcMs = Value(createdAtUtcMs),
       nextRetryUtcMs = Value(nextRetryUtcMs);
  static Insertable<SyncOutboxData> custom({
    Expression<String>? id,
    Expression<String>? entityType,
    Expression<String>? entityId,
    Expression<String>? operation,
    Expression<String>? payloadJson,
    Expression<int>? createdAtUtcMs,
    Expression<int>? retryCount,
    Expression<int>? nextRetryUtcMs,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (entityType != null) 'entity_type': entityType,
      if (entityId != null) 'entity_id': entityId,
      if (operation != null) 'operation': operation,
      if (payloadJson != null) 'payload_json': payloadJson,
      if (createdAtUtcMs != null) 'created_at_utc_ms': createdAtUtcMs,
      if (retryCount != null) 'retry_count': retryCount,
      if (nextRetryUtcMs != null) 'next_retry_utc_ms': nextRetryUtcMs,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SyncOutboxCompanion copyWith({
    Value<String>? id,
    Value<String>? entityType,
    Value<String>? entityId,
    Value<String>? operation,
    Value<String>? payloadJson,
    Value<int>? createdAtUtcMs,
    Value<int>? retryCount,
    Value<int>? nextRetryUtcMs,
    Value<int>? rowid,
  }) {
    return SyncOutboxCompanion(
      id: id ?? this.id,
      entityType: entityType ?? this.entityType,
      entityId: entityId ?? this.entityId,
      operation: operation ?? this.operation,
      payloadJson: payloadJson ?? this.payloadJson,
      createdAtUtcMs: createdAtUtcMs ?? this.createdAtUtcMs,
      retryCount: retryCount ?? this.retryCount,
      nextRetryUtcMs: nextRetryUtcMs ?? this.nextRetryUtcMs,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (entityType.present) {
      map['entity_type'] = Variable<String>(entityType.value);
    }
    if (entityId.present) {
      map['entity_id'] = Variable<String>(entityId.value);
    }
    if (operation.present) {
      map['operation'] = Variable<String>(operation.value);
    }
    if (payloadJson.present) {
      map['payload_json'] = Variable<String>(payloadJson.value);
    }
    if (createdAtUtcMs.present) {
      map['created_at_utc_ms'] = Variable<int>(createdAtUtcMs.value);
    }
    if (retryCount.present) {
      map['retry_count'] = Variable<int>(retryCount.value);
    }
    if (nextRetryUtcMs.present) {
      map['next_retry_utc_ms'] = Variable<int>(nextRetryUtcMs.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SyncOutboxCompanion(')
          ..write('id: $id, ')
          ..write('entityType: $entityType, ')
          ..write('entityId: $entityId, ')
          ..write('operation: $operation, ')
          ..write('payloadJson: $payloadJson, ')
          ..write('createdAtUtcMs: $createdAtUtcMs, ')
          ..write('retryCount: $retryCount, ')
          ..write('nextRetryUtcMs: $nextRetryUtcMs, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $UserProfilesTable userProfiles = $UserProfilesTable(this);
  late final $TripsTable trips = $TripsTable(this);
  late final $FlightLegsTable flightLegs = $FlightLegsTable(this);
  late final $CircadianPlansTable circadianPlans = $CircadianPlansTable(this);
  late final $ActionBlocksTable actionBlocks = $ActionBlocksTable(this);
  late final $CircadianStateCheckpointsTable circadianStateCheckpoints =
      $CircadianStateCheckpointsTable(this);
  late final $PostTripSurveysTable postTripSurveys = $PostTripSurveysTable(this);
  late final $ScheduledNotificationsTable scheduledNotifications = $ScheduledNotificationsTable(
    this,
  );
  late final $ClockAnchorsTable clockAnchors = $ClockAnchorsTable(this);
  late final $SyncOutboxTable syncOutbox = $SyncOutboxTable(this);
  late final Index idxLegsTripOrder = Index(
    'idx_legs_trip_order',
    'CREATE INDEX idx_legs_trip_order ON flight_legs (trip_id, leg_order)',
  );
  late final Index idxPlansTripCurrent = Index(
    'idx_plans_trip_current',
    'CREATE INDEX idx_plans_trip_current ON circadian_plans (trip_id, is_current)',
  );
  late final Index idxBlocksPlanTime = Index(
    'idx_blocks_plan_time',
    'CREATE INDEX idx_blocks_plan_time ON action_blocks (plan_id, start_utc_ms, end_utc_ms)',
  );
  late final Index idxNotifTrigger = Index(
    'idx_notif_trigger',
    'CREATE INDEX idx_notif_trigger ON scheduled_notifications (status, trigger_utc_ms)',
  );
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    userProfiles,
    trips,
    flightLegs,
    circadianPlans,
    actionBlocks,
    circadianStateCheckpoints,
    postTripSurveys,
    scheduledNotifications,
    clockAnchors,
    syncOutbox,
    idxLegsTripOrder,
    idxPlansTripCurrent,
    idxBlocksPlanTime,
    idxNotifTrigger,
  ];
  @override
  StreamQueryUpdateRules get streamUpdateRules => const StreamQueryUpdateRules([
    WritePropagation(
      on: TableUpdateQuery.onTableName('trips', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('flight_legs', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('trips', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('circadian_plans', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('circadian_plans', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('action_blocks', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('circadian_plans', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('circadian_state_checkpoints', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('circadian_plans', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('post_trip_surveys', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('circadian_plans', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('scheduled_notifications', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('action_blocks', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('scheduled_notifications', kind: UpdateKind.delete)],
    ),
  ]);
}

typedef $$UserProfilesTableCreateCompanionBuilder = UserProfilesCompanion Function({
  required String id,
  required int sleepStartMin,
  required int sleepEndMin,
  required String chronotype,
  required int ageYears,
  required String sex,
  Value<String> caffeineMetabolism,
  Value<int?> workSleepStartMin,
  Value<int?> workSleepEndMin,
  Value<int?> freeSleepStartMin,
  Value<int?> freeSleepEndMin,
  Value<int?> meqScore,
  Value<double> bodyWeightKg,
  Value<double> habitualCaffeineMg,
  Value<int> bipolarHistory,
  Value<int> retinalDisease,
  Value<int> photosensitizingMeds,
  Value<String> melatoninContraindicationsJson,
  Value<int> lightPerception,
  Value<int> caffeineSensitive,
  Value<int> pregnantOrNursing,
  Value<int> defaultUseMelatonin,
  Value<int?> melatoninConsentUtc,
  Value<int> defaultUseCaffeine,
  Value<int> defaultUsePreTravel,
  Value<int> defaultUseNaps,
  Value<String> displayTzMode,
  Value<int> revision,
  required int updatedAtUtcMs,
  Value<int> rowid,
});
typedef $$UserProfilesTableUpdateCompanionBuilder = UserProfilesCompanion Function({
  Value<String> id,
  Value<int> sleepStartMin,
  Value<int> sleepEndMin,
  Value<String> chronotype,
  Value<int> ageYears,
  Value<String> sex,
  Value<String> caffeineMetabolism,
  Value<int?> workSleepStartMin,
  Value<int?> workSleepEndMin,
  Value<int?> freeSleepStartMin,
  Value<int?> freeSleepEndMin,
  Value<int?> meqScore,
  Value<double> bodyWeightKg,
  Value<double> habitualCaffeineMg,
  Value<int> bipolarHistory,
  Value<int> retinalDisease,
  Value<int> photosensitizingMeds,
  Value<String> melatoninContraindicationsJson,
  Value<int> lightPerception,
  Value<int> caffeineSensitive,
  Value<int> pregnantOrNursing,
  Value<int> defaultUseMelatonin,
  Value<int?> melatoninConsentUtc,
  Value<int> defaultUseCaffeine,
  Value<int> defaultUsePreTravel,
  Value<int> defaultUseNaps,
  Value<String> displayTzMode,
  Value<int> revision,
  Value<int> updatedAtUtcMs,
  Value<int> rowid,
});

final class $$UserProfilesTableReferences
    extends BaseReferences<_$AppDatabase, $UserProfilesTable, UserProfile> {
  $$UserProfilesTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$TripsTable, List<Trip>> _tripsRefsTable(_$AppDatabase db) =>
      MultiTypedResultKey.fromTable(db.trips, aliasName: 'user_profiles__id__trips__profile_id');

  $$TripsTableProcessedTableManager get tripsRefs {
    final manager = $$TripsTableTableManager(
      $_db,
      $_db.trips,
    ).filter((f) => f.profileId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_tripsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }
}

class $$UserProfilesTableFilterComposer extends Composer<_$AppDatabase, $UserProfilesTable> {
  $$UserProfilesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get sleepStartMin =>
      $composableBuilder(column: $table.sleepStartMin, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get sleepEndMin =>
      $composableBuilder(column: $table.sleepEndMin, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get chronotype =>
      $composableBuilder(column: $table.chronotype, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get ageYears =>
      $composableBuilder(column: $table.ageYears, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get sex =>
      $composableBuilder(column: $table.sex, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get caffeineMetabolism => $composableBuilder(
    column: $table.caffeineMetabolism,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get workSleepStartMin => $composableBuilder(
    column: $table.workSleepStartMin,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get workSleepEndMin => $composableBuilder(
    column: $table.workSleepEndMin,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get freeSleepStartMin => $composableBuilder(
    column: $table.freeSleepStartMin,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get freeSleepEndMin => $composableBuilder(
    column: $table.freeSleepEndMin,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get meqScore =>
      $composableBuilder(column: $table.meqScore, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get bodyWeightKg =>
      $composableBuilder(column: $table.bodyWeightKg, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get habitualCaffeineMg => $composableBuilder(
    column: $table.habitualCaffeineMg,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get bipolarHistory =>
      $composableBuilder(column: $table.bipolarHistory, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get retinalDisease =>
      $composableBuilder(column: $table.retinalDisease, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get photosensitizingMeds => $composableBuilder(
    column: $table.photosensitizingMeds,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get melatoninContraindicationsJson => $composableBuilder(
    column: $table.melatoninContraindicationsJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get lightPerception => $composableBuilder(
    column: $table.lightPerception,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get caffeineSensitive => $composableBuilder(
    column: $table.caffeineSensitive,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get pregnantOrNursing => $composableBuilder(
    column: $table.pregnantOrNursing,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get defaultUseMelatonin => $composableBuilder(
    column: $table.defaultUseMelatonin,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get melatoninConsentUtc => $composableBuilder(
    column: $table.melatoninConsentUtc,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get defaultUseCaffeine => $composableBuilder(
    column: $table.defaultUseCaffeine,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get defaultUsePreTravel => $composableBuilder(
    column: $table.defaultUsePreTravel,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get defaultUseNaps =>
      $composableBuilder(column: $table.defaultUseNaps, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get displayTzMode =>
      $composableBuilder(column: $table.displayTzMode, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get revision =>
      $composableBuilder(column: $table.revision, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get updatedAtUtcMs =>
      $composableBuilder(column: $table.updatedAtUtcMs, builder: (column) => ColumnFilters(column));

  Expression<bool> tripsRefs(Expression<bool> Function($$TripsTableFilterComposer f) f) {
    final $$TripsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.trips,
      getReferencedColumn: (t) => t.profileId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$TripsTableFilterComposer(
            $db: $db,
            $table: $db.trips,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$UserProfilesTableOrderingComposer extends Composer<_$AppDatabase, $UserProfilesTable> {
  $$UserProfilesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get sleepStartMin => $composableBuilder(
    column: $table.sleepStartMin,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get sleepEndMin =>
      $composableBuilder(column: $table.sleepEndMin, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get chronotype =>
      $composableBuilder(column: $table.chronotype, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get ageYears =>
      $composableBuilder(column: $table.ageYears, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get sex =>
      $composableBuilder(column: $table.sex, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get caffeineMetabolism => $composableBuilder(
    column: $table.caffeineMetabolism,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get workSleepStartMin => $composableBuilder(
    column: $table.workSleepStartMin,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get workSleepEndMin => $composableBuilder(
    column: $table.workSleepEndMin,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get freeSleepStartMin => $composableBuilder(
    column: $table.freeSleepStartMin,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get freeSleepEndMin => $composableBuilder(
    column: $table.freeSleepEndMin,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get meqScore =>
      $composableBuilder(column: $table.meqScore, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get bodyWeightKg =>
      $composableBuilder(column: $table.bodyWeightKg, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get habitualCaffeineMg => $composableBuilder(
    column: $table.habitualCaffeineMg,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get bipolarHistory => $composableBuilder(
    column: $table.bipolarHistory,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get retinalDisease => $composableBuilder(
    column: $table.retinalDisease,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get photosensitizingMeds => $composableBuilder(
    column: $table.photosensitizingMeds,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get melatoninContraindicationsJson => $composableBuilder(
    column: $table.melatoninContraindicationsJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get lightPerception => $composableBuilder(
    column: $table.lightPerception,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get caffeineSensitive => $composableBuilder(
    column: $table.caffeineSensitive,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get pregnantOrNursing => $composableBuilder(
    column: $table.pregnantOrNursing,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get defaultUseMelatonin => $composableBuilder(
    column: $table.defaultUseMelatonin,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get melatoninConsentUtc => $composableBuilder(
    column: $table.melatoninConsentUtc,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get defaultUseCaffeine => $composableBuilder(
    column: $table.defaultUseCaffeine,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get defaultUsePreTravel => $composableBuilder(
    column: $table.defaultUsePreTravel,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get defaultUseNaps => $composableBuilder(
    column: $table.defaultUseNaps,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get displayTzMode => $composableBuilder(
    column: $table.displayTzMode,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get revision =>
      $composableBuilder(column: $table.revision, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get updatedAtUtcMs => $composableBuilder(
    column: $table.updatedAtUtcMs,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$UserProfilesTableAnnotationComposer extends Composer<_$AppDatabase, $UserProfilesTable> {
  $$UserProfilesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get sleepStartMin =>
      $composableBuilder(column: $table.sleepStartMin, builder: (column) => column);

  GeneratedColumn<int> get sleepEndMin =>
      $composableBuilder(column: $table.sleepEndMin, builder: (column) => column);

  GeneratedColumn<String> get chronotype =>
      $composableBuilder(column: $table.chronotype, builder: (column) => column);

  GeneratedColumn<int> get ageYears =>
      $composableBuilder(column: $table.ageYears, builder: (column) => column);

  GeneratedColumn<String> get sex =>
      $composableBuilder(column: $table.sex, builder: (column) => column);

  GeneratedColumn<String> get caffeineMetabolism =>
      $composableBuilder(column: $table.caffeineMetabolism, builder: (column) => column);

  GeneratedColumn<int> get workSleepStartMin =>
      $composableBuilder(column: $table.workSleepStartMin, builder: (column) => column);

  GeneratedColumn<int> get workSleepEndMin =>
      $composableBuilder(column: $table.workSleepEndMin, builder: (column) => column);

  GeneratedColumn<int> get freeSleepStartMin =>
      $composableBuilder(column: $table.freeSleepStartMin, builder: (column) => column);

  GeneratedColumn<int> get freeSleepEndMin =>
      $composableBuilder(column: $table.freeSleepEndMin, builder: (column) => column);

  GeneratedColumn<int> get meqScore =>
      $composableBuilder(column: $table.meqScore, builder: (column) => column);

  GeneratedColumn<double> get bodyWeightKg =>
      $composableBuilder(column: $table.bodyWeightKg, builder: (column) => column);

  GeneratedColumn<double> get habitualCaffeineMg =>
      $composableBuilder(column: $table.habitualCaffeineMg, builder: (column) => column);

  GeneratedColumn<int> get bipolarHistory =>
      $composableBuilder(column: $table.bipolarHistory, builder: (column) => column);

  GeneratedColumn<int> get retinalDisease =>
      $composableBuilder(column: $table.retinalDisease, builder: (column) => column);

  GeneratedColumn<int> get photosensitizingMeds =>
      $composableBuilder(column: $table.photosensitizingMeds, builder: (column) => column);

  GeneratedColumn<String> get melatoninContraindicationsJson => $composableBuilder(
    column: $table.melatoninContraindicationsJson,
    builder: (column) => column,
  );

  GeneratedColumn<int> get lightPerception =>
      $composableBuilder(column: $table.lightPerception, builder: (column) => column);

  GeneratedColumn<int> get caffeineSensitive =>
      $composableBuilder(column: $table.caffeineSensitive, builder: (column) => column);

  GeneratedColumn<int> get pregnantOrNursing =>
      $composableBuilder(column: $table.pregnantOrNursing, builder: (column) => column);

  GeneratedColumn<int> get defaultUseMelatonin =>
      $composableBuilder(column: $table.defaultUseMelatonin, builder: (column) => column);

  GeneratedColumn<int> get melatoninConsentUtc =>
      $composableBuilder(column: $table.melatoninConsentUtc, builder: (column) => column);

  GeneratedColumn<int> get defaultUseCaffeine =>
      $composableBuilder(column: $table.defaultUseCaffeine, builder: (column) => column);

  GeneratedColumn<int> get defaultUsePreTravel =>
      $composableBuilder(column: $table.defaultUsePreTravel, builder: (column) => column);

  GeneratedColumn<int> get defaultUseNaps =>
      $composableBuilder(column: $table.defaultUseNaps, builder: (column) => column);

  GeneratedColumn<String> get displayTzMode =>
      $composableBuilder(column: $table.displayTzMode, builder: (column) => column);

  GeneratedColumn<int> get revision =>
      $composableBuilder(column: $table.revision, builder: (column) => column);

  GeneratedColumn<int> get updatedAtUtcMs =>
      $composableBuilder(column: $table.updatedAtUtcMs, builder: (column) => column);

  Expression<T> tripsRefs<T extends Object>(
    Expression<T> Function($$TripsTableAnnotationComposer a) f,
  ) {
    final $$TripsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.trips,
      getReferencedColumn: (t) => t.profileId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$TripsTableAnnotationComposer(
            $db: $db,
            $table: $db.trips,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$UserProfilesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $UserProfilesTable,
          UserProfile,
          $$UserProfilesTableFilterComposer,
          $$UserProfilesTableOrderingComposer,
          $$UserProfilesTableAnnotationComposer,
          $$UserProfilesTableCreateCompanionBuilder,
          $$UserProfilesTableUpdateCompanionBuilder,
          (UserProfile, $$UserProfilesTableReferences),
          UserProfile,
          PrefetchHooks Function({bool tripsRefs})
        > {
  $$UserProfilesTableTableManager(_$AppDatabase db, $UserProfilesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$UserProfilesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$UserProfilesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$UserProfilesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<int> sleepStartMin = const Value.absent(),
                Value<int> sleepEndMin = const Value.absent(),
                Value<String> chronotype = const Value.absent(),
                Value<int> ageYears = const Value.absent(),
                Value<String> sex = const Value.absent(),
                Value<String> caffeineMetabolism = const Value.absent(),
                Value<int?> workSleepStartMin = const Value.absent(),
                Value<int?> workSleepEndMin = const Value.absent(),
                Value<int?> freeSleepStartMin = const Value.absent(),
                Value<int?> freeSleepEndMin = const Value.absent(),
                Value<int?> meqScore = const Value.absent(),
                Value<double> bodyWeightKg = const Value.absent(),
                Value<double> habitualCaffeineMg = const Value.absent(),
                Value<int> bipolarHistory = const Value.absent(),
                Value<int> retinalDisease = const Value.absent(),
                Value<int> photosensitizingMeds = const Value.absent(),
                Value<String> melatoninContraindicationsJson = const Value.absent(),
                Value<int> lightPerception = const Value.absent(),
                Value<int> caffeineSensitive = const Value.absent(),
                Value<int> pregnantOrNursing = const Value.absent(),
                Value<int> defaultUseMelatonin = const Value.absent(),
                Value<int?> melatoninConsentUtc = const Value.absent(),
                Value<int> defaultUseCaffeine = const Value.absent(),
                Value<int> defaultUsePreTravel = const Value.absent(),
                Value<int> defaultUseNaps = const Value.absent(),
                Value<String> displayTzMode = const Value.absent(),
                Value<int> revision = const Value.absent(),
                Value<int> updatedAtUtcMs = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => UserProfilesCompanion(
                id: id,
                sleepStartMin: sleepStartMin,
                sleepEndMin: sleepEndMin,
                chronotype: chronotype,
                ageYears: ageYears,
                sex: sex,
                caffeineMetabolism: caffeineMetabolism,
                workSleepStartMin: workSleepStartMin,
                workSleepEndMin: workSleepEndMin,
                freeSleepStartMin: freeSleepStartMin,
                freeSleepEndMin: freeSleepEndMin,
                meqScore: meqScore,
                bodyWeightKg: bodyWeightKg,
                habitualCaffeineMg: habitualCaffeineMg,
                bipolarHistory: bipolarHistory,
                retinalDisease: retinalDisease,
                photosensitizingMeds: photosensitizingMeds,
                melatoninContraindicationsJson: melatoninContraindicationsJson,
                lightPerception: lightPerception,
                caffeineSensitive: caffeineSensitive,
                pregnantOrNursing: pregnantOrNursing,
                defaultUseMelatonin: defaultUseMelatonin,
                melatoninConsentUtc: melatoninConsentUtc,
                defaultUseCaffeine: defaultUseCaffeine,
                defaultUsePreTravel: defaultUsePreTravel,
                defaultUseNaps: defaultUseNaps,
                displayTzMode: displayTzMode,
                revision: revision,
                updatedAtUtcMs: updatedAtUtcMs,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required int sleepStartMin,
                required int sleepEndMin,
                required String chronotype,
                required int ageYears,
                required String sex,
                Value<String> caffeineMetabolism = const Value.absent(),
                Value<int?> workSleepStartMin = const Value.absent(),
                Value<int?> workSleepEndMin = const Value.absent(),
                Value<int?> freeSleepStartMin = const Value.absent(),
                Value<int?> freeSleepEndMin = const Value.absent(),
                Value<int?> meqScore = const Value.absent(),
                Value<double> bodyWeightKg = const Value.absent(),
                Value<double> habitualCaffeineMg = const Value.absent(),
                Value<int> bipolarHistory = const Value.absent(),
                Value<int> retinalDisease = const Value.absent(),
                Value<int> photosensitizingMeds = const Value.absent(),
                Value<String> melatoninContraindicationsJson = const Value.absent(),
                Value<int> lightPerception = const Value.absent(),
                Value<int> caffeineSensitive = const Value.absent(),
                Value<int> pregnantOrNursing = const Value.absent(),
                Value<int> defaultUseMelatonin = const Value.absent(),
                Value<int?> melatoninConsentUtc = const Value.absent(),
                Value<int> defaultUseCaffeine = const Value.absent(),
                Value<int> defaultUsePreTravel = const Value.absent(),
                Value<int> defaultUseNaps = const Value.absent(),
                Value<String> displayTzMode = const Value.absent(),
                Value<int> revision = const Value.absent(),
                required int updatedAtUtcMs,
                Value<int> rowid = const Value.absent(),
              }) => UserProfilesCompanion.insert(
                id: id,
                sleepStartMin: sleepStartMin,
                sleepEndMin: sleepEndMin,
                chronotype: chronotype,
                ageYears: ageYears,
                sex: sex,
                caffeineMetabolism: caffeineMetabolism,
                workSleepStartMin: workSleepStartMin,
                workSleepEndMin: workSleepEndMin,
                freeSleepStartMin: freeSleepStartMin,
                freeSleepEndMin: freeSleepEndMin,
                meqScore: meqScore,
                bodyWeightKg: bodyWeightKg,
                habitualCaffeineMg: habitualCaffeineMg,
                bipolarHistory: bipolarHistory,
                retinalDisease: retinalDisease,
                photosensitizingMeds: photosensitizingMeds,
                melatoninContraindicationsJson: melatoninContraindicationsJson,
                lightPerception: lightPerception,
                caffeineSensitive: caffeineSensitive,
                pregnantOrNursing: pregnantOrNursing,
                defaultUseMelatonin: defaultUseMelatonin,
                melatoninConsentUtc: melatoninConsentUtc,
                defaultUseCaffeine: defaultUseCaffeine,
                defaultUsePreTravel: defaultUsePreTravel,
                defaultUseNaps: defaultUseNaps,
                displayTzMode: displayTzMode,
                revision: revision,
                updatedAtUtcMs: updatedAtUtcMs,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$UserProfilesTable, UserProfile>(table),
                  $$UserProfilesTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({tripsRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [if (tripsRefs) db.trips],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (tripsRefs)
                    await $_getPrefetchedDataByColumns<
                      UserProfile,
                      $UserProfilesTable,
                      Trip,
                      $TripsTable
                    >(
                      currentTable: table,
                      referencedTable: $$UserProfilesTableReferences._tripsRefsTable(db),
                      managerFromTypedResult: (p0) =>
                          $$UserProfilesTableReferences(db, table, p0).tripsRefs,
                      currentColumn: 'id',
                      referencedColumn: 'profile_id',
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$UserProfilesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $UserProfilesTable,
      UserProfile,
      $$UserProfilesTableFilterComposer,
      $$UserProfilesTableOrderingComposer,
      $$UserProfilesTableAnnotationComposer,
      $$UserProfilesTableCreateCompanionBuilder,
      $$UserProfilesTableUpdateCompanionBuilder,
      (UserProfile, $$UserProfilesTableReferences),
      UserProfile,
      PrefetchHooks Function({bool tripsRefs})
    >;
typedef $$TripsTableCreateCompanionBuilder = TripsCompanion Function({
  required String id,
  required String profileId,
  required String title,
  required String status,
  required String homeIanaTz,
  Value<int> revision,
  required int createdAtUtcMs,
  required int updatedAtUtcMs,
  Value<int?> deletedAtUtcMs,
  Value<int> rowid,
});
typedef $$TripsTableUpdateCompanionBuilder = TripsCompanion Function({
  Value<String> id,
  Value<String> profileId,
  Value<String> title,
  Value<String> status,
  Value<String> homeIanaTz,
  Value<int> revision,
  Value<int> createdAtUtcMs,
  Value<int> updatedAtUtcMs,
  Value<int?> deletedAtUtcMs,
  Value<int> rowid,
});

final class $$TripsTableReferences extends BaseReferences<_$AppDatabase, $TripsTable, Trip> {
  $$TripsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $UserProfilesTable _profileIdTable(_$AppDatabase db) =>
      db.userProfiles.createAlias('trips__profile_id__user_profiles__id');

  $$UserProfilesTableProcessedTableManager get profileId {
    final $_column = $_itemColumn<String>('profile_id')!;

    final manager = $$UserProfilesTableTableManager(
      $_db,
      $_db.userProfiles,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_profileIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }

  static MultiTypedResultKey<$FlightLegsTable, List<FlightLeg>> _flightLegsRefsTable(
    _$AppDatabase db,
  ) => MultiTypedResultKey.fromTable(db.flightLegs, aliasName: 'trips__id__flight_legs__trip_id');

  $$FlightLegsTableProcessedTableManager get flightLegsRefs {
    final manager = $$FlightLegsTableTableManager(
      $_db,
      $_db.flightLegs,
    ).filter((f) => f.tripId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_flightLegsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }

  static MultiTypedResultKey<$CircadianPlansTable, List<CircadianPlan>> _circadianPlansRefsTable(
    _$AppDatabase db,
  ) => MultiTypedResultKey.fromTable(
    db.circadianPlans,
    aliasName: 'trips__id__circadian_plans__trip_id',
  );

  $$CircadianPlansTableProcessedTableManager get circadianPlansRefs {
    final manager = $$CircadianPlansTableTableManager(
      $_db,
      $_db.circadianPlans,
    ).filter((f) => f.tripId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_circadianPlansRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }
}

class $$TripsTableFilterComposer extends Composer<_$AppDatabase, $TripsTable> {
  $$TripsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get homeIanaTz =>
      $composableBuilder(column: $table.homeIanaTz, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get revision =>
      $composableBuilder(column: $table.revision, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get createdAtUtcMs =>
      $composableBuilder(column: $table.createdAtUtcMs, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get updatedAtUtcMs =>
      $composableBuilder(column: $table.updatedAtUtcMs, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get deletedAtUtcMs =>
      $composableBuilder(column: $table.deletedAtUtcMs, builder: (column) => ColumnFilters(column));

  $$UserProfilesTableFilterComposer get profileId {
    final $$UserProfilesTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.profileId,
      referencedTable: $db.userProfiles,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$UserProfilesTableFilterComposer(
            $db: $db,
            $table: $db.userProfiles,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<bool> flightLegsRefs(Expression<bool> Function($$FlightLegsTableFilterComposer f) f) {
    final $$FlightLegsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.flightLegs,
      getReferencedColumn: (t) => t.tripId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$FlightLegsTableFilterComposer(
            $db: $db,
            $table: $db.flightLegs,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> circadianPlansRefs(
    Expression<bool> Function($$CircadianPlansTableFilterComposer f) f,
  ) {
    final $$CircadianPlansTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.circadianPlans,
      getReferencedColumn: (t) => t.tripId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$CircadianPlansTableFilterComposer(
            $db: $db,
            $table: $db.circadianPlans,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$TripsTableOrderingComposer extends Composer<_$AppDatabase, $TripsTable> {
  $$TripsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get homeIanaTz =>
      $composableBuilder(column: $table.homeIanaTz, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get revision =>
      $composableBuilder(column: $table.revision, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get createdAtUtcMs => $composableBuilder(
    column: $table.createdAtUtcMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAtUtcMs => $composableBuilder(
    column: $table.updatedAtUtcMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get deletedAtUtcMs => $composableBuilder(
    column: $table.deletedAtUtcMs,
    builder: (column) => ColumnOrderings(column),
  );

  $$UserProfilesTableOrderingComposer get profileId {
    final $$UserProfilesTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.profileId,
      referencedTable: $db.userProfiles,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$UserProfilesTableOrderingComposer(
            $db: $db,
            $table: $db.userProfiles,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$TripsTableAnnotationComposer extends Composer<_$AppDatabase, $TripsTable> {
  $$TripsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<String> get homeIanaTz =>
      $composableBuilder(column: $table.homeIanaTz, builder: (column) => column);

  GeneratedColumn<int> get revision =>
      $composableBuilder(column: $table.revision, builder: (column) => column);

  GeneratedColumn<int> get createdAtUtcMs =>
      $composableBuilder(column: $table.createdAtUtcMs, builder: (column) => column);

  GeneratedColumn<int> get updatedAtUtcMs =>
      $composableBuilder(column: $table.updatedAtUtcMs, builder: (column) => column);

  GeneratedColumn<int> get deletedAtUtcMs =>
      $composableBuilder(column: $table.deletedAtUtcMs, builder: (column) => column);

  $$UserProfilesTableAnnotationComposer get profileId {
    final $$UserProfilesTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.profileId,
      referencedTable: $db.userProfiles,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$UserProfilesTableAnnotationComposer(
            $db: $db,
            $table: $db.userProfiles,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<T> flightLegsRefs<T extends Object>(
    Expression<T> Function($$FlightLegsTableAnnotationComposer a) f,
  ) {
    final $$FlightLegsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.flightLegs,
      getReferencedColumn: (t) => t.tripId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$FlightLegsTableAnnotationComposer(
            $db: $db,
            $table: $db.flightLegs,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> circadianPlansRefs<T extends Object>(
    Expression<T> Function($$CircadianPlansTableAnnotationComposer a) f,
  ) {
    final $$CircadianPlansTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.circadianPlans,
      getReferencedColumn: (t) => t.tripId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$CircadianPlansTableAnnotationComposer(
            $db: $db,
            $table: $db.circadianPlans,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$TripsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $TripsTable,
          Trip,
          $$TripsTableFilterComposer,
          $$TripsTableOrderingComposer,
          $$TripsTableAnnotationComposer,
          $$TripsTableCreateCompanionBuilder,
          $$TripsTableUpdateCompanionBuilder,
          (Trip, $$TripsTableReferences),
          Trip,
          PrefetchHooks Function({bool profileId, bool flightLegsRefs, bool circadianPlansRefs})
        > {
  $$TripsTableTableManager(_$AppDatabase db, $TripsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$TripsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$TripsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$TripsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> profileId = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<String> homeIanaTz = const Value.absent(),
                Value<int> revision = const Value.absent(),
                Value<int> createdAtUtcMs = const Value.absent(),
                Value<int> updatedAtUtcMs = const Value.absent(),
                Value<int?> deletedAtUtcMs = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => TripsCompanion(
                id: id,
                profileId: profileId,
                title: title,
                status: status,
                homeIanaTz: homeIanaTz,
                revision: revision,
                createdAtUtcMs: createdAtUtcMs,
                updatedAtUtcMs: updatedAtUtcMs,
                deletedAtUtcMs: deletedAtUtcMs,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String profileId,
                required String title,
                required String status,
                required String homeIanaTz,
                Value<int> revision = const Value.absent(),
                required int createdAtUtcMs,
                required int updatedAtUtcMs,
                Value<int?> deletedAtUtcMs = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => TripsCompanion.insert(
                id: id,
                profileId: profileId,
                title: title,
                status: status,
                homeIanaTz: homeIanaTz,
                revision: revision,
                createdAtUtcMs: createdAtUtcMs,
                updatedAtUtcMs: updatedAtUtcMs,
                deletedAtUtcMs: deletedAtUtcMs,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) =>
                    (e.readTable<$TripsTable, Trip>(table), $$TripsTableReferences(db, table, e)),
              )
              .toList(),
          prefetchHooksCallback:
              ({profileId = false, flightLegsRefs = false, circadianPlansRefs = false}) {
                return PrefetchHooks(
                  db: db,
                  explicitlyWatchedTables: [
                    if (flightLegsRefs) db.flightLegs,
                    if (circadianPlansRefs) db.circadianPlans,
                  ],
                  addJoins:
                      <
                        T extends TableManagerState<
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic
                        >
                      >(state) {
                        if (profileId) {
                          state = state.withJoin(
                            currentTable: table,
                            currentColumn: table.profileId,
                            referencedTable: $$TripsTableReferences._profileIdTable(db),
                            referencedColumn: $$TripsTableReferences._profileIdTable(db).id,
                          ) as T;
                        }

                        return state;
                      },
                  getPrefetchedDataCallback: (items) async {
                    return [
                      if (flightLegsRefs)
                        await $_getPrefetchedDataByColumns<
                          Trip,
                          $TripsTable,
                          FlightLeg,
                          $FlightLegsTable
                        >(
                          currentTable: table,
                          referencedTable: $$TripsTableReferences._flightLegsRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$TripsTableReferences(db, table, p0).flightLegsRefs,
                          currentColumn: 'id',
                          referencedColumn: 'trip_id',
                          typedResults: items,
                        ),
                      if (circadianPlansRefs)
                        await $_getPrefetchedDataByColumns<
                          Trip,
                          $TripsTable,
                          CircadianPlan,
                          $CircadianPlansTable
                        >(
                          currentTable: table,
                          referencedTable: $$TripsTableReferences._circadianPlansRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$TripsTableReferences(db, table, p0).circadianPlansRefs,
                          currentColumn: 'id',
                          referencedColumn: 'trip_id',
                          typedResults: items,
                        ),
                    ];
                  },
                );
              },
        ),
      );
}

typedef $$TripsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $TripsTable,
      Trip,
      $$TripsTableFilterComposer,
      $$TripsTableOrderingComposer,
      $$TripsTableAnnotationComposer,
      $$TripsTableCreateCompanionBuilder,
      $$TripsTableUpdateCompanionBuilder,
      (Trip, $$TripsTableReferences),
      Trip,
      PrefetchHooks Function({bool profileId, bool flightLegsRefs, bool circadianPlansRefs})
    >;
typedef $$FlightLegsTableCreateCompanionBuilder = FlightLegsCompanion Function({
  required String id,
  required String tripId,
  required int legOrder,
  Value<String?> carrierIata,
  Value<String?> flightNumber,
  required String originIata,
  required String destIata,
  required String depLocalWall,
  required String arrLocalWall,
  required int depUtcMs,
  required int arrUtcMs,
  required int depTzOffsetMin,
  required int arrTzOffsetMin,
  required String tzdataVersion,
  Value<String> status,
  required int updatedAtUtcMs,
  Value<int> rowid,
});
typedef $$FlightLegsTableUpdateCompanionBuilder = FlightLegsCompanion Function({
  Value<String> id,
  Value<String> tripId,
  Value<int> legOrder,
  Value<String?> carrierIata,
  Value<String?> flightNumber,
  Value<String> originIata,
  Value<String> destIata,
  Value<String> depLocalWall,
  Value<String> arrLocalWall,
  Value<int> depUtcMs,
  Value<int> arrUtcMs,
  Value<int> depTzOffsetMin,
  Value<int> arrTzOffsetMin,
  Value<String> tzdataVersion,
  Value<String> status,
  Value<int> updatedAtUtcMs,
  Value<int> rowid,
});

final class $$FlightLegsTableReferences
    extends BaseReferences<_$AppDatabase, $FlightLegsTable, FlightLeg> {
  $$FlightLegsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $TripsTable _tripIdTable(_$AppDatabase db) =>
      db.trips.createAlias('flight_legs__trip_id__trips__id');

  $$TripsTableProcessedTableManager get tripId {
    final $_column = $_itemColumn<String>('trip_id')!;

    final manager = $$TripsTableTableManager(
      $_db,
      $_db.trips,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_tripIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$FlightLegsTableFilterComposer extends Composer<_$AppDatabase, $FlightLegsTable> {
  $$FlightLegsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get legOrder =>
      $composableBuilder(column: $table.legOrder, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get carrierIata =>
      $composableBuilder(column: $table.carrierIata, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get flightNumber =>
      $composableBuilder(column: $table.flightNumber, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get originIata =>
      $composableBuilder(column: $table.originIata, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get destIata =>
      $composableBuilder(column: $table.destIata, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get depLocalWall =>
      $composableBuilder(column: $table.depLocalWall, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get arrLocalWall =>
      $composableBuilder(column: $table.arrLocalWall, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get depUtcMs =>
      $composableBuilder(column: $table.depUtcMs, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get arrUtcMs =>
      $composableBuilder(column: $table.arrUtcMs, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get depTzOffsetMin =>
      $composableBuilder(column: $table.depTzOffsetMin, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get arrTzOffsetMin =>
      $composableBuilder(column: $table.arrTzOffsetMin, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get tzdataVersion =>
      $composableBuilder(column: $table.tzdataVersion, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get updatedAtUtcMs =>
      $composableBuilder(column: $table.updatedAtUtcMs, builder: (column) => ColumnFilters(column));

  $$TripsTableFilterComposer get tripId {
    final $$TripsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.tripId,
      referencedTable: $db.trips,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$TripsTableFilterComposer(
            $db: $db,
            $table: $db.trips,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$FlightLegsTableOrderingComposer extends Composer<_$AppDatabase, $FlightLegsTable> {
  $$FlightLegsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get legOrder =>
      $composableBuilder(column: $table.legOrder, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get carrierIata =>
      $composableBuilder(column: $table.carrierIata, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get flightNumber =>
      $composableBuilder(column: $table.flightNumber, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get originIata =>
      $composableBuilder(column: $table.originIata, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get destIata =>
      $composableBuilder(column: $table.destIata, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get depLocalWall =>
      $composableBuilder(column: $table.depLocalWall, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get arrLocalWall =>
      $composableBuilder(column: $table.arrLocalWall, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get depUtcMs =>
      $composableBuilder(column: $table.depUtcMs, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get arrUtcMs =>
      $composableBuilder(column: $table.arrUtcMs, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get depTzOffsetMin => $composableBuilder(
    column: $table.depTzOffsetMin,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get arrTzOffsetMin => $composableBuilder(
    column: $table.arrTzOffsetMin,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get tzdataVersion => $composableBuilder(
    column: $table.tzdataVersion,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get updatedAtUtcMs => $composableBuilder(
    column: $table.updatedAtUtcMs,
    builder: (column) => ColumnOrderings(column),
  );

  $$TripsTableOrderingComposer get tripId {
    final $$TripsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.tripId,
      referencedTable: $db.trips,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$TripsTableOrderingComposer(
            $db: $db,
            $table: $db.trips,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$FlightLegsTableAnnotationComposer extends Composer<_$AppDatabase, $FlightLegsTable> {
  $$FlightLegsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get legOrder =>
      $composableBuilder(column: $table.legOrder, builder: (column) => column);

  GeneratedColumn<String> get carrierIata =>
      $composableBuilder(column: $table.carrierIata, builder: (column) => column);

  GeneratedColumn<String> get flightNumber =>
      $composableBuilder(column: $table.flightNumber, builder: (column) => column);

  GeneratedColumn<String> get originIata =>
      $composableBuilder(column: $table.originIata, builder: (column) => column);

  GeneratedColumn<String> get destIata =>
      $composableBuilder(column: $table.destIata, builder: (column) => column);

  GeneratedColumn<String> get depLocalWall =>
      $composableBuilder(column: $table.depLocalWall, builder: (column) => column);

  GeneratedColumn<String> get arrLocalWall =>
      $composableBuilder(column: $table.arrLocalWall, builder: (column) => column);

  GeneratedColumn<int> get depUtcMs =>
      $composableBuilder(column: $table.depUtcMs, builder: (column) => column);

  GeneratedColumn<int> get arrUtcMs =>
      $composableBuilder(column: $table.arrUtcMs, builder: (column) => column);

  GeneratedColumn<int> get depTzOffsetMin =>
      $composableBuilder(column: $table.depTzOffsetMin, builder: (column) => column);

  GeneratedColumn<int> get arrTzOffsetMin =>
      $composableBuilder(column: $table.arrTzOffsetMin, builder: (column) => column);

  GeneratedColumn<String> get tzdataVersion =>
      $composableBuilder(column: $table.tzdataVersion, builder: (column) => column);

  GeneratedColumn<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<int> get updatedAtUtcMs =>
      $composableBuilder(column: $table.updatedAtUtcMs, builder: (column) => column);

  $$TripsTableAnnotationComposer get tripId {
    final $$TripsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.tripId,
      referencedTable: $db.trips,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$TripsTableAnnotationComposer(
            $db: $db,
            $table: $db.trips,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$FlightLegsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $FlightLegsTable,
          FlightLeg,
          $$FlightLegsTableFilterComposer,
          $$FlightLegsTableOrderingComposer,
          $$FlightLegsTableAnnotationComposer,
          $$FlightLegsTableCreateCompanionBuilder,
          $$FlightLegsTableUpdateCompanionBuilder,
          (FlightLeg, $$FlightLegsTableReferences),
          FlightLeg,
          PrefetchHooks Function({bool tripId})
        > {
  $$FlightLegsTableTableManager(_$AppDatabase db, $FlightLegsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$FlightLegsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$FlightLegsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$FlightLegsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> tripId = const Value.absent(),
                Value<int> legOrder = const Value.absent(),
                Value<String?> carrierIata = const Value.absent(),
                Value<String?> flightNumber = const Value.absent(),
                Value<String> originIata = const Value.absent(),
                Value<String> destIata = const Value.absent(),
                Value<String> depLocalWall = const Value.absent(),
                Value<String> arrLocalWall = const Value.absent(),
                Value<int> depUtcMs = const Value.absent(),
                Value<int> arrUtcMs = const Value.absent(),
                Value<int> depTzOffsetMin = const Value.absent(),
                Value<int> arrTzOffsetMin = const Value.absent(),
                Value<String> tzdataVersion = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<int> updatedAtUtcMs = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => FlightLegsCompanion(
                id: id,
                tripId: tripId,
                legOrder: legOrder,
                carrierIata: carrierIata,
                flightNumber: flightNumber,
                originIata: originIata,
                destIata: destIata,
                depLocalWall: depLocalWall,
                arrLocalWall: arrLocalWall,
                depUtcMs: depUtcMs,
                arrUtcMs: arrUtcMs,
                depTzOffsetMin: depTzOffsetMin,
                arrTzOffsetMin: arrTzOffsetMin,
                tzdataVersion: tzdataVersion,
                status: status,
                updatedAtUtcMs: updatedAtUtcMs,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String tripId,
                required int legOrder,
                Value<String?> carrierIata = const Value.absent(),
                Value<String?> flightNumber = const Value.absent(),
                required String originIata,
                required String destIata,
                required String depLocalWall,
                required String arrLocalWall,
                required int depUtcMs,
                required int arrUtcMs,
                required int depTzOffsetMin,
                required int arrTzOffsetMin,
                required String tzdataVersion,
                Value<String> status = const Value.absent(),
                required int updatedAtUtcMs,
                Value<int> rowid = const Value.absent(),
              }) => FlightLegsCompanion.insert(
                id: id,
                tripId: tripId,
                legOrder: legOrder,
                carrierIata: carrierIata,
                flightNumber: flightNumber,
                originIata: originIata,
                destIata: destIata,
                depLocalWall: depLocalWall,
                arrLocalWall: arrLocalWall,
                depUtcMs: depUtcMs,
                arrUtcMs: arrUtcMs,
                depTzOffsetMin: depTzOffsetMin,
                arrTzOffsetMin: arrTzOffsetMin,
                tzdataVersion: tzdataVersion,
                status: status,
                updatedAtUtcMs: updatedAtUtcMs,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$FlightLegsTable, FlightLeg>(table),
                  $$FlightLegsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({tripId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (tripId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.tripId,
                        referencedTable: $$FlightLegsTableReferences._tripIdTable(db),
                        referencedColumn: $$FlightLegsTableReferences._tripIdTable(db).id,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$FlightLegsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $FlightLegsTable,
      FlightLeg,
      $$FlightLegsTableFilterComposer,
      $$FlightLegsTableOrderingComposer,
      $$FlightLegsTableAnnotationComposer,
      $$FlightLegsTableCreateCompanionBuilder,
      $$FlightLegsTableUpdateCompanionBuilder,
      (FlightLeg, $$FlightLegsTableReferences),
      FlightLeg,
      PrefetchHooks Function({bool tripId})
    >;
typedef $$CircadianPlansTableCreateCompanionBuilder = CircadianPlansCompanion Function({
  required String id,
  required String tripId,
  required String segmentType,
  required String strategy,
  required String engineVersion,
  Value<int> settingsLocked,
  required String profileSnapshotJson,
  required int horizonStartUtcMs,
  required int horizonEndUtcMs,
  required int generatedAtUtcMs,
  Value<int> isCurrent,
  Value<int> rowid,
});
typedef $$CircadianPlansTableUpdateCompanionBuilder = CircadianPlansCompanion Function({
  Value<String> id,
  Value<String> tripId,
  Value<String> segmentType,
  Value<String> strategy,
  Value<String> engineVersion,
  Value<int> settingsLocked,
  Value<String> profileSnapshotJson,
  Value<int> horizonStartUtcMs,
  Value<int> horizonEndUtcMs,
  Value<int> generatedAtUtcMs,
  Value<int> isCurrent,
  Value<int> rowid,
});

final class $$CircadianPlansTableReferences
    extends BaseReferences<_$AppDatabase, $CircadianPlansTable, CircadianPlan> {
  $$CircadianPlansTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $TripsTable _tripIdTable(_$AppDatabase db) =>
      db.trips.createAlias('circadian_plans__trip_id__trips__id');

  $$TripsTableProcessedTableManager get tripId {
    final $_column = $_itemColumn<String>('trip_id')!;

    final manager = $$TripsTableTableManager(
      $_db,
      $_db.trips,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_tripIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }

  static MultiTypedResultKey<$ActionBlocksTable, List<ActionBlock>> _actionBlocksRefsTable(
    _$AppDatabase db,
  ) => MultiTypedResultKey.fromTable(
    db.actionBlocks,
    aliasName: 'circadian_plans__id__action_blocks__plan_id',
  );

  $$ActionBlocksTableProcessedTableManager get actionBlocksRefs {
    final manager = $$ActionBlocksTableTableManager(
      $_db,
      $_db.actionBlocks,
    ).filter((f) => f.planId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_actionBlocksRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }

  static MultiTypedResultKey<$CircadianStateCheckpointsTable, List<CircadianStateCheckpoint>>
  _circadianStateCheckpointsRefsTable(_$AppDatabase db) => MultiTypedResultKey.fromTable(
    db.circadianStateCheckpoints,
    aliasName: 'circadian_plans__id__circadian_state_checkpoints__plan_id',
  );

  $$CircadianStateCheckpointsTableProcessedTableManager get circadianStateCheckpointsRefs {
    final manager = $$CircadianStateCheckpointsTableTableManager(
      $_db,
      $_db.circadianStateCheckpoints,
    ).filter((f) => f.planId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_circadianStateCheckpointsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }

  static MultiTypedResultKey<$PostTripSurveysTable, List<PostTripSurvey>> _postTripSurveysRefsTable(
    _$AppDatabase db,
  ) => MultiTypedResultKey.fromTable(
    db.postTripSurveys,
    aliasName: 'circadian_plans__id__post_trip_surveys__plan_id',
  );

  $$PostTripSurveysTableProcessedTableManager get postTripSurveysRefs {
    final manager = $$PostTripSurveysTableTableManager(
      $_db,
      $_db.postTripSurveys,
    ).filter((f) => f.planId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_postTripSurveysRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }

  static MultiTypedResultKey<$ScheduledNotificationsTable, List<ScheduledNotification>>
  _scheduledNotificationsRefsTable(_$AppDatabase db) => MultiTypedResultKey.fromTable(
    db.scheduledNotifications,
    aliasName: 'circadian_plans__id__scheduled_notifications__plan_id',
  );

  $$ScheduledNotificationsTableProcessedTableManager get scheduledNotificationsRefs {
    final manager = $$ScheduledNotificationsTableTableManager(
      $_db,
      $_db.scheduledNotifications,
    ).filter((f) => f.planId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_scheduledNotificationsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }
}

class $$CircadianPlansTableFilterComposer extends Composer<_$AppDatabase, $CircadianPlansTable> {
  $$CircadianPlansTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get segmentType =>
      $composableBuilder(column: $table.segmentType, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get strategy =>
      $composableBuilder(column: $table.strategy, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get engineVersion =>
      $composableBuilder(column: $table.engineVersion, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get settingsLocked =>
      $composableBuilder(column: $table.settingsLocked, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get profileSnapshotJson => $composableBuilder(
    column: $table.profileSnapshotJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get horizonStartUtcMs => $composableBuilder(
    column: $table.horizonStartUtcMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get horizonEndUtcMs => $composableBuilder(
    column: $table.horizonEndUtcMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get generatedAtUtcMs => $composableBuilder(
    column: $table.generatedAtUtcMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get isCurrent =>
      $composableBuilder(column: $table.isCurrent, builder: (column) => ColumnFilters(column));

  $$TripsTableFilterComposer get tripId {
    final $$TripsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.tripId,
      referencedTable: $db.trips,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$TripsTableFilterComposer(
            $db: $db,
            $table: $db.trips,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<bool> actionBlocksRefs(
    Expression<bool> Function($$ActionBlocksTableFilterComposer f) f,
  ) {
    final $$ActionBlocksTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.actionBlocks,
      getReferencedColumn: (t) => t.planId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$ActionBlocksTableFilterComposer(
            $db: $db,
            $table: $db.actionBlocks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> circadianStateCheckpointsRefs(
    Expression<bool> Function($$CircadianStateCheckpointsTableFilterComposer f) f,
  ) {
    final $$CircadianStateCheckpointsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.circadianStateCheckpoints,
      getReferencedColumn: (t) => t.planId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$CircadianStateCheckpointsTableFilterComposer(
            $db: $db,
            $table: $db.circadianStateCheckpoints,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> postTripSurveysRefs(
    Expression<bool> Function($$PostTripSurveysTableFilterComposer f) f,
  ) {
    final $$PostTripSurveysTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.postTripSurveys,
      getReferencedColumn: (t) => t.planId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$PostTripSurveysTableFilterComposer(
            $db: $db,
            $table: $db.postTripSurveys,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> scheduledNotificationsRefs(
    Expression<bool> Function($$ScheduledNotificationsTableFilterComposer f) f,
  ) {
    final $$ScheduledNotificationsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.scheduledNotifications,
      getReferencedColumn: (t) => t.planId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$ScheduledNotificationsTableFilterComposer(
            $db: $db,
            $table: $db.scheduledNotifications,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$CircadianPlansTableOrderingComposer extends Composer<_$AppDatabase, $CircadianPlansTable> {
  $$CircadianPlansTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get segmentType =>
      $composableBuilder(column: $table.segmentType, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get strategy =>
      $composableBuilder(column: $table.strategy, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get engineVersion => $composableBuilder(
    column: $table.engineVersion,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get settingsLocked => $composableBuilder(
    column: $table.settingsLocked,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get profileSnapshotJson => $composableBuilder(
    column: $table.profileSnapshotJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get horizonStartUtcMs => $composableBuilder(
    column: $table.horizonStartUtcMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get horizonEndUtcMs => $composableBuilder(
    column: $table.horizonEndUtcMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get generatedAtUtcMs => $composableBuilder(
    column: $table.generatedAtUtcMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get isCurrent =>
      $composableBuilder(column: $table.isCurrent, builder: (column) => ColumnOrderings(column));

  $$TripsTableOrderingComposer get tripId {
    final $$TripsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.tripId,
      referencedTable: $db.trips,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$TripsTableOrderingComposer(
            $db: $db,
            $table: $db.trips,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$CircadianPlansTableAnnotationComposer
    extends Composer<_$AppDatabase, $CircadianPlansTable> {
  $$CircadianPlansTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get segmentType =>
      $composableBuilder(column: $table.segmentType, builder: (column) => column);

  GeneratedColumn<String> get strategy =>
      $composableBuilder(column: $table.strategy, builder: (column) => column);

  GeneratedColumn<String> get engineVersion =>
      $composableBuilder(column: $table.engineVersion, builder: (column) => column);

  GeneratedColumn<int> get settingsLocked =>
      $composableBuilder(column: $table.settingsLocked, builder: (column) => column);

  GeneratedColumn<String> get profileSnapshotJson =>
      $composableBuilder(column: $table.profileSnapshotJson, builder: (column) => column);

  GeneratedColumn<int> get horizonStartUtcMs =>
      $composableBuilder(column: $table.horizonStartUtcMs, builder: (column) => column);

  GeneratedColumn<int> get horizonEndUtcMs =>
      $composableBuilder(column: $table.horizonEndUtcMs, builder: (column) => column);

  GeneratedColumn<int> get generatedAtUtcMs =>
      $composableBuilder(column: $table.generatedAtUtcMs, builder: (column) => column);

  GeneratedColumn<int> get isCurrent =>
      $composableBuilder(column: $table.isCurrent, builder: (column) => column);

  $$TripsTableAnnotationComposer get tripId {
    final $$TripsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.tripId,
      referencedTable: $db.trips,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$TripsTableAnnotationComposer(
            $db: $db,
            $table: $db.trips,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<T> actionBlocksRefs<T extends Object>(
    Expression<T> Function($$ActionBlocksTableAnnotationComposer a) f,
  ) {
    final $$ActionBlocksTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.actionBlocks,
      getReferencedColumn: (t) => t.planId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$ActionBlocksTableAnnotationComposer(
            $db: $db,
            $table: $db.actionBlocks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> circadianStateCheckpointsRefs<T extends Object>(
    Expression<T> Function($$CircadianStateCheckpointsTableAnnotationComposer a) f,
  ) {
    final $$CircadianStateCheckpointsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.circadianStateCheckpoints,
      getReferencedColumn: (t) => t.planId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$CircadianStateCheckpointsTableAnnotationComposer(
            $db: $db,
            $table: $db.circadianStateCheckpoints,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> postTripSurveysRefs<T extends Object>(
    Expression<T> Function($$PostTripSurveysTableAnnotationComposer a) f,
  ) {
    final $$PostTripSurveysTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.postTripSurveys,
      getReferencedColumn: (t) => t.planId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$PostTripSurveysTableAnnotationComposer(
            $db: $db,
            $table: $db.postTripSurveys,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> scheduledNotificationsRefs<T extends Object>(
    Expression<T> Function($$ScheduledNotificationsTableAnnotationComposer a) f,
  ) {
    final $$ScheduledNotificationsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.scheduledNotifications,
      getReferencedColumn: (t) => t.planId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$ScheduledNotificationsTableAnnotationComposer(
            $db: $db,
            $table: $db.scheduledNotifications,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$CircadianPlansTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $CircadianPlansTable,
          CircadianPlan,
          $$CircadianPlansTableFilterComposer,
          $$CircadianPlansTableOrderingComposer,
          $$CircadianPlansTableAnnotationComposer,
          $$CircadianPlansTableCreateCompanionBuilder,
          $$CircadianPlansTableUpdateCompanionBuilder,
          (CircadianPlan, $$CircadianPlansTableReferences),
          CircadianPlan,
          PrefetchHooks Function({
            bool tripId,
            bool actionBlocksRefs,
            bool circadianStateCheckpointsRefs,
            bool postTripSurveysRefs,
            bool scheduledNotificationsRefs,
          })
        > {
  $$CircadianPlansTableTableManager(_$AppDatabase db, $CircadianPlansTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$CircadianPlansTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$CircadianPlansTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$CircadianPlansTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> tripId = const Value.absent(),
                Value<String> segmentType = const Value.absent(),
                Value<String> strategy = const Value.absent(),
                Value<String> engineVersion = const Value.absent(),
                Value<int> settingsLocked = const Value.absent(),
                Value<String> profileSnapshotJson = const Value.absent(),
                Value<int> horizonStartUtcMs = const Value.absent(),
                Value<int> horizonEndUtcMs = const Value.absent(),
                Value<int> generatedAtUtcMs = const Value.absent(),
                Value<int> isCurrent = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => CircadianPlansCompanion(
                id: id,
                tripId: tripId,
                segmentType: segmentType,
                strategy: strategy,
                engineVersion: engineVersion,
                settingsLocked: settingsLocked,
                profileSnapshotJson: profileSnapshotJson,
                horizonStartUtcMs: horizonStartUtcMs,
                horizonEndUtcMs: horizonEndUtcMs,
                generatedAtUtcMs: generatedAtUtcMs,
                isCurrent: isCurrent,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String tripId,
                required String segmentType,
                required String strategy,
                required String engineVersion,
                Value<int> settingsLocked = const Value.absent(),
                required String profileSnapshotJson,
                required int horizonStartUtcMs,
                required int horizonEndUtcMs,
                required int generatedAtUtcMs,
                Value<int> isCurrent = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => CircadianPlansCompanion.insert(
                id: id,
                tripId: tripId,
                segmentType: segmentType,
                strategy: strategy,
                engineVersion: engineVersion,
                settingsLocked: settingsLocked,
                profileSnapshotJson: profileSnapshotJson,
                horizonStartUtcMs: horizonStartUtcMs,
                horizonEndUtcMs: horizonEndUtcMs,
                generatedAtUtcMs: generatedAtUtcMs,
                isCurrent: isCurrent,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$CircadianPlansTable, CircadianPlan>(table),
                  $$CircadianPlansTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback:
              ({
                tripId = false,
                actionBlocksRefs = false,
                circadianStateCheckpointsRefs = false,
                postTripSurveysRefs = false,
                scheduledNotificationsRefs = false,
              }) {
                return PrefetchHooks(
                  db: db,
                  explicitlyWatchedTables: [
                    if (actionBlocksRefs) db.actionBlocks,
                    if (circadianStateCheckpointsRefs) db.circadianStateCheckpoints,
                    if (postTripSurveysRefs) db.postTripSurveys,
                    if (scheduledNotificationsRefs) db.scheduledNotifications,
                  ],
                  addJoins:
                      <
                        T extends TableManagerState<
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic
                        >
                      >(state) {
                        if (tripId) {
                          state = state.withJoin(
                            currentTable: table,
                            currentColumn: table.tripId,
                            referencedTable: $$CircadianPlansTableReferences._tripIdTable(db),
                            referencedColumn: $$CircadianPlansTableReferences._tripIdTable(db).id,
                          ) as T;
                        }

                        return state;
                      },
                  getPrefetchedDataCallback: (items) async {
                    return [
                      if (actionBlocksRefs)
                        await $_getPrefetchedDataByColumns<
                          CircadianPlan,
                          $CircadianPlansTable,
                          ActionBlock,
                          $ActionBlocksTable
                        >(
                          currentTable: table,
                          referencedTable: $$CircadianPlansTableReferences._actionBlocksRefsTable(
                            db,
                          ),
                          managerFromTypedResult: (p0) =>
                              $$CircadianPlansTableReferences(db, table, p0).actionBlocksRefs,
                          currentColumn: 'id',
                          referencedColumn: 'plan_id',
                          typedResults: items,
                        ),
                      if (circadianStateCheckpointsRefs)
                        await $_getPrefetchedDataByColumns<
                          CircadianPlan,
                          $CircadianPlansTable,
                          CircadianStateCheckpoint,
                          $CircadianStateCheckpointsTable
                        >(
                          currentTable: table,
                          referencedTable: $$CircadianPlansTableReferences
                              ._circadianStateCheckpointsRefsTable(db),
                          managerFromTypedResult: (p0) => $$CircadianPlansTableReferences(
                            db,
                            table,
                            p0,
                          ).circadianStateCheckpointsRefs,
                          currentColumn: 'id',
                          referencedColumn: 'plan_id',
                          typedResults: items,
                        ),
                      if (postTripSurveysRefs)
                        await $_getPrefetchedDataByColumns<
                          CircadianPlan,
                          $CircadianPlansTable,
                          PostTripSurvey,
                          $PostTripSurveysTable
                        >(
                          currentTable: table,
                          referencedTable: $$CircadianPlansTableReferences
                              ._postTripSurveysRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$CircadianPlansTableReferences(db, table, p0).postTripSurveysRefs,
                          currentColumn: 'id',
                          referencedColumn: 'plan_id',
                          typedResults: items,
                        ),
                      if (scheduledNotificationsRefs)
                        await $_getPrefetchedDataByColumns<
                          CircadianPlan,
                          $CircadianPlansTable,
                          ScheduledNotification,
                          $ScheduledNotificationsTable
                        >(
                          currentTable: table,
                          referencedTable: $$CircadianPlansTableReferences
                              ._scheduledNotificationsRefsTable(db),
                          managerFromTypedResult: (p0) => $$CircadianPlansTableReferences(
                            db,
                            table,
                            p0,
                          ).scheduledNotificationsRefs,
                          currentColumn: 'id',
                          referencedColumn: 'plan_id',
                          typedResults: items,
                        ),
                    ];
                  },
                );
              },
        ),
      );
}

typedef $$CircadianPlansTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $CircadianPlansTable,
      CircadianPlan,
      $$CircadianPlansTableFilterComposer,
      $$CircadianPlansTableOrderingComposer,
      $$CircadianPlansTableAnnotationComposer,
      $$CircadianPlansTableCreateCompanionBuilder,
      $$CircadianPlansTableUpdateCompanionBuilder,
      (CircadianPlan, $$CircadianPlansTableReferences),
      CircadianPlan,
      PrefetchHooks Function({
        bool tripId,
        bool actionBlocksRefs,
        bool circadianStateCheckpointsRefs,
        bool postTripSurveysRefs,
        bool scheduledNotificationsRefs,
      })
    >;
typedef $$ActionBlocksTableCreateCompanionBuilder = ActionBlocksCompanion Function({
  required String id,
  required String planId,
  required int startUtcMs,
  required int endUtcMs,
  required String actionType,
  Value<int> priority,
  Value<int?> targetLuxMin,
  Value<int?> targetLuxMax,
  Value<double?> doseMgMin,
  Value<double?> doseMgMax,
  Value<String?> eyewearMode,
  Value<String?> melatoninMode,
  Value<String?> napTier,
  required String contextEnv,
  required String guidanceCode,
  Value<String?> adherenceStatus,
  Value<int?> adherenceLoggedMs,
  Value<int> rowid,
});
typedef $$ActionBlocksTableUpdateCompanionBuilder = ActionBlocksCompanion Function({
  Value<String> id,
  Value<String> planId,
  Value<int> startUtcMs,
  Value<int> endUtcMs,
  Value<String> actionType,
  Value<int> priority,
  Value<int?> targetLuxMin,
  Value<int?> targetLuxMax,
  Value<double?> doseMgMin,
  Value<double?> doseMgMax,
  Value<String?> eyewearMode,
  Value<String?> melatoninMode,
  Value<String?> napTier,
  Value<String> contextEnv,
  Value<String> guidanceCode,
  Value<String?> adherenceStatus,
  Value<int?> adherenceLoggedMs,
  Value<int> rowid,
});

final class $$ActionBlocksTableReferences
    extends BaseReferences<_$AppDatabase, $ActionBlocksTable, ActionBlock> {
  $$ActionBlocksTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $CircadianPlansTable _planIdTable(_$AppDatabase db) =>
      db.circadianPlans.createAlias('action_blocks__plan_id__circadian_plans__id');

  $$CircadianPlansTableProcessedTableManager get planId {
    final $_column = $_itemColumn<String>('plan_id')!;

    final manager = $$CircadianPlansTableTableManager(
      $_db,
      $_db.circadianPlans,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_planIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }

  static MultiTypedResultKey<$ScheduledNotificationsTable, List<ScheduledNotification>>
  _scheduledNotificationsRefsTable(_$AppDatabase db) => MultiTypedResultKey.fromTable(
    db.scheduledNotifications,
    aliasName: 'action_blocks__id__scheduled_notifications__block_id',
  );

  $$ScheduledNotificationsTableProcessedTableManager get scheduledNotificationsRefs {
    final manager = $$ScheduledNotificationsTableTableManager(
      $_db,
      $_db.scheduledNotifications,
    ).filter((f) => f.blockId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_scheduledNotificationsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }
}

class $$ActionBlocksTableFilterComposer extends Composer<_$AppDatabase, $ActionBlocksTable> {
  $$ActionBlocksTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get startUtcMs =>
      $composableBuilder(column: $table.startUtcMs, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get endUtcMs =>
      $composableBuilder(column: $table.endUtcMs, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get actionType =>
      $composableBuilder(column: $table.actionType, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get priority =>
      $composableBuilder(column: $table.priority, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get targetLuxMin =>
      $composableBuilder(column: $table.targetLuxMin, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get targetLuxMax =>
      $composableBuilder(column: $table.targetLuxMax, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get doseMgMin =>
      $composableBuilder(column: $table.doseMgMin, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get doseMgMax =>
      $composableBuilder(column: $table.doseMgMax, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get eyewearMode =>
      $composableBuilder(column: $table.eyewearMode, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get melatoninMode =>
      $composableBuilder(column: $table.melatoninMode, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get napTier =>
      $composableBuilder(column: $table.napTier, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get contextEnv =>
      $composableBuilder(column: $table.contextEnv, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get guidanceCode =>
      $composableBuilder(column: $table.guidanceCode, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get adherenceStatus => $composableBuilder(
    column: $table.adherenceStatus,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get adherenceLoggedMs => $composableBuilder(
    column: $table.adherenceLoggedMs,
    builder: (column) => ColumnFilters(column),
  );

  $$CircadianPlansTableFilterComposer get planId {
    final $$CircadianPlansTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.planId,
      referencedTable: $db.circadianPlans,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$CircadianPlansTableFilterComposer(
            $db: $db,
            $table: $db.circadianPlans,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<bool> scheduledNotificationsRefs(
    Expression<bool> Function($$ScheduledNotificationsTableFilterComposer f) f,
  ) {
    final $$ScheduledNotificationsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.scheduledNotifications,
      getReferencedColumn: (t) => t.blockId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$ScheduledNotificationsTableFilterComposer(
            $db: $db,
            $table: $db.scheduledNotifications,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$ActionBlocksTableOrderingComposer extends Composer<_$AppDatabase, $ActionBlocksTable> {
  $$ActionBlocksTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get startUtcMs =>
      $composableBuilder(column: $table.startUtcMs, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get endUtcMs =>
      $composableBuilder(column: $table.endUtcMs, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get actionType =>
      $composableBuilder(column: $table.actionType, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get priority =>
      $composableBuilder(column: $table.priority, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get targetLuxMin =>
      $composableBuilder(column: $table.targetLuxMin, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get targetLuxMax =>
      $composableBuilder(column: $table.targetLuxMax, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get doseMgMin =>
      $composableBuilder(column: $table.doseMgMin, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get doseMgMax =>
      $composableBuilder(column: $table.doseMgMax, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get eyewearMode =>
      $composableBuilder(column: $table.eyewearMode, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get melatoninMode => $composableBuilder(
    column: $table.melatoninMode,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get napTier =>
      $composableBuilder(column: $table.napTier, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get contextEnv =>
      $composableBuilder(column: $table.contextEnv, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get guidanceCode =>
      $composableBuilder(column: $table.guidanceCode, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get adherenceStatus => $composableBuilder(
    column: $table.adherenceStatus,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get adherenceLoggedMs => $composableBuilder(
    column: $table.adherenceLoggedMs,
    builder: (column) => ColumnOrderings(column),
  );

  $$CircadianPlansTableOrderingComposer get planId {
    final $$CircadianPlansTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.planId,
      referencedTable: $db.circadianPlans,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$CircadianPlansTableOrderingComposer(
            $db: $db,
            $table: $db.circadianPlans,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$ActionBlocksTableAnnotationComposer extends Composer<_$AppDatabase, $ActionBlocksTable> {
  $$ActionBlocksTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get startUtcMs =>
      $composableBuilder(column: $table.startUtcMs, builder: (column) => column);

  GeneratedColumn<int> get endUtcMs =>
      $composableBuilder(column: $table.endUtcMs, builder: (column) => column);

  GeneratedColumn<String> get actionType =>
      $composableBuilder(column: $table.actionType, builder: (column) => column);

  GeneratedColumn<int> get priority =>
      $composableBuilder(column: $table.priority, builder: (column) => column);

  GeneratedColumn<int> get targetLuxMin =>
      $composableBuilder(column: $table.targetLuxMin, builder: (column) => column);

  GeneratedColumn<int> get targetLuxMax =>
      $composableBuilder(column: $table.targetLuxMax, builder: (column) => column);

  GeneratedColumn<double> get doseMgMin =>
      $composableBuilder(column: $table.doseMgMin, builder: (column) => column);

  GeneratedColumn<double> get doseMgMax =>
      $composableBuilder(column: $table.doseMgMax, builder: (column) => column);

  GeneratedColumn<String> get eyewearMode =>
      $composableBuilder(column: $table.eyewearMode, builder: (column) => column);

  GeneratedColumn<String> get melatoninMode =>
      $composableBuilder(column: $table.melatoninMode, builder: (column) => column);

  GeneratedColumn<String> get napTier =>
      $composableBuilder(column: $table.napTier, builder: (column) => column);

  GeneratedColumn<String> get contextEnv =>
      $composableBuilder(column: $table.contextEnv, builder: (column) => column);

  GeneratedColumn<String> get guidanceCode =>
      $composableBuilder(column: $table.guidanceCode, builder: (column) => column);

  GeneratedColumn<String> get adherenceStatus =>
      $composableBuilder(column: $table.adherenceStatus, builder: (column) => column);

  GeneratedColumn<int> get adherenceLoggedMs =>
      $composableBuilder(column: $table.adherenceLoggedMs, builder: (column) => column);

  $$CircadianPlansTableAnnotationComposer get planId {
    final $$CircadianPlansTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.planId,
      referencedTable: $db.circadianPlans,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$CircadianPlansTableAnnotationComposer(
            $db: $db,
            $table: $db.circadianPlans,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<T> scheduledNotificationsRefs<T extends Object>(
    Expression<T> Function($$ScheduledNotificationsTableAnnotationComposer a) f,
  ) {
    final $$ScheduledNotificationsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.scheduledNotifications,
      getReferencedColumn: (t) => t.blockId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$ScheduledNotificationsTableAnnotationComposer(
            $db: $db,
            $table: $db.scheduledNotifications,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$ActionBlocksTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ActionBlocksTable,
          ActionBlock,
          $$ActionBlocksTableFilterComposer,
          $$ActionBlocksTableOrderingComposer,
          $$ActionBlocksTableAnnotationComposer,
          $$ActionBlocksTableCreateCompanionBuilder,
          $$ActionBlocksTableUpdateCompanionBuilder,
          (ActionBlock, $$ActionBlocksTableReferences),
          ActionBlock,
          PrefetchHooks Function({bool planId, bool scheduledNotificationsRefs})
        > {
  $$ActionBlocksTableTableManager(_$AppDatabase db, $ActionBlocksTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$ActionBlocksTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$ActionBlocksTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ActionBlocksTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> planId = const Value.absent(),
                Value<int> startUtcMs = const Value.absent(),
                Value<int> endUtcMs = const Value.absent(),
                Value<String> actionType = const Value.absent(),
                Value<int> priority = const Value.absent(),
                Value<int?> targetLuxMin = const Value.absent(),
                Value<int?> targetLuxMax = const Value.absent(),
                Value<double?> doseMgMin = const Value.absent(),
                Value<double?> doseMgMax = const Value.absent(),
                Value<String?> eyewearMode = const Value.absent(),
                Value<String?> melatoninMode = const Value.absent(),
                Value<String?> napTier = const Value.absent(),
                Value<String> contextEnv = const Value.absent(),
                Value<String> guidanceCode = const Value.absent(),
                Value<String?> adherenceStatus = const Value.absent(),
                Value<int?> adherenceLoggedMs = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ActionBlocksCompanion(
                id: id,
                planId: planId,
                startUtcMs: startUtcMs,
                endUtcMs: endUtcMs,
                actionType: actionType,
                priority: priority,
                targetLuxMin: targetLuxMin,
                targetLuxMax: targetLuxMax,
                doseMgMin: doseMgMin,
                doseMgMax: doseMgMax,
                eyewearMode: eyewearMode,
                melatoninMode: melatoninMode,
                napTier: napTier,
                contextEnv: contextEnv,
                guidanceCode: guidanceCode,
                adherenceStatus: adherenceStatus,
                adherenceLoggedMs: adherenceLoggedMs,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String planId,
                required int startUtcMs,
                required int endUtcMs,
                required String actionType,
                Value<int> priority = const Value.absent(),
                Value<int?> targetLuxMin = const Value.absent(),
                Value<int?> targetLuxMax = const Value.absent(),
                Value<double?> doseMgMin = const Value.absent(),
                Value<double?> doseMgMax = const Value.absent(),
                Value<String?> eyewearMode = const Value.absent(),
                Value<String?> melatoninMode = const Value.absent(),
                Value<String?> napTier = const Value.absent(),
                required String contextEnv,
                required String guidanceCode,
                Value<String?> adherenceStatus = const Value.absent(),
                Value<int?> adherenceLoggedMs = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ActionBlocksCompanion.insert(
                id: id,
                planId: planId,
                startUtcMs: startUtcMs,
                endUtcMs: endUtcMs,
                actionType: actionType,
                priority: priority,
                targetLuxMin: targetLuxMin,
                targetLuxMax: targetLuxMax,
                doseMgMin: doseMgMin,
                doseMgMax: doseMgMax,
                eyewearMode: eyewearMode,
                melatoninMode: melatoninMode,
                napTier: napTier,
                contextEnv: contextEnv,
                guidanceCode: guidanceCode,
                adherenceStatus: adherenceStatus,
                adherenceLoggedMs: adherenceLoggedMs,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ActionBlocksTable, ActionBlock>(table),
                  $$ActionBlocksTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({planId = false, scheduledNotificationsRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [if (scheduledNotificationsRefs) db.scheduledNotifications],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (planId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.planId,
                        referencedTable: $$ActionBlocksTableReferences._planIdTable(db),
                        referencedColumn: $$ActionBlocksTableReferences._planIdTable(db).id,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [
                  if (scheduledNotificationsRefs)
                    await $_getPrefetchedDataByColumns<
                      ActionBlock,
                      $ActionBlocksTable,
                      ScheduledNotification,
                      $ScheduledNotificationsTable
                    >(
                      currentTable: table,
                      referencedTable: $$ActionBlocksTableReferences
                          ._scheduledNotificationsRefsTable(db),
                      managerFromTypedResult: (p0) =>
                          $$ActionBlocksTableReferences(db, table, p0).scheduledNotificationsRefs,
                      currentColumn: 'id',
                      referencedColumn: 'block_id',
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$ActionBlocksTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ActionBlocksTable,
      ActionBlock,
      $$ActionBlocksTableFilterComposer,
      $$ActionBlocksTableOrderingComposer,
      $$ActionBlocksTableAnnotationComposer,
      $$ActionBlocksTableCreateCompanionBuilder,
      $$ActionBlocksTableUpdateCompanionBuilder,
      (ActionBlock, $$ActionBlocksTableReferences),
      ActionBlock,
      PrefetchHooks Function({bool planId, bool scheduledNotificationsRefs})
    >;
typedef $$CircadianStateCheckpointsTableCreateCompanionBuilder =
    CircadianStateCheckpointsCompanion Function({
      required String planId,
      required int timestampUtcMs,
      required double oscX,
      required double oscXc,
      required double photoreceptorN,
      required double sleepPressureS,
      required double caffeinePlasmaC,
      required int predictedCbtminMs,
      Value<double> sleepInertiaW,
      Value<double> phaseSigmaH,
      Value<double> melatoninH1,
      Value<double> melatoninH2,
      Value<double> melatoninH3,
      Value<int> rowid,
    });
typedef $$CircadianStateCheckpointsTableUpdateCompanionBuilder =
    CircadianStateCheckpointsCompanion Function({
      Value<String> planId,
      Value<int> timestampUtcMs,
      Value<double> oscX,
      Value<double> oscXc,
      Value<double> photoreceptorN,
      Value<double> sleepPressureS,
      Value<double> caffeinePlasmaC,
      Value<int> predictedCbtminMs,
      Value<double> sleepInertiaW,
      Value<double> phaseSigmaH,
      Value<double> melatoninH1,
      Value<double> melatoninH2,
      Value<double> melatoninH3,
      Value<int> rowid,
    });

final class $$CircadianStateCheckpointsTableReferences
    extends
        BaseReferences<_$AppDatabase, $CircadianStateCheckpointsTable, CircadianStateCheckpoint> {
  $$CircadianStateCheckpointsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $CircadianPlansTable _planIdTable(_$AppDatabase db) =>
      db.circadianPlans.createAlias('circadian_state_checkpoints__plan_id__circadian_plans__id');

  $$CircadianPlansTableProcessedTableManager get planId {
    final $_column = $_itemColumn<String>('plan_id')!;

    final manager = $$CircadianPlansTableTableManager(
      $_db,
      $_db.circadianPlans,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_planIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$CircadianStateCheckpointsTableFilterComposer
    extends Composer<_$AppDatabase, $CircadianStateCheckpointsTable> {
  $$CircadianStateCheckpointsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get timestampUtcMs =>
      $composableBuilder(column: $table.timestampUtcMs, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get oscX =>
      $composableBuilder(column: $table.oscX, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get oscXc =>
      $composableBuilder(column: $table.oscXc, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get photoreceptorN =>
      $composableBuilder(column: $table.photoreceptorN, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get sleepPressureS =>
      $composableBuilder(column: $table.sleepPressureS, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get caffeinePlasmaC => $composableBuilder(
    column: $table.caffeinePlasmaC,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get predictedCbtminMs => $composableBuilder(
    column: $table.predictedCbtminMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get sleepInertiaW =>
      $composableBuilder(column: $table.sleepInertiaW, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get phaseSigmaH =>
      $composableBuilder(column: $table.phaseSigmaH, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get melatoninH1 =>
      $composableBuilder(column: $table.melatoninH1, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get melatoninH2 =>
      $composableBuilder(column: $table.melatoninH2, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get melatoninH3 =>
      $composableBuilder(column: $table.melatoninH3, builder: (column) => ColumnFilters(column));

  $$CircadianPlansTableFilterComposer get planId {
    final $$CircadianPlansTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.planId,
      referencedTable: $db.circadianPlans,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$CircadianPlansTableFilterComposer(
            $db: $db,
            $table: $db.circadianPlans,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$CircadianStateCheckpointsTableOrderingComposer
    extends Composer<_$AppDatabase, $CircadianStateCheckpointsTable> {
  $$CircadianStateCheckpointsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get timestampUtcMs => $composableBuilder(
    column: $table.timestampUtcMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get oscX =>
      $composableBuilder(column: $table.oscX, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get oscXc =>
      $composableBuilder(column: $table.oscXc, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get photoreceptorN => $composableBuilder(
    column: $table.photoreceptorN,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get sleepPressureS => $composableBuilder(
    column: $table.sleepPressureS,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get caffeinePlasmaC => $composableBuilder(
    column: $table.caffeinePlasmaC,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get predictedCbtminMs => $composableBuilder(
    column: $table.predictedCbtminMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get sleepInertiaW => $composableBuilder(
    column: $table.sleepInertiaW,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get phaseSigmaH =>
      $composableBuilder(column: $table.phaseSigmaH, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get melatoninH1 =>
      $composableBuilder(column: $table.melatoninH1, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get melatoninH2 =>
      $composableBuilder(column: $table.melatoninH2, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get melatoninH3 =>
      $composableBuilder(column: $table.melatoninH3, builder: (column) => ColumnOrderings(column));

  $$CircadianPlansTableOrderingComposer get planId {
    final $$CircadianPlansTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.planId,
      referencedTable: $db.circadianPlans,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$CircadianPlansTableOrderingComposer(
            $db: $db,
            $table: $db.circadianPlans,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$CircadianStateCheckpointsTableAnnotationComposer
    extends Composer<_$AppDatabase, $CircadianStateCheckpointsTable> {
  $$CircadianStateCheckpointsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get timestampUtcMs =>
      $composableBuilder(column: $table.timestampUtcMs, builder: (column) => column);

  GeneratedColumn<double> get oscX =>
      $composableBuilder(column: $table.oscX, builder: (column) => column);

  GeneratedColumn<double> get oscXc =>
      $composableBuilder(column: $table.oscXc, builder: (column) => column);

  GeneratedColumn<double> get photoreceptorN =>
      $composableBuilder(column: $table.photoreceptorN, builder: (column) => column);

  GeneratedColumn<double> get sleepPressureS =>
      $composableBuilder(column: $table.sleepPressureS, builder: (column) => column);

  GeneratedColumn<double> get caffeinePlasmaC =>
      $composableBuilder(column: $table.caffeinePlasmaC, builder: (column) => column);

  GeneratedColumn<int> get predictedCbtminMs =>
      $composableBuilder(column: $table.predictedCbtminMs, builder: (column) => column);

  GeneratedColumn<double> get sleepInertiaW =>
      $composableBuilder(column: $table.sleepInertiaW, builder: (column) => column);

  GeneratedColumn<double> get phaseSigmaH =>
      $composableBuilder(column: $table.phaseSigmaH, builder: (column) => column);

  GeneratedColumn<double> get melatoninH1 =>
      $composableBuilder(column: $table.melatoninH1, builder: (column) => column);

  GeneratedColumn<double> get melatoninH2 =>
      $composableBuilder(column: $table.melatoninH2, builder: (column) => column);

  GeneratedColumn<double> get melatoninH3 =>
      $composableBuilder(column: $table.melatoninH3, builder: (column) => column);

  $$CircadianPlansTableAnnotationComposer get planId {
    final $$CircadianPlansTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.planId,
      referencedTable: $db.circadianPlans,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$CircadianPlansTableAnnotationComposer(
            $db: $db,
            $table: $db.circadianPlans,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$CircadianStateCheckpointsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $CircadianStateCheckpointsTable,
          CircadianStateCheckpoint,
          $$CircadianStateCheckpointsTableFilterComposer,
          $$CircadianStateCheckpointsTableOrderingComposer,
          $$CircadianStateCheckpointsTableAnnotationComposer,
          $$CircadianStateCheckpointsTableCreateCompanionBuilder,
          $$CircadianStateCheckpointsTableUpdateCompanionBuilder,
          (CircadianStateCheckpoint, $$CircadianStateCheckpointsTableReferences),
          CircadianStateCheckpoint,
          PrefetchHooks Function({bool planId})
        > {
  $$CircadianStateCheckpointsTableTableManager(
    _$AppDatabase db,
    $CircadianStateCheckpointsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$CircadianStateCheckpointsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$CircadianStateCheckpointsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$CircadianStateCheckpointsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> planId = const Value.absent(),
                Value<int> timestampUtcMs = const Value.absent(),
                Value<double> oscX = const Value.absent(),
                Value<double> oscXc = const Value.absent(),
                Value<double> photoreceptorN = const Value.absent(),
                Value<double> sleepPressureS = const Value.absent(),
                Value<double> caffeinePlasmaC = const Value.absent(),
                Value<int> predictedCbtminMs = const Value.absent(),
                Value<double> sleepInertiaW = const Value.absent(),
                Value<double> phaseSigmaH = const Value.absent(),
                Value<double> melatoninH1 = const Value.absent(),
                Value<double> melatoninH2 = const Value.absent(),
                Value<double> melatoninH3 = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => CircadianStateCheckpointsCompanion(
                planId: planId,
                timestampUtcMs: timestampUtcMs,
                oscX: oscX,
                oscXc: oscXc,
                photoreceptorN: photoreceptorN,
                sleepPressureS: sleepPressureS,
                caffeinePlasmaC: caffeinePlasmaC,
                predictedCbtminMs: predictedCbtminMs,
                sleepInertiaW: sleepInertiaW,
                phaseSigmaH: phaseSigmaH,
                melatoninH1: melatoninH1,
                melatoninH2: melatoninH2,
                melatoninH3: melatoninH3,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String planId,
                required int timestampUtcMs,
                required double oscX,
                required double oscXc,
                required double photoreceptorN,
                required double sleepPressureS,
                required double caffeinePlasmaC,
                required int predictedCbtminMs,
                Value<double> sleepInertiaW = const Value.absent(),
                Value<double> phaseSigmaH = const Value.absent(),
                Value<double> melatoninH1 = const Value.absent(),
                Value<double> melatoninH2 = const Value.absent(),
                Value<double> melatoninH3 = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => CircadianStateCheckpointsCompanion.insert(
                planId: planId,
                timestampUtcMs: timestampUtcMs,
                oscX: oscX,
                oscXc: oscXc,
                photoreceptorN: photoreceptorN,
                sleepPressureS: sleepPressureS,
                caffeinePlasmaC: caffeinePlasmaC,
                predictedCbtminMs: predictedCbtminMs,
                sleepInertiaW: sleepInertiaW,
                phaseSigmaH: phaseSigmaH,
                melatoninH1: melatoninH1,
                melatoninH2: melatoninH2,
                melatoninH3: melatoninH3,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$CircadianStateCheckpointsTable, CircadianStateCheckpoint>(table),
                  $$CircadianStateCheckpointsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({planId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (planId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.planId,
                        referencedTable: $$CircadianStateCheckpointsTableReferences._planIdTable(
                          db,
                        ),
                        referencedColumn: $$CircadianStateCheckpointsTableReferences
                            ._planIdTable(db)
                            .id,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$CircadianStateCheckpointsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $CircadianStateCheckpointsTable,
      CircadianStateCheckpoint,
      $$CircadianStateCheckpointsTableFilterComposer,
      $$CircadianStateCheckpointsTableOrderingComposer,
      $$CircadianStateCheckpointsTableAnnotationComposer,
      $$CircadianStateCheckpointsTableCreateCompanionBuilder,
      $$CircadianStateCheckpointsTableUpdateCompanionBuilder,
      (CircadianStateCheckpoint, $$CircadianStateCheckpointsTableReferences),
      CircadianStateCheckpoint,
      PrefetchHooks Function({bool planId})
    >;
typedef $$PostTripSurveysTableCreateCompanionBuilder = PostTripSurveysCompanion Function({
  required String id,
  required String planId,
  required int jetLagSeverity,
  required int selfAdherencePct,
  required int usedMelatonin,
  Value<String?> notes,
  required int submittedAtUtcMs,
  Value<int> rowid,
});
typedef $$PostTripSurveysTableUpdateCompanionBuilder = PostTripSurveysCompanion Function({
  Value<String> id,
  Value<String> planId,
  Value<int> jetLagSeverity,
  Value<int> selfAdherencePct,
  Value<int> usedMelatonin,
  Value<String?> notes,
  Value<int> submittedAtUtcMs,
  Value<int> rowid,
});

final class $$PostTripSurveysTableReferences
    extends BaseReferences<_$AppDatabase, $PostTripSurveysTable, PostTripSurvey> {
  $$PostTripSurveysTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $CircadianPlansTable _planIdTable(_$AppDatabase db) =>
      db.circadianPlans.createAlias('post_trip_surveys__plan_id__circadian_plans__id');

  $$CircadianPlansTableProcessedTableManager get planId {
    final $_column = $_itemColumn<String>('plan_id')!;

    final manager = $$CircadianPlansTableTableManager(
      $_db,
      $_db.circadianPlans,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_planIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$PostTripSurveysTableFilterComposer extends Composer<_$AppDatabase, $PostTripSurveysTable> {
  $$PostTripSurveysTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get jetLagSeverity =>
      $composableBuilder(column: $table.jetLagSeverity, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get selfAdherencePct => $composableBuilder(
    column: $table.selfAdherencePct,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get usedMelatonin =>
      $composableBuilder(column: $table.usedMelatonin, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get notes =>
      $composableBuilder(column: $table.notes, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get submittedAtUtcMs => $composableBuilder(
    column: $table.submittedAtUtcMs,
    builder: (column) => ColumnFilters(column),
  );

  $$CircadianPlansTableFilterComposer get planId {
    final $$CircadianPlansTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.planId,
      referencedTable: $db.circadianPlans,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$CircadianPlansTableFilterComposer(
            $db: $db,
            $table: $db.circadianPlans,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$PostTripSurveysTableOrderingComposer
    extends Composer<_$AppDatabase, $PostTripSurveysTable> {
  $$PostTripSurveysTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get jetLagSeverity => $composableBuilder(
    column: $table.jetLagSeverity,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get selfAdherencePct => $composableBuilder(
    column: $table.selfAdherencePct,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get usedMelatonin => $composableBuilder(
    column: $table.usedMelatonin,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get notes =>
      $composableBuilder(column: $table.notes, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get submittedAtUtcMs => $composableBuilder(
    column: $table.submittedAtUtcMs,
    builder: (column) => ColumnOrderings(column),
  );

  $$CircadianPlansTableOrderingComposer get planId {
    final $$CircadianPlansTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.planId,
      referencedTable: $db.circadianPlans,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$CircadianPlansTableOrderingComposer(
            $db: $db,
            $table: $db.circadianPlans,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$PostTripSurveysTableAnnotationComposer
    extends Composer<_$AppDatabase, $PostTripSurveysTable> {
  $$PostTripSurveysTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get jetLagSeverity =>
      $composableBuilder(column: $table.jetLagSeverity, builder: (column) => column);

  GeneratedColumn<int> get selfAdherencePct =>
      $composableBuilder(column: $table.selfAdherencePct, builder: (column) => column);

  GeneratedColumn<int> get usedMelatonin =>
      $composableBuilder(column: $table.usedMelatonin, builder: (column) => column);

  GeneratedColumn<String> get notes =>
      $composableBuilder(column: $table.notes, builder: (column) => column);

  GeneratedColumn<int> get submittedAtUtcMs =>
      $composableBuilder(column: $table.submittedAtUtcMs, builder: (column) => column);

  $$CircadianPlansTableAnnotationComposer get planId {
    final $$CircadianPlansTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.planId,
      referencedTable: $db.circadianPlans,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$CircadianPlansTableAnnotationComposer(
            $db: $db,
            $table: $db.circadianPlans,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$PostTripSurveysTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $PostTripSurveysTable,
          PostTripSurvey,
          $$PostTripSurveysTableFilterComposer,
          $$PostTripSurveysTableOrderingComposer,
          $$PostTripSurveysTableAnnotationComposer,
          $$PostTripSurveysTableCreateCompanionBuilder,
          $$PostTripSurveysTableUpdateCompanionBuilder,
          (PostTripSurvey, $$PostTripSurveysTableReferences),
          PostTripSurvey,
          PrefetchHooks Function({bool planId})
        > {
  $$PostTripSurveysTableTableManager(_$AppDatabase db, $PostTripSurveysTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PostTripSurveysTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$PostTripSurveysTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$PostTripSurveysTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> planId = const Value.absent(),
                Value<int> jetLagSeverity = const Value.absent(),
                Value<int> selfAdherencePct = const Value.absent(),
                Value<int> usedMelatonin = const Value.absent(),
                Value<String?> notes = const Value.absent(),
                Value<int> submittedAtUtcMs = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PostTripSurveysCompanion(
                id: id,
                planId: planId,
                jetLagSeverity: jetLagSeverity,
                selfAdherencePct: selfAdherencePct,
                usedMelatonin: usedMelatonin,
                notes: notes,
                submittedAtUtcMs: submittedAtUtcMs,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String planId,
                required int jetLagSeverity,
                required int selfAdherencePct,
                required int usedMelatonin,
                Value<String?> notes = const Value.absent(),
                required int submittedAtUtcMs,
                Value<int> rowid = const Value.absent(),
              }) => PostTripSurveysCompanion.insert(
                id: id,
                planId: planId,
                jetLagSeverity: jetLagSeverity,
                selfAdherencePct: selfAdherencePct,
                usedMelatonin: usedMelatonin,
                notes: notes,
                submittedAtUtcMs: submittedAtUtcMs,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$PostTripSurveysTable, PostTripSurvey>(table),
                  $$PostTripSurveysTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({planId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (planId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.planId,
                        referencedTable: $$PostTripSurveysTableReferences._planIdTable(db),
                        referencedColumn: $$PostTripSurveysTableReferences._planIdTable(db).id,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$PostTripSurveysTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $PostTripSurveysTable,
      PostTripSurvey,
      $$PostTripSurveysTableFilterComposer,
      $$PostTripSurveysTableOrderingComposer,
      $$PostTripSurveysTableAnnotationComposer,
      $$PostTripSurveysTableCreateCompanionBuilder,
      $$PostTripSurveysTableUpdateCompanionBuilder,
      (PostTripSurvey, $$PostTripSurveysTableReferences),
      PostTripSurvey,
      PrefetchHooks Function({bool planId})
    >;
typedef $$ScheduledNotificationsTableCreateCompanionBuilder =
    ScheduledNotificationsCompanion Function({
      Value<int> osNotifId,
      required String planId,
      Value<String?> blockId,
      required String notifKind,
      required int triggerUtcMs,
      required String status,
    });
typedef $$ScheduledNotificationsTableUpdateCompanionBuilder =
    ScheduledNotificationsCompanion Function({
      Value<int> osNotifId,
      Value<String> planId,
      Value<String?> blockId,
      Value<String> notifKind,
      Value<int> triggerUtcMs,
      Value<String> status,
    });

final class $$ScheduledNotificationsTableReferences
    extends BaseReferences<_$AppDatabase, $ScheduledNotificationsTable, ScheduledNotification> {
  $$ScheduledNotificationsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $CircadianPlansTable _planIdTable(_$AppDatabase db) =>
      db.circadianPlans.createAlias('scheduled_notifications__plan_id__circadian_plans__id');

  $$CircadianPlansTableProcessedTableManager get planId {
    final $_column = $_itemColumn<String>('plan_id')!;

    final manager = $$CircadianPlansTableTableManager(
      $_db,
      $_db.circadianPlans,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_planIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }

  static $ActionBlocksTable _blockIdTable(_$AppDatabase db) =>
      db.actionBlocks.createAlias('scheduled_notifications__block_id__action_blocks__id');

  $$ActionBlocksTableProcessedTableManager? get blockId {
    final $_column = $_itemColumn<String>('block_id');
    if ($_column == null) return null;
    final manager = $$ActionBlocksTableTableManager(
      $_db,
      $_db.actionBlocks,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_blockIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$ScheduledNotificationsTableFilterComposer
    extends Composer<_$AppDatabase, $ScheduledNotificationsTable> {
  $$ScheduledNotificationsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get osNotifId =>
      $composableBuilder(column: $table.osNotifId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get notifKind =>
      $composableBuilder(column: $table.notifKind, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get triggerUtcMs =>
      $composableBuilder(column: $table.triggerUtcMs, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => ColumnFilters(column));

  $$CircadianPlansTableFilterComposer get planId {
    final $$CircadianPlansTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.planId,
      referencedTable: $db.circadianPlans,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$CircadianPlansTableFilterComposer(
            $db: $db,
            $table: $db.circadianPlans,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$ActionBlocksTableFilterComposer get blockId {
    final $$ActionBlocksTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.blockId,
      referencedTable: $db.actionBlocks,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$ActionBlocksTableFilterComposer(
            $db: $db,
            $table: $db.actionBlocks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$ScheduledNotificationsTableOrderingComposer
    extends Composer<_$AppDatabase, $ScheduledNotificationsTable> {
  $$ScheduledNotificationsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get osNotifId =>
      $composableBuilder(column: $table.osNotifId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get notifKind =>
      $composableBuilder(column: $table.notifKind, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get triggerUtcMs =>
      $composableBuilder(column: $table.triggerUtcMs, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => ColumnOrderings(column));

  $$CircadianPlansTableOrderingComposer get planId {
    final $$CircadianPlansTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.planId,
      referencedTable: $db.circadianPlans,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$CircadianPlansTableOrderingComposer(
            $db: $db,
            $table: $db.circadianPlans,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$ActionBlocksTableOrderingComposer get blockId {
    final $$ActionBlocksTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.blockId,
      referencedTable: $db.actionBlocks,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$ActionBlocksTableOrderingComposer(
            $db: $db,
            $table: $db.actionBlocks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$ScheduledNotificationsTableAnnotationComposer
    extends Composer<_$AppDatabase, $ScheduledNotificationsTable> {
  $$ScheduledNotificationsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get osNotifId =>
      $composableBuilder(column: $table.osNotifId, builder: (column) => column);

  GeneratedColumn<String> get notifKind =>
      $composableBuilder(column: $table.notifKind, builder: (column) => column);

  GeneratedColumn<int> get triggerUtcMs =>
      $composableBuilder(column: $table.triggerUtcMs, builder: (column) => column);

  GeneratedColumn<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  $$CircadianPlansTableAnnotationComposer get planId {
    final $$CircadianPlansTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.planId,
      referencedTable: $db.circadianPlans,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$CircadianPlansTableAnnotationComposer(
            $db: $db,
            $table: $db.circadianPlans,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$ActionBlocksTableAnnotationComposer get blockId {
    final $$ActionBlocksTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.blockId,
      referencedTable: $db.actionBlocks,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$ActionBlocksTableAnnotationComposer(
            $db: $db,
            $table: $db.actionBlocks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$ScheduledNotificationsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ScheduledNotificationsTable,
          ScheduledNotification,
          $$ScheduledNotificationsTableFilterComposer,
          $$ScheduledNotificationsTableOrderingComposer,
          $$ScheduledNotificationsTableAnnotationComposer,
          $$ScheduledNotificationsTableCreateCompanionBuilder,
          $$ScheduledNotificationsTableUpdateCompanionBuilder,
          (ScheduledNotification, $$ScheduledNotificationsTableReferences),
          ScheduledNotification,
          PrefetchHooks Function({bool planId, bool blockId})
        > {
  $$ScheduledNotificationsTableTableManager(_$AppDatabase db, $ScheduledNotificationsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ScheduledNotificationsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ScheduledNotificationsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ScheduledNotificationsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> osNotifId = const Value.absent(),
                Value<String> planId = const Value.absent(),
                Value<String?> blockId = const Value.absent(),
                Value<String> notifKind = const Value.absent(),
                Value<int> triggerUtcMs = const Value.absent(),
                Value<String> status = const Value.absent(),
              }) => ScheduledNotificationsCompanion(
                osNotifId: osNotifId,
                planId: planId,
                blockId: blockId,
                notifKind: notifKind,
                triggerUtcMs: triggerUtcMs,
                status: status,
              ),
          createCompanionCallback:
              ({
                Value<int> osNotifId = const Value.absent(),
                required String planId,
                Value<String?> blockId = const Value.absent(),
                required String notifKind,
                required int triggerUtcMs,
                required String status,
              }) => ScheduledNotificationsCompanion.insert(
                osNotifId: osNotifId,
                planId: planId,
                blockId: blockId,
                notifKind: notifKind,
                triggerUtcMs: triggerUtcMs,
                status: status,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ScheduledNotificationsTable, ScheduledNotification>(table),
                  $$ScheduledNotificationsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({planId = false, blockId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (planId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.planId,
                        referencedTable: $$ScheduledNotificationsTableReferences._planIdTable(db),
                        referencedColumn: $$ScheduledNotificationsTableReferences
                            ._planIdTable(db)
                            .id,
                      ) as T;
                    }
                    if (blockId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.blockId,
                        referencedTable: $$ScheduledNotificationsTableReferences._blockIdTable(db),
                        referencedColumn: $$ScheduledNotificationsTableReferences
                            ._blockIdTable(db)
                            .id,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$ScheduledNotificationsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ScheduledNotificationsTable,
      ScheduledNotification,
      $$ScheduledNotificationsTableFilterComposer,
      $$ScheduledNotificationsTableOrderingComposer,
      $$ScheduledNotificationsTableAnnotationComposer,
      $$ScheduledNotificationsTableCreateCompanionBuilder,
      $$ScheduledNotificationsTableUpdateCompanionBuilder,
      (ScheduledNotification, $$ScheduledNotificationsTableReferences),
      ScheduledNotification,
      PrefetchHooks Function({bool planId, bool blockId})
    >;
typedef $$ClockAnchorsTableCreateCompanionBuilder = ClockAnchorsCompanion Function({
  Value<int> id,
  required int lastTrustedUtcMs,
  required int monotonicUptimeMs,
  required String bootSessionId,
});
typedef $$ClockAnchorsTableUpdateCompanionBuilder = ClockAnchorsCompanion Function({
  Value<int> id,
  Value<int> lastTrustedUtcMs,
  Value<int> monotonicUptimeMs,
  Value<String> bootSessionId,
});

class $$ClockAnchorsTableFilterComposer extends Composer<_$AppDatabase, $ClockAnchorsTable> {
  $$ClockAnchorsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get lastTrustedUtcMs => $composableBuilder(
    column: $table.lastTrustedUtcMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get monotonicUptimeMs => $composableBuilder(
    column: $table.monotonicUptimeMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get bootSessionId =>
      $composableBuilder(column: $table.bootSessionId, builder: (column) => ColumnFilters(column));
}

class $$ClockAnchorsTableOrderingComposer extends Composer<_$AppDatabase, $ClockAnchorsTable> {
  $$ClockAnchorsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get lastTrustedUtcMs => $composableBuilder(
    column: $table.lastTrustedUtcMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get monotonicUptimeMs => $composableBuilder(
    column: $table.monotonicUptimeMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get bootSessionId => $composableBuilder(
    column: $table.bootSessionId,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ClockAnchorsTableAnnotationComposer extends Composer<_$AppDatabase, $ClockAnchorsTable> {
  $$ClockAnchorsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get lastTrustedUtcMs =>
      $composableBuilder(column: $table.lastTrustedUtcMs, builder: (column) => column);

  GeneratedColumn<int> get monotonicUptimeMs =>
      $composableBuilder(column: $table.monotonicUptimeMs, builder: (column) => column);

  GeneratedColumn<String> get bootSessionId =>
      $composableBuilder(column: $table.bootSessionId, builder: (column) => column);
}

class $$ClockAnchorsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ClockAnchorsTable,
          ClockAnchor,
          $$ClockAnchorsTableFilterComposer,
          $$ClockAnchorsTableOrderingComposer,
          $$ClockAnchorsTableAnnotationComposer,
          $$ClockAnchorsTableCreateCompanionBuilder,
          $$ClockAnchorsTableUpdateCompanionBuilder,
          (ClockAnchor, BaseReferences<_$AppDatabase, $ClockAnchorsTable, ClockAnchor>),
          ClockAnchor,
          PrefetchHooks Function()
        > {
  $$ClockAnchorsTableTableManager(_$AppDatabase db, $ClockAnchorsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$ClockAnchorsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$ClockAnchorsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ClockAnchorsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<int> lastTrustedUtcMs = const Value.absent(),
                Value<int> monotonicUptimeMs = const Value.absent(),
                Value<String> bootSessionId = const Value.absent(),
              }) => ClockAnchorsCompanion(
                id: id,
                lastTrustedUtcMs: lastTrustedUtcMs,
                monotonicUptimeMs: monotonicUptimeMs,
                bootSessionId: bootSessionId,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required int lastTrustedUtcMs,
                required int monotonicUptimeMs,
                required String bootSessionId,
              }) => ClockAnchorsCompanion.insert(
                id: id,
                lastTrustedUtcMs: lastTrustedUtcMs,
                monotonicUptimeMs: monotonicUptimeMs,
                bootSessionId: bootSessionId,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ClockAnchorsTable, ClockAnchor>(table),
                  BaseReferences<_$AppDatabase, $ClockAnchorsTable, ClockAnchor>(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ClockAnchorsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ClockAnchorsTable,
      ClockAnchor,
      $$ClockAnchorsTableFilterComposer,
      $$ClockAnchorsTableOrderingComposer,
      $$ClockAnchorsTableAnnotationComposer,
      $$ClockAnchorsTableCreateCompanionBuilder,
      $$ClockAnchorsTableUpdateCompanionBuilder,
      (ClockAnchor, BaseReferences<_$AppDatabase, $ClockAnchorsTable, ClockAnchor>),
      ClockAnchor,
      PrefetchHooks Function()
    >;
typedef $$SyncOutboxTableCreateCompanionBuilder = SyncOutboxCompanion Function({
  required String id,
  required String entityType,
  required String entityId,
  required String operation,
  required String payloadJson,
  required int createdAtUtcMs,
  Value<int> retryCount,
  required int nextRetryUtcMs,
  Value<int> rowid,
});
typedef $$SyncOutboxTableUpdateCompanionBuilder = SyncOutboxCompanion Function({
  Value<String> id,
  Value<String> entityType,
  Value<String> entityId,
  Value<String> operation,
  Value<String> payloadJson,
  Value<int> createdAtUtcMs,
  Value<int> retryCount,
  Value<int> nextRetryUtcMs,
  Value<int> rowid,
});

class $$SyncOutboxTableFilterComposer extends Composer<_$AppDatabase, $SyncOutboxTable> {
  $$SyncOutboxTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get entityType =>
      $composableBuilder(column: $table.entityType, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get entityId =>
      $composableBuilder(column: $table.entityId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get operation =>
      $composableBuilder(column: $table.operation, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get payloadJson =>
      $composableBuilder(column: $table.payloadJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get createdAtUtcMs =>
      $composableBuilder(column: $table.createdAtUtcMs, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get retryCount =>
      $composableBuilder(column: $table.retryCount, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get nextRetryUtcMs =>
      $composableBuilder(column: $table.nextRetryUtcMs, builder: (column) => ColumnFilters(column));
}

class $$SyncOutboxTableOrderingComposer extends Composer<_$AppDatabase, $SyncOutboxTable> {
  $$SyncOutboxTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get entityType =>
      $composableBuilder(column: $table.entityType, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get entityId =>
      $composableBuilder(column: $table.entityId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get operation =>
      $composableBuilder(column: $table.operation, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get payloadJson =>
      $composableBuilder(column: $table.payloadJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get createdAtUtcMs => $composableBuilder(
    column: $table.createdAtUtcMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get retryCount =>
      $composableBuilder(column: $table.retryCount, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get nextRetryUtcMs => $composableBuilder(
    column: $table.nextRetryUtcMs,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SyncOutboxTableAnnotationComposer extends Composer<_$AppDatabase, $SyncOutboxTable> {
  $$SyncOutboxTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get entityType =>
      $composableBuilder(column: $table.entityType, builder: (column) => column);

  GeneratedColumn<String> get entityId =>
      $composableBuilder(column: $table.entityId, builder: (column) => column);

  GeneratedColumn<String> get operation =>
      $composableBuilder(column: $table.operation, builder: (column) => column);

  GeneratedColumn<String> get payloadJson =>
      $composableBuilder(column: $table.payloadJson, builder: (column) => column);

  GeneratedColumn<int> get createdAtUtcMs =>
      $composableBuilder(column: $table.createdAtUtcMs, builder: (column) => column);

  GeneratedColumn<int> get retryCount =>
      $composableBuilder(column: $table.retryCount, builder: (column) => column);

  GeneratedColumn<int> get nextRetryUtcMs =>
      $composableBuilder(column: $table.nextRetryUtcMs, builder: (column) => column);
}

class $$SyncOutboxTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $SyncOutboxTable,
          SyncOutboxData,
          $$SyncOutboxTableFilterComposer,
          $$SyncOutboxTableOrderingComposer,
          $$SyncOutboxTableAnnotationComposer,
          $$SyncOutboxTableCreateCompanionBuilder,
          $$SyncOutboxTableUpdateCompanionBuilder,
          (SyncOutboxData, BaseReferences<_$AppDatabase, $SyncOutboxTable, SyncOutboxData>),
          SyncOutboxData,
          PrefetchHooks Function()
        > {
  $$SyncOutboxTableTableManager(_$AppDatabase db, $SyncOutboxTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$SyncOutboxTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$SyncOutboxTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SyncOutboxTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> entityType = const Value.absent(),
                Value<String> entityId = const Value.absent(),
                Value<String> operation = const Value.absent(),
                Value<String> payloadJson = const Value.absent(),
                Value<int> createdAtUtcMs = const Value.absent(),
                Value<int> retryCount = const Value.absent(),
                Value<int> nextRetryUtcMs = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SyncOutboxCompanion(
                id: id,
                entityType: entityType,
                entityId: entityId,
                operation: operation,
                payloadJson: payloadJson,
                createdAtUtcMs: createdAtUtcMs,
                retryCount: retryCount,
                nextRetryUtcMs: nextRetryUtcMs,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String entityType,
                required String entityId,
                required String operation,
                required String payloadJson,
                required int createdAtUtcMs,
                Value<int> retryCount = const Value.absent(),
                required int nextRetryUtcMs,
                Value<int> rowid = const Value.absent(),
              }) => SyncOutboxCompanion.insert(
                id: id,
                entityType: entityType,
                entityId: entityId,
                operation: operation,
                payloadJson: payloadJson,
                createdAtUtcMs: createdAtUtcMs,
                retryCount: retryCount,
                nextRetryUtcMs: nextRetryUtcMs,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$SyncOutboxTable, SyncOutboxData>(table),
                  BaseReferences<_$AppDatabase, $SyncOutboxTable, SyncOutboxData>(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SyncOutboxTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $SyncOutboxTable,
      SyncOutboxData,
      $$SyncOutboxTableFilterComposer,
      $$SyncOutboxTableOrderingComposer,
      $$SyncOutboxTableAnnotationComposer,
      $$SyncOutboxTableCreateCompanionBuilder,
      $$SyncOutboxTableUpdateCompanionBuilder,
      (SyncOutboxData, BaseReferences<_$AppDatabase, $SyncOutboxTable, SyncOutboxData>),
      SyncOutboxData,
      PrefetchHooks Function()
    >;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$UserProfilesTableTableManager get userProfiles =>
      $$UserProfilesTableTableManager(_db, _db.userProfiles);
  $$TripsTableTableManager get trips => $$TripsTableTableManager(_db, _db.trips);
  $$FlightLegsTableTableManager get flightLegs =>
      $$FlightLegsTableTableManager(_db, _db.flightLegs);
  $$CircadianPlansTableTableManager get circadianPlans =>
      $$CircadianPlansTableTableManager(_db, _db.circadianPlans);
  $$ActionBlocksTableTableManager get actionBlocks =>
      $$ActionBlocksTableTableManager(_db, _db.actionBlocks);
  $$CircadianStateCheckpointsTableTableManager get circadianStateCheckpoints =>
      $$CircadianStateCheckpointsTableTableManager(_db, _db.circadianStateCheckpoints);
  $$PostTripSurveysTableTableManager get postTripSurveys =>
      $$PostTripSurveysTableTableManager(_db, _db.postTripSurveys);
  $$ScheduledNotificationsTableTableManager get scheduledNotifications =>
      $$ScheduledNotificationsTableTableManager(_db, _db.scheduledNotifications);
  $$ClockAnchorsTableTableManager get clockAnchors =>
      $$ClockAnchorsTableTableManager(_db, _db.clockAnchors);
  $$SyncOutboxTableTableManager get syncOutbox =>
      $$SyncOutboxTableTableManager(_db, _db.syncOutbox);
}
