import 'package:flutter_test/flutter_test.dart';
import 'package:ftp4/services/ble_service.dart';
import 'package:ftp4/services/ftms_bike_service.dart';

/// §8: a Garmin watch drops the BLE link the moment nobody is subscribed to
/// its HR characteristic. These tests pin the two rules that keep it alive:
/// the HR subscription is only ever torn down by an explicit disconnect, and
/// a paired HR sensor always auto-reconnects — ride or no ride.
/// Collect everything `hrStream` publishes around [act]. The stream replays
/// the current reading before forwarding live packets, and the replay is
/// asynchronous, so the queue is drained before and after acting.
Future<List<int>> _watchHrStream(void Function() act) async {
  final seen = <int>[];
  final sub =
      FtmsBikeService.instance.hrStream.listen((r) => seen.add(r.heartRate));
  await pumpEventQueue();
  act();
  await pumpEventQueue();
  await sub.cancel();
  return seen;
}

void main() {
  final svc = FtmsBikeService.instance;
  final ble = BleService.instance;

  setUp(() {
    svc.stopHrListening();
    svc.stopTrainerListening();
    ble.disableAutoReconnect();
  });

  group('HR subscription lifecycle', () {
    test('no subscription before a sensor connects', () {
      expect(svc.isHrListening, isFalse);
      expect(svc.lastHr.heartRate, 0);
      expect(svc.effectiveHrBpm, 0);
    });

    test('a packet updates the latest reading and the live stream', () async {
      final seen = await _watchHrStream(() {
        svc.receiveHrPacketForTest([0x00, 146]);
      });

      expect(svc.lastHr.heartRate, 146);
      expect(svc.effectiveHrBpm, 146);
      // Current reading first (0, nothing yet), then the packet.
      expect(seen, [0, 146]);
    });

    test('a new listener gets the current reading straight away', () async {
      svc.receiveHrPacketForTest([0x00, 132]);
      expect((await svc.hrStream.first).heartRate, 132);
    });

    test('a malformed packet leaves the last good reading alone', () {
      svc.receiveHrPacketForTest([0x00, 138]);
      svc.receiveHrPacketForTest([0x00]); // too short to decode
      expect(svc.lastHr.heartRate, 138);
    });

    test('ending a ride does NOT wipe the heart rate (the Garmin bug)', () {
      svc.receiveHrPacketForTest([0x00, 151]);

      // What _finishRide() calls: trainer streams only.
      svc.stopTrainerListening();

      expect(svc.lastHr.heartRate, 151);
      expect(svc.effectiveHrBpm, 151);
    });

    test('only an explicit disconnect clears the heart rate', () async {
      svc.receiveHrPacketForTest([0x00, 151]);

      final seen = await _watchHrStream(svc.stopHrListening);

      expect(svc.lastHr.heartRate, 0);
      expect(svc.effectiveHrBpm, 0);
      expect(seen, [151, 0]);
    });

    test('the bike\'s own HR is still the fallback with no strap paired', () {
      svc.stopHrListening();
      expect(svc.effectiveHrBpm, 0);
    });
  });

  group('A silent sensor stops counting', () {
    // A strap whose battery dies mid-ride keeps its GATT link but stops
    // notifying. Replaying the last BPM would write a fabricated heart rate
    // into every RidePoint for the rest of the ride, and into the TCX.
    test('a frozen reading expires instead of being recorded forever',
        () async {
      svc.receiveHrPacketForTest([0x00, 151]);
      expect(svc.effectiveHrBpm, 151);

      final seen = await _watchHrStream(svc.expireHrForTest);

      expect(svc.lastHr.heartRate, 0);
      expect(svc.effectiveHrBpm, 0);
      // The chips are told, so they fall back to `--` instead of 151 bpm.
      expect(seen, [151, 0]);
    });

    test('a fresh packet revives it', () {
      svc.receiveHrPacketForTest([0x00, 151]);
      svc.expireHrForTest();
      svc.receiveHrPacketForTest([0x00, 148]);
      expect(svc.effectiveHrBpm, 148);
    });

    test('expiring twice publishes nothing the second time', () async {
      svc.receiveHrPacketForTest([0x00, 151]);
      svc.expireHrForTest();

      final seen = await _watchHrStream(svc.expireHrForTest);

      expect(seen, [0]);
    });
  });

  group('willAutoReconnect', () {
    test('an HR sensor comes back even between rides', () {
      ble.disableAutoReconnect();
      expect(ble.willAutoReconnect(BleDeviceRole.heartRate), isTrue);
    });

    test('the trainer only reconnects while a ride is running', () {
      ble.disableAutoReconnect();
      expect(ble.willAutoReconnect(BleDeviceRole.trainer), isFalse);

      ble.enableAutoReconnect();
      expect(ble.willAutoReconnect(BleDeviceRole.trainer), isTrue);
      expect(ble.willAutoReconnect(BleDeviceRole.heartRate), isTrue);
    });
  });
}
