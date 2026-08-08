import 'dart:math';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;
import '../models/library_item.dart';
import '../models/ride_session.dart';

class DatabaseService {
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
      version: 1,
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
            preview_points TEXT
          )
        ''');
        await db.execute('''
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
        ''');
      },
    );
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

  /// Completion tracking: bump the library item's completion count and, for
  /// routes that were actually completed, record the best time.
  static Future<void> recordCompletion({
    required String fileName,
    required LibraryItemType type,
    required int elapsedSeconds,
    bool routeCompleted = false,
  }) async {
    final item = await getLibraryItemByName(fileName);
    if (item == null || item.id == null) return;

    int? bestTime = item.bestTimeSeconds;
    if (type == LibraryItemType.route && routeCompleted && elapsedSeconds > 0) {
      bestTime =
          bestTime == null ? elapsedSeconds : min(bestTime, elapsedSeconds);
    }

    final db = await database;
    await db.update(
      'library_items',
      {
        'completion_count': item.completionCount + 1,
        'best_time_seconds': bestTime,
      },
      where: 'id = ?',
      whereArgs: [item.id],
    );
  }

  /// Revert a [recordCompletion] (post-ride Discard after Upload-to-Strava
  /// already saved the session): restore the pre-ride count and best time.
  static Future<void> restoreCompletion({
    required String fileName,
    required int completionCount,
    required int? bestTimeSeconds,
  }) async {
    final item = await getLibraryItemByName(fileName);
    if (item == null || item.id == null) return;

    final db = await database;
    await db.update(
      'library_items',
      {
        'completion_count': completionCount,
        'best_time_seconds': bestTimeSeconds,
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
    return maps.map(RideSession.fromMap).toList();
  }

  static Future<void> markUploadedToStrava(int id) async {
    final db = await database;
    await db.update(
      'ride_sessions',
      {'is_uploaded_to_strava': 1},
      where: 'id = ?',
      whereArgs: [id],
    );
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
