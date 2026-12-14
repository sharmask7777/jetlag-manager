import 'package:drift/drift.dart';
import 'package:jetlag_manager/data/db/airport_database.dart';

/// Read queries over the bundled §3.1 airport reference database. The
/// repository never writes: the underlying file is opened read-only
/// (see `AirportDatabase.forFile`).
class AirportRepository {
  new(this._db);

  final AirportDatabase _db;

  /// Looks up an airport by 3-letter IATA code (case/whitespace-insensitive).
  /// Returns null for unknown codes — including malformed input — so callers
  /// can fall back to manual entry (FR-03) instead of crashing.
  Future<Airport?> byIata(String iata) async {
    final normalized = iata.trim().toUpperCase();
    if (normalized.length != 3) {
      return null;
    }
    return await (_db.select(
      _db.airports,
    )..where((row) => row.iataCode.equals(normalized))).getSingleOrNull();
  }

  /// Prefix search over city and airport name (case-insensitive via SQLite
  /// `LIKE`), ordered by city then name. `%`, `_` and `\` in [prefix] are
  /// escaped so user input is always matched literally. An empty prefix
  /// lists airports alphabetically up to [limit].
  Future<List<Airport>> search(String prefix, {int limit = 20}) {
    final pattern = '${_escapeLike(prefix.trim())}%';
    final query = _db.select(_db.airports)
      ..where(
        (row) =>
            row.city.like(pattern, escapeChar: r'\') | row.name.like(pattern, escapeChar: r'\'),
      )
      ..orderBy([(row) => OrderingTerm.asc(row.city), (row) => OrderingTerm.asc(row.name)])
      ..limit(limit);
    return query.get();
  }

  String _escapeLike(String input) {
    return input.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_');
  }
}
