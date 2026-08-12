import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:ftp4/models/library_item.dart';
import 'package:ftp4/models/ride_file.dart';
import 'package:ftp4/models/ride_session.dart';

void main() {
  group('BikeInterval', () {
    test('pctAt lerps linearly and clamps', () {
      const ramp = BikeInterval(
          durationSeconds: 600, startFtpPct: 40, endFtpPct: 65);
      expect(ramp.pctAt(0), 40);
      expect(ramp.pctAt(0.5), closeTo(52.5, 0.001));
      expect(ramp.pctAt(1), 65);
      expect(ramp.pctAt(-1), 40); // clamp low
      expect(ramp.pctAt(2), 65); // clamp high
    });

    test('flat block when end is omitted', () {
      const flat = BikeInterval(durationSeconds: 300, startFtpPct: 90);
      expect(flat.endFtpPct, 90);
      expect(flat.pctAt(0.7), 90);
      expect(flat.avgPct(), 90);
      expect(flat.maxPct(), 90);
    });

    test('avg and max %FTP for previews', () {
      const ramp = BikeInterval(
          durationSeconds: 60, startFtpPct: 100, endFtpPct: 60);
      expect(ramp.avgPct(), 80);
      expect(ramp.maxPct(), 100);
    });
  });

  group('BikeInterval absolute watts (§6)', () {
    test('%FTP blocks scale from FTP', () {
      const block = BikeInterval(durationSeconds: 60, startFtpPct: 90);
      expect(block.isAbsolute, isFalse);
      expect(block.wattsAt(0.5), isNull);
      expect(block.targetWattsAt(0, 200), 180);
      expect(block.targetWattsAt(1, 250), 225);
    });

    test('absolute watts win over %FTP and ignore the rider FTP', () {
      const step = BikeInterval(
        durationSeconds: 60,
        startFtpPct: 50, // present but irrelevant
        startPowerW: 240,
      );
      expect(step.isAbsolute, isTrue);
      expect(step.endPowerW, 240); // flat when end omitted
      expect(step.targetWattsAt(0, 200), 240);
      expect(step.targetWattsAt(1, 400), 240);
    });

    test('absolute ramp lerps in watts', () {
      const ramp = BikeInterval(
        durationSeconds: 300,
        startFtpPct: 0,
        startPowerW: 80,
        endPowerW: 120,
      );
      expect(ramp.targetWattsAt(0, 200), 80);
      expect(ramp.targetWattsAt(0.5, 200), 100);
      expect(ramp.targetWattsAt(1, 200), 120);
      expect(ramp.targetWattsAt(2, 200), 120); // clamped
    });

    test('pctAt derives a % from the rider FTP so zone colours work', () {
      const step = BikeInterval(
          durationSeconds: 60, startFtpPct: 0, startPowerW: 240);
      expect(step.pctAt(0.5, ftp: 200), 120);
      expect(step.avgPct(ftp: 300), 80);
      expect(step.maxPct(ftp: 300), 80);
      // No FTP to compare against: 0%, never a crash or a NaN.
      expect(step.pctAt(0.5), 0);
      expect(step.pctAt(0.5, ftp: 0), 0);
    });

    test('preview point round-trip keeps both target shapes', () {
      const pctBlock = BikeInterval(
          durationSeconds: 600, startFtpPct: 40, endFtpPct: 65, type: 'warmup');
      final pctBack =
          BikeInterval.fromPreviewPoint(pctBlock.toPreviewPoint());
      expect(pctBack.durationSeconds, 600);
      expect(pctBack.startFtpPct, 40);
      expect(pctBack.endFtpPct, 65);
      expect(pctBack.isAbsolute, isFalse);
      expect(pctBack.type, 'warmup');

      const wattBlock = BikeInterval(
          durationSeconds: 60, startFtpPct: 0, startPowerW: 120, endPowerW: 140);
      final wattBack =
          BikeInterval.fromPreviewPoint(wattBlock.toPreviewPoint());
      expect(wattBack.isAbsolute, isTrue);
      expect(wattBack.startPowerW, 120);
      expect(wattBack.endPowerW, 140);
      expect(wattBack.targetWattsAt(1, 200), 140);
    });

    test('preview points cached before watts still parse', () {
      final legacy =
          BikeInterval.fromPreviewPoint({'d': 120, 'p': 75.0, 't': 'active'});
      expect(legacy.durationSeconds, 120);
      expect(legacy.startFtpPct, 75);
      expect(legacy.endFtpPct, 75);
      expect(legacy.isAbsolute, isFalse);
    });
  });

  group('WorkoutStats', () {
    test('flat hour at threshold → IF 1.0, TSS 100', () {
      const hour = [
        BikeInterval(durationSeconds: 3600, startFtpPct: 100),
      ];
      final stats = WorkoutStats.forIntervals(hour, 200);
      expect(stats.totalDurationSeconds, 3600);
      expect(stats.intensityFactor, closeTo(1.0, 0.0001));
      expect(stats.tss, closeTo(100, 0.01));
    });

    test('absolute watts are scored against the rider FTP', () {
      const hour = [
        BikeInterval(durationSeconds: 3600, startFtpPct: 0, startPowerW: 200),
      ];
      expect(WorkoutStats.forIntervals(hour, 200).intensityFactor,
          closeTo(1.0, 0.0001));
      // Same workout, fitter rider: same watts are easier.
      expect(WorkoutStats.forIntervals(hour, 250).intensityFactor,
          closeTo(0.8, 0.0001));
      expect(WorkoutStats.forIntervals(hour, 250).tss, closeTo(64, 0.01));
    });

    test('ramps use the exact mean square, like the web builder', () {
      // 0.5 → 1.0 over an hour: mean square = (0.25 + 0.5 + 1)/3.
      const ramp = [
        BikeInterval(
            durationSeconds: 3600, startFtpPct: 50, endFtpPct: 100),
      ];
      final stats = WorkoutStats.forIntervals(ramp, 200);
      final expectedMeanSquare = (0.25 + 0.5 + 1.0) / 3;
      expect(stats.intensityFactor, closeTo(sqrt(expectedMeanSquare), 0.0001));
      expect(stats.tss, closeTo(expectedMeanSquare * 100, 0.01));
    });

    test('empty or zero-duration workouts are all zeros', () {
      final stats = WorkoutStats.forIntervals(const [], 200);
      expect(stats.totalDurationSeconds, 0);
      expect(stats.intensityFactor, 0);
      expect(stats.tss, 0);
    });
  });

  group('RideFile route interpolation', () {
    final route = RideFile(
      name: 'r.gpx',
      displayName: 'r',
      isRoute: true,
      gpxPoints: const [
        GpxPoint(lat: 37.0, lon: 127.0, elevation: 10, cumulativeDistanceM: 0),
        GpxPoint(
            lat: 37.001, lon: 127.0, elevation: 20, cumulativeDistanceM: 100),
        GpxPoint(
            lat: 37.001, lon: 127.001, elevation: 15, cumulativeDistanceM: 200),
      ],
      smoothedElevations: const [10, 20, 15],
    );

    test('interpolatePosition lerps within the segment', () {
      final pos = route.interpolatePosition(50)!;
      expect(pos.$1, closeTo(37.0005, 0.000001));
      expect(pos.$2, closeTo(127.0, 0.000001));
    });

    test('holds the last position past the end of the route', () {
      final pos = route.interpolatePosition(999)!;
      expect(pos.$1, 37.001);
      expect(pos.$2, 127.001);
    });

    test('interpolateElevation uses raw elevations', () {
      expect(route.interpolateElevation(50), closeTo(15, 0.001));
      expect(route.interpolateElevation(150), closeTo(17.5, 0.001));
      expect(route.interpolateElevation(-5), 10);
      expect(route.interpolateElevation(999), 15);
    });

    test('haversine ballpark: 0.001° latitude ≈ 111 m', () {
      final d = RideFile.haversine(37.0, 127.0, 37.001, 127.0);
      expect(d, closeTo(111.2, 1.0));
    });

    test('totalDistanceM and totalDurationSeconds fall back to 0', () {
      const empty = RideFile(name: 'x', displayName: 'x', isRoute: true);
      expect(empty.totalDistanceM, 0);
      expect(empty.totalDurationSeconds, 0);
    });
  });

  group('RideSession round-trip', () {
    test('toMap → fromMap preserves everything', () {
      final session = RideSession(
        id: 7,
        date: DateTime(2026, 8, 8, 6, 30),
        fileName: 'sweet_spot.json',
        displayName: 'Sweet Spot 3x12',
        type: 'workout',
        durationSeconds: 3600,
        distanceKm: 32.5,
        avgPower: 210.5,
        npPower: 224.1,
        tss: 88.2,
        avgHr: 152.0,
        avgCadence: 91.0,
        avgSpeed: 32.5,
        elevationGain: 120.0,
      );
      final restored = RideSession.fromMap(session.toMap());
      expect(restored.id, 7);
      expect(restored.date, session.date);
      expect(restored.fileName, 'sweet_spot.json');
      expect(restored.displayName, 'Sweet Spot 3x12');
      expect(restored.title, 'Sweet Spot 3x12');
      expect(restored.type, 'workout');
      expect(restored.durationSeconds, 3600);
      expect(restored.distanceKm, 32.5);
      expect(restored.avgPower, 210.5);
      expect(restored.npPower, 224.1);
      expect(restored.tss, 88.2);
      expect(restored.avgHr, 152.0);
      expect(restored.avgCadence, 91.0);
      expect(restored.avgSpeed, 32.5);
      expect(restored.elevationGain, 120.0);
    });

    test('title falls back to a prettified file name (§2)', () {
      RideSession named(String fileName, {String? displayName}) => RideSession(
            date: DateTime(2026, 8, 8),
            fileName: fileName,
            displayName: displayName,
            type: 'route',
            durationSeconds: 600,
            distanceKm: 5,
          );

      expect(named('route1152412195.gpx').title, 'route1152412195');
      expect(named('sweet_spot_3x12.json').title, 'sweet spot 3x12');
      expect(named('just_ride').title, 'Just Ride');
      expect(
        named('route1152412195.gpx', displayName: 'Hillview to Holland V')
            .title,
        'Hillview to Holland V',
      );
      // Blank stored names are treated as missing.
      expect(named('alpe.gpx', displayName: '  ').title, 'alpe');
    });

    test('nullable metrics survive as null', () {
      final session = RideSession(
        date: DateTime(2026, 8, 8),
        fileName: 'just_ride',
        type: 'free',
        durationSeconds: 600,
        distanceKm: 5,
      );
      final restored = RideSession.fromMap({
        ...session.toMap(),
        'id': null,
      });
      expect(restored.id, isNull);
      expect(restored.avgPower, isNull);
      expect(restored.npPower, isNull);
      expect(restored.tss, isNull);
      expect(restored.displayName, isNull);
      expect(restored.title, 'Just Ride');
    });
  });

  group('LibraryItem round-trip', () {
    test('toMap → fromMap preserves everything', () {
      const item = LibraryItem(
        id: 3,
        name: 'alpe.gpx',
        type: LibraryItemType.route,
        filePath: '/tmp/alpe.gpx',
        completionCount: 4,
        bestTimeSeconds: 3599,
        sha: 'abc123',
        metadataJson: '{"_v":2,"name":"Alpe du Zwift"}',
        previewPoints: '[[37.0,127.0]]',
        prTrace: '[0,10,25]',
      );
      final restored = LibraryItem.fromMap(item.toMap());
      expect(restored.id, 3);
      expect(restored.name, 'alpe.gpx');
      expect(restored.type, LibraryItemType.route);
      expect(restored.filePath, '/tmp/alpe.gpx');
      expect(restored.completionCount, 4);
      expect(restored.bestTimeSeconds, 3599);
      expect(restored.sha, 'abc123');
      expect(restored.prTrace, '[0,10,25]');
      expect(restored.isDownloaded, isTrue);
      expect(restored.hasCachedPreview, isTrue);
      expect(restored.displayName, 'Alpe du Zwift');
    });

    test('displayName falls back to the prettified file name', () {
      const bare =
          LibraryItem(name: 'hill_repeats.json', type: LibraryItemType.workout);
      expect(bare.displayName, 'hill repeats');

      const corrupt = LibraryItem(
        name: 'alpe.gpx',
        type: LibraryItemType.route,
        metadataJson: 'not json',
      );
      expect(corrupt.metadata, isNull);
      expect(corrupt.displayName, 'alpe');
    });
  });
}
