import 'dart:typed_data';

import 'package:fit_tool/fit_tool.dart';

import '../models/ride_point.dart';

/// Generates a binary FIT activity file from the 1-second telemetry array.
///
/// FIT says the one thing TCX cannot: `sport = cycling` +
/// `subSport = virtualActivity`, which is what makes Strava's manual
/// "Upload activity → File" land the ride as a **Virtual Ride**. The binary
/// encoding is delegated to `fit_tool`, whose field setters take real-world
/// units — milliseconds since the Unix epoch for timestamps, degrees for
/// position, metres, m/s — and apply the FIT profile's scale/offset
/// (semicircles, FIT-epoch seconds) themselves.
class FitGenerator {
  /// `FileIdMessage.serialNumber` just has to be stable: 'FTP4' in ASCII.
  static const int _serialNumber = 0x46545034;

  /// Milliseconds between the Unix epoch and the FIT epoch (1989-12-31 UTC).
  /// Only `ActivityMessage.localTimestamp` needs it by hand — every other
  /// timestamp field is converted by fit_tool.
  static const int _fitEpochOffsetMs = 631065600000;

  static Uint8List generate({
    required DateTime startTime,
    required List<RidePoint> telemetry,
    required double totalDistanceM,
    required int totalTimeSeconds,
    required double elevationGainM,
  }) {
    final startMs = startTime.toUtc().millisecondsSinceEpoch;
    final endMs = startMs + totalTimeSeconds * 1000;
    final builder = FitFileBuilder(autoDefine: true, minStringSize: 50);

    builder.add(FileIdMessage()
      ..type = FileType.activity
      ..manufacturer = Manufacturer.development.value
      ..product = 0
      ..serialNumber = _serialNumber
      ..timeCreated = startMs);

    builder.add(DeviceInfoMessage()
      ..timestamp = startMs
      ..manufacturer = Manufacturer.development.value
      ..productName = 'FTP4');

    builder.add(EventMessage()
      ..timestamp = startMs
      ..event = Event.timer
      ..eventType = EventType.start);

    for (final tp in telemetry) {
      final record = RecordMessage()
        ..timestamp = startMs + tp.elapsedSeconds * 1000
        ..distance = tp.cumulativeDistanceKm * 1000
        ..speed = kmhToMs(tp.speedKmh)
        ..power = tp.powerW
        ..cadence = tp.cadenceRpm;
      if (tp.latitude != null && tp.longitude != null) {
        record
          ..positionLat = tp.latitude
          ..positionLong = safeLongitude(tp.longitude!);
      }
      if (tp.altitude != null) {
        record.altitude = tp.altitude;
      }
      if (tp.heartRate != null && tp.heartRate! > 0) {
        record.heartRate = tp.heartRate!.round();
      }
      builder.add(record);
    }

    builder.add(EventMessage()
      ..timestamp = endMs
      ..event = Event.timer
      ..eventType = EventType.stopAll);

    // Lap/session aggregates, computed the way the summary shows them: power
    // over every second (zeros included), cadence over pedalling seconds
    // only, heart rate over the seconds a strap actually reported.
    final hrs = [
      for (final tp in telemetry)
        if (tp.heartRate != null && tp.heartRate! > 0) tp.heartRate!,
    ];
    final cadences = [
      for (final tp in telemetry)
        if (tp.cadenceRpm > 0) tp.cadenceRpm,
    ];
    final powers = [for (final tp in telemetry) tp.powerW];
    final avgHr = hrs.isEmpty ? null : _mean(hrs).round();
    final maxHr = hrs.isEmpty
        ? null
        : hrs.reduce((a, b) => a > b ? a : b).round();
    final avgCadence = cadences.isEmpty ? null : _mean(cadences).round();
    final avgPower = powers.isEmpty ? null : _mean(powers).round();
    final maxPower =
        powers.isEmpty ? null : powers.reduce((a, b) => a > b ? a : b);

    final lap = LapMessage()
      ..messageIndex = 0
      ..timestamp = endMs
      ..startTime = startMs
      ..event = Event.lap
      ..eventType = EventType.stop
      ..totalElapsedTime = totalTimeSeconds.toDouble()
      ..totalTimerTime = totalTimeSeconds.toDouble()
      ..totalDistance = totalDistanceM;
    if (avgHr != null) lap.avgHeartRate = avgHr;
    if (maxHr != null) lap.maxHeartRate = maxHr;
    if (avgCadence != null) lap.avgCadence = avgCadence;
    if (avgPower != null) lap.avgPower = avgPower;
    if (maxPower != null) lap.maxPower = maxPower;
    builder.add(lap);

    final session = SessionMessage()
      ..messageIndex = 0
      ..timestamp = endMs
      ..startTime = startMs
      ..event = Event.session
      ..eventType = EventType.stop
      ..sport = Sport.cycling
      ..subSport = SubSport.virtualActivity
      ..totalElapsedTime = totalTimeSeconds.toDouble()
      ..totalTimerTime = totalTimeSeconds.toDouble()
      ..totalDistance = totalDistanceM
      ..totalAscent = elevationGainM.round()
      ..firstLapIndex = 0
      ..numLaps = 1;
    if (avgHr != null) session.avgHeartRate = avgHr;
    if (maxHr != null) session.maxHeartRate = maxHr;
    if (avgCadence != null) session.avgCadence = avgCadence;
    if (avgPower != null) session.avgPower = avgPower;
    if (maxPower != null) session.maxPower = maxPower;
    builder.add(session);

    builder.add(ActivityMessage()
      ..timestamp = endMs
      ..totalTimerTime = totalTimeSeconds.toDouble()
      ..numSessions = 1
      // local_date_time has no scale/offset in the profile, so unlike every
      // other timestamp this one is raw FIT-epoch seconds, shifted into the
      // device's timezone by hand.
      ..localTimestamp = (endMs - _fitEpochOffsetMs) ~/ 1000 +
          startTime.timeZoneOffset.inSeconds);

    return builder.build().toBytes();
  }

  /// Telemetry stores km/h; FIT records carry m/s.
  static double kmhToMs(double kmh) => kmh / 3.6;

  /// FIT stores positions as sint32 semicircles (deg × 2^31 / 180) and
  /// fit_tool rounds to the nearest semicircle. A longitude within half a
  /// semicircle of +180° (~9 mm at the antimeridian) would round to
  /// 0x7FFFFFFF — the sint32 "invalid" sentinel, which decoders drop — so
  /// wrap it to −180°, the same meridian. Latitude tops out at ±90° and
  /// can never reach the sentinel.
  static double safeLongitude(double degrees) =>
      (degrees * 2147483648 / 180).round() >= 2147483647 ? -180.0 : degrees;

  static double _mean(List<num> values) =>
      values.fold<double>(0, (sum, v) => sum + v) / values.length;
}
