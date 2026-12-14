// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'airport_database.dart';

// ignore_for_file: type=lint
class $AirportsTable extends Airports with TableInfo<$AirportsTable, Airport> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AirportsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _iataCodeMeta = const VerificationMeta('iataCode');
  @override
  late final GeneratedColumn<String> iataCode = GeneratedColumn<String>(
    'iata_code',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(iata_code) = 3)',
  );
  static const VerificationMeta _icaoCodeMeta = const VerificationMeta('icaoCode');
  @override
  late final GeneratedColumn<String> icaoCode = GeneratedColumn<String>(
    'icao_code',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _cityMeta = const VerificationMeta('city');
  @override
  late final GeneratedColumn<String> city = GeneratedColumn<String>(
    'city',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _countryIso2Meta = const VerificationMeta('countryIso2');
  @override
  late final GeneratedColumn<String> countryIso2 = GeneratedColumn<String>(
    'country_iso2',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _latitudeMeta = const VerificationMeta('latitude');
  @override
  late final GeneratedColumn<double> latitude = GeneratedColumn<double>(
    'latitude',
    aliasedName,
    false,
    check: () => ComparableExpr(latitude).isBetweenValues(-90.0, 90.0),
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _longitudeMeta = const VerificationMeta('longitude');
  @override
  late final GeneratedColumn<double> longitude = GeneratedColumn<double>(
    'longitude',
    aliasedName,
    false,
    check: () => ComparableExpr(longitude).isBetweenValues(-180.0, 180.0),
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _ianaTimezoneMeta = const VerificationMeta('ianaTimezone');
  @override
  late final GeneratedColumn<String> ianaTimezone = GeneratedColumn<String>(
    'iana_timezone',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _dataVersionMeta = const VerificationMeta('dataVersion');
  @override
  late final GeneratedColumn<int> dataVersion = GeneratedColumn<int>(
    'data_version',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    iataCode,
    icaoCode,
    name,
    city,
    countryIso2,
    latitude,
    longitude,
    ianaTimezone,
    dataVersion,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'airports';
  @override
  VerificationContext validateIntegrity(Insertable<Airport> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('iata_code')) {
      context.handle(
        _iataCodeMeta,
        iataCode.isAcceptableOrUnknown(data['iata_code']!, _iataCodeMeta),
      );
    } else if (isInserting) {
      context.missing(_iataCodeMeta);
    }
    if (data.containsKey('icao_code')) {
      context.handle(
        _icaoCodeMeta,
        icaoCode.isAcceptableOrUnknown(data['icao_code']!, _icaoCodeMeta),
      );
    }
    if (data.containsKey('name')) {
      context.handle(_nameMeta, name.isAcceptableOrUnknown(data['name']!, _nameMeta));
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('city')) {
      context.handle(_cityMeta, city.isAcceptableOrUnknown(data['city']!, _cityMeta));
    } else if (isInserting) {
      context.missing(_cityMeta);
    }
    if (data.containsKey('country_iso2')) {
      context.handle(
        _countryIso2Meta,
        countryIso2.isAcceptableOrUnknown(data['country_iso2']!, _countryIso2Meta),
      );
    } else if (isInserting) {
      context.missing(_countryIso2Meta);
    }
    if (data.containsKey('latitude')) {
      context.handle(
        _latitudeMeta,
        latitude.isAcceptableOrUnknown(data['latitude']!, _latitudeMeta),
      );
    } else if (isInserting) {
      context.missing(_latitudeMeta);
    }
    if (data.containsKey('longitude')) {
      context.handle(
        _longitudeMeta,
        longitude.isAcceptableOrUnknown(data['longitude']!, _longitudeMeta),
      );
    } else if (isInserting) {
      context.missing(_longitudeMeta);
    }
    if (data.containsKey('iana_timezone')) {
      context.handle(
        _ianaTimezoneMeta,
        ianaTimezone.isAcceptableOrUnknown(data['iana_timezone']!, _ianaTimezoneMeta),
      );
    } else if (isInserting) {
      context.missing(_ianaTimezoneMeta);
    }
    if (data.containsKey('data_version')) {
      context.handle(
        _dataVersionMeta,
        dataVersion.isAcceptableOrUnknown(data['data_version']!, _dataVersionMeta),
      );
    } else if (isInserting) {
      context.missing(_dataVersionMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {iataCode};
  @override
  Airport map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Airport(
      iataCode: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}iata_code'],
      )!,
      icaoCode: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}icao_code'],
      ),
      name: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}name'])!,
      city: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}city'])!,
      countryIso2: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}country_iso2'],
      )!,
      latitude: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}latitude'],
      )!,
      longitude: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}longitude'],
      )!,
      ianaTimezone: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}iana_timezone'],
      )!,
      dataVersion: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}data_version'],
      )!,
    );
  }

  @override
  $AirportsTable createAlias(String alias) {
    return $AirportsTable(attachedDatabase, alias);
  }
}

