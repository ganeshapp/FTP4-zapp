import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ftp4/models/ride_point.dart';
import 'package:ftp4/services/fit_generator.dart';

/// Independent decode verification (product spec §7): the generated FIT is
/// parsed by the python `fitparse` library — a decoder that shares no code
/// with fit_tool and validates the header + CRC on parse — and the decoded
/// sport/sub_sport, records and totals are asserted against the input.
///
/// Needs `/tmp/fitenv/bin/python` with fitparse installed; skipped with a
/// clear message when that environment is missing so CI still passes.
const _python = '/tmp/fitenv/bin/python';

/// Prints every decoded message as JSON: `[{"name": ..., "fields": {...}}]`.
const _dumpScript = '''
import datetime, json, sys
from fitparse import FitFile
fit = FitFile(sys.argv[1])
out = []
for m in fit.get_messages():
    fields = {}
    for f in m:
        v = f.value
        if isinstance(v, (datetime.datetime, datetime.date, datetime.time)):
            v = v.isoformat()
        elif isinstance(v, tuple):
            v = list(v)
        fields[f.name] = v
    out.append({"name": m.name, "fields": fields})
print(json.dumps(out))
''';

Future<List<Map<String, dynamic>>> _decode(List<int> fitBytes) async {
  final dir = Directory.systemTemp.createTempSync('ftp4_fit_decode');
  try {
    final path = '${dir.path}/ride.fit';
    File(path).writeAsBytesSync(fitBytes);
    final result = await Process.run(_python, ['-c', _dumpScript, path]);
    expect(result.exitCode, 0,
        reason: 'fitparse rejected the file: ${result.stderr}');
    return (jsonDecode(result.stdout as String) as List)
        .cast<Map<String, dynamic>>();
  } finally {
    dir.deleteSync(recursive: true);
  }
}

List<Map<String, dynamic>> _byName(
        List<Map<String, dynamic>> messages, String name) =>
    [
      for (final m in messages)
        if (m['name'] == name) (m['fields'] as Map).cast<String, dynamic>(),
    ];

/// fitparse reports position fields raw, in semicircles (deg × 2^31 / 180).
double _semicirclesToDegrees(num semicircles) =>
    semicircles * 180 / 2147483648;

