import 'dart:async';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/ble_service.dart';
import '../services/ftms_bike_service.dart';

// ── Adapter state (on/off/unauthorized) ──

final bleAdapterStateProvider = StreamProvider<BluetoothAdapterState>((ref) {
  return FlutterBluePlus.adapterState;
});

// ── Scanning ──

final bleScanningProvider = StreamProvider<bool>((ref) {
  return FlutterBluePlus.isScanning;
});

final bleScanResultsProvider = StreamProvider<List<ScanResult>>((ref) {
  return FlutterBluePlus.scanResults;
});

// ── Live heart rate ──

/// The heart rate coming off the paired sensor right now, or null until the
/// first packet arrives. Fed by the subscription BleService opens when the
/// sensor connects, so it keeps ticking across navigation and rides.
final liveHeartRateProvider = StreamProvider<int?>((ref) {
  return FtmsBikeService.instance.hrStream
      .map((reading) => reading.heartRate > 0 ? reading.heartRate : null);
});

// ── Connected device state ──

class ConnectedDevicesState {
  final BluetoothDevice? trainer;
  final BluetoothDevice? hrSensor;
  final BluetoothConnectionState trainerState;
  final BluetoothConnectionState hrSensorState;
  final bool isConnectingTrainer;
  final bool isConnectingHr;

  /// True while the auto-reconnect engine is trying to bring a dropped
  /// device back mid-ride. The live screen shows an amber "reconnecting"
  /// chip instead of silently freezing.
  final bool isReconnectingTrainer;
  final bool isReconnectingHr;

  const ConnectedDevicesState({
    this.trainer,
    this.hrSensor,
    this.trainerState = BluetoothConnectionState.disconnected,
    this.hrSensorState = BluetoothConnectionState.disconnected,
    this.isConnectingTrainer = false,
    this.isConnectingHr = false,
    this.isReconnectingTrainer = false,
    this.isReconnectingHr = false,
  });

  bool get isTrainerConnected =>
      trainer != null && trainerState == BluetoothConnectionState.connected;
  bool get isHrConnected =>
      hrSensor != null && hrSensorState == BluetoothConnectionState.connected;

  ConnectedDevicesState copyWith({
    BluetoothDevice? trainer,
    BluetoothDevice? hrSensor,
    BluetoothConnectionState? trainerState,
    BluetoothConnectionState? hrSensorState,
    bool? isConnectingTrainer,
    bool? isConnectingHr,
    bool? isReconnectingTrainer,
    bool? isReconnectingHr,
    bool clearTrainer = false,
    bool clearHrSensor = false,
  }) {
    return ConnectedDevicesState(
      trainer: clearTrainer ? null : (trainer ?? this.trainer),
      hrSensor: clearHrSensor ? null : (hrSensor ?? this.hrSensor),
      trainerState: trainerState ?? this.trainerState,
      hrSensorState: hrSensorState ?? this.hrSensorState,
      isConnectingTrainer: isConnectingTrainer ?? this.isConnectingTrainer,
      isConnectingHr: isConnectingHr ?? this.isConnectingHr,
      isReconnectingTrainer:
          isReconnectingTrainer ?? this.isReconnectingTrainer,
      isReconnectingHr: isReconnectingHr ?? this.isReconnectingHr,
    );
  }
}

class ConnectedDevicesNotifier extends Notifier<ConnectedDevicesState> {
  StreamSubscription? _trainerSub;
  StreamSubscription? _hrSub;

  @override
  ConnectedDevicesState build() {
    BleService.instance.onReconnectingChanged = _handleReconnectingChanged;
    return const ConnectedDevicesState();
  }

  void _handleReconnectingChanged(BleDeviceRole role, bool reconnecting) {
    if (role == BleDeviceRole.trainer) {
      if (reconnecting) {
        state = state.copyWith(isReconnectingTrainer: true);
      } else {
        final connected = BleService.instance.trainer?.isConnected ?? false;
        state = connected
            ? state.copyWith(
                isReconnectingTrainer: false,
                trainerState: BluetoothConnectionState.connected,
              )
            : state.copyWith(
                isReconnectingTrainer: false,
                clearTrainer: true,
                trainerState: BluetoothConnectionState.disconnected,
              );
      }
    } else {
      if (reconnecting) {
        state = state.copyWith(isReconnectingHr: true);
      } else {
        final connected = BleService.instance.hrSensor?.isConnected ?? false;
        state = connected
            ? state.copyWith(
                isReconnectingHr: false,
                hrSensorState: BluetoothConnectionState.connected,
              )
            : state.copyWith(
                isReconnectingHr: false,
                clearHrSensor: true,
                hrSensorState: BluetoothConnectionState.disconnected,
              );
      }
    }
  }