class Airport extends DataClass implements Insertable<Airport> {
  final String iataCode;
  final String? icaoCode;
  final String name;
  final String city;
  final String countryIso2;
  final double latitude;
  final double longitude;
  final String ianaTimezone;
  final int dataVersion;
  const Airport({
    required this.iataCode,
    this.icaoCode,
    required this.name,
    required this.city,
    required this.countryIso2,
    required this.latitude,
    required this.longitude,
    required this.ianaTimezone,
    required this.dataVersion,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['iata_code'] = Variable<String>(iataCode);
    if (!nullToAbsent || icaoCode != null) {
      map['icao_code'] = Variable<String>(icaoCode);
    }
    map['name'] = Variable<String>(name);
    map['city'] = Variable<String>(city);
    map['country_iso2'] = Variable<String>(countryIso2);
    map['latitude'] = Variable<double>(latitude);
    map['longitude'] = Variable<double>(longitude);
    map['iana_timezone'] = Variable<String>(ianaTimezone);
    map['data_version'] = Variable<int>(dataVersion);
    return map;
  }

  AirportsCompanion toCompanion(bool nullToAbsent) {
    return AirportsCompanion(
      iataCode: Value(iataCode),
      icaoCode: icaoCode == null && nullToAbsent ? const Value.absent() : Value(icaoCode),
      name: Value(name),
      city: Value(city),
      countryIso2: Value(countryIso2),
      latitude: Value(latitude),
      longitude: Value(longitude),
      ianaTimezone: Value(ianaTimezone),
      dataVersion: Value(dataVersion),
    );
  }

  factory Airport.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Airport(
      iataCode: serializer.fromJson<String>(json['iataCode']),
      icaoCode: serializer.fromJson<String?>(json['icaoCode']),
      name: serializer.fromJson<String>(json['name']),
      city: serializer.fromJson<String>(json['city']),
      countryIso2: serializer.fromJson<String>(json['countryIso2']),
      latitude: serializer.fromJson<double>(json['latitude']),
      longitude: serializer.fromJson<double>(json['longitude']),
      ianaTimezone: serializer.fromJson<String>(json['ianaTimezone']),
      dataVersion: serializer.fromJson<int>(json['dataVersion']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'iataCode': serializer.toJson<String>(iataCode),
      'icaoCode': serializer.toJson<String?>(icaoCode),
      'name': serializer.toJson<String>(name),
      'city': serializer.toJson<String>(city),
      'countryIso2': serializer.toJson<String>(countryIso2),
      'latitude': serializer.toJson<double>(latitude),
      'longitude': serializer.toJson<double>(longitude),
      'ianaTimezone': serializer.toJson<String>(ianaTimezone),
      'dataVersion': serializer.toJson<int>(dataVersion),
    };
  }

  Airport copyWith({
    String? iataCode,
    Value<String?> icaoCode = const Value.absent(),
    String? name,
    String? city,
    String? countryIso2,
    double? latitude,
    double? longitude,
    String? ianaTimezone,
    int? dataVersion,
  }) => Airport(
    iataCode: iataCode ?? this.iataCode,
    icaoCode: icaoCode.present ? icaoCode.value : this.icaoCode,
    name: name ?? this.name,
    city: city ?? this.city,
    countryIso2: countryIso2 ?? this.countryIso2,
    latitude: latitude ?? this.latitude,
    longitude: longitude ?? this.longitude,
    ianaTimezone: ianaTimezone ?? this.ianaTimezone,
    dataVersion: dataVersion ?? this.dataVersion,
  );
  Airport copyWithCompanion(AirportsCompanion data) {
    return Airport(
      iataCode: data.iataCode.present ? data.iataCode.value : this.iataCode,
      icaoCode: data.icaoCode.present ? data.icaoCode.value : this.icaoCode,
      name: data.name.present ? data.name.value : this.name,
      city: data.city.present ? data.city.value : this.city,
      countryIso2: data.countryIso2.present ? data.countryIso2.value : this.countryIso2,
      latitude: data.latitude.present ? data.latitude.value : this.latitude,
      longitude: data.longitude.present ? data.longitude.value : this.longitude,
      ianaTimezone: data.ianaTimezone.present ? data.ianaTimezone.value : this.ianaTimezone,
      dataVersion: data.dataVersion.present ? data.dataVersion.value : this.dataVersion,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Airport(')
          ..write('iataCode: $iataCode, ')
          ..write('icaoCode: $icaoCode, ')
          ..write('name: $name, ')
          ..write('city: $city, ')
          ..write('countryIso2: $countryIso2, ')
          ..write('latitude: $latitude, ')
          ..write('longitude: $longitude, ')
          ..write('ianaTimezone: $ianaTimezone, ')
          ..write('dataVersion: $dataVersion')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    iataCode,
    icaoCode,
    name,
    city,
    countryIso2,
    latitude,
    longitude,
    ianaTimezone,
    dataVersion,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Airport &&
          other.iataCode == this.iataCode &&
          other.icaoCode == this.icaoCode &&
          other.name == this.name &&
          other.city == this.city &&
          other.countryIso2 == this.countryIso2 &&
          other.latitude == this.latitude &&
          other.longitude == this.longitude &&
          other.ianaTimezone == this.ianaTimezone &&
          other.dataVersion == this.dataVersion);
}

class AirportsCompanion extends UpdateCompanion<Airport> {
  final Value<String> iataCode;
  final Value<String?> icaoCode;
  final Value<String> name;
  final Value<String> city;
  final Value<String> countryIso2;
  final Value<double> latitude;
  final Value<double> longitude;
  final Value<String> ianaTimezone;
  final Value<int> dataVersion;
  final Value<int> rowid;
  const AirportsCompanion({
    this.iataCode = const Value.absent(),
    this.icaoCode = const Value.absent(),
    this.name = const Value.absent(),
    this.city = const Value.absent(),
    this.countryIso2 = const Value.absent(),
    this.latitude = const Value.absent(),
    this.longitude = const Value.absent(),
    this.ianaTimezone = const Value.absent(),
    this.dataVersion = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AirportsCompanion.insert({
    required String iataCode,
    this.icaoCode = const Value.absent(),
    required String name,
    required String city,
    required String countryIso2,
    required double latitude,
    required double longitude,
    required String ianaTimezone,
    required int dataVersion,
    this.rowid = const Value.absent(),
  }) : iataCode = Value(iataCode),
       name = Value(name),
       city = Value(city),
       countryIso2 = Value(countryIso2),
       latitude = Value(latitude),
       longitude = Value(longitude),
       ianaTimezone = Value(ianaTimezone),
       dataVersion = Value(dataVersion);
  static Insertable<Airport> custom({
    Expression<String>? iataCode,
    Expression<String>? icaoCode,
    Expression<String>? name,
    Expression<String>? city,
    Expression<String>? countryIso2,
    Expression<double>? latitude,
    Expression<double>? longitude,
    Expression<String>? ianaTimezone,
    Expression<int>? dataVersion,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (iataCode != null) 'iata_code': iataCode,
      if (icaoCode != null) 'icao_code': icaoCode,
      if (name != null) 'name': name,
      if (city != null) 'city': city,
      if (countryIso2 != null) 'country_iso2': countryIso2,
      if (latitude != null) 'latitude': latitude,
      if (longitude != null) 'longitude': longitude,
      if (ianaTimezone != null) 'iana_timezone': ianaTimezone,
      if (dataVersion != null) 'data_version': dataVersion,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AirportsCompanion copyWith({
    Value<String>? iataCode,
    Value<String?>? icaoCode,
    Value<String>? name,
    Value<String>? city,
    Value<String>? countryIso2,
    Value<double>? latitude,
    Value<double>? longitude,
    Value<String>? ianaTimezone,
    Value<int>? dataVersion,
    Value<int>? rowid,
  }) {
    return AirportsCompanion(
      iataCode: iataCode ?? this.iataCode,
      icaoCode: icaoCode ?? this.icaoCode,
      name: name ?? this.name,
      city: city ?? this.city,
      countryIso2: countryIso2 ?? this.countryIso2,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      ianaTimezone: ianaTimezone ?? this.ianaTimezone,
      dataVersion: dataVersion ?? this.dataVersion,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (iataCode.present) {
      map['iata_code'] = Variable<String>(iataCode.value);
    }
    if (icaoCode.present) {
      map['icao_code'] = Variable<String>(icaoCode.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (city.present) {
      map['city'] = Variable<String>(city.value);
    }
    if (countryIso2.present) {
      map['country_iso2'] = Variable<String>(countryIso2.value);
    }
    if (latitude.present) {
      map['latitude'] = Variable<double>(latitude.value);
    }
    if (longitude.present) {
      map['longitude'] = Variable<double>(longitude.value);
    }
    if (ianaTimezone.present) {
      map['iana_timezone'] = Variable<String>(ianaTimezone.value);
    }
    if (dataVersion.present) {
      map['data_version'] = Variable<int>(dataVersion.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AirportsCompanion(')
          ..write('iataCode: $iataCode, ')
          ..write('icaoCode: $icaoCode, ')
          ..write('name: $name, ')
          ..write('city: $city, ')
          ..write('countryIso2: $countryIso2, ')
          ..write('latitude: $latitude, ')
          ..write('longitude: $longitude, ')
          ..write('ianaTimezone: $ianaTimezone, ')
          ..write('dataVersion: $dataVersion, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$AirportDatabase extends GeneratedDatabase {
  _$AirportDatabase(QueryExecutor e) : super(e);
  $AirportDatabaseManager get managers => $AirportDatabaseManager(this);
  late final $AirportsTable airports = $AirportsTable(this);
  late final Index idxAirportsSearch = Index(
    'idx_airports_search',
    'CREATE INDEX idx_airports_search ON airports (city, name)',
  );
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [airports, idxAirportsSearch];
}

typedef $$AirportsTableCreateCompanionBuilder = AirportsCompanion Function({
  required String iataCode,
  Value<String?> icaoCode,
  required String name,
  required String city,
  required String countryIso2,
  required double latitude,
  required double longitude,
  required String ianaTimezone,
  required int dataVersion,
  Value<int> rowid,
});
typedef $$AirportsTableUpdateCompanionBuilder = AirportsCompanion Function({
  Value<String> iataCode,
  Value<String?> icaoCode,
  Value<String> name,
  Value<String> city,
  Value<String> countryIso2,
  Value<double> latitude,
  Value<double> longitude,
  Value<String> ianaTimezone,
  Value<int> dataVersion,
  Value<int> rowid,
});

class $$AirportsTableFilterComposer extends Composer<_$AirportDatabase, $AirportsTable> {
  $$AirportsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get iataCode =>
      $composableBuilder(column: $table.iataCode, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get icaoCode =>
      $composableBuilder(column: $table.icaoCode, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get city =>
      $composableBuilder(column: $table.city, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get countryIso2 =>
      $composableBuilder(column: $table.countryIso2, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get latitude =>
      $composableBuilder(column: $table.latitude, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get longitude =>
      $composableBuilder(column: $table.longitude, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get ianaTimezone =>
      $composableBuilder(column: $table.ianaTimezone, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get dataVersion =>
      $composableBuilder(column: $table.dataVersion, builder: (column) => ColumnFilters(column));
}

class $$AirportsTableOrderingComposer extends Composer<_$AirportDatabase, $AirportsTable> {
  $$AirportsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get iataCode =>
      $composableBuilder(column: $table.iataCode, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get icaoCode =>
      $composableBuilder(column: $table.icaoCode, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get city =>
      $composableBuilder(column: $table.city, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get countryIso2 =>
      $composableBuilder(column: $table.countryIso2, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get latitude =>
      $composableBuilder(column: $table.latitude, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get longitude =>
      $composableBuilder(column: $table.longitude, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get ianaTimezone =>
      $composableBuilder(column: $table.ianaTimezone, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get dataVersion =>
      $composableBuilder(column: $table.dataVersion, builder: (column) => ColumnOrderings(column));
}

class $$AirportsTableAnnotationComposer extends Composer<_$AirportDatabase, $AirportsTable> {
  $$AirportsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get iataCode =>
      $composableBuilder(column: $table.iataCode, builder: (column) => column);

  GeneratedColumn<String> get icaoCode =>
      $composableBuilder(column: $table.icaoCode, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get city =>
      $composableBuilder(column: $table.city, builder: (column) => column);

  GeneratedColumn<String> get countryIso2 =>
      $composableBuilder(column: $table.countryIso2, builder: (column) => column);

  GeneratedColumn<double> get latitude =>
      $composableBuilder(column: $table.latitude, builder: (column) => column);

  GeneratedColumn<double> get longitude =>
      $composableBuilder(column: $table.longitude, builder: (column) => column);

  GeneratedColumn<String> get ianaTimezone =>
      $composableBuilder(column: $table.ianaTimezone, builder: (column) => column);

  GeneratedColumn<int> get dataVersion =>
      $composableBuilder(column: $table.dataVersion, builder: (column) => column);
}

class $$AirportsTableTableManager
    extends
        RootTableManager<
          _$AirportDatabase,
          $AirportsTable,
          Airport,
          $$AirportsTableFilterComposer,
          $$AirportsTableOrderingComposer,
          $$AirportsTableAnnotationComposer,
          $$AirportsTableCreateCompanionBuilder,
          $$AirportsTableUpdateCompanionBuilder,
          (Airport, BaseReferences<_$AirportDatabase, $AirportsTable, Airport>),
          Airport,
          PrefetchHooks Function()
        > {
  $$AirportsTableTableManager(_$AirportDatabase db, $AirportsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$AirportsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$AirportsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$AirportsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> iataCode = const Value.absent(),
                Value<String?> icaoCode = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> city = const Value.absent(),
                Value<String> countryIso2 = const Value.absent(),
                Value<double> latitude = const Value.absent(),
                Value<double> longitude = const Value.absent(),
                Value<String> ianaTimezone = const Value.absent(),
                Value<int> dataVersion = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AirportsCompanion(
                iataCode: iataCode,
                icaoCode: icaoCode,
                name: name,
                city: city,
                countryIso2: countryIso2,
                latitude: latitude,
                longitude: longitude,
                ianaTimezone: ianaTimezone,
                dataVersion: dataVersion,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String iataCode,
                Value<String?> icaoCode = const Value.absent(),
                required String name,
                required String city,
                required String countryIso2,
                required double latitude,
                required double longitude,
                required String ianaTimezone,
                required int dataVersion,
                Value<int> rowid = const Value.absent(),
              }) => AirportsCompanion.insert(
                iataCode: iataCode,
                icaoCode: icaoCode,
                name: name,
                city: city,
                countryIso2: countryIso2,
                latitude: latitude,
                longitude: longitude,
                ianaTimezone: ianaTimezone,
                dataVersion: dataVersion,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$AirportsTable, Airport>(table),
                  BaseReferences<_$AirportDatabase, $AirportsTable, Airport>(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$AirportsTableProcessedTableManager =
    ProcessedTableManager<
      _$AirportDatabase,
      $AirportsTable,
      Airport,
      $$AirportsTableFilterComposer,
      $$AirportsTableOrderingComposer,
      $$AirportsTableAnnotationComposer,
      $$AirportsTableCreateCompanionBuilder,
      $$AirportsTableUpdateCompanionBuilder,
      (Airport, BaseReferences<_$AirportDatabase, $AirportsTable, Airport>),
      Airport,
      PrefetchHooks Function()
    >;

class $AirportDatabaseManager {
  final _$AirportDatabase _db;
  $AirportDatabaseManager(this._db);
  $$AirportsTableTableManager get airports => $$AirportsTableTableManager(_db, _db.airports);
}