void main() {
  final hasFitparse = File(_python).existsSync();
  final skip = hasFitparse
      ? false
      : 'Independent FIT verification needs $_python with fitparse '
          '(see product spec §7).';

  final startTime = DateTime.utc(2024, 1, 1, 12, 0, 0);

  // ERG with a route attached: power targets, position, altitude, HR.
  final ergTelemetry = [
    for (var i = 0; i < 5; i++)
      RidePoint(
        elapsedSeconds: i,
        powerW: 200 + 5 * i,
        cadenceRpm: 90,
        speedKmh: 36.0,
        heartRate: 140.0 + i,
        targetPowerW: 210,
        cumulativeDistanceKm: 0.01 * i,
        latitude: 37.5665 + 0.0001 * i,
        longitude: 126.978 + 0.0001 * i,
        altitude: 15.0 + 0.5 * i,
      ),
  ];

  // SIM: rider-driven power/speed over the same route data.
  const simPowers = [180, 320, 250, 210, 275];
  const simSpeeds = [28.8, 43.2, 37.8, 30.6, 39.6];
  final simTelemetry = [
    for (var i = 0; i < 5; i++)
      RidePoint(
        elapsedSeconds: i,
        powerW: simPowers[i],
        cadenceRpm: 85 + i,
        speedKmh: simSpeeds[i],
        heartRate: 150.0 + 2 * i,
        cumulativeDistanceKm: 0.011 * i,
        latitude: 37.5665 + 0.0001 * i,
        longitude: 126.978 + 0.0001 * i,
        altitude: 15.0 + 0.5 * i,
      ),
  ];

  // Just Ride: no route, so no position or altitude at all.
  final justRideTelemetry = [
    for (var i = 0; i < 5; i++)
      RidePoint(
        elapsedSeconds: i,
        powerW: 150 + 10 * i,
        cadenceRpm: 80,
        speedKmh: 30.0,
        heartRate: i < 2 ? null : 130.0 + i,
        cumulativeDistanceKm: 0.008 * i,
      ),
  ];

  group('fitparse independently decodes the generated FIT', () {
    test('ERG with route: virtual ride with position, power, cadence, HR',
        () async {
      final messages = await _decode(FitGenerator.generate(
        startTime: startTime,
        telemetry: ergTelemetry,
        totalDistanceM: 40,
        totalTimeSeconds: 4,
        elevationGainM: 2.0,
      ));

      final session = _byName(messages, 'session').single;
      expect(session['sport'], 'cycling');
      expect(session['sub_sport'], 'virtual_activity');
      expect(session['total_elapsed_time'], 4.0);
      expect(session['total_timer_time'], 4.0);
      expect(session['total_distance'], 40.0);
      expect(session['total_ascent'], 2);
      expect(session['first_lap_index'], 0);
      expect(session['num_laps'], 1);
      expect(session['avg_power'], 210); // mean of 200..220
      expect(session['max_power'], 220);
      expect(session['avg_cadence'], 90);
      expect(session['avg_heart_rate'], 142);
      expect(session['max_heart_rate'], 144);
      // Bookkeeping fields Garmin recommends, mirrored exactly by Sub3.
      expect(session['message_index'], 0);
      expect(session['event'], 'session');
      expect(session['event_type'], 'stop');

      final lap = _byName(messages, 'lap').single;
      expect(lap['total_elapsed_time'], 4.0);
      expect(lap['total_timer_time'], 4.0);
      expect(lap['total_distance'], 40.0);
      expect(lap['avg_power'], 210);
      expect(lap['max_power'], 220);
      expect(lap['message_index'], 0);
      expect(lap['event'], 'lap');
      expect(lap['event_type'], 'stop');

      final records = _byName(messages, 'record');
      expect(records, hasLength(ergTelemetry.length));

      // Timestamps: monotonic 1 Hz, the first exactly at startTime (UTC).
      final times = [
        for (final r in records) DateTime.parse('${r['timestamp']}Z'),
      ];
      expect(times.first, startTime);
      for (var i = 1; i < times.length; i++) {
        expect(times[i].isAfter(times[i - 1]), isTrue,
            reason: 'timestamps must be monotonic');
      }

      // Position round-trips through semicircles to within 1e-5 degrees.
      for (final (record, point) in [
        (records.first, ergTelemetry.first),
        (records.last, ergTelemetry.last),
      ]) {
        final lat = record['position_lat'] as num;
        final lon = record['position_long'] as num;
        expect(lat, (point.latitude! * 2147483648 / 180).round(),
            reason: 'raw value must be semicircles');
        expect(_semicirclesToDegrees(lat), closeTo(point.latitude!, 1e-5));
        expect(_semicirclesToDegrees(lon), closeTo(point.longitude!, 1e-5));
      }

      for (var i = 0; i < records.length; i++) {
        final r = records[i];
        final tp = ergTelemetry[i];
        final speed = (r['speed'] ?? r['enhanced_speed']) as num;
        final altitude = (r['altitude'] ?? r['enhanced_altitude']) as num;
        expect(speed, closeTo(tp.speedKmh / 3.6, 0.01));
        expect(altitude, closeTo(tp.altitude!, 0.2));
        expect(r['power'], tp.powerW);
        expect(r['cadence'], tp.cadenceRpm);
        expect(r['heart_rate'], tp.heartRate!.round());
        expect(r['distance'], closeTo(tp.cumulativeDistanceKm * 1000, 0.01));
      }
    });

    test('SIM: varied rider power decodes exactly', () async {
      final messages = await _decode(FitGenerator.generate(
        startTime: startTime,
        telemetry: simTelemetry,
        totalDistanceM: 44,
        totalTimeSeconds: 4,
        elevationGainM: 2.0,
      ));

      final session = _byName(messages, 'session').single;
      expect(session['sport'], 'cycling');
      expect(session['sub_sport'], 'virtual_activity');
      expect(session['max_power'], 320);

      final records = _byName(messages, 'record');
      expect(records, hasLength(simTelemetry.length));
      for (var i = 0; i < records.length; i++) {
        final speed =
            (records[i]['speed'] ?? records[i]['enhanced_speed']) as num;
        expect(records[i]['power'], simPowers[i]);
        expect(records[i]['cadence'], 85 + i);
        expect(speed, closeTo(simSpeeds[i] / 3.6, 0.01));
      }
      expect(
          _semicirclesToDegrees(records.last['position_lat'] as num),
          closeTo(simTelemetry.last.latitude!, 1e-5));
    });

    test('Just Ride: no position, still a clean virtual ride', () async {
      final messages = await _decode(FitGenerator.generate(
        startTime: startTime,
        telemetry: justRideTelemetry,
        totalDistanceM: 32,
        totalTimeSeconds: 4,
        elevationGainM: 0,
      ));

      final session = _byName(messages, 'session').single;
      expect(session['sport'], 'cycling');
      expect(session['sub_sport'], 'virtual_activity');
      expect(session['total_distance'], 32.0);
      expect(session['total_ascent'], 0);

      final records = _byName(messages, 'record');
      expect(records, hasLength(justRideTelemetry.length));
      for (var i = 0; i < records.length; i++) {
        final r = records[i];
        expect(r['position_lat'], isNull);
        expect(r['position_long'], isNull);
        expect(r['altitude'], isNull);
        expect(r['power'], justRideTelemetry[i].powerW);
        // The first two points had no strap reading.
        expect(r['heart_rate'],
            i < 2 ? isNull : justRideTelemetry[i].heartRate!.round());
      }

      final events = _byName(messages, 'event');
      expect(events.first['event'], 'timer');
      expect(events.first['event_type'], 'start');
      expect(events.last['event_type'], 'stop_all');
    });

    test('a longitude near +180° survives instead of decoding as the '
        'invalid sentinel', () async {
      // 179.9999999° would round to semicircle 0x7FFFFFFF — the sint32
      // "invalid" sentinel, which fitparse decodes as None — so the
      // generator wraps it to −180°, the same meridian.
      final messages = await _decode(FitGenerator.generate(
        startTime: startTime,
        telemetry: const [
          RidePoint(
            elapsedSeconds: 0,
            powerW: 200,
            cadenceRpm: 90,
            speedKmh: 30.0,
            cumulativeDistanceKm: 0,
            latitude: -54.8019,
            longitude: 179.9999999,
          ),
        ],
        totalDistanceM: 0,
        totalTimeSeconds: 1,
        elevationGainM: 0,
      ));

      final record = _byName(messages, 'record').single;
      expect(record['position_long'], -2147483648,
          reason: 'the longitude must wrap to −180°, not vanish');
      expect(_semicirclesToDegrees(record['position_lat'] as num),
          closeTo(-54.8019, 1e-5));
    });
  }, skip: skip);
}
