import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:ftp4/models/ride_file.dart';
import 'package:ftp4/models/ride_point.dart';
import 'package:ftp4/providers/ride_provider.dart';

RidePoint _pt(int t, int power) => RidePoint(
      elapsedSeconds: t,
      powerW: power,
      cadenceRpm: 90,
      speedKmh: 30,
      cumulativeDistanceKm: t * 30 / 3600,
    );

void main() {
  group('NpCalculator', () {
    test('constant power → NP equals that power', () {
      final np = NpCalculator();
      double last = 0;
      for (var i = 0; i < 120; i++) {
        last = np.addSample(200);
      }
      expect(last, closeTo(200, 0.001));
    });

    test('matches brute-force 30 s rolling computation', () {
      // Alternating 100/300 W synthetic ride
      final powers =
          List.generate(180, (i) => (i ~/ 30).isEven ? 100 : 300);

      final calc = NpCalculator();
      double incremental = 0;
      for (final p in powers) {
        incremental = calc.addSample(p);
      }

      // Brute force: same semantics — growing window until 30 samples,
      // then rolling; mean of 4th powers over every tick; ^0.25.
      double fourthSum = 0;
      for (var i = 0; i < powers.length; i++) {
        final start = max(0, i - 29);
        final window = powers.sublist(start, i + 1);
        final avg = window.reduce((a, b) => a + b) / window.length;
        fourthSum += pow(avg, 4);
      }
      final brute = pow(fourthSum / powers.length, 0.25).toDouble();

      expect(incremental, closeTo(brute, 0.01));
      // NP of a variable ride exceeds its plain average (200 W)
      expect(incremental, greaterThan(200));
    });

    test('reset clears state', () {
      final calc = NpCalculator();
      calc.addSample(400);
      calc.reset();
      expect(calc.np, 0);
      expect(calc.addSample(100), closeTo(100, 0.001));
    });
  });

  group('IF and TSS', () {
    test('IF = NP / FTP', () {
      expect(RideMath.intensityFactor(190, 200), closeTo(0.95, 0.0001));
      expect(RideMath.intensityFactor(200, 0), 0); // guard
    });

    test('one hour at FTP = 100 TSS', () {
      expect(RideMath.tss(3600, 200, 200), closeTo(100, 0.0001));
    });

    test('30 min at IF 0.95 → 45.125 TSS', () {
      expect(RideMath.tss(1800, 190, 200), closeTo(45.125, 0.001));
    });
  });

  group('bestRollingAvgPower', () {
    test('finds the best window', () {
      expect(RideMath.bestRollingAvgPower([100, 200, 300, 400], 2),
          closeTo(350, 0.001));
    });

    test('window equal to ride length', () {
      expect(RideMath.bestRollingAvgPower([100, 300], 2), closeTo(200, 0.001));
    });

    test('null when the ride is shorter than the window', () {
      expect(RideMath.bestRollingAvgPower([100, 200], 3), isNull);
    });
  });

  group('estimateFtp (§6)', () {
    test('best 20-min rolling average × 0.95', () {
      // 25 minutes: 5 min at 150, then 20 min at 250 → best20 window is
      // the last 1200 s at exactly 250 → FTP = 238.
      final telemetry = [
        for (var t = 0; t < 300; t++) _pt(t, 150),
        for (var t = 300; t < 1800; t++) _pt(t, 250),
      ];
      final estimate = RideMath.estimateFtp(
          telemetry: telemetry, displayName: 'Sweet Spot')!;
      expect(estimate.ftpW, (250 * 0.95).round());
      expect(estimate.isRampTest, isFalse);
      expect(estimate.basis, 'Best 20 minutes 250 W');
    });

    test('ramp test uses best 60 s × 0.75', () {
      final telemetry = [
        for (var t = 0; t < 120; t++) _pt(t, 200),
        for (var t = 120; t < 180; t++) _pt(t, 400),
      ];
      final estimate = RideMath.estimateFtp(
          telemetry: telemetry, displayName: 'FTP4 Ramp Test')!;
      expect(estimate.ftpW, (400 * 0.75).round());
      expect(estimate.isRampTest, isTrue);
      // The dialog explains where the number came from (§6).
      expect(estimate.basis, 'Best minute 400 W');
      expect(estimate.explanation, contains('75%'));
    });

    test('too-short ride → null', () {
      final telemetry = [for (var t = 0; t < 600; t++) _pt(t, 250)];
      expect(
          RideMath.estimateFtp(telemetry: telemetry, displayName: 'Short'),
          isNull);
    });
  });

  group('lookAheadGradePct', () {
    RideFile route(List<double> cumDists, List<double> smoothed) {
      return RideFile(
        name: 'r.gpx',
        displayName: 'r',
        isRoute: true,
        gpxPoints: [
          for (var i = 0; i < cumDists.length; i++)
            GpxPoint(
              lat: 37.0,
              lon: 127.0,
              elevation: smoothed[i],
              cumulativeDistanceM: cumDists[i],
            ),
        ],
        smoothedElevations: smoothed,
      );
    }

    test('positive grade between bracketing points', () {
      final r = route([0, 100, 200], [0, 5, 5]);
      // At 0 m the 15 m look-ahead falls in segment [0,100]: 5/100 = 5%
      expect(RideMath.lookAheadGradePct(r, 0), closeTo(5.0, 0.001));
    });

    test('signed negative grade (bike trainers simulate downhill)', () {
      final r = route([0, 100, 200], [10, 10, 4]);
      // At 90 m the look-ahead (105 m) falls in segment [100,200]: -6%
      expect(RideMath.lookAheadGradePct(r, 90), closeTo(-6.0, 0.001));
    });

    test('past the end of the route → 0', () {
      final r = route([0, 100], [0, 5]);
      expect(RideMath.lookAheadGradePct(r, 500), 0);
    });
  });
}
