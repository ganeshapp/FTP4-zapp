import 'package:flutter_test/flutter_test.dart';
import 'package:ftp4/services/workout_parser.dart';

void main() {
  group('JSON workout parsing', () {
    test('canonical builder output (§3.1)', () {
      const json = '''
      {
        "metadata": { "name": "Sweet Spot 3x12", "description": "d",
                      "total_duration_seconds": 3180,
                      "intensity_factor": 0.84, "tss_estimate": 62,
                      "max_ftp_pct": 100 },
        "intervals": [
          { "id": 1, "type": "warmup", "duration_seconds": 600,
            "start_ftp_pct": 40, "end_ftp_pct": 65,
            "cadence_target_rpm": null },
          { "id": 2, "type": "active", "duration_seconds": 720,
            "start_ftp_pct": 90, "cadence_target_rpm": 95 }
        ]
      }
      ''';
      final file = WorkoutParser.parseContent('sweet_spot.json', json);
      expect(file.isRoute, isFalse);
      expect(file.displayName, 'Sweet Spot 3x12');
      expect(file.intervals!.length, 2);

      final warmup = file.intervals![0];
      expect(warmup.type, 'warmup');
      expect(warmup.durationSeconds, 600);
      expect(warmup.startFtpPct, 40);
      expect(warmup.endFtpPct, 65);
      expect(warmup.cadenceTargetRpm, isNull);

      final active = file.intervals![1];
      expect(active.startFtpPct, 90);
      expect(active.endFtpPct, 90); // flat when end omitted
      expect(active.cadenceTargetRpm, 95);
      expect(file.totalDurationSeconds, 1320);
    });

    test('alias tolerance: blocks/time/power_pct/cadence', () {
      const json = '''
      {
        "blocks": [
          { "time": 60, "power_pct": 80, "cadence": 90 },
          { "duration": 120, "ftp_pct": 55 }
        ]
      }
      ''';
      final file = WorkoutParser.parseContent('aliases.json', json);
      expect(file.intervals!.length, 2);
      expect(file.intervals![0].durationSeconds, 60);
      expect(file.intervals![0].startFtpPct, 80);
      expect(file.intervals![0].cadenceTargetRpm, 90);
      expect(file.intervals![1].durationSeconds, 120);
      expect(file.intervals![1].startFtpPct, 55);
      expect(file.intervals![1].type, 'active'); // default
    });

    test('junk tolerance: zero-duration blocks dropped, missing keys default',
        () {
      const json = '''
      {
        "intervals": [
          { "duration_seconds": 0, "start_ftp_pct": 100 },
          { "duration_seconds": 30 },
          { "start_ftp_pct": 90 }
        ]
      }
      ''';
      final file = WorkoutParser.parseContent('junk.json', json);
      expect(file.intervals!.length, 1);
      expect(file.intervals![0].durationSeconds, 30);
      expect(file.intervals![0].startFtpPct, 0);
    });

    test('display name falls back to filename', () {
      const json = '{"intervals": [{"duration_seconds": 60, "ftp_pct": 50}]}';
      final file = WorkoutParser.parseContent('my_workout.json', json);
      expect(file.displayName, 'my_workout');
    });
  });

  group('GPX route parsing', () {
    const gpx = '''
<?xml version="1.0" encoding="UTF-8"?>
<gpx version="1.1" creator="test">
  <trk><name>Test Loop</name><trkseg>
    <trkpt lat="37.0000" lon="127.0000"><ele>10.0</ele></trkpt>
    <trkpt lat="37.0010" lon="127.0000"><ele>15.0</ele></trkpt>
    <trkpt lat="37.0020" lon="127.0000"><ele>12.0</ele></trkpt>
  </trkseg></trk>
</gpx>
''';

    test('haversine cumulative distance + elevation', () {
      final file = WorkoutParser.parseContent('loop.gpx', gpx);
      expect(file.isRoute, isTrue);
      expect(file.displayName, 'Test Loop');
      expect(file.gpxPoints!.length, 3);
      expect(file.gpxPoints!.first.cumulativeDistanceM, 0);
      // 0.001° latitude ≈ 111.2 m per step
      expect(file.gpxPoints![1].cumulativeDistanceM, closeTo(111.2, 1.0));
      expect(file.totalDistanceM, closeTo(222.4, 2.0));
      expect(file.gpxPoints![1].elevation, 15.0);
      expect(file.smoothedElevations!.length, 3);
    });

    test('missing <ele> defaults to 0', () {
      const noEle = '''
<gpx><trk><trkseg>
  <trkpt lat="37.0" lon="127.0"></trkpt>
  <trkpt lat="37.001" lon="127.0"></trkpt>
</trkseg></trk></gpx>
''';
      final file = WorkoutParser.parseContent('flat.gpx', noEle);
      expect(file.gpxPoints!.every((p) => p.elevation == 0), isTrue);
    });
  });

  group('smoothElevations', () {
    test('centered moving average, window 5, edge-clamped', () {
      final file = WorkoutParser.parseContent('loop.gpx', '''
<gpx><trk><trkseg>
  <trkpt lat="37.000" lon="127.0"><ele>0</ele></trkpt>
  <trkpt lat="37.001" lon="127.0"><ele>10</ele></trkpt>
  <trkpt lat="37.002" lon="127.0"><ele>0</ele></trkpt>
  <trkpt lat="37.003" lon="127.0"><ele>10</ele></trkpt>
  <trkpt lat="37.004" lon="127.0"><ele>0</ele></trkpt>
</trkseg></trk></gpx>
''');
      final s = file.smoothedElevations!;
      // Middle point sees the full window: (0+10+0+10+0)/5 = 4
      expect(s[2], closeTo(4.0, 0.001));
      // First point sees a clamped window [0,10,0] → 10/3
      expect(s[0], closeTo(10 / 3, 0.001));
    });
  });
}
