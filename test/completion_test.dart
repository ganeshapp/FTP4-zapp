import 'package:flutter_test/flutter_test.dart';
import 'package:ftp4/models/ride_file.dart';
import 'package:ftp4/providers/ride_provider.dart';

/// A 1000 m route.
RideFile _route() => RideFile(
      name: 'hillview.gpx',
      displayName: 'Hillview',
      isRoute: true,
      gpxPoints: const [
        GpxPoint(lat: 1, lon: 1, elevation: 0, cumulativeDistanceM: 0),
        GpxPoint(lat: 1.01, lon: 1, elevation: 0, cumulativeDistanceM: 1000),
      ],
      smoothedElevations: const [0, 0],
    );

/// A 600-second workout.
RideFile _workout() => const RideFile(
      name: 'sweet_spot.json',
      displayName: 'Sweet Spot',
      isRoute: false,
      intervals: [
        BikeInterval(durationSeconds: 300, startFtpPct: 60),
        BikeInterval(durationSeconds: 300, startFtpPct: 90),
      ],
    );

void main() {
  group('Route completion (§4)', () {
    ActiveRideState ride(double km) => ActiveRideState(
          mode: RideMode.sim,
          rideFile: _route(),
          totalDistanceKm: km,
        );

    test('half a route earns nothing', () {
      expect(ride(0.5).routeCompleted, isFalse);
      expect(ride(0.5).earnsCompletion, isFalse);
    });

    test('99% counts — stopping a metre short still finished the route', () {
      expect(ride(0.99).routeCompleted, isTrue);
      expect(ride(0.99).earnsCompletion, isTrue);
    });

    test('just under 99% does not count', () {
      expect(ride(0.9889).routeCompleted, isFalse);
    });

    test('riding past the end still counts', () {
      expect(ride(1.4).routeCompleted, isTrue);
    });

    test('a route with no distance can never be completed', () {
      const empty = ActiveRideState(
        mode: RideMode.sim,
        rideFile: RideFile(name: 'x.gpx', displayName: 'x', isRoute: true),
        totalDistanceKm: 5,
      );
      expect(empty.routeCompleted, isFalse);
      expect(empty.earnsCompletion, isFalse);
    });
  });

  group('Workout completion (§4)', () {
    ActiveRideState ride(int elapsed) => ActiveRideState(
          mode: RideMode.erg,
          rideFile: _workout(),
          elapsedSeconds: elapsed,
        );

    test('quitting early saves the ride but earns no badge', () {
      expect(ride(120).workoutCompleted, isFalse);
      expect(ride(120).earnsCompletion, isFalse);
    });

    test('running to 99% of the planned duration counts', () {
      expect(ride(594).workoutCompleted, isTrue); // 0.99 × 600
      expect(ride(594).earnsCompletion, isTrue);
      expect(ride(593).workoutCompleted, isFalse);
    });

    test('a workout with no blocks can never be completed', () {
      const empty = ActiveRideState(
        mode: RideMode.erg,
        rideFile: RideFile(name: 'x.json', displayName: 'x', isRoute: false),
        elapsedSeconds: 900,
      );
      expect(empty.workoutCompleted, isFalse);
    });
  });

  test('Just Ride never earns a completion', () {
    const justRide = ActiveRideState(
      mode: RideMode.free,
      elapsedSeconds: 3600,
      totalDistanceKm: 30,
    );
    expect(justRide.earnsCompletion, isFalse);
    expect(justRide.routeCompleted, isFalse);
    expect(justRide.workoutCompleted, isFalse);
  });

  test('an ERG ride is judged on time, a free ride on distance', () {
    // A finished workout that happens to have covered little ground.
    final erg = ActiveRideState(
      mode: RideMode.erg,
      rideFile: _workout(),
      elapsedSeconds: 600,
      totalDistanceKm: 0.2,
    );
    expect(erg.earnsCompletion, isTrue);

    // A route ride that lasted a long time but stopped early.
    final sim = ActiveRideState(
      mode: RideMode.sim,
      rideFile: _route(),
      elapsedSeconds: 7200,
      totalDistanceKm: 0.3,
    );
    expect(sim.earnsCompletion, isFalse);
  });
}
