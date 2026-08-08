import 'package:flutter_test/flutter_test.dart';
import 'package:ftp4/theme/zones.dart';

void main() {
  group('PowerZones', () {
    test('zone boundaries in %FTP (Z1 bound exclusive, rest inclusive)', () {
      expect(PowerZones.zoneForPct(0), 1);
      expect(PowerZones.zoneForPct(54.9), 1);
      // Exactly 55% is Z2 Endurance — must match the web builder's
      // `pct < 55 → Z1` and the spec table 'Z1 < 55, Z2 55-75'.
      expect(PowerZones.zoneForPct(55), 2);
      expect(PowerZones.zoneForPct(55.1), 2);
      expect(PowerZones.zoneForPct(75), 2);
      expect(PowerZones.zoneForPct(75.1), 3);
      expect(PowerZones.zoneForPct(90), 3);
      expect(PowerZones.zoneForPct(90.1), 4);
      expect(PowerZones.zoneForPct(105), 4);
      expect(PowerZones.zoneForPct(105.1), 5);
      expect(PowerZones.zoneForPct(120), 5);
      expect(PowerZones.zoneForPct(120.1), 6);
      expect(PowerZones.zoneForPct(150), 6);
      expect(PowerZones.zoneForPct(150.1), 7);
      expect(PowerZones.zoneForPct(400), 7);
    });

    test('zoneForPower converts via FTP', () {
      expect(PowerZones.zoneForPower(100, 200), 1); // 50%
      expect(PowerZones.zoneForPower(200, 200), 4); // 100%
      expect(PowerZones.zoneForPower(320, 200), 7); // 160%
      expect(PowerZones.zoneForPower(300, 0), 1); // guard
    });

    test('colors and names line up with the web builder', () {
      expect(PowerZones.colors.length, 7);
      expect(PowerZones.names.length, 7);
      expect(PowerZones.colorForZone(1).toARGB32(), 0xFF6B7280);
      expect(PowerZones.colorForZone(4).toARGB32(), 0xFFEAB308);
      expect(PowerZones.colorForZone(7).toARGB32(), 0xFFA855F7);
      expect(PowerZones.nameForZone(4), 'Threshold');
      // Out-of-range zone numbers clamp instead of throwing
      expect(PowerZones.colorForZone(0), PowerZones.colors.first);
      expect(PowerZones.colorForZone(9), PowerZones.colors.last);
    });
  });

  group('HrZones', () {
    test('5-zone boundaries from max HR', () {
      const maxHr = 200;
      expect(HrZones.zoneForHr(119, maxHr), 1); // <60%
      expect(HrZones.zoneForHr(120, maxHr), 2); // 60%
      expect(HrZones.zoneForHr(140, maxHr), 3); // 70%
      expect(HrZones.zoneForHr(160, maxHr), 4); // 80%
      expect(HrZones.zoneForHr(180, maxHr), 5); // 90%
      expect(HrZones.zoneForHr(199, maxHr), 5);
    });

    test('unknown max HR falls back to gray', () {
      expect(HrZones.colorForHr(150, null), HrZones.colors.first);
    });
  });
}
