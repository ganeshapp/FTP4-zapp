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
    } else {
      _hrSensor = device;
      _watchConnection(device, role);
    }
  }

  Future<void> disconnectDevice(BleDeviceRole role) async {
    if (role == BleDeviceRole.trainer) {
      _trainerStateSub?.cancel();
      _trainerStateSub = null;
      await _trainer?.disconnect();
      _trainer = null;
    } else {
      _hrStateSub?.cancel();
      _hrStateSub = null;
      await _hrSensor?.disconnect();
      _hrSensor = null;
    }
  }

  // ── Auto-Reconnect Engine ──

  void enableAutoReconnect() => _autoReconnectEnabled = true;
  void disableAutoReconnect() => _autoReconnectEnabled = false;

  void _watchConnection(BluetoothDevice device, BleDeviceRole role) {
    final sub = device.connectionState.listen((state) {
      if (state == BluetoothConnectionState.disconnected &&
          _autoReconnectEnabled) {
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

  Future<void> _attemptReconnect(
      BluetoothDevice device, BleDeviceRole role) async {
    if (_reconnecting[role] == true) return;
    _reconnecting[role] = true;
    onReconnectingChanged?.call(role, true);

    const maxAttempts = 10;
    for (var i = 0; i < maxAttempts; i++) {
      await Future.delayed(Duration(seconds: 2 + i)); // progressive back-off
      if (!_autoReconnectEnabled) break;
      try {
        await device.connect(autoConnect: false, mtu: null);
        await device.discoverServices();

        // Post-reconnect fix (sub3's known gap): service handles are
        // invalidated by disconnection, so re-enable notifications and
        // re-request control before telling anyone we're back.
        try {
          await FtmsBikeService.instance.startListening();
          if (role == BleDeviceRole.trainer) {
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

    _reconnecting[role] = false;
    onReconnectingChanged?.call(role, false);
  }

  // ── Teardown ──

  Future<void> disposeAll() async {
    _autoReconnectEnabled = false;
    _trainerStateSub?.cancel();
    _hrStateSub?.cancel();
    await _trainer?.disconnect();
    await _hrSensor?.disconnect();
    _trainer = null;
    _hrSensor = null;
  }
}
