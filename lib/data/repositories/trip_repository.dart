import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:jetlag_manager/core/time/dst_validation.dart';
import 'package:jetlag_manager/data/db/app_database.dart';
import 'package:jetlag_manager/data/repositories/repository_support.dart';

/// Input for creating/updating a trip row (`trips`, §3.2), minus the
/// server-managed revision and timestamps.
class TripUpsert {
  const new({
    required this.profileId,
    required this.title,
    required this.status,
    required this.homeIanaTz,
    this.id,
  });

  /// Null generates a UUIDv7 on create; ignored by
  /// [TripRepository.updateTrip], which keys off its own id argument.
  final String? id;
  final String profileId;
  final String title;

  /// DRAFT | UPCOMING | ACTIVE | COMPLETED | ARCHIVED (column CHECK).
  final String status;
  final String homeIanaTz;
}

/// One leg to persist. Wraps the Task 6 [ResolvedLeg] (wall strings + UTC
/// instants + offsets + tzdata stamp, FR-04 dual-store) with the optional
/// offline carrier/flight fields and the leg status.
class LegUpsert {
  const new({
    required this.legOrder,
    required this.resolved,
    this.id,
    this.carrierIata,
    this.flightNumber,
    this.status = 'SCHEDULED',
  });

  /// Null generates a UUIDv7; replaced legs always get fresh ids on
  /// leg replacement (ids are not stable across an itinerary rewrite).
  final String? id;
  final int legOrder;
  final ResolvedLeg resolved;
  final String? carrierIata;
  final String? flightNumber;

  /// SCHEDULED | DELAYED | CANCELED (column CHECK).
  final String status;
}

/// Trip + flight-leg persistence with soft-delete tombstones, revision
/// bumps and transactional sync-outbox enqueue (§3.2, FR-03/FR-07).
class TripRepository {
  new(AppDatabase db, {NowUtcMsProvider? nowUtcMs, IdGenerator? newId})
    : _db = db,
      _outbox = OutboxWriter(db, nowUtcMs: nowUtcMs, newId: newId),
      _newId = newId ?? newUuidV7;

  final AppDatabase _db;
  final OutboxWriter _outbox;
  final IdGenerator _newId;

  /// Creates a trip (revision 1) together with [legs] (ordered by
  /// `leg_order` on read) and its TRIP/UPSERT outbox row, all in one
  /// transaction. Throws if the profile does not exist (FK) or a leg
  /// violates a CHECK — in which case nothing is persisted.
  Future<Trip> createTrip(TripUpsert value, {List<LegUpsert> legs = const []}) {
    return _db.transaction(() async {
      final now = _outbox.now();
      final id = value.id ?? _newId();
      await _db
          .into(_db.trips)
          .insert(
            TripsCompanion.insert(
              id: id,
              profileId: value.profileId,
              title: value.title,
              status: value.status,
              homeIanaTz: value.homeIanaTz,
              createdAtUtcMs: now,
              updatedAtUtcMs: now,
            ),
          );
      await _insertLegs(id, legs, now);
      final stored = (await getById(id, includeDeleted: true))!;
      await _enqueueUpsert(stored);
      return stored;
    });
  }

  /// Updates trip fields (revision +1, `updated_at` = now) and, when [legs]
  /// is non-null, atomically replaces the whole leg set — all in one
  /// transaction with the TRIP/UPSERT outbox row. Throws [StateError] when
  /// the trip is missing or soft-deleted.
  Future<Trip> updateTrip(String id, TripUpsert value, {List<LegUpsert>? legs}) {
    return _db.transaction(() async {
      final existing = await _requireActiveTrip(id);
      final now = _outbox.now();
      await (_db.update(_db.trips)..where((row) => row.id.equals(id))).write(
        TripsCompanion(
          profileId: Value(value.profileId),
          title: Value(value.title),
          status: Value(value.status),
          homeIanaTz: Value(value.homeIanaTz),
          revision: Value(existing.revision + 1),
          updatedAtUtcMs: Value(now),
        ),
      );
      if (legs != null) {
        await (_db.delete(_db.flightLegs)..where((row) => row.tripId.equals(id))).go();
        await _insertLegs(id, legs, now);
      }
      final stored = (await getById(id, includeDeleted: true))!;
      await _enqueueUpsert(stored);
      return stored;
    });
  }

