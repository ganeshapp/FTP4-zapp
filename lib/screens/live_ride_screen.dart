import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../providers/ble_provider.dart';
import '../providers/ride_provider.dart';
import '../providers/settings_provider.dart';
import '../theme/zones.dart';
import '../widgets/metric_info.dart';
import '../widgets/ride_visualizer.dart';
import 'post_ride_screen.dart';

class LiveRideScreen extends ConsumerStatefulWidget {
  const LiveRideScreen({super.key});

  @override
  ConsumerState<LiveRideScreen> createState() => _LiveRideScreenState();
}

class _LiveRideScreenState extends ConsumerState<LiveRideScreen> {
  /// One-shot guard: build can run several times while phase == finished
  /// (each scheduling a post-frame callback), but the finished → post-ride
  /// pushReplacement must fire exactly once.
  bool _navigated = false;

  @override
  Widget build(BuildContext context) {
    final ride = ref.watch(activeRideProvider);
    if (ride == null) {
      return const Scaffold(body: Center(child: Text('No active ride')));
    }

    if (ride.phase == RidePhase.finished && !_navigated) {
      _navigated = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const PostRideScreen()),
        );
      });
    }

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: const Color(0xFF121212),
        body: SafeArea(
          child: ride.phase == RidePhase.countdown
              ? _CountdownView(remaining: ride.countdownRemaining)
              : _DashboardView(ride: ride),
        ),
      ),
    );
  }
}

// ── 3-second countdown ──

