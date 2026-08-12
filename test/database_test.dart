import 'package:flutter_test/flutter_test.dart';
import 'package:ftp4/models/library_item.dart';
import 'package:ftp4/models/ride_session.dart';
import 'package:ftp4/services/database_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The v1 schema, exactly as shipped, so the migration is tested against
/// what is really on riders' phones.
const _v1LibraryItems = '''
  CREATE TABLE library_items (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL UNIQUE,
    type TEXT NOT NULL,
    file_path TEXT,
    completion_count INTEGER NOT NULL DEFAULT 0,
    best_time_seconds INTEGER,
    sha TEXT,
    metadata_json TEXT,
    preview_points TEXT
  )
''';

const _v1RideSessions = '''
  CREATE TABLE ride_sessions (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    date TEXT NOT NULL,
    file_name TEXT NOT NULL,
    type TEXT NOT NULL,
    duration_seconds INTEGER NOT NULL,
    distance_km REAL NOT NULL,
    avg_power REAL,
    np_power REAL,
    tss REAL,
    avg_hr REAL,
    avg_cadence REAL,
    avg_speed REAL,
    elevation_gain REAL,
    is_uploaded_to_strava INTEGER NOT NULL DEFAULT 0
  )
''';

Future<List<String>> _columns(Database db, String table) async {
  final rows = await db.rawQuery('PRAGMA table_info($table)');
  return rows.map((r) => r['name'] as String).toList();
}

RideSession _session(String fileName, {String? displayName}) => RideSession(
      date: DateTime(2026, 8, 8),
      fileName: fileName,
      displayName: displayName,
      type: 'route',
      durationSeconds: 1800,
      distanceKm: 12,
    );

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('v1 → v2 migration', () {
    late Database db;

    setUp(() async {
      db = await databaseFactory.openDatabase(inMemoryDatabasePath);
      await db.execute(_v1LibraryItems);
      await db.execute(_v1RideSessions);
    });

    tearDown(() => db.close());

    test('adds display_name and pr_trace in one version bump', () async {
      expect(await _columns(db, 'ride_sessions'),
          isNot(contains('display_name')));
      expect(await _columns(db, 'library_items'), isNot(contains('pr_trace')));

      await DatabaseService.migrate(db, 1, DatabaseService.dbVersion);

      expect(await _columns(db, 'ride_sessions'), contains('display_name'));
      expect(await _columns(db, 'library_items'), contains('pr_trace'));
    });

    test('keeps existing rows, with null display names', () async {
      await db.insert('ride_sessions', {
        'date': DateTime(2026, 8, 1).toIso8601String(),
        'file_name': 'route1152412195.gpx',
        'type': 'route',
        'duration_seconds': 1800,
        'distance_km': 12.0,
      });

      await DatabaseService.migrate(db, 1, DatabaseService.dbVersion);

      final rows = await db.query('ride_sessions');
      expect(rows, hasLength(1));
      expect(rows.first['file_name'], 'route1152412195.gpx');
      expect(rows.first['display_name'], isNull);
      expect(RideSession.fromMap(rows.first).title, 'route1152412195');
    });

    test('the Strava column is left alone — the table is never rebuilt',
        () async {
      await DatabaseService.migrate(db, 1, DatabaseService.dbVersion);
      expect(await _columns(db, 'ride_sessions'),
          contains('is_uploaded_to_strava'));
    });

    test('re-running from v2 is a no-op', () async {
      await DatabaseService.migrate(db, 1, DatabaseService.dbVersion);
      await DatabaseService.migrate(db, 2, DatabaseService.dbVersion);
      expect(await _columns(db, 'ride_sessions'), contains('display_name'));
    });
  });

  group('Display-name back-fill (§2)', () {
    test('old rows take the Library name for their file', () {
      final sessions = [
        _session('route1152412195.gpx'),
        _session('alpe.gpx', displayName: 'Alpe du Zwift'),
      ];
      final filled = DatabaseService.applyDisplayNames(sessions, {
        'route1152412195.gpx': 'Hillview to Holland V',
        'alpe.gpx': 'Something Else',
      });

      expect(filled[0].title, 'Hillview to Holland V');
      // A stored name always wins over the lookup.
      expect(filled[1].title, 'Alpe du Zwift');
    });

    test('a file the Library no longer has falls back to the file name', () {
      final filled =
          DatabaseService.applyDisplayNames([_session('gone.gpx')], {});
      expect(filled.single.displayName, isNull);
      expect(filled.single.title, 'gone');
    });
  });

  group('PR ownership — who gets the ghost trace (§9)', () {
    test('the first finish of a route takes the PR', () {
      expect(
        DatabaseService.isNewBest(
          type: LibraryItemType.route,
          elapsedSeconds: 2400,
          currentBestSeconds: null,
        ),
        isTrue,
      );
    });

    test('only a faster finish takes the PR', () {
      expect(
        DatabaseService.isNewBest(
          type: LibraryItemType.route,
          elapsedSeconds: 2399,
          currentBestSeconds: 2400,
        ),
        isTrue,
      );
      expect(
        DatabaseService.isNewBest(
          type: LibraryItemType.route,
          elapsedSeconds: 2400,
          currentBestSeconds: 2400,
        ),
        isFalse,
      );
      expect(
        DatabaseService.isNewBest(
          type: LibraryItemType.route,
          elapsedSeconds: 2500,
          currentBestSeconds: 2400,
        ),
        isFalse,
      );
    });

    test('structured workouts have no best time at all', () {
      expect(
        DatabaseService.isNewBest(
          type: LibraryItemType.workout,
          elapsedSeconds: 1800,
          currentBestSeconds: null,
        ),
        isFalse,
      );
    });

    test('a zero-length ride is ignored', () {
      expect(
        DatabaseService.isNewBest(
          type: LibraryItemType.route,
          elapsedSeconds: 0,
          currentBestSeconds: null,
        ),
        isFalse,
      );
    });
  });
}
