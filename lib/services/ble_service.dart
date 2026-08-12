import 'dart:async';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'ftms_bike_service.dart';

/// Well-known BLE service UUIDs.
class BleUuids {
  static final fitnessMachine = Guid('00001826-0000-1000-8000-00805f9b34fb');
  static final heartRate = Guid('0000180d-0000-1000-8000-00805f9b34fb');
}

enum BleDeviceRole { trainer, heartRate }

/// Lightweight snapshot of a discovered BLE device and which role it can fill.
class DiscoveredDevice {
  final BluetoothDevice device;
  final String name;
  final BleDeviceRole role;

  const DiscoveredDevice({
    required this.device,
    required this.name,
    required this.role,
  });
}

/// Manages BLE scanning, connections, and auto-reconnect for exactly
/// one smart trainer and one heart-rate sensor.
class BleService {
  BleService._();
  static final instance = BleService._();

  // ── Connected devices ──
  BluetoothDevice? _trainer;
  BluetoothDevice? _hrSensor;

  BluetoothDevice? get trainer => _trainer;
  BluetoothDevice? get hrSensor => _hrSensor;

  // ── Auto-reconnect subscriptions ──
  StreamSubscription? _trainerStateSub;
  StreamSubscription? _hrStateSub;

  bool _autoReconnectEnabled = false;
  bool get autoReconnectEnabled => _autoReconnectEnabled;

  final Map<BleDeviceRole, bool> _reconnecting = {
    BleDeviceRole.trainer: false,
    BleDeviceRole.heartRate: false,
  };

  bool isReconnecting(BleDeviceRole role) => _reconnecting[role] ?? false;

  /// A paired HR sensor is brought back whatever the app is doing — a watch
  /// that drops out between rides has to be back before the next one starts.
  /// The trainer only reconnects while a ride is running.
  bool willAutoReconnect(BleDeviceRole role) =>
      role == BleDeviceRole.heartRate || _autoReconnectEnabled;

  /// Fired when a role starts/stops a reconnect loop, so the UI can show a
  /// "reconnecting" chip instead of silently freezing. Set by the
  /// connected-devices notifier.
  void Function(BleDeviceRole role, bool reconnecting)? onReconnectingChanged;

  /// Fired after a successful mid-ride reconnect, once notifications have
  /// been resubscribed and control has been re-requested. The ride engine
  /// uses this to reset its command dedupe sentinels and force a re-send.
  void Function(BleDeviceRole role)? onReconnected;

  // ── Scanning ──

  /// Start a BLE scan filtered to FTMS and HR service UUIDs.
  /// Results are emitted via [FlutterBluePlus.scanResults].
  Future<void> startScan({Duration timeout = const Duration(seconds: 10)}) async {
    if (FlutterBluePlus.isScanningNow) return;
    await FlutterBluePlus.startScan(
      withServices: [BleUuids.fitnessMachine, BleUuids.heartRate],
      timeout: timeout,
      androidUsesFineLocation: false,
    );
  }

  Future<void> stopScan() async {
    if (FlutterBluePlus.isScanningNow) {
      await FlutterBluePlus.stopScan();
    }
  }

  /// Classify a scan result by its advertised service UUIDs.
  static BleDeviceRole? classifyDevice(ScanResult result) {
    final uuids = result.advertisementData.serviceUuids;
    if (uuids.contains(BleUuids.fitnessMachine)) return BleDeviceRole.trainer;
    if (uuids.contains(BleUuids.heartRate)) return BleDeviceRole.heartRate;
    return null;
  }

  // ── Connection ──

  Future<void> connectDevice(BluetoothDevice device, BleDeviceRole role) async {
    // mtu: null deliberately skips MTU negotiation — some FTMS firmware
    // misbehaves on MTU requests and all FTMS payloads are tiny.
    await device.connect(autoConnect: false, mtu: null);
    await device.discoverServices();

    if (role == BleDeviceRole.trainer) {
      _trainer = device;
      _watchConnection(device, role);
      // Trainer notifications belong to a ride; the engine subscribes when
      // one starts.
    } else {
      _hrSensor = device;
      _watchConnection(device, role);
      // Subscribe to the HR characteristic the moment the sensor connects,
      // and keep it up for the rest of the app session: a watch drops the
      // link when nobody is listening, and the status chips want a live BPM.
      try {
        await FtmsBikeService.instance.startHrListening();
      } catch (_) {
        // The sensor is connected either way; notifications retry on the
        // next reconnect.
      }
    }
  }

