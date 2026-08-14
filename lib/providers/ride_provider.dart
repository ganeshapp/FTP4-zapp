import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../models/ghost_trace.dart';
import '../models/ride_file.dart';
import '../models/ride_point.dart';
import '../services/ble_service.dart';
import '../services/ftms_bike_service.dart';
import 'ble_provider.dart';
import 'settings_provider.dart';

// ── State ──

enum RidePhase { countdown, running, paused, finished }

/// The three ride modes:
/// * [erg] — structured %FTP workout drives target power (0x05).
/// * [sim] — GPX route drives simulated grade (0x11); rider controls effort.
/// * [free] — Just Ride: record only, zero trainer control.
enum RideMode { erg, sim, free }

/// Live POWER-tile tint vs the ERG target, from a 3-second rolling average
/// so it doesn't flicker.
enum PowerAdherence { none, onTarget, over, under }

/// Sustained-deviation banner over the visualizer (ERG only).
enum SpinAlert { none, easeOff, spinFaster }

class ActiveRideState {
  final RideMode mode;

  /// The workout (erg) or route (sim). Null for Just Ride.
  final RideFile? rideFile;

  /// Optional route attached to an ERG ride purely for the virtual map
  /// (and the GPS track in the exported TCX). Never drives SIM commands.
  final RideFile? routeFile;

  /// The route's PR trace (§9), armed only for the route actually being
  /// ridden. Null when there is no best ride to race.
  final GhostTrace? ghost;

  final RidePhase phase;
  final int countdownRemaining;
  final int elapsedSeconds;

  // Live metrics (source of truth: the trainer's broadcast)
  final int currentPowerW;
  final int currentCadenceRpm;
  final double currentSpeedKmh;
  final double currentHr;

  /// SIM: the route's signed grade at the look-ahead point (before the
  /// trainer-difficulty scaling that is applied to commands). 0 elsewhere.
  final double currentGradePct;

  /// ERG: the commanded target this tick. Null in sim/free.
  final int? targetPowerW;

  final double totalDistanceKm;

  // Averages / derived (recomputed each tick)
  final double avgPowerW;
  final double avgCadenceRpm;
  final double avgSpeedKmh;
  final double avgHr;

  /// Live Normalized Power (30 s rolling mean → ^4 → mean → ^0.25).
  final double normalizedPowerW;

  // ERG segment tracking
  final int currentSegmentIndex;
  final int segmentElapsedSeconds;
  final bool isManualControlEnabled;

  /// True when the engine auto-paused after a pedal stop (§5.4). Auto-paused
  /// rides auto-resume when pedaling restarts; manual pauses never do.
  final bool autoPaused;

  final PowerAdherence powerAdherence;
  final SpinAlert spinAlert;

  // 1 Hz telemetry array for TCX export (in-memory only)
  final List<RidePoint> telemetry;

  const ActiveRideState({
    required this.mode,
    this.rideFile,
    this.routeFile,
    this.ghost,
    this.phase = RidePhase.countdown,
    this.countdownRemaining = 3,
    this.elapsedSeconds = 0,
    this.currentPowerW = 0,
    this.currentCadenceRpm = 0,
    this.currentSpeedKmh = 0,
    this.currentHr = 0,
    this.currentGradePct = 0,
    this.targetPowerW,
    this.totalDistanceKm = 0,
    this.avgPowerW = 0,
    this.avgCadenceRpm = 0,
    this.avgSpeedKmh = 0,
    this.avgHr = 0,
    this.normalizedPowerW = 0,
    this.currentSegmentIndex = 0,
    this.segmentElapsedSeconds = 0,
    this.isManualControlEnabled = false,
    this.autoPaused = false,
    this.powerAdherence = PowerAdherence.none,
    this.spinAlert = SpinAlert.none,
    this.telemetry = const [],
  });