  Future<void> connectDevice(BluetoothDevice device, BleDeviceRole role) async {
    if (role == BleDeviceRole.trainer) {
      state = state.copyWith(isConnectingTrainer: true);
    } else {
      state = state.copyWith(isConnectingHr: true);
    }

    try {
      await BleService.instance.connectDevice(device, role);

      if (role == BleDeviceRole.trainer) {
        _trainerSub?.cancel();
        _trainerSub = device.connectionState.listen((connState) {
          if (connState == BluetoothConnectionState.disconnected) {
            if (BleService.instance.willAutoReconnect(role)) {
              // Keep the device slot filled; the auto-reconnect engine is on
              // it and will flip isReconnectingTrainer via the callback.
              state = state.copyWith(
                trainerState: connState,
                isReconnectingTrainer: true,
              );
            } else {
              state = state.copyWith(
                clearTrainer: true,
                trainerState: BluetoothConnectionState.disconnected,
                isReconnectingTrainer: false,
              );
            }
          } else {
            state = state.copyWith(
              trainerState: connState,
              isReconnectingTrainer: false,
            );
          }
        });
        state = state.copyWith(
          trainer: device,
          trainerState: BluetoothConnectionState.connected,
          isConnectingTrainer: false,
        );
      } else {
        _hrSub?.cancel();
        _hrSub = device.connectionState.listen((connState) {
          if (connState == BluetoothConnectionState.disconnected) {
            if (BleService.instance.willAutoReconnect(role)) {
              state = state.copyWith(
                hrSensorState: connState,
                isReconnectingHr: true,
              );
            } else {
              state = state.copyWith(
                clearHrSensor: true,
                hrSensorState: BluetoothConnectionState.disconnected,
                isReconnectingHr: false,
              );
            }
          } else {
            state = state.copyWith(
              hrSensorState: connState,
              isReconnectingHr: false,
            );
          }
        });
        state = state.copyWith(
          hrSensor: device,
          hrSensorState: BluetoothConnectionState.connected,
          isConnectingHr: false,
        );
      }
    } catch (e) {
      if (role == BleDeviceRole.trainer) {
        state = state.copyWith(isConnectingTrainer: false);
      } else {
        state = state.copyWith(isConnectingHr: false);
      }
      rethrow;
    }
  }

  Future<void> disconnectDevice(BleDeviceRole role) async {
    await BleService.instance.disconnectDevice(role);
    if (role == BleDeviceRole.trainer) {
      _trainerSub?.cancel();
      _trainerSub = null;
      state = state.copyWith(
        clearTrainer: true,
        trainerState: BluetoothConnectionState.disconnected,
        isReconnectingTrainer: false,
      );
    } else {
      _hrSub?.cancel();
      _hrSub = null;
      state = state.copyWith(
        clearHrSensor: true,
        hrSensorState: BluetoothConnectionState.disconnected,
        isReconnectingHr: false,
      );
    }
  }
}

final connectedDevicesProvider =
    NotifierProvider<ConnectedDevicesNotifier, ConnectedDevicesState>(
  ConnectedDevicesNotifier.new,
);

// ── Session gate ──

/// The smart trainer must be connected before a session can start: without it
/// there is no speed/power to record and nothing to control.
///
/// Connecting or reconnecting is deliberately not enough — starting
/// mid-handshake gives the same empty session. The heart-rate sensor is never
/// considered: it is optional and must never block a ride.
final canStartSessionProvider = Provider<bool>((ref) {
  final devices = ref.watch(connectedDevicesProvider);
  if (devices.isConnectingTrainer || devices.isReconnectingTrainer) {
    return false;
  }
  return devices.isTrainerConnected;
});

/// The one sentence the app uses wherever a start is refused — the disabled
/// start affordances and the engine's own guard all say this.
const trainerRequiredMessage =
    'Connect your smart trainer first — there is nothing to record without '
    'it.';

/// The Library device strip's call to action while nothing is paired.
const connectTrainerCallToAction = 'Connect your smart trainer to start a ride';
