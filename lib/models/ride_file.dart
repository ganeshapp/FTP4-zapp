import 'dart:math';

/// A single interval block in a structured workout.
///
/// Targets are normally a percentage of the rider's FTP, but a block may
/// instead carry **absolute watts** (§6) — the ramp test needs to climb past
/// the FTP you have not measured yet. When absolute watts are present they
/// win; otherwise %FTP × FTP is used.
class BikeInterval {
  final int durationSeconds;
  final double startFtpPct;
  final double endFtpPct;

  /// Absolute watt target at the start of the block, or null for a %FTP
  /// block.
  final double? startPowerW;

  /// Absolute watt target at the end of the block (equal to [startPowerW]
  /// for a flat block).
  final double? endPowerW;

  final int? cadenceTargetRpm;
  final String type;

  const BikeInterval({
    required this.durationSeconds,
    required this.startFtpPct,
    double? endFtpPct,
    this.startPowerW,
    double? endPowerW,
    this.cadenceTargetRpm,
    this.type = 'active',
  })  : endFtpPct = endFtpPct ?? startFtpPct,
        endPowerW = endPowerW ?? startPowerW;

  /// True when the block's target is fixed watts rather than a %FTP.
  bool get isAbsolute => startPowerW != null;

  /// Absolute watt target at a given fraction (0.0 = start, 1.0 = end), or
  /// null for a %FTP block.
  double? wattsAt(double t) {
    final start = startPowerW;
    if (start == null) return null;
    final end = endPowerW ?? start;
    return start + (end - start) * t.clamp(0.0, 1.0);
  }

  /// The watts to command at a given fraction: absolute targets win,
  /// otherwise %FTP × [ftp].
  int targetWattsAt(double t, int ftp) {
    final absolute = wattsAt(t);
    if (absolute != null) return absolute.round();
    return (pctAt(t) / 100 * ftp).round();
  }

  /// Linearly interpolate %FTP at a given fraction (0.0 = start, 1.0 = end).
  /// Absolute blocks have no %FTP of their own, so pass the rider's [ftp] to
  /// derive one (that is what keeps zone colours meaningful); without it
  /// they read 0%.
  double pctAt(double t, {int? ftp}) {
    final absolute = wattsAt(t);
    if (absolute != null) {
      if (ftp == null || ftp <= 0) return 0;
      return absolute / ftp * 100;
    }
    return startFtpPct + (endFtpPct - startFtpPct) * t.clamp(0.0, 1.0);
  }

  /// Average %FTP over the block (used for zone-colored previews).
  double avgPct({int? ftp}) => pctAt(0.5, ftp: ftp);

  /// Highest %FTP touched by the block.
  double maxPct({int? ftp}) => max(pctAt(0, ftp: ftp), pctAt(1, ftp: ftp));

  /// Compact form cached in `library_items.preview_points` so cards render
  /// instantly: duration, average %FTP, type, the %FTP endpoints and — for
  /// absolute blocks — the watt endpoints.
  Map<String, dynamic> toPreviewPoint() => {
        'd': durationSeconds,
        'p': double.parse(avgPct().toStringAsFixed(1)),
        't': type,
        'p0': startFtpPct,
        'p1': endFtpPct,
        if (startPowerW != null) 'w0': startPowerW,
        if (endPowerW != null) 'w1': endPowerW,
      };

  /// Inverse of [toPreviewPoint]. Tolerates previews cached before the watt
  /// endpoints existed (`p0`/`p1` fall back to the average `p`).
  factory BikeInterval.fromPreviewPoint(Map<dynamic, dynamic> point) {
    final avg = (point['p'] as num?)?.toDouble() ?? 0;
    return BikeInterval(
      durationSeconds: (point['d'] as num?)?.toInt() ?? 0,
      startFtpPct: (point['p0'] as num?)?.toDouble() ?? avg,
      endFtpPct: (point['p1'] as num?)?.toDouble() ?? avg,
      startPowerW: (point['w0'] as num?)?.toDouble(),
      endPowerW: (point['w1'] as num?)?.toDouble(),
      type: (point['t'] as String?) ?? 'active',
    );
  }
}

/// Planned-workout numbers for library cards and sheets.
///
/// Computed exactly like the web builder: the mean square of a ramp from
/// intensity `a` to `c` is `(a² + ac + c²)/3`, so ramps count properly.
/// IF and TSS only mean something relative to an FTP, so a workout written
/// in absolute watts is measured against the rider's current FTP.
class WorkoutStats {
  final int totalDurationSeconds;
  final double intensityFactor;
  final double tss;

  const WorkoutStats({
    required this.totalDurationSeconds,
    required this.intensityFactor,
    required this.tss,
  });