  ActiveRideState copyWith({
    RidePhase? phase,
    int? countdownRemaining,
    int? elapsedSeconds,
    int? currentPowerW,
    int? currentCadenceRpm,
    double? currentSpeedKmh,
    double? currentHr,
    double? currentGradePct,
    int? targetPowerW,
    bool clearTargetPower = false,
    double? totalDistanceKm,
    double? avgPowerW,
    double? avgCadenceRpm,
    double? avgSpeedKmh,
    double? avgHr,
    double? normalizedPowerW,
    int? currentSegmentIndex,
    int? segmentElapsedSeconds,
    bool? isManualControlEnabled,
    bool? autoPaused,
    PowerAdherence? powerAdherence,
    SpinAlert? spinAlert,
    List<RidePoint>? telemetry,
  }) {
    return ActiveRideState(
      mode: mode,
      rideFile: rideFile,
      routeFile: routeFile,
      ghost: ghost,
      phase: phase ?? this.phase,
      countdownRemaining: countdownRemaining ?? this.countdownRemaining,
      elapsedSeconds: elapsedSeconds ?? this.elapsedSeconds,
      currentPowerW: currentPowerW ?? this.currentPowerW,
      currentCadenceRpm: currentCadenceRpm ?? this.currentCadenceRpm,
      currentSpeedKmh: currentSpeedKmh ?? this.currentSpeedKmh,
      currentHr: currentHr ?? this.currentHr,
      currentGradePct: currentGradePct ?? this.currentGradePct,
      targetPowerW:
          clearTargetPower ? null : (targetPowerW ?? this.targetPowerW),
      totalDistanceKm: totalDistanceKm ?? this.totalDistanceKm,
      avgPowerW: avgPowerW ?? this.avgPowerW,
      avgCadenceRpm: avgCadenceRpm ?? this.avgCadenceRpm,
      avgSpeedKmh: avgSpeedKmh ?? this.avgSpeedKmh,
      avgHr: avgHr ?? this.avgHr,
      normalizedPowerW: normalizedPowerW ?? this.normalizedPowerW,
      currentSegmentIndex: currentSegmentIndex ?? this.currentSegmentIndex,
      segmentElapsedSeconds:
          segmentElapsedSeconds ?? this.segmentElapsedSeconds,
      isManualControlEnabled:
          isManualControlEnabled ?? this.isManualControlEnabled,
      autoPaused: autoPaused ?? this.autoPaused,
      powerAdherence: powerAdherence ?? this.powerAdherence,
      spinAlert: spinAlert ?? this.spinAlert,
      telemetry: telemetry ?? this.telemetry,
    );
  }

  String get displayName => rideFile?.displayName ?? 'Just Ride';

  /// Session type for the `ride_sessions` table.
  String get sessionType => switch (mode) {
        RideMode.erg => 'workout',
        RideMode.sim => 'route',
        RideMode.free => 'free',
      };

  /// The route that feeds the map/elevation visualizer and virtual GPS:
  /// sim → the ride's own route; erg → the optional attachment; free → null.
  RideFile? get activeRoute => mode == RideMode.sim ? rideFile : routeFile;

  /// Progress fraction 0.0-1.0 (time for erg, distance for sim, 0 for free).
  double get progress {
    switch (mode) {
      case RideMode.erg:
        final total = rideFile?.totalDurationSeconds ?? 0;
        if (total <= 0) return 0;
        return (elapsedSeconds / total).clamp(0.0, 1.0);
      case RideMode.sim:
        final total = rideFile?.totalDistanceM ?? 0;
        if (total <= 0) return 0;
        return (totalDistanceKm * 1000 / total).clamp(0.0, 1.0);
      case RideMode.free:
        return 0;
    }
  }

  /// The current ERG interval, or null.
  BikeInterval? get currentInterval {
    final intervals = rideFile?.intervals;
    if (mode != RideMode.erg || intervals == null) return null;
    if (currentSegmentIndex >= intervals.length) return null;
    return intervals[currentSegmentIndex];
  }

  /// Cadence target of the current ERG block, when set.
  int? get currentCadenceTargetRpm => currentInterval?.cadenceTargetRpm;

  /// Fraction of a route/workout that has to be done before it counts as
  /// finished: 99%, so stopping a metre short still earns the badge.
  static const completionThreshold = 0.99;

  /// True when a SIM ride actually rode the route to the end (≥ 99% of its
  /// distance).
  bool get routeCompleted =>
      mode == RideMode.sim &&
      rideFile != null &&
      rideFile!.totalDistanceM > 0 &&
      totalDistanceKm * 1000 >=
          rideFile!.totalDistanceM * completionThreshold;

  /// True when an ERG ride ran the workout to the end (≥ 99% of its planned
  /// duration). Quitting early still saves to history — it just earns no
  /// badge.
  bool get workoutCompleted {
    if (mode != RideMode.erg || rideFile == null) return false;
    final planned = rideFile!.totalDurationSeconds;
    if (planned <= 0) return false;
    return elapsedSeconds >= planned * completionThreshold;
  }

  /// Whether this ride earns a completion count (and, for routes, a shot at
  /// the best time). Just Ride never does — there is nothing to complete.
  bool get earnsCompletion => switch (mode) {
        RideMode.erg => workoutCompleted,
        RideMode.sim => routeCompleted,
        RideMode.free => false,
      };

  // ── Ghost racing (routes only, §9) ──

