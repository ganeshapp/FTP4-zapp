import 'package:fit_tool/fit_tool.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ftp4/models/ride_point.dart';
import 'package:ftp4/services/fit_generator.dart';

/// Structural checks through fit_tool's own reader. The independent
/// decode — a real fitparse pass over the same bytes — lives in
/// `fit_decode_test.dart`.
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

  FitFile generate() => FitFile.fromBytes(FitGenerator.generate(
        startTime: startTime,
        telemetry: const [routedPoint, barePoint],
        totalDistanceM: 10,
        totalTimeSeconds: 2,
        elevationGainM: 4.6,
      ));

  List<T> messagesOf<T>(FitFile file) =>
      file.records.map((r) => r.message).whereType<T>().toList();

  test('file id says activity, session says cycling + virtual_activity', () {
    final fit = generate();
    final fileId = messagesOf<FileIdMessage>(fit).single;
    expect(fileId.type, FileType.activity);
    expect(fileId.manufacturer, Manufacturer.development.value);

    final session = messagesOf<SessionMessage>(fit).single;
    expect(session.sport, Sport.cycling);
    expect(session.subSport, SubSport.virtualActivity);
    expect(session.firstLapIndex, 0);
    expect(session.numLaps, 1);
    expect(session.totalAscent, 5); // 4.6 m rounded
  });

  test('timer start/stopAll events bracket the records', () {
    final fit = generate();
    final events = messagesOf<EventMessage>(fit);
    expect(events, hasLength(2));
    expect(events.first.event, Event.timer);
    expect(events.first.eventType, EventType.start);
    expect(events.first.timestamp, startTime.millisecondsSinceEpoch);
    expect(events.last.eventType, EventType.stopAll);
    expect(events.last.timestamp,
        startTime.millisecondsSinceEpoch + 2000);
  });

  test('one record per telemetry point with ms-epoch timestamps', () {
    final fit = generate();
    final records = messagesOf<RecordMessage>(fit);
    expect(records, hasLength(2));
    expect(records[0].timestamp,
        startTime.millisecondsSinceEpoch + 1000);
    expect(records[1].timestamp,
        startTime.millisecondsSinceEpoch + 2000);
  });

  test('position is stored in degrees, speed in m/s, distance in metres', () {
    final fit = generate();
    final routed = messagesOf<RecordMessage>(fit).first;
    // fit_tool's setters take degrees and scale to semicircles internally.
    expect(routed.positionLat, closeTo(37.5665, 1e-6));
    expect(routed.positionLong, closeTo(126.978, 1e-6));
    expect(routed.altitude, closeTo(15.2, 0.2)); // altitude scale is 1/5 m
    expect(routed.speed, closeTo(10.0, 0.001)); // 36 km/h
    expect(routed.distance, closeTo(10.0, 0.01));
    expect(routed.power, 250);
    expect(routed.cadence, 90);
    expect(routed.heartRate, 145);
  });

  test('null fields are omitted on the bare trackpoint', () {
    final fit = generate();
    final bare = messagesOf<RecordMessage>(fit).last;
    expect(bare.positionLat, isNull);
    expect(bare.positionLong, isNull);
    expect(bare.heartRate, isNull);
    // Power and speed are real zeros, exactly like the TCX trackpoint.
    expect(bare.power, 0);
    expect(bare.speed, 0);
  });

  test('lap and session carry the same totals', () {
    final fit = generate();
    final lap = messagesOf<LapMessage>(fit).single;
    final session = messagesOf<SessionMessage>(fit).single;
    for (final totals in [
      (lap.totalElapsedTime, lap.totalTimerTime, lap.totalDistance),
      (session.totalElapsedTime, session.totalTimerTime, session.totalDistance),
    ]) {
      expect(totals.$1, 2.0);
      expect(totals.$2, 2.0);
      expect(totals.$3, 10.0);
    }
    expect(lap.startTime, startTime.millisecondsSinceEpoch);
    expect(session.startTime, startTime.millisecondsSinceEpoch);
    // Power averages over every second, cadence/HR only over recorded ones.
    expect(lap.avgPower, 125);
    expect(lap.maxPower, 250);
    expect(lap.avgCadence, 90);
    expect(lap.avgHeartRate, 145);
    expect(lap.maxHeartRate, 145);
  });

  test('activity closes the file with one session', () {
    final fit = generate();
    final activity = messagesOf<ActivityMessage>(fit).single;
    expect(activity.numSessions, 1);
    expect(activity.totalTimerTime, 2.0);
    expect(activity.timestamp, startTime.millisecondsSinceEpoch + 2000);
  });

  test('a Just Ride without positions still encodes and decodes', () {
    final fit = FitFile.fromBytes(FitGenerator.generate(
      startTime: startTime,
      telemetry: const [barePoint],
      totalDistanceM: 10,
      totalTimeSeconds: 2,
      elevationGainM: 0,
    ));
    final records = messagesOf<RecordMessage>(fit);
    expect(records, hasLength(1));
    expect(records.single.positionLat, isNull);
    expect(messagesOf<SessionMessage>(fit).single.subSport,
        SubSport.virtualActivity);
  });

  test('speed is converted km/h → m/s', () {
    expect(FitGenerator.kmhToMs(36.0), closeTo(10.0, 1e-9));
    expect(FitGenerator.kmhToMs(0), 0);
  });

  test('a longitude that would round to the sint32 invalid sentinel wraps '
      'to −180°', () {
    // 179.9999999° rounds to semicircle 0x7FFFFFFF — FIT's sint32 "invalid"
    // sentinel, which decoders drop — so it wraps to the same meridian
    // instead.
    expect(FitGenerator.safeLongitude(179.9999999), -180.0);
    expect(FitGenerator.safeLongitude(180.0), -180.0);
    // Anything at least half a semicircle away passes through untouched.
    expect(FitGenerator.safeLongitude(179.99995), 179.99995);
    expect(FitGenerator.safeLongitude(-179.9999999), -179.9999999);
    expect(FitGenerator.safeLongitude(126.978), 126.978);
  });

  test('a record at the antimeridian keeps both position fields', () {
    final fit = FitFile.fromBytes(FitGenerator.generate(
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
    final record = messagesOf<RecordMessage>(fit).single;
    expect(record.positionLat, closeTo(-54.8019, 1e-6));
    expect(record.positionLong, closeTo(-180.0, 1e-6));
  });
}
