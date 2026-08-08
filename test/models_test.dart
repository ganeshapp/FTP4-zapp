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
      expect(flat.avgPct, 90);
      expect(flat.maxPct, 90);
    });

    test('avg and max %FTP for previews', () {
      const ramp = BikeInterval(
          durationSeconds: 60, startFtpPct: 100, endFtpPct: 60);
      expect(ramp.avgPct, 80);
      expect(ramp.maxPct, 100);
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
        isUploadedToStrava: true,
      );
      final restored = RideSession.fromMap(session.toMap());
      expect(restored.id, 7);
      expect(restored.date, session.date);
      expect(restored.fileName, 'sweet_spot.json');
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
      expect(restored.isUploadedToStrava, isTrue);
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
      expect(restored.isUploadedToStrava, isFalse);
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
        metadataJson: '{"_v":1}',
        previewPoints: '[[37.0,127.0]]',
      );
      final restored = LibraryItem.fromMap(item.toMap());
      expect(restored.id, 3);
      expect(restored.name, 'alpe.gpx');
      expect(restored.type, LibraryItemType.route);
      expect(restored.filePath, '/tmp/alpe.gpx');
      expect(restored.completionCount, 4);
      expect(restored.bestTimeSeconds, 3599);
      expect(restored.sha, 'abc123');
      expect(restored.isDownloaded, isTrue);
      expect(restored.hasCachedPreview, isTrue);
    });
  });
}