  /// How far the ghost has ridden, as a 0.0–1.0 fraction of the route, for
  /// the second dot on the map. Null when no ghost is armed.
  double? get ghostProgress {
    final g = ghost;
    if (g == null) return null;
    final total = rideFile?.totalDistanceM ?? 0;
    if (total <= 0) return null;
    return (g.distanceAt(elapsedSeconds) / total).clamp(0.0, 1.0);
  }

  /// Seconds ahead (positive) or behind (negative) the ghost, judged at the
  /// distance covered so far. Null when there is no ghost, or once you are
  /// further along the route than the ghost ever got.
  int? get ghostDeltaSeconds {
    final g = ghost;
    if (g == null) return null;
    final delta = g.deltaAt(
      elapsedSeconds: elapsedSeconds,
      distanceM: totalDistanceKm * 1000,
    );
    return delta?.round();
  }

  /// True once the ghost has run out of trace — it is standing at the finish.
  bool get ghostFinished =>
      ghost != null && ghost!.hasFinishedBy(elapsedSeconds);

  /// Maximum heart rate recorded during the session.
  double get maxHr {
    if (telemetry.isEmpty) return 0;
    return telemetry
        .map((t) => t.heartRate ?? 0)
        .reduce((a, b) => a > b ? a : b);
  }

  /// Total work in kJ (Σ power × 1 s / 1000).
  double get workKj =>
      telemetry.fold<double>(0, (sum, t) => sum + t.powerW) / 1000;

  /// Elevation gain in meters (sum of positive altitude deltas; 0 for flat
  /// trainer rides where altitude stays null).
  double get elevationGain {
    double gain = 0;
    for (var i = 1; i < telemetry.length; i++) {
      final prev = telemetry[i - 1].altitude;
      final curr = telemetry[i].altitude;
      if (prev == null || curr == null) continue;
      final delta = curr - prev;
      if (delta > 0) gain += delta;
    }
    return gain;
  }
}

// ── Pure math (unit-testable, no BLE/Flutter dependencies) ──

/// Incremental Normalized Power: 30 s rolling mean of power → 4th power →
/// mean over the ride → ^0.25. Feed one 1 Hz sample per tick.
class NpCalculator {
  final Queue<int> _window = Queue<int>();
  double _windowSum = 0;
  double _fourthPowerSum = 0;
  int _count = 0;

  /// Add a 1-second power sample; returns NP so far.
  double addSample(int powerW) {
    _window.addLast(powerW);
    _windowSum += powerW;
    if (_window.length > 30) {
      _windowSum -= _window.removeFirst();
    }
    final rollingAvg = _windowSum / _window.length;
    _fourthPowerSum += pow(rollingAvg, 4).toDouble();
    _count++;
    return np;
  }

  double get np =>
      _count == 0 ? 0 : pow(_fourthPowerSum / _count, 0.25).toDouble();

  void reset() {
    _window.clear();
    _windowSum = 0;
    _fourthPowerSum = 0;
    _count = 0;
  }
}

/// An FTP the app worked out from a ride, plus what it was based on so the
/// post-ride dialog can show its reasoning instead of a bare number.
class FtpEstimate {
  /// The estimated FTP in watts.
  final int ftpW;

  /// The best rolling average power the estimate came from.
  final double bestAvgPowerW;

  /// Length of that best effort: 60 s for a ramp test, 1200 s otherwise.
  final int windowSeconds;

  const FtpEstimate({
    required this.ftpW,
    required this.bestAvgPowerW,
    required this.windowSeconds,
  });

  bool get isRampTest => windowSeconds == 60;

  /// e.g. `Best minute 250 W` / `Best 20 minutes 198 W`.
  String get basis => isRampTest
      ? 'Best minute ${bestAvgPowerW.round()} W'
      : 'Best ${windowSeconds ~/ 60} minutes ${bestAvgPowerW.round()} W';

  /// Plain-language reason, for the dialog.
  String get explanation => isRampTest
      ? 'After a ramp test your FTP is about 75% of the best minute you '
          'held.'
      : 'Your FTP is about 95% of the best 20 minutes you held.';
}

/// Cycling math shared by the engine, the post-ride summary, and tests.
class RideMath {
  RideMath._();

  /// Intensity Factor = NP / FTP.
  static double intensityFactor(double np, int ftp) =>
      ftp > 0 ? np / ftp : 0;

  /// Training Stress Score = (duration h) × IF² × 100.
  static double tss(int durationSeconds, double np, int ftp) {
    final ifValue = intensityFactor(np, ftp);
    return durationSeconds / 3600 * ifValue * ifValue * 100;
  }

