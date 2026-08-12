import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'ble_service.dart';

/// BLE characteristic UUIDs.
class _CharUuids {
  static final indoorBikeData = Guid('00002ad2-0000-1000-8000-00805f9b34fb');
  static final supportedPowerRange =
      Guid('00002ad8-0000-1000-8000-00805f9b34fb');
  static final controlPoint = Guid('00002ad9-0000-1000-8000-00805f9b34fb');
  static final hrMeasurement = Guid('00002a37-0000-1000-8000-00805f9b34fb');
}

/// Parsed snapshot from the FTMS Indoor Bike Data characteristic (0x2AD2).
/// The machine's broadcast is the source of truth for telemetry; commanded
/// values are only requests.
///
/// Every field is nullable: null means "absent from this packet". Per FTMS,
/// a bike whose field set exceeds the ATT payload splits one record across
/// multiple notifications ("More Data" continuation packets), so a single
/// packet is NOT a complete snapshot.
class BikeReading {
  final double? speedKmh;
  final int? cadenceRpm;
  final int? powerW;
  final int? avgPowerW;
  final int? resistanceLevel;
  final int? hrBpm;
  final double? totalDistanceM;

  const BikeReading({
    this.speedKmh,
    this.cadenceRpm,
    this.powerW,
    this.avgPowerW,
    this.resistanceLevel,
    this.hrBpm,
    this.totalDistanceM,
  });

  /// Merge this (possibly partial) packet onto [prev]: fields absent from
  /// this notification carry forward instead of being wiped to zero.
  BikeReading mergedOnto(BikeReading prev) => BikeReading(
        speedKmh: speedKmh ?? prev.speedKmh,
        cadenceRpm: cadenceRpm ?? prev.cadenceRpm,
        powerW: powerW ?? prev.powerW,
        avgPowerW: avgPowerW ?? prev.avgPowerW,
        resistanceLevel: resistanceLevel ?? prev.resistanceLevel,
        hrBpm: hrBpm ?? prev.hrBpm,
        totalDistanceM: totalDistanceM ?? prev.totalDistanceM,
      );
}

/// Parsed heart rate from the HR Measurement characteristic (0x2A37).
class HrReading {
  final int heartRate;

  const HrReading({required this.heartRate});
}

/// FTMS Control Point result codes (byte 2 of the 0x80 indication).
class FtmsResultCode {
  static const success = 0x01;
  static const opCodeNotSupported = 0x02;
  static const invalidParameter = 0x03;
  static const operationFailed = 0x04;
  static const controlNotPermitted = 0x05;
}

/// Hardware abstraction layer for FTMS indoor-bike control and sensor reads.
class FtmsBikeService {
  FtmsBikeService._();
  static final instance = FtmsBikeService._();

  StreamSubscription? _bikeDataSub;
  StreamSubscription? _hrDataSub;
  StreamSubscription? _controlIndicationSub;

  BikeReading _lastBike = const BikeReading();
  HrReading _lastHr = const HrReading(heartRate: 0);
  DateTime? _lastBikeAt;
  Timer? _hrStaleTimer;

  /// How long a heart rate survives without a fresh packet. A strap whose
  /// battery dies, or a watch that keeps its GATT link but stops notifying,
  /// would otherwise freeze the last BPM — and the ride tick would record
  /// that fabricated number every second for the rest of the ride.
  static const hrMaxAge = Duration(seconds: 10);

  final _hrController = StreamController<HrReading>.broadcast();

  BikeReading get lastBike => _lastBike;
  HrReading get lastHr => _lastHr;

  /// Every heart-rate packet, for the live readouts on the Pair Devices
  /// screen and the Library status strip. Each new listener gets the current
  /// reading straight away, then every update.
  Stream<HrReading> get hrStream async* {
    yield _lastHr;
    yield* _hrController.stream;
  }

  /// True when no Indoor Bike Data notification has arrived within [maxAge]
  /// (e.g. a mid-ride BLE dropout). Consumers should record zeros instead
  /// of replaying the frozen pre-drop reading.
  bool isBikeStale({Duration maxAge = const Duration(seconds: 5)}) =>
      _lastBikeAt == null || DateTime.now().difference(_lastBikeAt!) > maxAge;

  /// HR from the dedicated strap when present, otherwise the bike's own
  /// broadcast HR (Indoor Bike Data bit 9), otherwise 0. Both sources go
  /// back to 0 once they stop reporting: a frozen reading is not a reading.
  int get effectiveHrBpm {
    if (_lastHr.heartRate > 0) return _lastHr.heartRate;
    if (isBikeStale()) return 0;
    return _lastBike.hrBpm ?? 0;
  }

  // Supported Power Range (0x2AD8), read at subscribe time when present.
  int? _machineMinPowerW;
  int? _machineMaxPowerW;

