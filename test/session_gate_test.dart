import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ftp4/models/library_item.dart';
import 'package:ftp4/providers/ble_provider.dart';
import 'package:ftp4/providers/library_provider.dart';
import 'package:ftp4/providers/ride_provider.dart';
import 'package:ftp4/providers/settings_provider.dart';
import 'package:ftp4/screens/device_pairing_screen.dart';
import 'package:ftp4/screens/library_screen.dart';
import 'package:ftp4/services/ble_service.dart';
import 'package:ftp4/services/ftms_bike_service.dart';

/// A session with no trainer connected records nothing but zeros — no speed,
/// no power, no cadence — and leaves a junk entry in the history. These tests
/// pin the three halves of the gate: the derived provider every start
/// affordance reads, the engine guard behind them that no future call site
/// can slip past, and the Library screen itself — greyed starts that still
/// explain themselves, and browsing that is never gated. The heart-rate
/// sensor is never part of any of it.
///
/// [ConnectedDevicesNotifier.build] wires itself into [BleService]; the fake
/// stands in with a fixed snapshot so the truth table can be written out.
class _FakeDevices extends ConnectedDevicesNotifier {
  _FakeDevices(this.initial);

  final ConnectedDevicesState initial;

  @override
  ConnectedDevicesState build() => initial;

  /// Plug the trainer in mid-test, the way a real connect does.
  void publish(ConnectedDevicesState next) => state = next;
}

/// SharedPreferences is never read in a widget test, so the FTP the strip and
/// the cards are drawn against is supplied outright.
class _FixedSettings extends SettingsNotifier {
  @override
  SettingsState build() => const SettingsState(ftpW: 250, isLoaded: true);
}

class _FixedWorkouts extends WorkoutsNotifier {
  _FixedWorkouts(this.items);

  final List<LibraryItem> items;

  @override
  Future<List<LibraryItem>> build() async => items;
}

class _FixedRoutes extends RoutesNotifier {
  _FixedRoutes(this.items);

  final List<LibraryItem> items;

  @override
  Future<List<LibraryItem>> build() async => items;
}

/// A downloaded workout with a cached (empty) preview, so the card draws
/// straight from cache instead of spinning forever.
LibraryItem _workoutItem(int i) => LibraryItem(
      name: 'workout_$i.json',
      type: LibraryItemType.workout,
      filePath: '/tmp/workout_$i.json',
      metadataJson: jsonEncode({
        'name': 'Workout $i',
        'description': 'Three by ten at threshold.',
        'totalDurationSeconds': 3600,
      }),
      previewPoints: '[]',
    );

/// Records what the Library pushed, so a route can be inspected without
/// mounting it.
class _RecordPushes extends NavigatorObserver {
  _RecordPushes(this.pushed);

  final List<Route<dynamic>> pushed;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      pushed.add(route);
}

LibraryItem _routeItem() => const LibraryItem(
      name: 'alpe.gpx',
      type: LibraryItemType.route,
      filePath: '/tmp/alpe.gpx',
      metadataJson: '{"name":"Alpe du Zwift","distanceKm":12.4}',
      previewPoints: '[]',
    );

final _trainer = BluetoothDevice.fromId('00:11:22:33:44:55');
final _strap = BluetoothDevice.fromId('AA:BB:CC:DD:EE:FF');

