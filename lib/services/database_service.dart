import 'dart:math';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;
import '../models/library_item.dart';
import '../models/ride_session.dart';

class DatabaseService {
  /// v2 added `ride_sessions.display_name` (§2) and `library_items.pr_trace`
  /// (the ghost's PR trace) in one migration.
  static const dbVersion = 2;

  static Database? _db;

  static Future<Database> get database async {
    if (_db != null) return _db!;
    _db = await _initDb();
    return _db!;
  }

  static Future<Database> _initDb() async {
    final dbPath = await getDatabasesPath();
    final path = p.join(dbPath, 'ftp4.db');

    return openDatabase(
      path,
      version: dbVersion,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE library_items (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL UNIQUE,
            type TEXT NOT NULL,
            file_path TEXT,
            completion_count INTEGER NOT NULL DEFAULT 0,
            best_time_seconds INTEGER,
            sha TEXT,
            metadata_json TEXT,
            preview_points TEXT,
            pr_trace TEXT
          )
        ''');
        // `is_uploaded_to_strava` is dead weight kept so upgraded and fresh
        // installs share one schema: Strava support is gone and the column
        // is never read or written, but the table is never rebuilt either.
        await db.execute('''
          CREATE TABLE ride_sessions (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            date TEXT NOT NULL,
            file_name TEXT NOT NULL,
            display_name TEXT,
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
        ''');
      },
      onUpgrade: migrate,
    );
  }

  /// Schema migrations, one `if` per version so an install can jump several
  /// versions at once.
  @visibleForTesting
  static Future<void> migrate(
      Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      // §2: history rows show the route/workout name.
      await db
          .execute('ALTER TABLE ride_sessions ADD COLUMN display_name TEXT');
      // The ghost's PR trace (same version bump, one migration).
      await db.execute('ALTER TABLE library_items ADD COLUMN pr_trace TEXT');
    }
  }

  // ── Library Items ──

  static Future<int> upsertLibraryItem(LibraryItem item) async {
    final db = await database;
    return db.insert(
      'library_items',
      item.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<List<LibraryItem>> getLibraryItems(LibraryItemType type) async {
    final db = await database;
    final maps = await db.query(
      'library_items',
      where: 'type = ?',
      whereArgs: [type.name],
      orderBy: 'name ASC',
    );
    return maps.map(LibraryItem.fromMap).toList();
  }

  static Future<LibraryItem?> getLibraryItemByName(String name) async {
    final db = await database;
    final maps = await db.query(
      'library_items',
      where: 'name = ?',
      whereArgs: [name],
      limit: 1,
    );
    if (maps.isEmpty) return null;
    return LibraryItem.fromMap(maps.first);
  }

  static Future<void> updateFilePath(int id, String filePath) async {
    final db = await database;
    await db.update(
      'library_items',
      {'file_path': filePath},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  static Future<void> updateCachedPreview({
    required int id,
    required String sha,
    required String metadataJson,
    required String previewPoints,
  }) async {
    final db = await database;
    await db.update(
      'library_items',
      {
        'sha': sha,
        'metadata_json': metadataJson,
        'preview_points': previewPoints,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// True when a finished route ride beats the stored best time (or is the
  /// first one). Only then do the PR — and the ghost trace riders race
  /// against — change hands.
  ///
  /// Callers reach this only for a genuinely finished ride
  /// (`ActiveRideState.earnsCompletion`), so a half-ridden route never gets
  /// this far.
  static bool isNewBest({
    required LibraryItemType type,
    required int elapsedSeconds,
    required int? currentBestSeconds,
  }) {
    if (type != LibraryItemType.route || elapsedSeconds <= 0) return false;
    return currentBestSeconds == null || elapsedSeconds < currentBestSeconds;
  }

  /// Completion tracking: bump the library item's completion count and, for
  /// routes, record the best time.
  ///
  /// Only ever called for a ride that actually finished — a route covered to
  /// ≥ 99% of its distance, or a workout run to ≥ 99% of its planned
  /// duration (`ActiveRideState.earnsCompletion`). Half a route is not a
  /// completion and can never be a PR.
  ///
  /// [prTrace] is the ride's distance trace (§9); it is stored only when the
  /// ride sets a new best, so the ghost always belongs to the PR.
  static Future<void> recordCompletion({
    required String fileName,
    required LibraryItemType type,
    required int elapsedSeconds,
    String? prTrace,
  }) async {
    final item = await getLibraryItemByName(fileName);
    if (item == null || item.id == null) return;

    int? bestTime = item.bestTimeSeconds;
    if (type == LibraryItemType.route && elapsedSeconds > 0) {
      bestTime =
          bestTime == null ? elapsedSeconds : min(bestTime, elapsedSeconds);
    }

    final newBest = isNewBest(
      type: type,
      elapsedSeconds: elapsedSeconds,
      currentBestSeconds: item.bestTimeSeconds,
    );

    final db = await database;
    await db.update(
      'library_items',
      {
        'completion_count': item.completionCount + 1,
        'best_time_seconds': bestTime,
        if (newBest && prTrace != null) 'pr_trace': prTrace,
      },
      where: 'id = ?',
      whereArgs: [item.id],
    );
  }

  /// Revert a [recordCompletion] (post-ride Discard after a TCX export
  /// already saved the session): restore the pre-ride count, best time and
  /// ghost trace together.
  static Future<void> restoreCompletion({
    required String fileName,
    required int completionCount,
    required int? bestTimeSeconds,
    String? prTrace,
  }) async {
    final item = await getLibraryItemByName(fileName);
    if (item == null || item.id == null) return;

    final db = await database;
    await db.update(
      'library_items',
      {
        'completion_count': completionCount,
        'best_time_seconds': bestTimeSeconds,
        'pr_trace': prTrace,
      },
      where: 'id = ?',
      whereArgs: [item.id],
    );
  }

  // ── Ride Sessions ──

  static Future<int> insertSession(RideSession session) async {
    final db = await database;
    return db.insert('ride_sessions', session.toMap());
  }

  static Future<List<RideSession>> getAllSessions() async {
    final db = await database;
    final maps = await db.query(
      'ride_sessions',
      orderBy: 'date DESC',
    );
    final sessions = maps.map(RideSession.fromMap).toList();
    return _backFillDisplayNames(db, sessions);
  }

  /// Rides saved before the `display_name` column existed carry only a file
  /// name. Recover the Library's name for them at read time; whatever is
  /// still missing falls back to [RideSession.title]'s prettified file name.
  static Future<List<RideSession>> _backFillDisplayNames(
      Database db, List<RideSession> sessions) async {
    final missing = _fileNamesNeedingDisplayName(sessions);
    if (missing.isEmpty) return sessions;

    final placeholders = List.filled(missing.length, '?').join(', ');
    final rows = await db.query(
      'library_items',
      where: 'name IN ($placeholders)',
      whereArgs: missing.toList(),
    );
    if (rows.isEmpty) return sessions;

    return applyDisplayNames(sessions, {
      for (final item in rows.map(LibraryItem.fromMap))
        item.name: item.displayName
    });
  }

  static Set<String> _fileNamesNeedingDisplayName(
          List<RideSession> sessions) =>
      sessions
          .where((s) => s.displayName == null || s.displayName!.trim().isEmpty)
          .map((s) => s.fileName)
          .toSet()
        ..remove('just_ride');

  /// Fill in missing display names from [namesByFileName] (keyed by the
  /// session's file name). Sessions that already have one are untouched.
  @visibleForTesting
  static List<RideSession> applyDisplayNames(
    List<RideSession> sessions,
    Map<String, String> namesByFileName,
  ) {
    final missing = _fileNamesNeedingDisplayName(sessions);
    return [
      for (final s in sessions)
        missing.contains(s.fileName) && namesByFileName[s.fileName] != null
            ? s.copyWith(displayName: namesByFileName[s.fileName])
            : s
    ];
  }

  static Future<void> deleteSession(int id) async {
    final db = await database;
    await db.delete(
      'ride_sessions',
      where: 'id = ?',
      whereArgs: [id],
    );
  }
}
