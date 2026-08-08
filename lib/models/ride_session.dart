/// One saved ride, as stored in the `ride_sessions` table.
class RideSession {
  final int? id;
  final DateTime date;
  final String fileName;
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
  final bool isUploadedToStrava;

  const RideSession({
    this.id,
    required this.date,
    required this.fileName,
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
    this.isUploadedToStrava = false,
  });

  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      'date': date.toIso8601String(),
      'file_name': fileName,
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
      'is_uploaded_to_strava': isUploadedToStrava ? 1 : 0,
    };
  }

  factory RideSession.fromMap(Map<String, dynamic> map) {
    return RideSession(
      id: map['id'] as int?,
      date: DateTime.parse(map['date'] as String),
      fileName: map['file_name'] as String,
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
      isUploadedToStrava: (map['is_uploaded_to_strava'] as int?) == 1,
    );
  }
}
