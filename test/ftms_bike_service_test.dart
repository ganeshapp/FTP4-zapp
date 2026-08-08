import 'package:flutter_test/flutter_test.dart';
import 'package:ftp4/services/ftms_bike_service.dart';

void main() {
  group('encodeTargetPower', () {
    test('200 W → [0x05, 0xC8, 0x00]', () {
      expect(FtmsBikeService.encodeTargetPower(200), [0x05, 0xC8, 0x00]);
    });

    test('1 W → [0x05, 0x01, 0x00]', () {
      expect(FtmsBikeService.encodeTargetPower(1), [0x05, 0x01, 0x00]);
    });

    test('350 W little-endian', () {
      // 350 = 0x015E
      expect(FtmsBikeService.encodeTargetPower(350), [0x05, 0x5E, 0x01]);
    });

    test('clamps above 1000 W', () {
      // 1000 = 0x03E8
      expect(FtmsBikeService.encodeTargetPower(2500), [0x05, 0xE8, 0x03]);
    });

    test('clamps negative to 0', () {
      expect(FtmsBikeService.encodeTargetPower(-50), [0x05, 0x00, 0x00]);
    });
  });

  group('encodeSimGrade', () {
    test('5.0% → grade payload 500 (0xF4 0x01) — the v1.0.7 bug is dead', () {
      final bytes = FtmsBikeService.encodeSimGrade(5.0);
      expect(bytes.length, 7);
      expect(bytes[0], 0x11); // opcode
      expect(bytes[1], 0x00); // wind speed lo
      expect(bytes[2], 0x00); // wind speed hi
      expect(bytes[3], 0xF4); // grade lo
      expect(bytes[4], 0x01); // grade hi
      expect(bytes[5], 40); // crr → 0.004
      expect(bytes[6], 51); // cw → 0.51 kg/m
    });

    test('0% → grade payload 0', () {
      final bytes = FtmsBikeService.encodeSimGrade(0);
      expect(bytes.sublist(3, 5), [0x00, 0x00]);
    });

    test('negative grade uses two\'s complement sint16', () {
      // -5.0% → -500 → 0xFE0C
      final bytes = FtmsBikeService.encodeSimGrade(-5.0);
      expect(bytes[3], 0x0C);
      expect(bytes[4], 0xFE);
    });

    test('clamps to +20.0%', () {
      // 20.0% → 2000 = 0x07D0
      final bytes = FtmsBikeService.encodeSimGrade(35.0);
      expect(bytes[3], 0xD0);
      expect(bytes[4], 0x07);
    });

    test('clamps to -10.0%', () {
      // -10.0% → -1000 → 0xFC18
      final bytes = FtmsBikeService.encodeSimGrade(-22.0);
      expect(bytes[3], 0x18);
      expect(bytes[4], 0xFC);
    });
  });

  group('parseIndoorBikeData (0x2AD2 flag walking)', () {
    test('speed + cadence + power', () {
      // flags: bit0=0 (speed present), bit2 cadence, bit6 power → 0x0044
      // speed 25.00 km/h → 2500 = 0x09C4; cadence 90 rpm → 180 = 0x00B4;
      // power 250 W → 0x00FA
      final reading = FtmsBikeService.parseIndoorBikeData(
          [0x44, 0x00, 0xC4, 0x09, 0xB4, 0x00, 0xFA, 0x00]);
      expect(reading, isNotNull);
      expect(reading!.speedKmh, closeTo(25.0, 0.001));
      expect(reading.cadenceRpm, 90);
      expect(reading.powerW, 250);
      expect(reading.hrBpm, isNull);
      expect(reading.totalDistanceM, isNull);
    });

    test('More Data flag set: no speed field; power + HR', () {
      // flags: bit0=1 (speed absent), bit6 power, bit9 HR → 0x0241
      final reading = FtmsBikeService.parseIndoorBikeData(
          [0x41, 0x02, 0xC8, 0x00, 0x96]);
      expect(reading, isNotNull);
      expect(reading!.speedKmh, isNull); // absent from this packet, NOT zero
      expect(reading.powerW, 200);
      expect(reading.hrBpm, 150);
    });

    test('More Data continuation merges onto the previous packet', () {
      // Packet 1 (bit0=0): speed 25 km/h + cadence 90 rpm → 0x0004
      final first = FtmsBikeService.parseIndoorBikeData(
          [0x04, 0x00, 0xC4, 0x09, 0xB4, 0x00])!;
      // Packet 2 (bit0=1 More Data): power 200 W + HR 150 → 0x0241
      final second = FtmsBikeService.parseIndoorBikeData(
          [0x41, 0x02, 0xC8, 0x00, 0x96])!;
      final merged = second.mergedOnto(first);
      // Fields absent from packet 2 carry forward instead of zeroing.
      expect(merged.speedKmh, closeTo(25.0, 0.001));
      expect(merged.cadenceRpm, 90);
      expect(merged.powerW, 200);
      expect(merged.hrBpm, 150);
    });

    test('total distance is uint24', () {
      // flags: bit0=1, bit4 distance → 0x0011; 100000 m = 0x0186A0
      final reading = FtmsBikeService.parseIndoorBikeData(
          [0x11, 0x00, 0xA0, 0x86, 0x01]);
      expect(reading!.totalDistanceM, 100000);
    });

    test('negative power is signed', () {
      // flags: bit0=1, bit6 power → 0x0041; -50 = 0xFFCE
      final reading =
          FtmsBikeService.parseIndoorBikeData([0x41, 0x00, 0xCE, 0xFF]);
      expect(reading!.powerW, -50);
    });

    test('average speed/cadence fields are skipped correctly', () {
      // flags: bit0=0 speed, bit1 avgSpeed, bit2 cadence, bit3 avgCadence,
      // bit6 power → 0x004E
      // speed 3000 (30 km/h), avgSpeed 2000, cadence 160 (80 rpm),
      // avgCadence 150, power 210
      final reading = FtmsBikeService.parseIndoorBikeData([
        0x4E, 0x00, //
        0xB8, 0x0B, // speed 3000
        0xD0, 0x07, // avg speed 2000 (skipped)
        0xA0, 0x00, // cadence 160
        0x96, 0x00, // avg cadence (skipped)
        0xD2, 0x00, // power 210
      ]);
      expect(reading!.speedKmh, closeTo(30.0, 0.001));
      expect(reading.cadenceRpm, 80);
      expect(reading.powerW, 210);
    });

    test('truncated packet does not crash (bounds-checked)', () {
      // Flags claim power present but the bytes are missing.
      final reading = FtmsBikeService.parseIndoorBikeData([0x41, 0x00]);
      expect(reading, isNotNull);
      expect(reading!.powerW, isNull);
    });

    test('walk stops at the first field that does not fit', () {
      // flags: bit0=1, bit8 energy, bit9 HR → 0x0301. Only 2 of the 5
      // energy bytes arrived, so the walk must stop there — HR must NOT be
      // read from the orphaned energy bytes at a stale offset.
      final reading =
          FtmsBikeService.parseIndoorBikeData([0x01, 0x03, 0x2A, 0x00]);
      expect(reading, isNotNull);
      expect(reading!.hrBpm, isNull);
    });

    test('too-short packet returns null', () {
      expect(FtmsBikeService.parseIndoorBikeData([0x44]), isNull);
    });
  });

  group('parseHeartRate (0x2A37)', () {
    test('uint8 heart rate', () {
      final reading = FtmsBikeService.parseHeartRate([0x00, 75]);
      expect(reading!.heartRate, 75);
    });

    test('uint16 heart rate', () {
      final reading = FtmsBikeService.parseHeartRate([0x01, 0x2C, 0x01]);
      expect(reading!.heartRate, 300);
    });

    test('RR intervals never become cadence', () {
      // flags 0x10 = RR present; parser must ignore them entirely
      final reading = FtmsBikeService.parseHeartRate([0x10, 80, 0x40, 0x03]);
      expect(reading!.heartRate, 80);
    });
  });
}
