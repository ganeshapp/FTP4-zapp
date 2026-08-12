import 'package:flutter_test/flutter_test.dart';
import 'package:ftp4/models/ghost_trace.dart';
import 'package:ftp4/models/ride_file.dart';
import 'package:ftp4/providers/ride_provider.dart';

/// A straight route [distanceM] metres long.
RideFile _route(double distanceM) => RideFile(
      name: 'route1152412195.gpx',
      displayName: 'Hillview (Rail Corridor) to Holland V',
      isRoute: true,
      gpxPoints: [
        const GpxPoint(
            lat: 1.0, lon: 103.0, elevation: 10, cumulativeDistanceM: 0),
        GpxPoint(
            lat: 1.01,
            lon: 103.0,
            elevation: 20,
            cumulativeDistanceM: distanceM),
      ],
      smoothedElevations: const [10, 20],
    );

/// A 1800-second structured workout.
RideFile _workout() => const RideFile(
      name: 'sweet_spot.json',
      displayName: 'Sweet Spot',
      isRoute: false,
      intervals: [BikeInterval(durationSeconds: 1800, startFtpPct: 88)],
    );

/// A ride at a constant [metresPerSecond] for [seconds] seconds.
List<double> _steadyRide(double metresPerSecond, int seconds) =>
    List<double>.generate(seconds + 1, (i) => i * metresPerSecond);