  int? get machineMinPowerW => _machineMinPowerW;
  int? get machineMaxPowerW => _machineMaxPowerW;

  // ControlNotPermitted retry bookkeeping: one retry per externally-issued
  // command.
  List<int>? _lastCommand;
  bool _controlRetryDone = false;

  // ── Subscribe to BLE notifications ──

  /// Subscribe to everything that is connected. Safe to call again — each
  /// subscription replaces its own predecessor, which is what a reconnect
  /// needs because disconnecting invalidates the old characteristic handles.
  Future<void> startListening() async {
    await startTrainerListening();
    await startHrListening();
  }

  /// Trainer data + control point. Started when a ride starts and stopped
  /// when it ends; the heart-rate link is deliberately left alone.
  Future<void> startTrainerListening() async {
    await _subscribeBikeData();
    await _subscribeControlIndications();
    await _readSupportedPowerRange();
  }

  /// True once the HR characteristic is subscribed, so callers can top up a
  /// subscription that never came up without cancelling a working one.
  bool get isHrListening => _hrDataSub != null;

  /// Heart rate. Started as soon as the sensor connects and kept alive for
  /// the whole app session: watches such as the Garmin Forerunner drop the
  /// link when nobody is subscribed to the HR characteristic.
  Future<void> startHrListening() async {
    await _subscribeHr();
  }

  Future<void> _subscribeBikeData() async {
    final device = BleService.instance.trainer;
    if (device == null) return;

    final char = _findCharacteristic(
        device, BleUuids.fitnessMachine, _CharUuids.indoorBikeData);
    if (char == null) return;

    await char.setNotifyValue(true);
    _bikeDataSub?.cancel();
    _bikeDataSub = char.onValueReceived.listen((value) {
      final reading = parseIndoorBikeData(value);
      if (reading != null) {
        // Merge, never replace: "More Data" continuation packets carry only
        // part of the record, so absent fields keep their previous value.
        _lastBike = reading.mergedOnto(_lastBike);
        _lastBikeAt = DateTime.now();
      }
    });
  }

  /// The Control Point responds via indications: [0x80, requestOp, result].
  Future<void> _subscribeControlIndications() async {
    final device = BleService.instance.trainer;
    if (device == null) return;

    final char = _findCharacteristic(
        device, BleUuids.fitnessMachine, _CharUuids.controlPoint);
    if (char == null) return;

    try {
      await char.setNotifyValue(true);
    } catch (_) {
      return; // Some firmware refuses; writes still work with GATT acks.
    }
    _controlIndicationSub?.cancel();
    _controlIndicationSub =
        char.onValueReceived.listen(_handleControlIndication);
  }

  Future<void> _readSupportedPowerRange() async {
    final device = BleService.instance.trainer;
    if (device == null) return;

    final char = _findCharacteristic(
        device, BleUuids.fitnessMachine, _CharUuids.supportedPowerRange);
    if (char == null) return;

    try {
      final value = await char.read();
      if (value.length >= 4) {
        final bd = ByteData.sublistView(Uint8List.fromList(value));
        _machineMinPowerW = bd.getInt16(0, Endian.little);
        _machineMaxPowerW = bd.getInt16(2, Endian.little);
      }
    } catch (_) {
      // Optional characteristic; fall back to the 0-1000 W app clamp.
    }
  }

  Future<void> _subscribeHr() async {
    final device = BleService.instance.hrSensor;
    if (device == null) return;

    final char = _findCharacteristic(
        device, BleUuids.heartRate, _CharUuids.hrMeasurement);
    if (char == null) return;

    await char.setNotifyValue(true);
    _hrDataSub?.cancel();
    _hrDataSub = char.onValueReceived.listen(_handleHrPacket);
  }

  void _handleHrPacket(List<int> value) {
    final reading = parseHeartRate(value);
    if (reading == null) return;
    _lastHr = reading;
    _hrStaleTimer?.cancel();
    _hrStaleTimer = Timer(hrMaxAge, _expireHr);
    _hrController.add(reading);
  }

  /// [hrMaxAge] of silence from a sensor that never formally disconnected.
  /// Drop the reading so the ride records no HR and the chips show `--`.
  void _expireHr() {
    _hrStaleTimer = null;
    if (_lastHr.heartRate == 0) return;
    _lastHr = const HrReading(heartRate: 0);
    _hrController.add(_lastHr);
  }

  /// Expire the last heart rate as the staleness timer would.
  @visibleForTesting
  void expireHrForTest() => _expireHr();

  /// Feed a raw HR packet as if it had arrived over BLE — the one seam that
  /// lets the subscription lifecycle be tested without a radio.
  @visibleForTesting
  void receiveHrPacketForTest(List<int> value) => _handleHrPacket(value);

