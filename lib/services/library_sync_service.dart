import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';
import '../models/library_item.dart';
import 'database_service.dart';
import 'elevation_service.dart';
import 'github_service.dart';
import 'workout_parser.dart';

/// Sentinel thrown when the elevation API fails, so a GPX without `<ele>`
/// tags is never cached flat with a matching sha (which would kill SIM
/// grade simulation for that route forever).
class _ElevationFetchFailure implements Exception {
  const _ElevationFetchFailure();
}

class LibrarySyncService {
  /// Bump this whenever the parser or metadata extraction logic changes
  /// to force all cached items to be re-synced.
  /// v2: absolute-watt targets (§6) — `hasAbsoluteTargets` in metadata and
  /// the watt/%FTP endpoints in the preview points.
  static const _cacheVersion = 2;

  /// Get cached items from local DB for the given type.
  static Future<List<LibraryItem>> getCached(LibraryItemType type) {
    return DatabaseService.getLibraryItems(type);
  }

  /// Sync with GitHub: compare SHAs, fetch/parse only changed files.
  /// Returns the updated list after sync completes.
  /// Calls [onProgress] with the updated list after each file is synced,
  /// so the UI can update incrementally.
  static Future<List<LibraryItem>> syncWithGitHub({
    required LibraryItemType type,
    void Function(List<LibraryItem>)? onProgress,
  }) async {
    final cloudFiles = type == LibraryItemType.workout
        ? await GitHubService.fetchWorkouts()
        : await GitHubService.fetchRoutes();

    final result = <LibraryItem>[];

    for (final file in cloudFiles) {
      final existing = await DatabaseService.getLibraryItemByName(file.name);

      if (existing != null &&
          existing.sha == file.sha &&
          existing.hasCachedPreview &&
          existing.sha != null &&
          _cachedVersionMatches(existing) &&
          existing.filePath != null &&
          File(existing.filePath!).existsSync()) {
        result.add(existing);
        continue;
      }

      // SHA changed or no cached preview -- fetch and parse
      try {
        var content =
            await GitHubService.downloadFileContent(file.downloadUrl);

        // GPX files without <ele> tags: fetch elevation from DEM API.
        // A failed fetch throws into the catch below so a flat route is
        // never cached with a matching sha (the next sync retries).
        if (file.name.endsWith('.gpx')) {
          content = await _augmentGpxWithElevation(content);
        }

        final metadata = _extractMetadata(file.name, content);
        final preview = _extractPreviewPoints(file.name, content);

        // Always recompute the save path from the current documents
        // directory: iOS moves the app container on every update, so a
        // stored absolute path can go stale.
        final filePath = await _saveFile(file.name, content, type);

        final item = LibraryItem(
          id: existing?.id,
          name: file.name,
          type: type,
          filePath: filePath,
          completionCount: existing?.completionCount ?? 0,
          bestTimeSeconds: existing?.bestTimeSeconds,
          // Carried over explicitly: the upsert replaces the whole row.
          prTrace: existing?.prTrace,
          sha: file.sha,
          metadataJson: jsonEncode(metadata),
          previewPoints: jsonEncode(preview),
        );

        await DatabaseService.upsertLibraryItem(item);
        final saved = await DatabaseService.getLibraryItemByName(file.name);
        result.add(saved ?? item);
      } catch (_) {
        // If fetch fails, keep existing or add a stub
        result.add(existing ?? LibraryItem(name: file.name, type: type));
      }

      onProgress?.call(List.unmodifiable(result));
    }

    return result;
  }

  static bool _cachedVersionMatches(LibraryItem item) {
    if (item.metadataJson == null) return false;
    try {
      final meta = jsonDecode(item.metadataJson!) as Map<String, dynamic>;
      return meta['_v'] == _cacheVersion;
    } catch (_) {
      return false;
    }
  }

  /// If the GPX content has no elevation tags, fetch elevation data
  /// from the Open-Elevation API and inject it into the XML.
  ///
  /// Throws [_ElevationFetchFailure] when the API fails (timeout, 429,
  /// non-200): the caller must treat the sync as failed for this file
  /// rather than cache a permanently-flat route. Malformed GPX is NOT a
  /// failure — the original content is returned and the parser deals
  /// with it downstream.
  static Future<String> _augmentGpxWithElevation(String content) async {
    try {
      final doc = XmlDocument.parse(content);
      final trkpts = doc.findAllElements('trkpt').toList();
      if (trkpts.isEmpty) return content;

      // Check if any point already has elevation
      final hasEle = trkpts.any((pt) => pt.findElements('ele').isNotEmpty);
      if (hasEle) return content;

      // Extract coordinates
      final coords = trkpts.map((pt) {
        final lat = double.parse(pt.getAttribute('lat')!);
        final lon = double.parse(pt.getAttribute('lon')!);
        return (lat: lat, lon: lon);
      }).toList();

      final elevations = await ElevationService.fetchElevations(coords);
      if (elevations == null) {
        throw const _ElevationFetchFailure();
      }

      // Inject <ele> into each trkpt
      for (var i = 0; i < trkpts.length && i < elevations.length; i++) {
        trkpts[i].children.add(
          XmlElement(XmlName('ele'), [], [
            XmlText(elevations[i].toStringAsFixed(1)),
          ]),
        );
      }

      return doc.toXmlString(pretty: true);
    } on _ElevationFetchFailure {
      rethrow;
    } catch (_) {
      return content;
    }
  }

