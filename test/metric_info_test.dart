import 'package:flutter_test/flutter_test.dart';
import 'package:ftp4/widgets/metric_info.dart';

/// §5: the glossary is the single source of the plain-language copy, so the
/// wording is pinned here — a reworded entry has to be a deliberate edit.
void main() {
  group('MetricInfo.has', () {
    test('true for every glossary key', () {
      for (final key in MetricInfo.glossary.keys) {
        expect(MetricInfo.has(key), isTrue, reason: key);
      }
    });

    test('false for null and for an unknown key', () {
      expect(MetricInfo.has(null), isFalse);
      expect(MetricInfo.has('speed'), isFalse);
    });
  });

  group('glossary', () {
    test('covers every metric the summary and live tiles explain', () {
      expect(
        MetricInfo.glossary.keys.toSet(),
        {
          MetricInfo.avgPower,
          MetricInfo.normalizedPower,
          MetricInfo.intensityFactor,
          MetricInfo.trainingStressScore,
          MetricInfo.work,
          MetricInfo.ftp,
          MetricInfo.wPerKg,
          MetricInfo.cadence,
          MetricInfo.elevationGain,
          MetricInfo.heartRate,
        },
      );
    });

    test('every entry has a title and a non-empty body', () {
      for (final entry in MetricInfo.glossary.entries) {
        expect(entry.value.$1, isNotEmpty, reason: entry.key);
        expect(entry.value.$2.length, greaterThan(20), reason: entry.key);
      }
    });

    test('titles read as the labels riders see', () {
      expect(MetricInfo.glossary[MetricInfo.avgPower]!.$1, 'Average Power');
      expect(MetricInfo.glossary[MetricInfo.normalizedPower]!.$1,
          'NP (Normalized Power)');
      expect(MetricInfo.glossary[MetricInfo.intensityFactor]!.$1,
          'IF (Intensity Factor)');
      expect(MetricInfo.glossary[MetricInfo.trainingStressScore]!.$1,
          'TSS (Training Stress Score)');
      expect(MetricInfo.glossary[MetricInfo.work]!.$1, 'Work (kJ)');
      expect(MetricInfo.glossary[MetricInfo.ftp]!.$1, 'FTP');
      expect(MetricInfo.glossary[MetricInfo.wPerKg]!.$1, 'W/kg');
      expect(MetricInfo.glossary[MetricInfo.cadence]!.$1, 'Cadence');
      expect(MetricInfo.glossary[MetricInfo.elevationGain]!.$1, 'Elev. Gain');
      expect(MetricInfo.glossary[MetricInfo.heartRate]!.$1, 'Avg / Max HR');
    });

    test('the copy is the agreed plain-language wording', () {
      expect(
        MetricInfo.glossary[MetricInfo.intensityFactor]!.$2,
        'How hard the ride was for you: NP divided by your FTP. 1.0 means '
        'you rode right at threshold, about as hard as you could hold for an '
        'hour. 0.6 is easy, 0.85 is solid, over 1.0 is a very hard short '
        'effort.',
      );
      expect(
        MetricInfo.glossary[MetricInfo.trainingStressScore]!.$2,
        'How much the ride took out of you, intensity and length combined. '
        'One hour at threshold is 100. Under 50 is easy, 50 to 100 is '
        'moderate, 150 and up is a big day you will feel tomorrow.',
      );
      expect(
        MetricInfo.glossary[MetricInfo.work]!.$2,
        'Total energy you put into the pedals. It happens to be roughly the '
        'number of calories you burned.',
      );
      expect(
        MetricInfo.glossary[MetricInfo.elevationGain]!.$2,
        'Total metres climbed on the simulated route.',
      );
      expect(
        MetricInfo.glossary[MetricInfo.heartRate]!.$2,
        'Your average and highest heart rate for the ride.',
      );
    });

    test('W/kg explains the name of the app', () {
      expect(MetricInfo.glossary[MetricInfo.wPerKg]!.$2, contains('4 W/kg'));
      expect(MetricInfo.glossary[MetricInfo.wPerKg]!.$2, contains('FTP4'));
    });

    test('no entry leans on jargon the entry itself does not explain', () {
      expect(MetricInfo.glossary[MetricInfo.cadence]!.$2,
          isNot(contains('rpm')));
    });
  });
}