  BluetoothCharacteristic? _findCharacteristic(
      BluetoothDevice device, Guid serviceUuid, Guid charUuid) {
    for (final svc in device.servicesList) {
      if (svc.uuid == serviceUuid) {
        for (final c in svc.characteristics) {
          if (c.uuid == charUuid) return c;
        }
      }
    }
    return null;
  }

  // ── Parse FTMS Indoor Bike Data (0x2AD2) ──

  /// Full flag-walking parser. Flags are uint16 LE; fields are null when
  /// absent from this packet. Every optional read is bounds-checked because
  /// real trainers truncate packets — and once a flagged field does NOT fit,
  /// the remaining offsets can no longer be trusted, so the walk stops and
  /// returns whatever was decoded so far.
  static BikeReading? parseIndoorBikeData(List<int> value) {
    if (value.length < 2) return null;
    final bytes = Uint8List.fromList(value);
    final bd = ByteData.sublistView(bytes);

    final flags = bd.getUint16(0, Endian.little);
    var offset = 2;

    double? speed;
    int? cadence;
    double? totalDist;
    int? resistance;
    int? power;
    int? avgPower;
    int? hr;

    walk:
    {
      // Bit 0 ("More Data") == 0 → Instantaneous Speed (uint16, 0.01 km/h)
      if ((flags & 0x0001) == 0) {
        if (offset + 2 > bytes.length) break walk;
        speed = bd.getUint16(offset, Endian.little) * 0.01;
        offset += 2;
      }

      // Bit 1: Average Speed (uint16, 0.01 km/h) — skipped
      if ((flags & 0x0002) != 0) {
        if (offset + 2 > bytes.length) break walk;
        offset += 2;
      }

      // Bit 2: Instantaneous Cadence (uint16, 0.5 rpm)
      if ((flags & 0x0004) != 0) {
        if (offset + 2 > bytes.length) break walk;
        cadence = (bd.getUint16(offset, Endian.little) * 0.5).round();
        offset += 2;
      }

      // Bit 3: Average Cadence (uint16, 0.5 rpm) — skipped
      if ((flags & 0x0008) != 0) {
        if (offset + 2 > bytes.length) break walk;
        offset += 2;
      }

      // Bit 4: Total Distance (uint24, meters)
      if ((flags & 0x0010) != 0) {
        if (offset + 3 > bytes.length) break walk;
        totalDist = (bytes[offset] |
                (bytes[offset + 1] << 8) |
                (bytes[offset + 2] << 16))
            .toDouble();
        offset += 3;
      }

      // Bit 5: Resistance Level (sint16)
      if ((flags & 0x0020) != 0) {
        if (offset + 2 > bytes.length) break walk;
        resistance = bd.getInt16(offset, Endian.little);
        offset += 2;
      }

      // Bit 6: Instantaneous Power (sint16, watts)
      if ((flags & 0x0040) != 0) {
        if (offset + 2 > bytes.length) break walk;
        power = bd.getInt16(offset, Endian.little);
        offset += 2;
      }

      // Bit 7: Average Power (sint16, watts)
      if ((flags & 0x0080) != 0) {
        if (offset + 2 > bytes.length) break walk;
        avgPower = bd.getInt16(offset, Endian.little);
        offset += 2;
      }

      // Bit 8: Expended Energy (uint16 total + uint16/hr + uint8/min) — skipped
      if ((flags & 0x0100) != 0) {
        if (offset + 5 > bytes.length) break walk;
        offset += 5;
      }

      // Bit 9: Heart Rate (uint8, bpm)
      if ((flags & 0x0200) != 0) {
        if (offset + 1 > bytes.length) break walk;
        hr = bytes[offset];
        offset += 1;
      }

      // Bits 10-12 (Metabolic Equivalent / Elapsed / Remaining Time) carry
      // nothing we read, so the walk ends here.
    }

    return BikeReading(
      speedKmh: speed,
      cadenceRpm: cadence,
      powerW: power,
      avgPowerW: avgPower,
      resistanceLevel: resistance,
      hrBpm: hr,
      totalDistanceM: totalDist,
    );
  }

  // ── Parse Heart Rate Measurement (0x2A37) ──

  /// Flags bit 0 selects uint8 vs uint16 HR. Cadence comes from Indoor Bike
  /// Data, never from RR intervals.
  static HrReading? parseHeartRate(List<int> value) {
    if (value.length < 2) return null;
    final flags = value[0];

    int hr;
    if ((flags & 0x01) == 0) {
      hr = value[1];
    } else {
      if (value.length < 3) return null;
      hr = value[1] | (value[2] << 8);
    }
    return HrReading(heartRate: hr);
  }

  // ── FTMS Control Point encoders (pure static, unit-testable) ──