  Future<void> disconnectDevice(BleDeviceRole role) async {
    if (role == BleDeviceRole.trainer) {
      _trainerStateSub?.cancel();
      _trainerStateSub = null;
      _reconnecting[role] = false;
      await _trainer?.disconnect();
      _trainer = null;
      FtmsBikeService.instance.stopTrainerListening();
    } else {
      _hrStateSub?.cancel();
      _hrStateSub = null;
      _reconnecting[role] = false;
      await _hrSensor?.disconnect();
      _hrSensor = null;
      // The only place the HR subscription is ever torn down.
      FtmsBikeService.instance.stopHrListening();
    }
  }

  // ── Auto-Reconnect Engine ──

  void enableAutoReconnect() => _autoReconnectEnabled = true;
  void disableAutoReconnect() => _autoReconnectEnabled = false;

  void _watchConnection(BluetoothDevice device, BleDeviceRole role) {
    final sub = device.connectionState.listen((state) {
      if (state == BluetoothConnectionState.disconnected &&
          willAutoReconnect(role)) {
        _attemptReconnect(device, role);
      }
    });

    if (role == BleDeviceRole.trainer) {
      _trainerStateSub?.cancel();
      _trainerStateSub = sub;
    } else {
      _hrStateSub?.cancel();
      _hrStateSub = sub;
    }
  }

  /// Whether [device] still owns [role]'s slot. An explicit disconnect nulls
  /// the slot, which is how an in-flight reconnect loop learns to stop —
  /// otherwise an HR sensor, which reconnects whatever the app is doing,
  /// would drag itself back moments after the user unpaired it.
  bool _stillPaired(BluetoothDevice device, BleDeviceRole role) {
    final current =
        role == BleDeviceRole.trainer ? _trainer : _hrSensor;
    return current != null && current.remoteId == device.remoteId;
  }

  Future<void> _attemptReconnect(
      BluetoothDevice device, BleDeviceRole role) async {
    if (_reconnecting[role] == true) return;
    _reconnecting[role] = true;
    onReconnectingChanged?.call(role, true);

    const maxAttempts = 10;
    for (var i = 0; i < maxAttempts; i++) {
      await Future.delayed(Duration(seconds: 2 + i)); // progressive back-off
      if (!willAutoReconnect(role) || !_stillPaired(device, role)) break;
      try {
        await device.connect(autoConnect: false, mtu: null);
        await device.discoverServices();

        // Disconnecting invalidates the characteristic handles, so
        // notifications have to be re-enabled before anyone is told the
        // device is back — otherwise the HR sensor reconnects mute.
        try {
          if (role == BleDeviceRole.heartRate) {
            await FtmsBikeService.instance.startHrListening();
          } else {
            await FtmsBikeService.instance.startTrainerListening();
            await FtmsBikeService.instance.requestControl();
          }
        } catch (_) {}

        _reconnecting[role] = false;
        onReconnectingChanged?.call(role, false);
        onReconnected?.call(role);
        return;
      } catch (_) {
        // keep retrying
      }
    }

    // Out of attempts. Drop the HR subscription that died with the link so
    // `isHrListening` stops lying and a later ride can re-subscribe.
    if (role == BleDeviceRole.heartRate) {
      FtmsBikeService.instance.stopHrListening();
    }
    _reconnecting[role] = false;
    onReconnectingChanged?.call(role, false);
  }

  // ── Teardown ──

  Future<void> disposeAll() async {
    _autoReconnectEnabled = false;
    _reconnecting[BleDeviceRole.trainer] = false;
    _reconnecting[BleDeviceRole.heartRate] = false;
    _trainerStateSub?.cancel();
    _hrStateSub?.cancel();
    await _trainer?.disconnect();
    await _hrSensor?.disconnect();
    _trainer = null;
    _hrSensor = null;
    FtmsBikeService.instance.dispose();
  }
}
