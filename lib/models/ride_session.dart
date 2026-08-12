/// One saved ride, as stored in the `ride_sessions` table.
class RideSession {
  final int? id;
  final DateTime date;
  final String fileName;

  /// The name the Library shows (e.g. `Hillview to Holland V`), saved with
  /// every new session. Null for rows written before the `display_name`
  /// column existed — [DatabaseService.getAllSessions] back-fills those
  /// from `library_items`, and [title] prettifies whatever is left.
  final String? displayName;

  final String type; // 'workout' | 'route' | 'free'
  final int durationSeconds;
  final double distanceKm;
  final double? avgPower;
  final double? npPower;
  final double? tss;
  final double? avgHr;
  final double? avgCadence;
  final double? avgSpeed;
  final double? elevationGain;

  const RideSession({
    this.id,
    required this.date,
    required this.fileName,
    this.displayName,
    required this.type,
    required this.durationSeconds,
    required this.distanceKm,
    this.avgPower,
    this.npPower,
    this.tss,
    this.avgHr,
    this.avgCadence,
    this.avgSpeed,
    this.elevationGain,
  });

  /// Name for history rows, export file names and the post-ride title:
  /// the stored display name, else the file name prettified (extension
  /// stripped, `_` → space).
  String get title {
    final stored = displayName;
    if (stored != null && stored.trim().isNotEmpty) return stored.trim();
    if (fileName == 'just_ride') return 'Just Ride';
    return fileName
        .replaceAll(RegExp(r'\.(json|gpx)$'), '')
        .replaceAll('_', ' ');
  }

  RideSession copyWith({String? displayName}) {
    return RideSession(
      id: id,
      date: date,
      fileName: fileName,
      displayName: displayName ?? this.displayName,
      type: type,
      durationSeconds: durationSeconds,
      distanceKm: distanceKm,
      avgPower: avgPower,
      npPower: npPower,
      tss: tss,
      avgHr: avgHr,
      avgCadence: avgCadence,
      avgSpeed: avgSpeed,
      elevationGain: elevationGain,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      'date': date.toIso8601String(),
      'file_name': fileName,
      'display_name': displayName,
      'type': type,
      'duration_seconds': durationSeconds,
      'distance_km': distanceKm,
      'avg_power': avgPower,
      'np_power': npPower,
      'tss': tss,
      'avg_hr': avgHr,
      'avg_cadence': avgCadence,
      'avg_speed': avgSpeed,
      'elevation_gain': elevationGain,
    };
  }

  factory RideSession.fromMap(Map<String, dynamic> map) {
    return RideSession(
      id: map['id'] as int?,
      date: DateTime.parse(map['date'] as String),
      fileName: map['file_name'] as String,
      displayName: map['display_name'] as String?,
      type: map['type'] as String,
      durationSeconds: map['duration_seconds'] as int,
      distanceKm: (map['distance_km'] as num).toDouble(),
      avgPower: (map['avg_power'] as num?)?.toDouble(),
      npPower: (map['np_power'] as num?)?.toDouble(),
      tss: (map['tss'] as num?)?.toDouble(),
      avgHr: (map['avg_hr'] as num?)?.toDouble(),
      avgCadence: (map['avg_cadence'] as num?)?.toDouble(),
      avgSpeed: (map['avg_speed'] as num?)?.toDouble(),
      elevationGain: (map['elevation_gain'] as num?)?.toDouble(),
    );
  }
}