  /// Encode Set Target Power (opcode 0x05, sint16 watts, little-endian).
  /// Clamped to 0-1000 W. 200 W → [0x05, 0xC8, 0x00].
  static List<int> encodeTargetPower(int watts) {
    final clamped = watts.clamp(0, 1000);
    final raw = clamped & 0xFFFF;
    return [0x05, raw & 0xFF, (raw >> 8) & 0xFF];
  }

  /// Encode Set Indoor Bike Simulation Parameters (opcode 0x11):
  /// wind speed sint16 ×0.001 m/s (always 0), grade sint16 ×0.01 %,
  /// crr uint8 ×0.0001 (40 → 0.004), cw uint8 ×0.01 (51 → 0.51 kg/m).
  /// Grade is clamped to −10.0 … +20.0 %. 5.0 % → grade bytes 0xF4 0x01.
  static List<int> encodeSimGrade(double gradePct) {
    final clamped = gradePct.clamp(-10.0, 20.0);
    final raw = (clamped * 100).round() & 0xFFFF; // two's complement sint16
    return [
      0x11,
      0x00, 0x00, // wind speed = 0
      raw & 0xFF, (raw >> 8) & 0xFF, // grade
      40, // crr → 0.004
      51, // cw → 0.51 kg/m
    ];
  }

  // ── FTMS Control Point writes ──

  Future<void> _writeControlPoint(List<int> payload,
      {bool isRetry = false}) async {
    final device = BleService.instance.trainer;
    if (device == null) return;

    final char = _findCharacteristic(
        device, BleUuids.fitnessMachine, _CharUuids.controlPoint);
    if (char == null) return;

    if (!isRetry) {
      _lastCommand = payload;
      _controlRetryDone = false;
    }
    await char.write(payload, withoutResponse: false);
  }

  void _handleControlIndication(List<int> value) {
    if (value.length < 3 || value[0] != 0x80) return;
    final result = value[2];

    if (result == FtmsResultCode.controlNotPermitted && !_controlRetryDone) {
      // Re-send Request Control once, then retry the failed command once.
      _controlRetryDone = true;
      final retry = _lastCommand;
      Future(() async {
        try {
          await _writeControlPoint([0x00], isRetry: true);
          if (retry != null && retry.isNotEmpty && retry[0] != 0x00) {
            await _writeControlPoint(retry, isRetry: true);
          }
        } catch (_) {}
      });
    }
  }

  /// Request control of the trainer (must be called before other commands).
  Future<void> requestControl() async {
    await _writeControlPoint([0x00]);
  }

  /// Reset the machine.
  Future<void> reset() async {
    await _writeControlPoint([0x01]);
  }

  /// Start or resume the session.
  Future<void> startOrResume() async {
    await _writeControlPoint([0x07]);
  }

  /// Stop the session.
  Future<void> stop() async {
    await _writeControlPoint([0x08, 0x01]);
  }

  /// Pause the session.
  Future<void> pause() async {
    await _writeControlPoint([0x08, 0x02]);
  }

  /// ERG mode: set target power in watts. Clamped to the machine's
  /// Supported Power Range when known, and 0-1000 W always.
  Future<void> setTargetPower(int watts) async {
    var w = watts;
    if (_machineMinPowerW != null && _machineMaxPowerW != null) {
      w = w.clamp(_machineMinPowerW!, _machineMaxPowerW!);
    }
    await _writeControlPoint(encodeTargetPower(w));
  }

  /// SIM mode: set the simulated grade in percent (−10.0 … +20.0).
  Future<void> setSimGrade(double gradePct) async {
    await _writeControlPoint(encodeSimGrade(gradePct));
  }

  // ── Teardown ──

  /// End-of-ride teardown. Only the trainer streams go away — the heart-rate
  /// subscription stays up so the sensor keeps its link and the status chips
  /// keep showing a live BPM between rides.
  void stopTrainerListening() {
    _bikeDataSub?.cancel();
    _controlIndicationSub?.cancel();
    _bikeDataSub = null;
    _controlIndicationSub = null;
    _lastBike = const BikeReading();
    _lastBikeAt = null;
    _lastCommand = null;
    _controlRetryDone = false;
  }

  /// Called when the user explicitly disconnects the HR sensor, and when
  /// auto-reconnect gives up on it — otherwise [isHrListening] would keep
  /// claiming a subscription that died with the link, and the next ride's
  /// top-up would skip re-subscribing.
  void stopHrListening() {
    _hrDataSub?.cancel();
    _hrStaleTimer?.cancel();
    _hrDataSub = null;
    _hrStaleTimer = null;
    _lastHr = const HrReading(heartRate: 0);
    _hrController.add(_lastHr);
  }

  void dispose() {
    stopTrainerListening();
    stopHrListening();
  }
}