  /// Best rolling average over [windowSeconds] consecutive 1 Hz samples.
  /// Null when the ride is shorter than the window.
  static double? bestRollingAvgPower(List<int> powers, int windowSeconds) {
    if (windowSeconds <= 0 || powers.length < windowSeconds) return null;
    double sum = 0;
    for (var i = 0; i < windowSeconds; i++) {
      sum += powers[i];
    }
    var best = sum;
    for (var i = windowSeconds; i < powers.length; i++) {
      sum += powers[i] - powers[i - windowSeconds];
      if (sum > best) best = sum;
    }
    return best / windowSeconds;
  }

  /// FTP auto-detection (§6): best 20-min rolling average × 0.95, or for
  /// rides whose name contains "Ramp Test", best 60 s × 0.75. Null when the
  /// ride is too short to estimate.
  static FtpEstimate? estimateFtp({
    required List<RidePoint> telemetry,
    required String displayName,
  }) {
    final powers = telemetry.map((t) => t.powerW).toList();
    if (displayName.toLowerCase().contains('ramp test')) {
      final best60 = bestRollingAvgPower(powers, 60);
      if (best60 == null) return null;
      return FtpEstimate(
        ftpW: (best60 * 0.75).round(),
        bestAvgPowerW: best60,
        windowSeconds: 60,
      );
    }
    final best20 = bestRollingAvgPower(powers, 1200);
    if (best20 == null) return null;
    return FtpEstimate(
      ftpW: (best20 * 0.95).round(),
      bestAvgPowerW: best20,
      windowSeconds: 1200,
    );
  }

  /// Signed route grade (%) at [distanceM] + [lookAheadM], computed between
  /// the smoothed-elevation points bracketing the look-ahead distance.
  static double lookAheadGradePct(
    RideFile route,
    double distanceM, {
    double lookAheadM = 15.0,
  }) {
    final points = route.gpxPoints;
    final smoothed = route.smoothedElevations;
    if (points == null || smoothed == null || points.length < 2) return 0;

    final targetDistM = distanceM + lookAheadM;

    int i = 0;
    for (; i < points.length - 1; i++) {
      if (points[i + 1].cumulativeDistanceM >= targetDistM) break;
    }
    final next = min(i + 1, points.length - 1);

    final dDist =
        points[next].cumulativeDistanceM - points[i].cumulativeDistanceM;
    final dEle = smoothed[next] - smoothed[i];
    return dDist > 0 ? (dEle / dDist) * 100 : 0.0;
  }
}

// ── Notifier ──

/// The ride engine: one 1 Hz timer drives phases, telemetry accumulation,
/// and FTMS commands under the sub3 v1.2.1 command doctrine — never re-send
/// an unchanged target, no keep-alive loops, double-send on transitions.
class ActiveRideNotifier extends Notifier<ActiveRideState?> {
  Timer? _timer;

  // Command dedupe sentinels (null = force re-send)
  int? _lastSentPowerW;
  double? _lastSentGradePct;

  // Pedal-stop auto-pause (§5.4)
  int _pedalStopTicks = 0;
  int _autoResumeTicks = 0;

  // ERG spin-alert counters (sustained 5 s)
  int _overTargetTicks = 0;
  int _underTargetTicks = 0;

  // Incremental NP
  final NpCalculator _np = NpCalculator();

  // Running sums for O(1) per-tick averages
  double _powerSum = 0;
  double _cadenceSum = 0;
  double _speedSum = 0;
  double _hrSum = 0;
  int _hrCount = 0;

  @override
  ActiveRideState? build() => null;

  void _resetEngineState() {
    _lastSentPowerW = null;
    _lastSentGradePct = null;
    _pedalStopTicks = 0;
    _autoResumeTicks = 0;
    _overTargetTicks = 0;
    _underTargetTicks = 0;
    _np.reset();
    _powerSum = 0;
    _cadenceSum = 0;
    _speedSum = 0;
    _hrSum = 0;
    _hrCount = 0;
  }

  // ── Lifecycle ──