  static Future<String> _saveFile(
      String name, String content, LibraryItemType type) async {
    final dir = await getApplicationDocumentsDirectory();
    final subDir = type == LibraryItemType.workout ? 'workouts' : 'routes';
    final folder = Directory(p.join(dir.path, subDir));
    if (!folder.existsSync()) folder.createSync(recursive: true);
    final filePath = p.join(folder.path, name);
    await File(filePath).writeAsString(content);
    return filePath;
  }

  /// Extract metadata map from file content.
  static Map<String, dynamic> _extractMetadata(
      String fileName, String content) {
    try {
      if (fileName.endsWith('.gpx')) {
        final rf = WorkoutParser.parseContent(fileName, content);
        final distKm = rf.totalDistanceM / 1000;
        final displayName =
            WorkoutParser.extractDisplayName(fileName, content);
        double elevGain = 0;
        if (rf.gpxPoints != null && rf.gpxPoints!.length >= 2) {
          for (var i = 1; i < rf.gpxPoints!.length; i++) {
            final d =
                rf.gpxPoints![i].elevation - rf.gpxPoints![i - 1].elevation;
            if (d > 0) elevGain += d;
          }
        }
        return {
          '_v': _cacheVersion,
          'name': displayName,
          'distanceKm': double.parse(distKm.toStringAsFixed(2)),
          'elevationGain': elevGain.round(),
          'pointCount': rf.gpxPoints?.length ?? 0,
        };
      } else {
        final json = jsonDecode(content);
        final meta = json['metadata'] as Map<String, dynamic>?;
        final rf = WorkoutParser.parseContent(fileName, content);
        final displayName =
            WorkoutParser.extractDisplayName(fileName, content);

        // A workout written in absolute watts has no %FTP of its own: its
        // peak, IF and TSS only exist relative to a rider's FTP, so they are
        // computed at display time instead of cached here.
        final hasAbsolute =
            meta?['has_absolute_targets'] == true || rf.hasAbsoluteTargets;
        final intervals = rf.intervals ?? const [];
        final maxFtpPct = intervals.isEmpty
            ? 0.0
            : intervals.map((i) => i.maxPct()).reduce((a, b) => a > b ? a : b);

        return {
          '_v': _cacheVersion,
          'name': displayName,
          'description': meta?['description'] as String?,
          'totalDurationSeconds':
              (meta?['total_duration_seconds'] as num?)?.toInt() ??
                  rf.totalDurationSeconds,
          'intensityFactor': hasAbsolute
              ? null
              : (meta?['intensity_factor'] as num?)?.toDouble(),
          'tssEstimate':
              hasAbsolute ? null : (meta?['tss_estimate'] as num?)?.toDouble(),
          'maxFtpPct': hasAbsolute
              ? null
              : (meta?['max_ftp_pct'] as num?)?.toDouble() ??
                  double.parse(maxFtpPct.toStringAsFixed(1)),
          'hasAbsoluteTargets': hasAbsolute,
          'intervalCount': intervals.length,
        };
      }
    } catch (_) {
      return {
        '_v': _cacheVersion,
        'name': fileName.replaceAll(RegExp(r'\.(json|gpx)$'), ''),
      };
    }
  }

  /// Extract simplified preview points for CustomPaint.
  /// JSON: one [BikeInterval.toPreviewPoint] map per interval.
  /// GPX: list of [lat, lon] pairs, downsampled to ~80 points max.
  static List<dynamic> _extractPreviewPoints(
      String fileName, String content) {
    try {
      if (fileName.endsWith('.gpx')) {
        final rf = WorkoutParser.parseContent(fileName, content);
        final pts = rf.gpxPoints ?? [];
        if (pts.isEmpty) return [];

        final step = pts.length <= 80 ? 1 : (pts.length / 80).ceil();
        final sampled = <List<double>>[];
        for (var i = 0; i < pts.length; i += step) {
          sampled.add([
            double.parse(pts[i].lat.toStringAsFixed(6)),
            double.parse(pts[i].lon.toStringAsFixed(6)),
          ]);
        }
        // Always include last point
        if (sampled.isEmpty ||
            sampled.last[0] != pts.last.lat ||
            sampled.last[1] != pts.last.lon) {
          sampled.add([
            double.parse(pts.last.lat.toStringAsFixed(6)),
            double.parse(pts.last.lon.toStringAsFixed(6)),
          ]);
        }
        return sampled;
      } else {
        final rf = WorkoutParser.parseContent(fileName, content);
        final intervals = rf.intervals ?? [];
        return intervals.map((i) => i.toPreviewPoint()).toList();
      }
    } catch (_) {
      return [];
    }
  }
}
