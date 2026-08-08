import 'package:flutter/material.dart';

/// Power zone model (Coggan 7-zone, %FTP) + heart-rate 5-zone helper.
///
/// All functions are pure so they can be unit-tested and shared between the
/// live screen, the library previews, and the post-ride summary.
/// Zone colors match the FTP4 web workout builder exactly.
class PowerZones {
  PowerZones._();

  /// Zone colors Z1..Z7 (same hexes as the web builder).
  static const List<Color> colors = [
    Color(0xFF6B7280), // Z1 Recovery
    Color(0xFF3B82F6), // Z2 Endurance
    Color(0xFF22C55E), // Z3 Tempo
    Color(0xFFEAB308), // Z4 Threshold
    Color(0xFFF97316), // Z5 VO2 Max
    Color(0xFFEF4444), // Z6 Anaerobic
    Color(0xFFA855F7), // Z7 Neuromuscular
  ];

  static const List<String> names = [
    'Recovery',
    'Endurance',
    'Tempo',
    'Threshold',
    'VO2 Max',
    'Anaerobic',
    'Neuromuscular',
  ];

  /// Upper bound of each zone in %FTP (Z7 is unbounded). Z1's bound is
  /// exclusive (Z1 < 55, Z2 55-75, per the spec table and the web
  /// builder's `pct < 55` test); the rest are inclusive.
  static const List<double> upperBoundsPct = [55, 75, 90, 105, 120, 150];

  /// Zone number (1-7) for a %FTP value. Exactly 55% is Z2 Endurance,
  /// matching the web builder.
  static int zoneForPct(double pctFtp) {
    if (pctFtp < upperBoundsPct[0]) return 1;
    for (var i = 1; i < upperBoundsPct.length; i++) {
      if (pctFtp <= upperBoundsPct[i]) return i + 1;
    }
    return 7;
  }

  /// Zone number (1-7) for an absolute power given the rider's FTP.
  static int zoneForPower(num watts, int ftp) {
    if (ftp <= 0) return 1;
    return zoneForPct(watts / ftp * 100);
  }

  /// Color for a zone number (1-7).
  static Color colorForZone(int zone) => colors[(zone - 1).clamp(0, 6)];

  /// Name for a zone number (1-7).
  static String nameForZone(int zone) => names[(zone - 1).clamp(0, 6)];

  /// Convenience: color for a %FTP value.
  static Color colorForPct(double pctFtp) => colorForZone(zoneForPct(pctFtp));

  /// Convenience: color for an absolute power given FTP.
  static Color colorForPower(num watts, int ftp) =>
      colorForZone(zoneForPower(watts, ftp));
}

/// Heart-rate 5-zone helper (percent of max HR):
/// gray <60%, blue 60-70%, green 70-80%, orange 80-90%, red 90%+.
class HrZones {
  HrZones._();

  static const List<Color> colors = [
    Color(0xFF6B7280), // Z1 gray
    Colors.blue, // Z2
    Colors.green, // Z3
    Colors.orange, // Z4
    Colors.red, // Z5
  ];

  /// Zone number (1-5) for a heart rate given the rider's max HR.
  static int zoneForHr(num hrBpm, int maxHr) {
    if (maxHr <= 0 || hrBpm <= 0) return 1;
    final frac = hrBpm / maxHr;
    if (frac < 0.6) return 1;
    if (frac < 0.7) return 2;
    if (frac < 0.8) return 3;
    if (frac < 0.9) return 4;
    return 5;
  }

  /// Color for a heart rate given max HR. Falls back to gray when max HR
  /// is unknown.
  static Color colorForHr(num hrBpm, int? maxHr) {
    if (maxHr == null) return colors[0];
    return colors[zoneForHr(hrBpm, maxHr) - 1];
  }
}