  factory WorkoutStats.forIntervals(List<BikeInterval> intervals, int ftp) {
    var totalTime = 0;
    var sumMeanSquare = 0.0;
    for (final block in intervals) {
      final d = block.durationSeconds;
      if (d <= 0) continue;
      final a = block.pctAt(0, ftp: ftp) / 100;
      final c = block.pctAt(1, ftp: ftp) / 100;
      totalTime += d;
      sumMeanSquare += d * ((a * a + a * c + c * c) / 3);
    }
    if (totalTime <= 0) {
      return const WorkoutStats(
          totalDurationSeconds: 0, intensityFactor: 0, tss: 0);
    }
    return WorkoutStats(
      totalDurationSeconds: totalTime,
      intensityFactor: sqrt(sumMeanSquare / totalTime),
      tss: sumMeanSquare / 3600 * 100,
    );
  }
}

/// A single point along a GPX route.
class GpxPoint {
  final double lat;
  final double lon;
  final double elevation;
  final double cumulativeDistanceM;

  const GpxPoint({
    required this.lat,
    required this.lon,
    required this.elevation,
    required this.cumulativeDistanceM,
  });
}

/// Parsed ride file — either a structured workout (JSON) or a route (GPX).
class RideFile {
  final String name;
  final String displayName;
  final bool isRoute;

  /// Non-null for structured workouts.
  final List<BikeInterval>? intervals;

  /// Non-null for GPX routes.
  final List<GpxPoint>? gpxPoints;

  /// Smoothed elevation values aligned to [gpxPoints]
  /// (used ONLY for grade commands, never for telemetry altitude).
  final List<double>? smoothedElevations;

  const RideFile({
    required this.name,
    required this.displayName,
    required this.isRoute,
    this.intervals,
    this.gpxPoints,
    this.smoothedElevations,
  });

  /// Total planned duration for structured workouts.
  int get totalDurationSeconds =>
      intervals?.fold<int>(0, (sum, i) => sum + i.durationSeconds) ?? 0;

  /// True when any block targets absolute watts (§6) — such a workout has no
  /// meaningful IF/TSS until an FTP is known.
  bool get hasAbsoluteTargets =>
      intervals?.any((i) => i.isAbsolute) ?? false;

  /// Total route distance for GPX.
  double get totalDistanceM =>
      (gpxPoints != null && gpxPoints!.isNotEmpty)
          ? gpxPoints!.last.cumulativeDistanceM
          : 0;

  /// Haversine distance between two GPS coordinates in meters.
  static double haversine(double lat1, double lon1, double lat2, double lon2) {
    const R = 6371000.0;
    final dLat = _rad(lat2 - lat1);
    final dLon = _rad(lon2 - lon1);
    final a = sin(dLat / 2) * sin(dLat / 2) +
        cos(_rad(lat1)) * cos(_rad(lat2)) * sin(dLon / 2) * sin(dLon / 2);
    return R * 2 * atan2(sqrt(a), sqrt(1 - a));
  }

  static double _rad(double deg) => deg * pi / 180;

  /// Interpolate raw elevation (meters) along the route for a given distance.
  double? interpolateElevation(double distanceM) {
    if (gpxPoints == null || gpxPoints!.length < 2) return null;
    final pts = gpxPoints!;

    if (distanceM <= 0) return pts.first.elevation;
    if (distanceM >= pts.last.cumulativeDistanceM) {
      return pts.last.elevation;
    }

    for (var i = 0; i < pts.length - 1; i++) {
      if (pts[i + 1].cumulativeDistanceM >= distanceM) {
        final segLen =
            pts[i + 1].cumulativeDistanceM - pts[i].cumulativeDistanceM;
        if (segLen <= 0) return pts[i].elevation;
        final t = (distanceM - pts[i].cumulativeDistanceM) / segLen;
        return pts[i].elevation +
            (pts[i + 1].elevation - pts[i].elevation) * t;
      }
    }
    return pts.last.elevation;
  }

  /// Interpolate virtual lat/lon position along the route for a given
  /// distance. Holds the last position when the distance runs past the end.
  (double lat, double lon)? interpolatePosition(double distanceM) {
    if (gpxPoints == null || gpxPoints!.length < 2) return null;
    final pts = gpxPoints!;

    if (distanceM <= 0) return (pts.first.lat, pts.first.lon);
    if (distanceM >= pts.last.cumulativeDistanceM) {
      return (pts.last.lat, pts.last.lon);
    }

    for (var i = 0; i < pts.length - 1; i++) {
      if (pts[i + 1].cumulativeDistanceM >= distanceM) {
        final segLen =
            pts[i + 1].cumulativeDistanceM - pts[i].cumulativeDistanceM;
        if (segLen <= 0) return (pts[i].lat, pts[i].lon);
        final t = (distanceM - pts[i].cumulativeDistanceM) / segLen;
        return (
          pts[i].lat + (pts[i + 1].lat - pts[i].lat) * t,
          pts[i].lon + (pts[i + 1].lon - pts[i].lon) * t,
        );
      }
    }
    return (pts.last.lat, pts.last.lon);
  }
}