/// A connected trainer, unless [trainerState] says otherwise.
ConnectedDevicesState _devices({
  BluetoothDevice? trainer,
  BluetoothConnectionState trainerState = BluetoothConnectionState.connected,
  bool isConnectingTrainer = false,
  bool isReconnectingTrainer = false,
  BluetoothDevice? hrSensor,
  BluetoothConnectionState hrSensorState =
      BluetoothConnectionState.disconnected,
  bool isConnectingHr = false,
  bool isReconnectingHr = false,
}) {
  return ConnectedDevicesState(
    trainer: trainer,
    trainerState: trainerState,
    isConnectingTrainer: isConnectingTrainer,
    isReconnectingTrainer: isReconnectingTrainer,
    hrSensor: hrSensor,
    hrSensorState: hrSensorState,
    isConnectingHr: isConnectingHr,
    isReconnectingHr: isReconnectingHr,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ProviderContainer containerWith(ConnectedDevicesState devices) {
    final container = ProviderContainer(overrides: [
      connectedDevicesProvider.overrideWith(() => _FakeDevices(devices)),
    ]);
    addTearDown(container.dispose);
    return container;
  }

  group('canStartSessionProvider', () {
    test('a connected trainer is the one thing that makes a start legal', () {
      final container = containerWith(_devices(trainer: _trainer));
      expect(container.read(canStartSessionProvider), isTrue);
    });

    test('nothing paired, no start', () {
      final container = containerWith(
        _devices(trainerState: BluetoothConnectionState.disconnected),
      );
      expect(container.read(canStartSessionProvider), isFalse);
    });

    test('mid-handshake is not ready: connecting', () {
      // The notifier only fills the slot once the connect returns, so a
      // connection in flight is the flag plus an empty slot.
      final container = containerWith(_devices(
        trainerState: BluetoothConnectionState.disconnected,
        isConnectingTrainer: true,
      ));
      expect(container.read(canStartSessionProvider), isFalse);
    });

    test('mid-handshake is not ready: reconnecting', () {
      final container = containerWith(_devices(
        trainer: _trainer,
        trainerState: BluetoothConnectionState.disconnected,
        isReconnectingTrainer: true,
      ));
      expect(container.read(canStartSessionProvider), isFalse);
    });

    test('a handshake in flight beats a stale connected state', () {
      for (final devices in [
        _devices(trainer: _trainer, isConnectingTrainer: true),
        _devices(trainer: _trainer, isReconnectingTrainer: true),
      ]) {
        expect(containerWith(devices).read(canStartSessionProvider), isFalse);
      }
    });

    test('the heart-rate sensor never decides anything', () {
      // Connected trainer: startable whatever the strap is doing.
      for (final hr in [
        _devices(trainer: _trainer),
        _devices(trainer: _trainer, hrSensor: _strap),
        _devices(
          trainer: _trainer,
          hrSensor: _strap,
          hrSensorState: BluetoothConnectionState.connected,
        ),
        _devices(trainer: _trainer, hrSensor: _strap, isConnectingHr: true),
        _devices(trainer: _trainer, hrSensor: _strap, isReconnectingHr: true),
      ]) {
        expect(containerWith(hr).read(canStartSessionProvider), isTrue);
      }

      // No trainer: a perfectly good strap does not rescue it.
      final strapOnly = containerWith(_devices(
        trainerState: BluetoothConnectionState.disconnected,
        hrSensor: _strap,
        hrSensorState: BluetoothConnectionState.connected,
      ));
      expect(strapOnly.read(canStartSessionProvider), isFalse);
    });
  });

  group('ActiveRideNotifier.startRide guard', () {
    // The wakelock is a plugin call, so its channel is mocked and counted:
    // that is what makes "touches nothing" checkable.
    const wakelockChannel = 'dev.flutter.pigeon.'
        'wakelock_plus_platform_interface.WakelockPlusApi.toggle';
    var wakelockToggles = 0;

    setUp(() {
      wakelockToggles = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler(wakelockChannel, (message) async {
        wakelockToggles++;
        return const StandardMessageCodec().encodeMessage(<Object?>[null]);
      });
      BleService.instance.disableAutoReconnect();
      BleService.instance.onReconnected = null;
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler(wakelockChannel, null);
      BleService.instance.disableAutoReconnect();
      BleService.instance.onReconnected = null;
    });

    test('every mode is refused with no trainer, and nothing is touched',
        () async {
      for (final mode in RideMode.values) {
        final container = containerWith(
          _devices(trainerState: BluetoothConnectionState.disconnected),
        );

        final started = await container
            .read(activeRideProvider.notifier)
            .startRide(mode: mode);
        await pumpEventQueue();

        expect(started, isFalse, reason: '$mode must not start');
        // No state: no ride to save, nothing for the live screen to show.
        expect(container.read(activeRideProvider), isNull);
        expect(wakelockToggles, 0);
        // No BLE either: auto-reconnect stays off, no reconnect hook, no
        // subscriptions opened.
        expect(BleService.instance.autoReconnectEnabled, isFalse);
        expect(BleService.instance.onReconnected, isNull);
        expect(FtmsBikeService.instance.isHrListening, isFalse);
      }
    });

    test('a trainer still connecting is refused too', () async {
      final container = containerWith(_devices(
        trainerState: BluetoothConnectionState.disconnected,
        isConnectingTrainer: true,
      ));

      final started = await container
          .read(activeRideProvider.notifier)
          .startRide(mode: RideMode.free);
      await pumpEventQueue();

      expect(started, isFalse);
      expect(container.read(activeRideProvider), isNull);
      expect(wakelockToggles, 0);
      expect(BleService.instance.autoReconnectEnabled, isFalse);
    });

    test('starts normally once the trainer is connected', () async {
      final container = containerWith(_devices(trainer: _trainer));
      final notifier = container.read(activeRideProvider.notifier);

      final started = await notifier.startRide(mode: RideMode.free);
      await pumpEventQueue();

      expect(started, isTrue);
      final state = container.read(activeRideProvider);
      expect(state, isNotNull);
      expect(state!.mode, RideMode.free);
      expect(state.phase, RidePhase.countdown);
      // Screen kept awake and the ride-scoped reconnect engine armed.
      expect(wakelockToggles, greaterThan(0));
      expect(BleService.instance.autoReconnectEnabled, isTrue);

      notifier.clear(); // stop the 1 Hz timer
    });
  });

  // ── §3: the Library's half — greyed, but never mute ──
  //
  // The "disabled but still tappable" trick is an outer GestureDetector over
  // a button with `onPressed: null`, and it only works because a disabled
  // InkResponse enters no gesture arena. That is Material's implementation
  // detail, not a documented API, so it is pinned here: swap the wrapper for
  // an AbsorbPointer, or let a future Flutter give disabled buttons a hit
  // target, and these tests go red instead of the refusal going silent.
  group('The Library while nothing is paired (§3)', () {
    /// iPhone SE / 8 — the smallest screen the app supports.
    void useSmallPhone(WidgetTester tester) {
      tester.view.physicalSize = const Size(375, 667);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
    }

    Future<_FakeDevices> pumpLibrary(
      WidgetTester tester, {
      ConnectedDevicesState? devices,
      int workouts = 1,
      List<NavigatorObserver> observers = const [],
    }) async {
      useSmallPhone(tester);
      final fake = _FakeDevices(
        devices ?? _devices(trainerState: BluetoothConnectionState.disconnected),
      );

      await tester.pumpWidget(ProviderScope(
        overrides: [
          connectedDevicesProvider.overrideWith(() => fake),
          settingsProvider.overrideWith(_FixedSettings.new),
          workoutsProvider.overrideWith(
            () => _FixedWorkouts(
                [for (var i = 0; i < workouts; i++) _workoutItem(i)]),
          ),
          routesProvider.overrideWith(() => _FixedRoutes([_routeItem()])),
        ],
        child: MaterialApp(
          navigatorObservers: observers,
          home: const Scaffold(body: LibraryScreen()),
        ),
      ));
      await tester.pump(); // the library list resolves off a Future
      return fake;
    }

    Finder justRide() => find.byType(FloatingActionButton);
    Finder pairInSnackBar() => find.descendant(
          of: find.byType(SnackBar),
          matching: find.text('Pair'),
        );

    /// `FilledButton.icon` builds a private subclass, which `find.byType`
    /// does not match.
    Finder filledButtonWith(String label) => find.ancestor(
          of: find.text(label),
          matching: find.byWidgetPredicate((w) => w is FilledButton),
        );

    VoidCallback? onPressedOf(WidgetTester tester, String label) =>
        tester.widget<FilledButton>(filledButtonWith(label).first).onPressed;

    testWidgets('the strip is the call to action, Just Ride is dead',
        (tester) async {
      await pumpLibrary(tester);

      expect(find.text(connectTrainerCallToAction), findsOneWidget);
      expect(find.text('Pair'), findsOneWidget);
      expect(
        tester.widget<FloatingActionButton>(justRide()).onPressed,
        isNull,
        reason: 'Just Ride must be visibly disabled, not merely inert',
      );
    });

    testWidgets('the strip reads the gate, not the raw connection state',
        (tester) async {
      // Pairing a second trainer fills the slot and marks the first connected
      // while the connect is in flight — up to 35 s of it. The strip must not
      // claim "connected" over a screen of dead play buttons.
      await pumpLibrary(
        tester,
        devices: _devices(trainer: _trainer, isConnectingTrainer: true),
      );

      expect(find.text('Connecting...'), findsOneWidget);
      expect(find.text('Connected'), findsNothing);
      expect(tester.widget<FloatingActionButton>(justRide()).onPressed, isNull);
    });

    testWidgets('a tap on the greyed Just Ride says why, exactly once',
        (tester) async {
      await pumpLibrary(tester);

      await tester.tap(justRide());
      await tester.pump();

      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.text(trainerRequiredMessage), findsOneWidget);
      expect(pairInSnackBar(), findsOneWidget);
    });

    testWidgets('the refusal replaces itself instead of queueing',
        (tester) async {
      await pumpLibrary(tester);

      // A rider poking at a dead button, at about the rate a rider pokes.
      for (var i = 0; i < 3; i++) {
        await tester.tap(justRide());
        await tester.pump(const Duration(milliseconds: 400));
      }
      expect(find.byType(SnackBar), findsOneWidget);

      // One replaced message drains in about five seconds; three queued 4 s
      // messages take the better part of fifteen.
      var drain = Duration.zero;
      const step = Duration(milliseconds: 100);
      while (find.byType(SnackBar).evaluate().isNotEmpty &&
          drain < const Duration(seconds: 30)) {
        await tester.pump(step);
        drain += step;
      }
      expect(drain, lessThan(const Duration(seconds: 8)),
          reason: 'the same sentence must not replay for a quarter of a '
              'minute over the bottom of the list');
    });

    testWidgets('browsing is not gated: the sheet still opens, disabled',
        (tester) async {
      await pumpLibrary(tester);

      await tester.tap(find.text('Workout 0'));
      await tester.pumpAndSettle();

      // Everything a rider plans with is still readable with no trainer.
      expect(find.text('Start Workout'), findsOneWidget);
      expect(find.text('Three by ten at threshold.'), findsOneWidget);
      expect(find.text('VIRTUAL MAP ROUTE (OPTIONAL)'), findsOneWidget);
      expect(onPressedOf(tester, 'Start Workout'), isNull);

      // Only the start is refused, and it says so.
      await tester.tap(find.text('Start Workout'));
      await tester.pumpAndSettle();
      expect(find.text('Start Workout'), findsNothing, reason: 'sheet closes');
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.text(trainerRequiredMessage), findsOneWidget);
    });

    testWidgets("Pair still works after its card has scrolled away",
        (tester) async {
      // The SnackBar outlives the card that raised it: 4 seconds is plenty of
      // time to fling the list past the 250 px cache extent, and a list item
      // that has been deactivated can no longer look up its Navigator.
      final pushed = <Route<dynamic>>[];
      await pumpLibrary(tester,
          workouts: 30, observers: [_RecordPushes(pushed)]);

      await tester.tap(find.text('Workout 0'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start Workout'));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsOneWidget);

      await tester.drag(find.byType(ListView).first, const Offset(0, -3000));
      await tester.pump();
      expect(find.text('Workout 0'), findsNothing,
          reason: 'the card that raised the SnackBar is gone from the tree');

      final here = tester.element(find.byType(LibraryScreen));
      pushed.clear();
      await tester.tap(pairInSnackBar());

      // Deliberately not pumped: DevicePairingScreen would start a BLE scan
      // the test host cannot serve. The push is the whole assertion anyway —
      // the bug this pins throws inside the action, before any route exists.
      expect(tester.takeException(), isNull);
      expect(pushed, hasLength(1));
      expect((pushed.single as MaterialPageRoute).builder(here),
          isA<DevicePairingScreen>());
    });

    testWidgets('everything re-enables the moment the trainer connects',
        (tester) async {
      final devices = await pumpLibrary(tester);
      expect(find.text(connectTrainerCallToAction), findsOneWidget);

      devices.publish(_devices(trainer: _trainer));
      await tester.pump();

      // The strip goes back to its chips, and the starts come back with it.
      expect(find.text(connectTrainerCallToAction), findsNothing);
      expect(find.text('Connected'), findsOneWidget);
      expect(tester.widget<FloatingActionButton>(justRide()).onPressed,
          isNotNull);

      await tester.tap(find.text('Workout 0'));
      await tester.pumpAndSettle();
      expect(onPressedOf(tester, 'Start Workout'), isNotNull);
      expect(find.byType(SnackBar), findsNothing);
    });
  });
}