  /// Start a ride. [rideFile] is the workout (erg) or route (sim); null for
  /// Just Ride. [routeFile] optionally attaches a route to an ERG ride for
  /// the virtual map only. [ghost] is the PR trace of the route being ridden
  /// (§9) — it is armed for SIM rides only, never for a workout or for a
  /// route merely attached to one for its map.
  ///
  /// Returns true when the ride actually started. A session with no trainer
  /// connected records nothing but zeros, so the engine refuses it outright —
  /// before the wakelock, auto-reconnect, BLE subscriptions or state are
  /// touched — and refuses it again if the trainer data subscription will not
  /// come up. The UI keeps the first check from ever firing; this is the
  /// backstop that stops any call site quietly creating a zero-filled ride.
  Future<bool> startRide({
    required RideMode mode,
    RideFile? rideFile,
    RideFile? routeFile,
    GhostTrace? ghost,
  }) async {
    if (!ref.read(canStartSessionProvider)) return false;

    // The trainer subscription *is* the ride: without it every tick records a
    // zero. A trainer switched off keeps its GATT link until the supervision
    // timeout, so the gate above can still be true while the radio is dead —
    // and the subscribe is where that shows up. Refuse rather than open a
    // session of zeros. Nothing has been touched yet, so nothing to undo.
    try {
      await FtmsBikeService.instance.startTrainerListening();
    } catch (_) {
      return false;
    }

    _resetEngineState();
    WakelockPlus.enable();
    BleService.instance.enableAutoReconnect();
    BleService.instance.onReconnected = _handleReconnected;

    // The HR subscription is opened at connect time and deliberately left
    // alone by ride start/stop; only top it up if it never came up. HR is
    // optional, so a strap that will not subscribe never stops a ride.
    if (!FtmsBikeService.instance.isHrListening) {
      try {
        await FtmsBikeService.instance.startHrListening();
      } catch (_) {}
    }

    state = ActiveRideState(
      mode: mode,
      rideFile: rideFile,
      routeFile: mode == RideMode.erg ? routeFile : null,
      ghost: mode == RideMode.sim ? ghost : null,
    );
    _startTimer();
    return true;
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  void _tick() {
    final s = state;
    if (s == null) return;

    try {
      switch (s.phase) {
        case RidePhase.countdown:
          _handleCountdown(s);
        case RidePhase.running:
          _handleRunningTick(s);
        case RidePhase.paused:
          _handlePausedTick(s);
        case RidePhase.finished:
          break;
      }
    } catch (_) {
      // Prevent timer death from uncaught exceptions
    }
  }

  /// Mid-ride reconnect recovery: BleService has already resubscribed
  /// notifications and re-requested control; reset the dedupe sentinels and
  /// force a transition-style re-send of the current target.
  void _handleReconnected(BleDeviceRole role) {
    if (role != BleDeviceRole.trainer) return;
    final s = state;
    if (s == null || s.phase != RidePhase.running) return;
    if (s.isManualControlEnabled) return;

    _lastSentPowerW = null;
    _lastSentGradePct = null;
    if (s.mode == RideMode.erg) {
      final target = s.targetPowerW;
      if (target != null) _sendErgTarget(target, isTransition: true);
    } else if (s.mode == RideMode.sim) {
      _sendCurrentSimGrade(s, force: true);
    }
  }

  // ── Countdown (3-second safety start) ──

  void _handleCountdown(ActiveRideState s) {
    final remaining = s.countdownRemaining - 1;
    if (remaining <= 0) {
      state = s.copyWith(phase: RidePhase.running, countdownRemaining: 0);
      _sendInitialCommands();
    } else {
      state = s.copyWith(countdownRemaining: remaining);
    }
  }

  Future<void> _sendInitialCommands() async {
    final s = state;
    if (s == null || s.mode == RideMode.free) return; // Just Ride: no commands

    try {
      await FtmsBikeService.instance.requestControl();
      await FtmsBikeService.instance.startOrResume();
      if (s.mode == RideMode.erg) {
        final target = _ergTargetAt(s, 0, 0);
        if (target != null) {
          await _sendErgTarget(target, isTransition: true);
        }
      } else {
        await _sendCurrentSimGrade(s, force: true);
      }
    } catch (_) {}
  }

  // ── Running tick ──

  void _handleRunningTick(ActiveRideState s) {
    // A frozen lastBike (mid-ride BLE dropout) must not replay the pre-drop
    // watts into the recording: stale readings count as coasting, which also
    // lets the pedal-stop auto-pause engage during the outage.
    final stale = FtmsBikeService.instance.isBikeStale();
    final bike = FtmsBikeService.instance.lastBike;
    final power = stale ? 0 : (bike.powerW ?? 0);
    final cadence = stale ? 0 : (bike.cadenceRpm ?? 0);
    final speed = stale ? 0.0 : (bike.speedKmh ?? 0.0);
    final heartRate = FtmsBikeService.instance.effectiveHrBpm.toDouble();

    // Pedal-stop auto-pause (§5.4): coasting must never end the ride.
    if (power <= 5 && cadence < 5) {
      _pedalStopTicks++;
      if (_pedalStopTicks >= 10) {
        _autoPause();
        return;
      }
    } else {
      _pedalStopTicks = 0;
    }

    final elapsed = s.elapsedSeconds + 1;

    // Distance: speed (km/h) × 1 second = speed / 3600 km (integrated
    // app-side; the bike's odometer is ignored)
    final distDelta = speed / 3600;
    final totalDist = s.totalDistanceKm + distDelta;

    final ftp = ref.read(settingsProvider).ftpW;

    var segIdx = s.currentSegmentIndex;
    var segElapsed = s.segmentElapsedSeconds + 1;
    int? targetPower;
    var gradePct = 0.0;

    if (s.mode == RideMode.erg && s.rideFile?.intervals != null) {
      final intervals = s.rideFile!.intervals!;

      // Auto-finish: planned duration complete (always sends FTMS Stop)
      final totalDuration = s.rideFile!.totalDurationSeconds;
      if (totalDuration > 0 && elapsed >= totalDuration) {
        _finishRide();
        return;
      }

      // Advance past completed intervals
      var transitioned = false;
      if (segIdx < intervals.length &&
          intervals[segIdx].durationSeconds > 0 &&
          segElapsed >= intervals[segIdx].durationSeconds) {
        segIdx++;
        segElapsed = 0;
        transitioned = true;
        _lastSentPowerW = null; // force re-send at the new block
      }

      // Target watts each tick (absolute watts when the block carries
      // them, else round(pctAt(t) / 100 × ftp)) — ramps progress ~1 W at a
      // time and the dedupe sentinel absorbs repeats.
      targetPower = _ergTargetAt(s, segIdx, segElapsed, ftp: ftp);

      if (!s.isManualControlEnabled && targetPower != null) {
        _sendErgTarget(targetPower, isTransition: transitioned);
      }
    } else if (s.mode == RideMode.sim && s.rideFile != null) {
      // Auto-finish: route complete (always sends FTMS Stop)
      if (s.rideFile!.totalDistanceM > 0 &&
          totalDist * 1000 >= s.rideFile!.totalDistanceM) {
        state = s.copyWith(totalDistanceKm: totalDist);
        _finishRide();
        return;
      }

      gradePct = RideMath.lookAheadGradePct(s.rideFile!, totalDist * 1000)
          .clamp(-10.0, 20.0);

      if (!s.isManualControlEnabled) {
        final difficulty = ref.read(settingsProvider).trainerDifficultyPct;
        final scaled = (gradePct * difficulty / 100).clamp(-10.0, 20.0);
        _sendSimGrade(scaled);
      }
    }

    // Virtual GPS + altitude. Routes interpolate the RAW elevation; ERG
    // without a route and Just Ride stay flat (altitude null) — grade is
    // not simulated in ERG, so no climb is synthesized.
    double? lat;
    double? lon;
    double? altitude;
    final route = s.activeRoute;
    if (route != null) {
      final distM = totalDist * 1000;
      final pos = route.interpolatePosition(distM);
      if (pos != null) {
        lat = pos.$1;
        lon = pos.$2;
      }
      altitude = route.interpolateElevation(distM);
    }

    // ERG spin alerts: sustained 5 s deviation, auto-dismissed on recovery
    var spinAlert = SpinAlert.none;
    if (s.mode == RideMode.erg &&
        targetPower != null &&
        !s.isManualControlEnabled) {
      if (power > targetPower + 25) {
        _overTargetTicks++;
      } else {
        _overTargetTicks = 0;
      }
      if (power < targetPower - 25 && cadence < 60) {
        _underTargetTicks++;
      } else {
        _underTargetTicks = 0;
      }
      if (_overTargetTicks >= 5) {
        spinAlert = SpinAlert.easeOff;
      } else if (_underTargetTicks >= 5) {
        spinAlert = SpinAlert.spinFaster;
      }
    } else {
      _overTargetTicks = 0;
      _underTargetTicks = 0;
    }

    // Telemetry point (1 Hz, in-memory only)
    final newTelemetry = List<RidePoint>.from(s.telemetry)
      ..add(RidePoint(
        elapsedSeconds: elapsed,
        powerW: power,
        cadenceRpm: cadence,
        speedKmh: speed,
        heartRate: heartRate > 0 ? heartRate : null,
        gradePct: gradePct,
        targetPowerW: targetPower,
        cumulativeDistanceKm: totalDist,
        latitude: lat,
        longitude: lon,
        altitude: altitude,
      ));

    // Averages: power/cadence/speed over ALL points including zeros
    // (cycling convention); HR only over points that have HR.
    final n = newTelemetry.length;
    _powerSum += power;
    _cadenceSum += cadence;
    _speedSum += speed;
    if (heartRate > 0) {
      _hrSum += heartRate;
      _hrCount++;
    }
    final npValue = _np.addSample(power);

    // Power adherence tint from a 3-second rolling average
    final adherence = (s.mode == RideMode.erg &&
            targetPower != null &&
            !s.isManualControlEnabled)
        ? _adherence(newTelemetry, targetPower)
        : PowerAdherence.none;

    state = s.copyWith(
      elapsedSeconds: elapsed,
      currentPowerW: power,
      currentCadenceRpm: cadence,
      currentSpeedKmh: speed,
      currentHr: heartRate,
      currentGradePct: gradePct,
      targetPowerW: targetPower,
      clearTargetPower: targetPower == null,
      totalDistanceKm: totalDist,
      avgPowerW: _powerSum / n,
      avgCadenceRpm: _cadenceSum / n,
      avgSpeedKmh: _speedSum / n,
      avgHr: _hrCount > 0 ? _hrSum / _hrCount : 0,
      normalizedPowerW: npValue,
      currentSegmentIndex: segIdx,
      segmentElapsedSeconds: segElapsed,
      powerAdherence: adherence,
      spinAlert: spinAlert,
      telemetry: newTelemetry,
    );
  }

  /// While auto-paused, keep polling: pedaling again (> 30 W for 2 ticks)
  /// auto-resumes. Manual pauses never auto-resume.
  void _handlePausedTick(ActiveRideState s) {
    if (!s.autoPaused) return;
    final svc = FtmsBikeService.instance;
    final power = svc.isBikeStale() ? 0 : (svc.lastBike.powerW ?? 0);
    if (power > 30) {
      _autoResumeTicks++;
      if (_autoResumeTicks >= 2) {
        _autoResumeTicks = 0;
        resumeRide();
      }
    } else {
      _autoResumeTicks = 0;
    }
  }

  int? _ergTargetAt(ActiveRideState s, int segIdx, int segElapsed,
      {int? ftp}) {
    final intervals = s.rideFile?.intervals;
    if (intervals == null || segIdx >= intervals.length) return null;
    final block = intervals[segIdx];
    final t = block.durationSeconds > 0
        ? (segElapsed / block.durationSeconds).clamp(0.0, 1.0)
        : 0.0;
    final ftpW = ftp ?? ref.read(settingsProvider).ftpW;
    // Absolute-watt blocks command their own watts; %FTP blocks scale from
    // the rider's FTP exactly as before.
    return block.targetWattsAt(t, ftpW);
  }

  PowerAdherence _adherence(List<RidePoint> telemetry, int target) {
    final n = telemetry.length;
    if (n == 0) return PowerAdherence.none;
    final take = n < 3 ? n : 3;
    double sum = 0;
    for (var i = n - take; i < n; i++) {
      sum += telemetry[i].powerW;
    }
    final avg = sum / take;
    if (avg > target + 10) return PowerAdherence.over;
    if (avg < target - 10) return PowerAdherence.under;
    return PowerAdherence.onTarget;
  }

  // ── Command senders (doctrine: dedupe + one-shot 300 ms double-send) ──

  /// ERG: send ONLY when the integer target changes. On transitions (and
  /// resume/reconnect/manual-off), retry once after 300 ms — a one-shot,
  /// never a loop.
  Future<void> _sendErgTarget(int watts, {bool isTransition = false}) async {
    if (!isTransition && _lastSentPowerW == watts) return;
    _lastSentPowerW = watts;
    try {
      await FtmsBikeService.instance.setTargetPower(watts);
      if (isTransition) {
        await Future.delayed(const Duration(milliseconds: 300));
        await FtmsBikeService.instance.setTargetPower(watts);
      }
    } catch (_) {}
  }

  /// SIM: dedupe on grade rounded to 0.1%; send only when it moves ≥ 0.5%
  /// from the last sent value OR the sign flips.
  Future<void> _sendSimGrade(double scaledPct, {bool force = false}) async {
    final rounded = (scaledPct * 10).round() / 10;
    final last = _lastSentGradePct;
    if (!force && last != null) {
      final moved = (rounded - last).abs() >= 0.5;
      final signChanged = rounded.sign != last.sign;
      if (!moved && !signChanged) return;
    }
    _lastSentGradePct = rounded;
    try {
      await FtmsBikeService.instance.setSimGrade(rounded);
      if (force) {
        await Future.delayed(const Duration(milliseconds: 300));
        await FtmsBikeService.instance.setSimGrade(rounded);
      }
    } catch (_) {}
  }

  /// Recompute and force-send the SIM grade for the current position.
  Future<void> _sendCurrentSimGrade(ActiveRideState s,
      {bool force = false}) async {
    if (s.rideFile == null) return;
    final raw = RideMath.lookAheadGradePct(
            s.rideFile!, s.totalDistanceKm * 1000)
        .clamp(-10.0, 20.0);
    final difficulty = ref.read(settingsProvider).trainerDifficultyPct;
    final scaled = (raw * difficulty / 100).clamp(-10.0, 20.0);
    await _sendSimGrade(scaled, force: force);
  }

  // ── Controls ──

  /// ERG only: suspend/restore automatic power commands. Toggling back to
  /// auto resets the sentinels and force re-sends the current target.
  Future<void> toggleManualControl() async {
    final s = state;
    if (s == null || s.mode != RideMode.erg) return;
    if (s.phase != RidePhase.running) return;

    final wasManual = s.isManualControlEnabled;
    state = s.copyWith(isManualControlEnabled: !wasManual);

    if (wasManual) {
      _lastSentPowerW = null;
      final target = _ergTargetAt(s, s.currentSegmentIndex,
          s.segmentElapsedSeconds);
      if (target != null) {
        await _sendErgTarget(target, isTransition: true);
      }
    }
  }

  /// Phase transitions are written synchronously BEFORE the awaited FTMS
  /// writes: a 1 Hz tick (or a finish/stop) can interleave with the BLE
  /// round-trip, and writing back a pre-await snapshot afterwards would
  /// clobber whatever that tick recorded.
  Future<void> pauseRide() async {
    final s = state;
    if (s == null || s.phase != RidePhase.running) return;
    _pedalStopTicks = 0;
    _autoResumeTicks = 0;
    state = s.copyWith(phase: RidePhase.paused, autoPaused: false);
    WakelockPlus.disable();
    if (s.mode != RideMode.free) {
      try {
        await FtmsBikeService.instance.pause();
      } catch (_) {}
    }
  }

  /// Pedal-stop auto-pause: like pause, but flagged so pedaling again
  /// auto-resumes. The wakelock stays on — we keep polling the trainer.
  Future<void> _autoPause() async {
    final s = state;
    if (s == null || s.phase != RidePhase.running) return;
    _pedalStopTicks = 0;
    _autoResumeTicks = 0;
    state = s.copyWith(phase: RidePhase.paused, autoPaused: true);
    if (s.mode != RideMode.free) {
      try {
        await FtmsBikeService.instance.pause();
      } catch (_) {}
    }
  }

  Future<void> resumeRide() async {
    final s = state;
    if (s == null || s.phase != RidePhase.paused) return;
    WakelockPlus.enable();
    _pedalStopTicks = 0;
    _autoResumeTicks = 0;
    _lastSentPowerW = null;
    _lastSentGradePct = null;
    // Transition first (see pauseRide) so a STOP pressed during the awaits
    // below is never overwritten back to running.
    state = s.copyWith(phase: RidePhase.running, autoPaused: false);

    if (s.mode != RideMode.free) {
      try {
        await FtmsBikeService.instance.startOrResume();
        if (s.mode == RideMode.erg && !s.isManualControlEnabled) {
          final target = _ergTargetAt(s, s.currentSegmentIndex,
              s.segmentElapsedSeconds);
          if (target != null) {
            await _sendErgTarget(target, isTransition: true);
          }
        } else if (s.mode == RideMode.sim && !s.isManualControlEnabled) {
          await _sendCurrentSimGrade(s, force: true);
        }
      } catch (_) {}
    }
  }

  Future<void> stopRide() async {
    await _finishRide();
  }

  Future<void> _finishRide() async {
    _timer?.cancel();
    _timer = null;
    final s = state;
    if (s != null && s.mode != RideMode.free) {
      try {
        await FtmsBikeService.instance.stop();
      } catch (_) {}
    }
    WakelockPlus.disable();
    BleService.instance.disableAutoReconnect();
    BleService.instance.onReconnected = null;
    // Trainer streams only: tearing the HR subscription down here is what
    // used to make a paired watch drop its link between rides.
    FtmsBikeService.instance.stopTrainerListening();
    state = state?.copyWith(phase: RidePhase.finished);
  }

  void clear() {
    _timer?.cancel();
    _timer = null;
    _resetEngineState();
    BleService.instance.onReconnected = null;
    WakelockPlus.disable();
    state = null;
  }
}

final activeRideProvider =
    NotifierProvider<ActiveRideNotifier, ActiveRideState?>(
  ActiveRideNotifier.new,
);
