import 'dart:convert';
import 'dart:io';
import 'package:xml/xml.dart';
import '../models/ride_file.dart';

class WorkoutParser {
  /// Parse a local file as either a JSON workout or a GPX route.
  static Future<RideFile> parseFile(String filePath) async {
    final content = await File(filePath).readAsString();
    final name = filePath.split('/').last;

    if (filePath.endsWith('.gpx')) {
      return _parseGpx(name, content);
    }
    return _parseJson(name, content);
  }

  /// Parse raw content by filename extension.
  static RideFile parseContent(String fileName, String content) {
    if (fileName.endsWith('.gpx')) {
      return _parseGpx(fileName, content);
    }
    return _parseJson(fileName, content);
  }

  /// Extract the display name from JSON metadata or GPX name element.
  static String extractDisplayName(String fileName, String content) {
    try {
      if (fileName.endsWith('.gpx')) {
        final doc = XmlDocument.parse(content);
        final nameEl = doc.findAllElements('name').firstOrNull;
        if (nameEl != null && nameEl.innerText.isNotEmpty) {
          return nameEl.innerText;
        }
      } else {
        final json = jsonDecode(content);
        final meta = json['metadata'];
        if (meta != null && meta['name'] != null) return meta['name'];
        if (json['name'] != null) return json['name'];
      }
    } catch (_) {}
    return fileName.replaceAll(RegExp(r'\.(json|gpx)$'), '');
  }

  // ── JSON Structured Workout (%FTP intervals) ──

  static RideFile _parseJson(String name, String content) {
    final json = jsonDecode(content);
    final List<dynamic> rawIntervals = json['intervals'] ?? json['blocks'] ?? [];

    final displayName = extractDisplayName(name, content);

    final intervals = rawIntervals.map((block) {
      final startPct = (block['start_ftp_pct'] as num?)?.toDouble() ??
          (block['ftp_pct'] as num?)?.toDouble() ??
          (block['power_pct'] as num?)?.toDouble() ??
          0.0;
      final endPct = (block['end_ftp_pct'] as num?)?.toDouble();
      final cadence = (block['cadence_target_rpm'] as num?)?.toInt() ??
          (block['cadence'] as num?)?.toInt();

      // Absolute watt targets (§6) — optional, and they win over %FTP when
      // present. A workout may mix the two shapes freely.
      final startW = (block['start_power_w'] as num?)?.toDouble() ??
          (block['power_w'] as num?)?.toDouble() ??
          (block['watts'] as num?)?.toDouble();
      final endW = (block['end_power_w'] as num?)?.toDouble();

      return BikeInterval(
        durationSeconds: (block['duration_seconds'] as num?)?.toInt() ??
            (block['duration'] as num?)?.toInt() ??
            (block['time'] as num?)?.toInt() ??
            0,
        startFtpPct: startPct,
        endFtpPct: endPct,
        startPowerW: startW,
        endPowerW: startW == null ? null : endW,
        cadenceTargetRpm: (cadence != null && cadence > 0) ? cadence : null,
        type: (block['type'] as String?) ?? 'active',
      );
    }).where((i) => i.durationSeconds > 0).toList();

    return RideFile(
      name: name,
      displayName: displayName,
      isRoute: false,
      intervals: intervals,
    );
  }

  // ── GPX Route ──

  static RideFile _parseGpx(String name, String content) {
    final doc = XmlDocument.parse(content);
    final displayName = extractDisplayName(name, content);
    final trkpts = doc.findAllElements('trkpt');

    final points = <GpxPoint>[];
    double cumDist = 0;

    GpxPoint? prev;
    for (final pt in trkpts) {
      final lat = double.parse(pt.getAttribute('lat')!);
      final lon = double.parse(pt.getAttribute('lon')!);
      final eleNode = pt.findElements('ele').firstOrNull;
      final ele = eleNode != null ? double.parse(eleNode.innerText) : 0.0;

      if (prev != null) {
        cumDist += RideFile.haversine(prev.lat, prev.lon, lat, lon);
      }

      final point = GpxPoint(
        lat: lat,
        lon: lon,
        elevation: ele,
        cumulativeDistanceM: cumDist,
      );
      points.add(point);
      prev = point;
    }

    final smoothed = smoothElevations(points, windowSize: 5);

    return RideFile(
      name: name,
      displayName: displayName,
      isRoute: true,
      gpxPoints: points,
      smoothedElevations: smoothed,
    );
  }

  /// Centered moving-average filter to prevent jumpy grade commands.
  static List<double> smoothElevations(List<GpxPoint> points,
      {int windowSize = 5}) {
    final raw = points.map((p) => p.elevation).toList();
    final smoothed = <double>[];
    for (var i = 0; i < raw.length; i++) {
      final start = (i - windowSize ~/ 2).clamp(0, raw.length - 1);
      final end = (i + windowSize ~/ 2 + 1).clamp(0, raw.length);
      final window = raw.sublist(start, end);
      smoothed.add(window.reduce((a, b) => a + b) / window.length);
    }
    return smoothed;
  }
}
