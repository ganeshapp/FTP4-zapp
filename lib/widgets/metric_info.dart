import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Plain-language explanations of the numbers FTP4 puts on screen, so a rider
/// never has to guess what a metric means.
///
/// One glossary, shared by the summary tiles, the live dashboard and anything
/// added later. Keys are stable; the copy is deliberately jargon free.
class MetricInfo {
  const MetricInfo._();

  static const avgPower = 'avgPower';
  static const normalizedPower = 'np';
  static const intensityFactor = 'if';
  static const trainingStressScore = 'tss';
  static const work = 'work';
  static const ftp = 'ftp';
  static const wPerKg = 'wPerKg';
  static const cadence = 'cadence';
  static const elevationGain = 'elevationGain';
  static const heartRate = 'hr';

  static const Map<String, (String title, String body)> glossary = {
    avgPower: (
      'Average Power',
      'Every second of the ride added up and divided by time, coasting '
          'included. Simple, but a ride with lots of easy spinning can look '
          'softer than it felt.',
    ),
    normalizedPower: (
      'NP (Normalized Power)',
      'What the ride felt like in watts. Hard surges cost your body more than '
          'easy spinning gives back, so NP counts the hard bits for more. Much '
          'higher than average power means a punchy, uneven ride; close to it '
          'means you rode steady.',
    ),
    intensityFactor: (
      'IF (Intensity Factor)',
      'How hard the ride was for you: NP divided by your FTP. 1.0 means you '
          'rode right at threshold, about as hard as you could hold for an '
          'hour. 0.6 is easy, 0.85 is solid, over 1.0 is a very hard short '
          'effort.',
    ),
    trainingStressScore: (
      'TSS (Training Stress Score)',
      'How much the ride took out of you, intensity and length combined. One '
          'hour at threshold is 100. Under 50 is easy, 50 to 100 is moderate, '
          '150 and up is a big day you will feel tomorrow.',
    ),
    work: (
      'Work (kJ)',
      'Total energy you put into the pedals. It happens to be roughly the '
          'number of calories you burned.',
    ),
    ftp: (
      'FTP',
      'Functional Threshold Power: the power you could hold for about an hour. '
          'Every workout target is a percentage of this number, so keep it '
          'honest.',
    ),
    wPerKg: (
      'W/kg',
      'Watts per kilo: your power divided by your body weight. It is what '
          'decides how fast you climb. 4 W/kg is the classic amateur '
          'milestone, and the reason this app is called FTP4.',
    ),
    cadence: (
      'Cadence',
      'How many times you turn the pedals per minute. Most riders settle '
          'between 80 and 95.',
    ),
    elevationGain: (
      'Elev. Gain',
      'Total metres climbed on the simulated route.',
    ),
    heartRate: (
      'Avg / Max HR',
      'Your average and highest heart rate for the ride.',
    ),
  };

  static bool has(String? key) => key != null && glossary.containsKey(key);
}

/// Open the plain-language explanation of [key]. Does nothing for a metric
/// with no glossary entry, so call sites can pass a key unconditionally.
Future<void> showMetricInfo(BuildContext context, String? key) async {
  final entry = key == null ? null : MetricInfo.glossary[key];
  if (entry == null) return;

  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF2C2C2C),
      title: Text(
        entry.$1,
        style: GoogleFonts.inter(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
      content: Text(
        entry.$2,
        style: GoogleFonts.inter(
          fontSize: 14,
          height: 1.45,
          color: Colors.white70,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Got it'),
        ),
      ],
    ),
  );
}

/// The small `(?)` next to a metric label — the visual cue that tapping
/// explains what the number means.
class MetricInfoCue extends StatelessWidget {
  final double size;

  const MetricInfoCue({super.key, this.size = 12});

  @override
  Widget build(BuildContext context) {
    return Icon(
      Icons.help_outline,
      size: size,
      color: Colors.white24,
    );
  }
}
