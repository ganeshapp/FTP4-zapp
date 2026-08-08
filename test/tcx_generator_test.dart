import 'package:flutter_test/flutter_test.dart';
import 'package:ftp4/models/ride_point.dart';
import 'package:ftp4/services/tcx_generator.dart';

void main() {
  final startTime = DateTime.utc(2024, 1, 1, 12, 0, 0);

  const routedPoint = RidePoint(
    elapsedSeconds: 1,
    powerW: 250,
    cadenceRpm: 90,
    speedKmh: 36.0,
    heartRate: 145,
    gradePct: 2.0,
    targetPowerW: 240,
    cumulativeDistanceKm: 0.01,
    latitude: 37.5665,
    longitude: 126.978,
    altitude: 15.2,
  );

  const barePoint = RidePoint(
    elapsedSeconds: 2,
    powerW: 0,
    cadenceRpm: 0,
    speedKmh: 0,
    cumulativeDistanceKm: 0.01,
  );

  String generate() => TcxGenerator.generate(
        startTime: startTime,
        telemetry: const [routedPoint, barePoint],
        totalDistanceM: 10,
        totalTimeSeconds: 2,
      );

  test('Sport is Biking with the barometer creator trick', () {
    final tcx = generate();
    expect(tcx, contains('<Activity Sport="Biking">'));
    expect(tcx, contains('<Name>FTP4 App with barometer</Name>'));
  });

  test('strict ISO-8601 UTC millisecond timestamps', () {
    final tcx = generate();
    expect(tcx, contains('<Id>2024-01-01T12:00:00.000Z</Id>'));
    expect(tcx, contains('<Lap StartTime="2024-01-01T12:00:00.000Z">'));
    expect(tcx, contains('<Time>2024-01-01T12:00:01.000Z</Time>'));
    expect(tcx, contains('<Time>2024-01-01T12:00:02.000Z</Time>'));
  });

  test('power goes in TPX <Watts>, cadence as base TCX <Cadence>', () {
    final tcx = generate();
    expect(tcx, contains('<Watts>250</Watts>'));
    expect(tcx, contains('<Cadence>90</Cadence>'));
    expect(tcx, isNot(contains('RunCadence')));
  });

  test('speed is converted km/h → m/s', () {
    final tcx = generate();
    expect(tcx, contains('<Speed>10.00</Speed>')); // 36 km/h
  });

  test('position, altitude and HR rendered when present', () {
    final tcx = generate();
    expect(tcx, contains('<LatitudeDegrees>37.5665000</LatitudeDegrees>'));
    expect(tcx, contains('<LongitudeDegrees>126.9780000</LongitudeDegrees>'));
    expect(tcx, contains('<AltitudeMeters>15.2</AltitudeMeters>'));
    expect(tcx, contains('<Value>145</Value>'));
  });

  test('null/zero fields are omitted on the bare trackpoint', () {
    final tcx = generate();
    // Only the routed point carries these; exactly one occurrence each.
    expect('<Position>'.allMatches(tcx).length, 1);
    expect('<AltitudeMeters>'.allMatches(tcx).length, 1);
    expect('<HeartRateBpm>'.allMatches(tcx).length, 1);
    expect('<Cadence>'.allMatches(tcx).length, 1);
    // But every trackpoint gets a TPX block with Speed + Watts.
    expect('<Watts>'.allMatches(tcx).length, 2);
    expect('<Speed>'.allMatches(tcx).length, 2);
  });

  test('lap totals', () {
    final tcx = generate();
    expect(tcx, contains('<TotalTimeSeconds>2.0</TotalTimeSeconds>'));
    expect(tcx, contains('<DistanceMeters>10.0</DistanceMeters>'));
  });
}