  /// Soft-deletes a trip: sets `deleted_at_utc_ms`, bumps revision and
  /// enqueues TRIP/DELETE. The row (and its legs/plans) remain until a hard
  /// delete (DB-level cascade) removes them after sync. Throws [StateError]
  /// when the trip is missing or already soft-deleted.
  Future<Trip> softDelete(String id) {
    return _db.transaction(() async {
      final existing = await _requireActiveTrip(id);
      final now = _outbox.now();
      await (_db.update(_db.trips)..where((row) => row.id.equals(id))).write(
        TripsCompanion(
          revision: Value(existing.revision + 1),
          updatedAtUtcMs: Value(now),
          deletedAtUtcMs: Value(now),
        ),
      );
      final stored = (await getById(id, includeDeleted: true))!;
      await _outbox.enqueue(
        entityType: 'TRIP',
        entityId: id,
        operation: 'DELETE',
        payloadJson: jsonEncode(await _payloadJson(stored)),
      );
      return stored;
    });
  }

  /// The trip with [id]; soft-deleted trips are hidden unless
  /// [includeDeleted] is true (sync tombstone inspection).
  Future<Trip?> getById(String id, {bool includeDeleted = false}) {
    final query = _db.select(_db.trips)..where((row) => row.id.equals(id));
    if (!includeDeleted) {
      query.where((row) => row.deletedAtUtcMs.isNull());
    }
    return query.getSingleOrNull();
  }

  /// All non-deleted trips, oldest first.
  Future<List<Trip>> listActive() {
    return (_db.select(_db.trips)
          ..where((row) => row.deletedAtUtcMs.isNull())
          ..orderBy([(row) => OrderingTerm.asc(row.createdAtUtcMs)]))
        .get();
  }

  /// Reactive list of non-deleted trips (soft-deleted excluded).
  Stream<List<Trip>> watchActiveTrips() {
    return (_db.select(_db.trips)
          ..where((row) => row.deletedAtUtcMs.isNull())
          ..orderBy([(row) => OrderingTerm.asc(row.createdAtUtcMs)]))
        .watch();
  }

  /// Reactive single trip; emits null when missing or soft-deleted.
  Stream<Trip?> watchTrip(String id) {
    return (_db.select(
      _db.trips,
    )..where((row) => row.id.equals(id) & row.deletedAtUtcMs.isNull())).watchSingleOrNull();
  }

  /// Legs of [tripId] ordered by `leg_order`.
  Future<List<FlightLeg>> getLegsForTrip(String tripId) {
    return (_db.select(_db.flightLegs)
          ..where((row) => row.tripId.equals(tripId))
          ..orderBy([(row) => OrderingTerm.asc(row.legOrder)]))
        .get();
  }

  Future<Trip> _requireActiveTrip(String id) async {
    final trip = await getById(id);
    if (trip == null) {
      throw StateError('trip $id not found or soft-deleted');
    }
    return trip;
  }

  Future<void> _insertLegs(String tripId, List<LegUpsert> legs, int now) async {
    for (final leg in legs) {
      final resolved = leg.resolved;
      await _db
          .into(_db.flightLegs)
          .insert(
            FlightLegsCompanion.insert(
              id: leg.id ?? _newId(),
              tripId: tripId,
              legOrder: leg.legOrder,
              carrierIata: Value(leg.carrierIata),
              flightNumber: Value(leg.flightNumber),
              originIata: resolved.originIata,
              destIata: resolved.destIata,
              depLocalWall: resolved.depWall,
              arrLocalWall: resolved.arrWall,
              depUtcMs: resolved.depUtcMs,
              arrUtcMs: resolved.arrUtcMs,
              depTzOffsetMin: resolved.depTzOffsetMin,
              arrTzOffsetMin: resolved.arrTzOffsetMin,
              tzdataVersion: resolved.tzdataVersion,
              status: Value(leg.status),
              updatedAtUtcMs: now,
            ),
          );
    }
  }

  Future<void> _enqueueUpsert(Trip trip) async {
    await _outbox.enqueue(
      entityType: 'TRIP',
      entityId: trip.id,
      operation: 'UPSERT',
      payloadJson: jsonEncode(await _payloadJson(trip)),
    );
  }

  /// Outbox payload snapshot (I7): the trip row PLUS its legs at mutation
  /// time, so a queued mutation always carries the legs of its own
  /// revision — later local edits cannot leak into earlier queued
  /// mutations (the sync service prefers this snapshot, falling back to
  /// the legs table only for legacy rows enqueued before this shape).
  Future<Map<String, dynamic>> _payloadJson(Trip trip) async {
    final legs = await getLegsForTrip(trip.id);
    return <String, dynamic>{
      ...trip.toJson(),
      'legs': [for (final leg in legs) leg.toJson()],
    };
  }
}