class _CountdownView extends StatelessWidget {
  final int remaining;
  const _CountdownView({required this.remaining});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            'GET READY',
            style: GoogleFonts.inter(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: Colors.white54,
              letterSpacing: 3,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            '$remaining',
            style: GoogleFonts.inter(
              fontSize: 96,
              fontWeight: FontWeight.w800,
              color: Colors.red,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Live dashboard ──

class _DashboardView extends ConsumerStatefulWidget {
  final ActiveRideState ride;
  const _DashboardView({required this.ride});

  @override
  ConsumerState<_DashboardView> createState() => _DashboardViewState();
}

class _DashboardViewState extends ConsumerState<_DashboardView> {
  bool _confirmingStop = false;

  @override
  Widget build(BuildContext context) {
    final ride = widget.ride;
    final settings = ref.watch(settingsProvider);
    final devices = ref.watch(connectedDevicesProvider);
    final isPaused = ride.phase == RidePhase.paused;
    final reconnecting =
        devices.isReconnectingTrainer || devices.isReconnectingHr;

    return GestureDetector(
      onTap: _confirmingStop
          ? () => setState(() => _confirmingStop = false)
          : null,
      behavior: HitTestBehavior.translucent,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          children: [
            // Top row: timer + reconnecting chip + ride name
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _fmtDuration(ride.elapsedSeconds),
                  style: GoogleFonts.inter(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    color: isPaused ? Colors.amber : Colors.white,
                  ),
                ),
                if (reconnecting) ...[
                  const SizedBox(width: 8),
                  const _ReconnectingChip(),
                ],
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    ride.displayName,
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: Colors.white38,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),

            // Visualizer + alert banner overlay
            Stack(
              children: [
                RideVisualizer(state: ride, ftp: settings.ftpW),
                if (_bannerFor(ride) != null)
                  Positioned(
                    top: 8,
                    left: 8,
                    right: 8,
                    child: _bannerFor(ride)!,
                  ),
              ],
            ),

            // Distance progress bar for free rides (distance-based)
            if (ride.mode == RideMode.sim && ride.rideFile != null) ...[
              const SizedBox(height: 8),
              _DistanceProgressBar(
                currentKm: ride.totalDistanceKm,
                totalKm: ride.rideFile!.totalDistanceM / 1000,
              ),
              // Ghost race (§9): how far ahead of (or behind) your PR you are
              if (ride.ghost != null) ...[
                const SizedBox(height: 6),
                _GhostDeltaChip(
                  deltaSeconds: ride.ghostDeltaSeconds,
                  ghostFinished: ride.ghostFinished,
                ),
              ],
            ],
            const SizedBox(height: 12),

            // Metric tiles — 3×3 grid. Tile aspect ratio is computed from
            // the space actually available so the grid always fits (short
            // screens / SIM-mode progress bar) instead of clipping rows
            // behind NeverScrollableScrollPhysics.
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  const spacing = 8.0;
                  final tileW = (constraints.maxWidth - spacing * 2) / 3;
                  final tileH = (constraints.maxHeight - spacing * 2) / 3;
                  final ratio =
                      tileH > 0 ? (tileW / tileH).clamp(0.5, 4.0) : 1.15;
                  return GridView.count(
                    crossAxisCount: 3,
                    mainAxisSpacing: spacing,
                    crossAxisSpacing: spacing,
                    childAspectRatio: ratio.toDouble(),
                    physics: const NeverScrollableScrollPhysics(),
                    children: _buildTiles(ride, settings),
                  );
                },
              ),
            ),

            // Manual control toggle (ERG only)
            if (ride.mode == RideMode.erg)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: GestureDetector(
                  onTap: () => ref
                      .read(activeRideProvider.notifier)
                      .toggleManualControl(),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: ride.isManualControlEnabled
                          ? Colors.amber.withValues(alpha: 0.15)
                          : Colors.white.withValues(alpha: 0.04),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: ride.isManualControlEnabled
                            ? Colors.amber
                            : Colors.white12,
                        width: 1,
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          ride.isManualControlEnabled
                              ? Icons.pan_tool
                              : Icons.smart_toy,
                          size: 16,
                          color: ride.isManualControlEnabled
                              ? Colors.amber
                              : Colors.white38,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          ride.isManualControlEnabled
                              ? 'MANUAL CONTROL'
                              : 'AUTO CONTROL',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: ride.isManualControlEnabled
                                ? Colors.amber
                                : Colors.white38,
                            letterSpacing: 1,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

            // Control buttons
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _confirmingStop
                  ? SizedBox(
                      width: double.infinity,
                      height: 64,
                      child: FilledButton.icon(
                        onPressed: () {
                          setState(() => _confirmingStop = false);
                          ref.read(activeRideProvider.notifier).stopRide();
                        },
                        icon: const Icon(Icons.stop, size: 28),
                        label: const Text('CONFIRM STOP'),
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.red,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14)),
                          textStyle: GoogleFonts.inter(
                              fontSize: 18, fontWeight: FontWeight.w800),
                        ),
                      ),
                    )
                  : Row(
                      children: [
                        // STOP
                        Expanded(
                          child: SizedBox(
                            height: 54,
                            child: OutlinedButton.icon(
                              onPressed: () =>
                                  setState(() => _confirmingStop = true),
                              icon: const Icon(Icons.stop, size: 22),
                              label: const Text('STOP'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.red,
                                side: const BorderSide(
                                    color: Colors.red, width: 1.5),
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14)),
                                textStyle: GoogleFonts.inter(
                                    fontSize: 15, fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        // PAUSE / RESUME
                        Expanded(
                          flex: 2,
                          child: SizedBox(
                            height: 54,
                            child: FilledButton.icon(
                              onPressed: () {
                                if (isPaused) {
                                  ref
                                      .read(activeRideProvider.notifier)
                                      .resumeRide();
                                } else {
                                  ref
                                      .read(activeRideProvider.notifier)
                                      .pauseRide();
                                }
                              },
                              icon: Icon(
                                  isPaused ? Icons.play_arrow : Icons.pause,
                                  size: 24),
                              label: Text(isPaused ? 'RESUME' : 'PAUSE'),
                              style: FilledButton.styleFrom(
                                backgroundColor: isPaused
                                    ? Colors.green
                                    : Colors.amber.shade800,
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14)),
                                textStyle: GoogleFonts.inter(
                                    fontSize: 15, fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Alert banner over the visualizer ──

  Widget? _bannerFor(ActiveRideState ride) {
    if (ride.phase == RidePhase.paused && ride.autoPaused) {
      return const _AlertBanner(
        color: Colors.amber,
        icon: Icons.pause_circle_outline,
        text: 'AUTO-PAUSED — PEDAL TO RESUME',
      );
    }
    switch (ride.spinAlert) {
      case SpinAlert.easeOff:
        return const _AlertBanner(
          color: Colors.red,
          icon: Icons.trending_down,
          text: 'EASE OFF — OVER TARGET',
        );
      case SpinAlert.spinFaster:
        return const _AlertBanner(
          color: Colors.amber,
          icon: Icons.autorenew,
          text: 'SPIN FASTER — BELOW TARGET',
        );
      case SpinAlert.none:
        return null;
    }
  }

  // ── Metric grid ──

  List<Widget> _buildTiles(ActiveRideState ride, SettingsState settings) {
    final ftp = settings.ftpW;
    final power = ride.currentPowerW;

    // POWER tile: adherence-tinted (ERG), footer = current power zone name.
    final zone = PowerZones.zoneForPower(power, ftp);
    final zoneColor = PowerZones.colorForZone(zone);
    final adherenceColor = switch (ride.powerAdherence) {
      PowerAdherence.onTarget => Colors.green,
      PowerAdherence.over => Colors.red,
      PowerAdherence.under => Colors.amber,
      PowerAdherence.none => null,
    };
    final powerTile = _MetricTile(
      label: 'POWER',
      value: '$power',
      unit: 'W',
      tint: adherenceColor,
      footer: power > 0 ? PowerZones.nameForZone(zone).toUpperCase() : null,
      footerColor: zoneColor,
    );

    // HR tile: value colored by HR zone (gray fallback without max HR).
    final hr = ride.currentHr;
    final hrTile = _MetricTile(
      label: 'HR',
      value: hr > 0 ? '${hr.round()}' : '--',
      unit: 'bpm',
      color: hr > 0 ? HrZones.colorForHr(hr, settings.maxHr) : Colors.red,
      infoKey: MetricInfo.heartRate,
    );

    final cadenceTile = _MetricTile(
      label: 'CADENCE',
      value: ride.currentCadenceRpm > 0 ? '${ride.currentCadenceRpm}' : '--',
      unit: 'rpm',
      infoKey: MetricInfo.cadence,
    );
    final speedTile = _MetricTile(
      label: 'SPEED',
      value: ride.currentSpeedKmh.toStringAsFixed(1),
      unit: 'km/h',
    );
    final distanceTile = _MetricTile(
      label: 'DISTANCE',
      value: ride.totalDistanceKm.toStringAsFixed(2),
      unit: 'km',
      color: Colors.blue,
    );
    final avgPwTile = _MetricTile(
      label: 'AVG PW',
      value: '${ride.avgPowerW.round()}',
      unit: 'W',
      infoKey: MetricInfo.avgPower,
    );
    final npTile = _MetricTile(
      label: 'NP',
      value: '${ride.normalizedPowerW.round()}',
      unit: 'W',
      infoKey: MetricInfo.normalizedPower,
    );
    final kjTile = _MetricTile(
      label: 'WORK',
      value: ride.workKj.toStringAsFixed(0),
      unit: 'kJ',
      infoKey: MetricInfo.work,
    );
    final climbTile = _MetricTile(
      label: 'CLIMB',
      value: ride.elevationGain.toStringAsFixed(0),
      unit: 'm',
      color: Colors.green,
      infoKey: MetricInfo.elevationGain,
    );

    switch (ride.mode) {
      case RideMode.erg:
        final cadenceTarget = ride.currentCadenceTargetRpm;
        final targetTile = _MetricTile(
          label: 'TARGET',
          value:
              ride.targetPowerW != null ? '${ride.targetPowerW}' : '--',
          unit: 'W',
          footer: cadenceTarget != null ? '@ $cadenceTarget RPM' : null,
          footerColor: Colors.white38,
        );
        return [
          powerTile,
          targetTile,
          cadenceTile,
          hrTile,
          speedTile,
          distanceTile,
          avgPwTile,
          npTile,
          kjTile,
        ];
      case RideMode.sim:
        final gradeTile = _MetricTile(
          label: 'GRADE',
          value: ride.currentGradePct.toStringAsFixed(1),
          unit: '%',
          color: Colors.green,
        );
        return [
          powerTile,
          gradeTile,
          cadenceTile,
          hrTile,
          speedTile,
          distanceTile,
          avgPwTile,
          npTile,
          climbTile,
        ];
      case RideMode.free:
        return [
          powerTile,
          avgPwTile,
          cadenceTile,
          hrTile,
          speedTile,
          distanceTile,
          npTile,
          kjTile,
          climbTile,
        ];
    }
  }

  String _fmtDuration(int totalSeconds) {
    final h = totalSeconds ~/ 3600;
    final m = (totalSeconds % 3600) ~/ 60;
    final s = totalSeconds % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
}

// ── Reconnecting chip (amber, instead of silently freezing) ──

class _ReconnectingChip extends StatelessWidget {
  const _ReconnectingChip();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.amber.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.amber.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.sync, size: 12, color: Colors.amber),
          const SizedBox(width: 4),
          Text(
            'RECONNECTING',
            style: GoogleFonts.inter(
              fontSize: 9,
              fontWeight: FontWeight.w700,
              color: Colors.amber,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Alert banner (spin alerts + auto-pause) ──

class _AlertBanner extends StatelessWidget {
  final Color color;
  final IconData icon;
  final String text;

  const _AlertBanner({
    required this.color,
    required this.icon,
    required this.text,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF121212).withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.7)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              text,
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: color,
                letterSpacing: 1,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Distance progress bar (free ride only) ──

class _DistanceProgressBar extends StatelessWidget {
  final double currentKm;
  final double totalKm;

  const _DistanceProgressBar({
    required this.currentKm,
    required this.totalKm,
  });

  @override
  Widget build(BuildContext context) {
    final remaining = (totalKm - currentKm).clamp(0.0, totalKm);
    final fraction = totalKm > 0 ? (currentKm / totalKm).clamp(0.0, 1.0) : 0.0;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E1E),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${currentKm.toStringAsFixed(2)} km',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Colors.red,
                ),
              ),
              Text(
                '${remaining.toStringAsFixed(2)} km left',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Colors.white54,
                ),
              ),
              Text(
                '${totalKm.toStringAsFixed(2)} km',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Colors.white38,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: fraction,
              minHeight: 6,
              backgroundColor: Colors.white.withValues(alpha: 0.08),
              valueColor: const AlwaysStoppedAnimation<Color>(Colors.red),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Ghost race delta chip (routes with a PR trace only, §9) ──

class _GhostDeltaChip extends StatelessWidget {
  /// Seconds ahead (positive) or behind (negative) your best-ever ride, at
  /// the distance covered so far. Null once you are past the ghost's last
  /// point.
  final int? deltaSeconds;
  final bool ghostFinished;

  const _GhostDeltaChip({
    required this.deltaSeconds,
    required this.ghostFinished,
  });

  @override
  Widget build(BuildContext context) {
    final delta = deltaSeconds;

    final IconData icon;
    final Color color;
    final String text;

    if (delta == null) {
      icon = Icons.flag;
      color = Colors.white54;
      text = 'PR finished';
    } else if (delta >= 0) {
      icon = Icons.arrow_drop_up;
      color = Colors.green;
      text = '${_fmt(delta)} ahead of PR';
    } else {
      icon = Icons.arrow_drop_down;
      color = Colors.amber;
      text = '${_fmt(-delta)} behind PR';
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 4),
          Text(
            text,
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: color,
              letterSpacing: 0.5,
            ),
          ),
          if (ghostFinished && delta != null) ...[
            const SizedBox(width: 6),
            Text(
              '· ghost finished',
              style: GoogleFonts.inter(fontSize: 11, color: Colors.white38),
            ),
          ],
        ],
      ),
    );
  }

  String _fmt(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}

// ── Metric tile ──

class _MetricTile extends StatelessWidget {
  final String label;
  final String value;
  final String unit;

  /// Value text color.
  final Color? color;

  /// Background tint (power-adherence green/red/amber).
  final Color? tint;

  /// Small-caps footer under the unit (power zone name / cadence target).
  final String? footer;
  final Color? footerColor;

  /// Glossary key: shows a small `(?)` beside the label and explains the
  /// metric in plain words when the tile is tapped.
  final String? infoKey;

  const _MetricTile({
    required this.label,
    required this.value,
    required this.unit,
    this.color,
    this.tint,
    this.footer,
    this.footerColor,
    this.infoKey,
  });

  @override
  Widget build(BuildContext context) {
    const base = Color(0xFF1E1E1E);
    final hasInfo = MetricInfo.has(infoKey);

    return GestureDetector(
      onTap: hasInfo ? () => showMetricInfo(context, infoKey) : null,
      child: Container(
        decoration: BoxDecoration(
          color: tint == null
              ? base
              : Color.alphaBlend(tint!.withValues(alpha: 0.15), base),
          borderRadius: BorderRadius.circular(10),
          border: tint == null
              ? null
              : Border.all(color: tint!.withValues(alpha: 0.5)),
        ),
        padding: const EdgeInsets.all(8),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  label,
                  style: GoogleFonts.inter(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: Colors.white38,
                    letterSpacing: 1,
                  ),
                ),
                if (hasInfo) ...[
                  const SizedBox(width: 3),
                  const MetricInfoCue(size: 10),
                ],
              ],
            ),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                style: GoogleFonts.inter(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  color: color ?? Colors.white,
                ),
              ),
            ),
            footer != null
                ? Text(
                    footer!,
                    style: GoogleFonts.inter(
                      fontSize: 9,
                      fontWeight: FontWeight.w600,
                      color: footerColor ?? Colors.white30,
                      letterSpacing: 0.5,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  )
                : Text(
                    unit,
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w400,
                      color: Colors.white30,
                    ),
                  ),
          ],
        ),
      ),
    );
  }
}