void main() {
  group('GhostTrace.fromDistances', () {
    test('keeps one sample per second for a short ride', () {
      final trace = GhostTrace.fromDistances(_steadyRide(3, 10))!;
      expect(trace.stepSeconds, 1);
      expect(trace.totalSeconds, 10);
      expect(trace.metres.length, 11);
      expect(trace.totalMetres, 30);
    });

    test('downsamples a long ride to at most 1800 points, finish included',
        () {
      // Two hours at 10 m/s — 7201 per-second samples.
      final trace = GhostTrace.fromDistances(_steadyRide(10, 7200))!;
      expect(trace.metres.length, lessThanOrEqualTo(GhostTrace.maxSamples));
      expect(trace.stepSeconds, greaterThan(1));
      expect(trace.totalSeconds, 7200);
      // The real finish survives the thinning.
      expect(trace.totalMetres, closeTo(72000, 0.1));
    });

    test('a ride of exactly 1800 samples still fits without thinning', () {
      final trace = GhostTrace.fromDistances(_steadyRide(10, 1799))!;
      expect(trace.stepSeconds, 1);
      expect(trace.metres.length, GhostTrace.maxSamples);
    });

    test('a ride too short to race gives no trace', () {
      expect(GhostTrace.fromDistances([]), isNull);
      expect(GhostTrace.fromDistances([0]), isNull);
    });
  });

  group('GhostTrace encode/decode', () {
    test('round-trips through JSON', () {
      final trace = GhostTrace.fromDistances(_steadyRide(7.5, 20))!;
      final restored = GhostTrace.decode(trace.toJson())!;
      expect(restored.stepSeconds, trace.stepSeconds);
      expect(restored.totalSeconds, trace.totalSeconds);
      expect(restored.metres, trace.metres);
    });

    test('reads a bare array as one sample per second', () {
      final trace = GhostTrace.decode('[0,3,6,9]')!;
      expect(trace.stepSeconds, 1);
      expect(trace.totalSeconds, 3);
      expect(trace.distanceAt(2), 6);
    });

    test('never throws on a missing or broken trace', () {
      expect(GhostTrace.decode(null), isNull);
      expect(GhostTrace.decode(''), isNull);
      expect(GhostTrace.decode('not json'), isNull);
      expect(GhostTrace.decode('{"step":1}'), isNull);
      expect(GhostTrace.decode('{"step":1,"m":[0]}'), isNull);
      expect(GhostTrace.decode('{"step":0,"m":[0,1]}'), isNull);
      expect(GhostTrace.decode('{"step":1,"m":[0,"x"]}'), isNull);
      expect(GhostTrace.decode('[1]'), isNull);
    });
  });

  group('GhostTrace.distanceAt', () {
    final trace = GhostTrace.fromDistances(_steadyRide(3, 10))!;

    test('interpolates between samples', () {
      expect(trace.distanceAt(0), 0);
      expect(trace.distanceAt(5), closeTo(15, 0.001));
      expect(trace.distanceAt(5.5), closeTo(16.5, 0.001));
    });

    test('freezes at the finish once the trace ends', () {
      expect(trace.distanceAt(10), 30);
      expect(trace.distanceAt(11), 30);
      expect(trace.distanceAt(99999), 30);
    });

    test('never goes backwards before the start', () {
      expect(trace.distanceAt(-5), 0);
    });

    test('works on a downsampled trace', () {
      final long = GhostTrace.fromDistances(_steadyRide(10, 7200))!;
      expect(long.distanceAt(3600), closeTo(36000, 30));
      expect(long.distanceAt(7200), closeTo(72000, 0.1));
    });

    test('a two-point trace is still usable', () {
      final short = GhostTrace.fromDistances([0, 12])!;
      expect(short.distanceAt(0), 0);
      expect(short.distanceAt(0.5), closeTo(6, 0.001));
      expect(short.distanceAt(5), 12);
    });
  });

  group('GhostTrace.timeAtDistance', () {
    final trace = GhostTrace.fromDistances(_steadyRide(3, 10))!;

    test('finds when the ghost passed a distance', () {
      expect(trace.timeAtDistance(0), 0);
      expect(trace.timeAtDistance(15), closeTo(5, 0.001));
      expect(trace.timeAtDistance(16.5), closeTo(5.5, 0.001));
      expect(trace.timeAtDistance(30), closeTo(10, 0.001));
    });

    test('is null past the furthest point the ghost reached', () {
      expect(trace.timeAtDistance(30.5), isNull);
      expect(trace.timeAtDistance(9999), isNull);
    });

    test('handles a stalled ghost without dividing by zero', () {
      // The ghost stands still for two seconds in the middle (a red light,
      // or a coasting descent that the recording flattened).
      final stalled = GhostTrace.fromDistances([0, 3, 6, 6, 6, 9])!;
      expect(stalled.timeAtDistance(6), 2);
      expect(stalled.distanceAt(3), 6);
    });
  });

  group('Ghost delta', () {
    // PR: 3 m/s for 100 s = 300 m.
    final trace = GhostTrace.fromDistances(_steadyRide(3, 100))!;

    test('is positive when you are ahead of the PR', () {
      // 150 m covered in 40 s; the ghost took 50 s to get here.
      expect(trace.deltaAt(elapsedSeconds: 40, distanceM: 150),
          closeTo(10, 0.001));
    });

    test('is negative when you are behind the PR', () {
      // 150 m covered in 60 s; the ghost was here at 50 s.
      expect(trace.deltaAt(elapsedSeconds: 60, distanceM: 150),
          closeTo(-10, 0.001));
    });

    test('is null once you are past the ghost\'s furthest point', () {
      expect(trace.deltaAt(elapsedSeconds: 120, distanceM: 310), isNull);
    });

    test('knows when the ghost has finished', () {
      expect(trace.hasFinishedBy(99), false);
      expect(trace.hasFinishedBy(100), true);
      expect(trace.hasFinishedBy(101), true);
    });
  });

  group('Ghost on the live ride state (§9)', () {
    final trace = GhostTrace.fromDistances(_steadyRide(3, 100))!;

    ActiveRideState race({
      required int elapsed,
      required double distanceKm,
      GhostTrace? ghost,
    }) =>
        ActiveRideState(
          mode: RideMode.sim,
          rideFile: _route(300),
          ghost: ghost,
          elapsedSeconds: elapsed,
          totalDistanceKm: distanceKm,
        );

    test('no ghost means no dot and no chip', () {
      final s = race(elapsed: 40, distanceKm: 0.15);
      expect(s.ghostProgress, isNull);
      expect(s.ghostDeltaSeconds, isNull);
      expect(s.ghostFinished, false);
    });

    test('ghost progress is a fraction of the route', () {
      final s = race(elapsed: 50, distanceKm: 0.1, ghost: trace);
      expect(s.ghostProgress, closeTo(0.5, 0.001));
    });

    test('ghost progress freezes at the finish line', () {
      final s = race(elapsed: 500, distanceKm: 0.2, ghost: trace);
      expect(s.ghostProgress, 1.0);
      expect(s.ghostFinished, true);
    });

    test('delta is whole seconds, ahead positive and behind negative', () {
      expect(race(elapsed: 40, distanceKm: 0.15, ghost: trace)
          .ghostDeltaSeconds, 10);
      expect(race(elapsed: 60, distanceKm: 0.15, ghost: trace)
          .ghostDeltaSeconds, -10);
    });

    test('riding past the ghost\'s furthest point drops the delta', () {
      final s = race(elapsed: 120, distanceKm: 0.31, ghost: trace);
      expect(s.ghostDeltaSeconds, isNull);
      expect(s.ghostProgress, 1.0);
    });

    test('a ghost is never armed for a structured workout', () {
      final s = ActiveRideState(
        mode: RideMode.erg,
        rideFile: _workout(),
        ghost: trace,
        elapsedSeconds: 50,
      );
      // The route fraction needs a route distance, which a workout has none of.
      expect(s.ghostProgress, isNull);
    });

    test('a route with no points can never raise a ghost', () {
      const s = ActiveRideState(
        mode: RideMode.sim,
        rideFile: RideFile(name: 'x.gpx', displayName: 'x', isRoute: true),
        elapsedSeconds: 50,
        totalDistanceKm: 1,
      );
      expect(s.ghostProgress, isNull);
    });

    test('copyWith keeps the ghost armed', () {
      final s = race(elapsed: 10, distanceKm: 0.05, ghost: trace)
          .copyWith(elapsedSeconds: 20);
      expect(s.ghost, isNotNull);
      expect(s.ghostProgress, closeTo(0.2, 0.001));
    });
  });
}
