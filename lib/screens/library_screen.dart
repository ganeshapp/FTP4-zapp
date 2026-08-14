import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../models/ghost_trace.dart';
import '../models/library_item.dart';
import '../models/ride_file.dart';
import '../providers/ble_provider.dart';
import '../providers/library_provider.dart';
import '../providers/navigation_provider.dart';
import '../providers/ride_provider.dart';
import '../providers/settings_provider.dart';
import '../services/workout_parser.dart';
import '../theme/zones.dart';
import '../widgets/route_thumbnail.dart';
import 'device_pairing_screen.dart';
import 'live_ride_screen.dart';
import 'route_picker_screen.dart';

class LibraryScreen extends StatelessWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Stack(
        children: [
          Column(
            children: [
              const _DeviceStatusStrip(),
              const TabBar(
                tabs: [
                  Tab(text: 'Workouts'),
                  Tab(text: 'Routes'),
                ],
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    _LibraryTab(
                      itemsProvider: workoutsProvider,
                      emptyIcon: Icons.fitness_center,
                      emptyLabel: 'No workouts found',
                    ),
                    _LibraryTab(
                      itemsProvider: routesProvider,
                      emptyIcon: Icons.terrain,
                      emptyLabel: 'No routes found',
                    ),
                  ],
                ),
              ),
            ],
          ),
          // Just Ride is deliberately secondary: picking a workout or a route
          // is the primary flow, so it floats out of the way instead of
          // taking the top of the screen.
          const Positioned(right: 16, bottom: 16, child: _JustRideButton()),
        ],
      ),
    );
  }
}

class _LibraryTab extends ConsumerWidget {
  final AsyncNotifierProvider<LibraryListNotifier, List<LibraryItem>>
      itemsProvider;
  final IconData emptyIcon;
  final String emptyLabel;

  const _LibraryTab({
    required this.itemsProvider,
    required this.emptyIcon,
    required this.emptyLabel,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final itemsAsync = ref.watch(itemsProvider);

    return itemsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => _ErrorView(
        message: err.toString(),
        onRetry: () => ref.read(itemsProvider.notifier).refreshFromCloud(),
      ),
      data: (items) {
        if (items.isEmpty) {
          return _EmptyView(icon: emptyIcon, label: emptyLabel);
        }

        // Absolute-watt workouts are scored against the rider's current FTP.
        final ftp = ref.watch(settingsProvider).ftpW;

        // No trainer, nothing to record: the play icons go visibly dead. The
        // refusal itself is said by the sheet the card opens.
        final canStart = ref.watch(canStartSessionProvider);

        return RefreshIndicator(
          onRefresh: () => ref.read(itemsProvider.notifier).refreshFromCloud(),
          child: ListView.separated(
            // Bottom padding clears the floating Just Ride button.
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 84),
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final item = items[index];
              return _RichCard(
                item: item,
                ftp: ftp,
                canStart: canStart,
                // Browsing is never gated, only starting is: the sheet still
                // opens with no trainer so its description, chips and route
                // attachment stay readable. The start button inside it is
                // what goes disabled and explains itself.
                onStart: item.isDownloaded
                    ? () {
                        if (item.type == LibraryItemType.workout) {
                          _showWorkoutSheet(context, ref, item);
                        } else {
                          _showRouteSheet(context, ref, item);
                        }
                      }
                    : null,
              );
            },
          ),
        );
      },
    );
  }
}

// ── Device status strip (Library is home, so status lives here) ──

class _DeviceStatusStrip extends ConsumerWidget {
  const _DeviceStatusStrip();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final devices = ref.watch(connectedDevicesProvider);
    final settings = ref.watch(settingsProvider);
    final bpm = ref.watch(liveHeartRateProvider).valueOrNull;

    void openPairing() {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const DevicePairingScreen()),
      );
    }

    // Without the trainer there is no ride to be had, so the strip stops
    // being a passive status row and becomes the call to action. It reads the
    // same gate as every start affordance, so a strip showing green can never
    // sit above a screen full of greyed play buttons: a device still shaking
    // hands is shown as such, and is not startable either.
    if (!ref.watch(canStartSessionProvider)) {
      return _PairTrainerBanner(
        message: devices.isReconnectingTrainer
            ? 'Reconnecting...'
            : devices.isConnectingTrainer
                ? 'Connecting...'
                : connectTrainerCallToAction,
        onPair: openPairing,
      );
    }

    final trainerName = devices.trainer?.platformName ?? '';
    final trainerLabel = trainerName.isNotEmpty ? trainerName : 'Connected';
    const trainerColor = Colors.green;

    String hrLabel;
    Color hrColor;
    if (devices.isHrConnected) {
      hrLabel = bpm != null ? '$bpm bpm' : '-- bpm';
      hrColor = Colors.redAccent;
    } else if (devices.isConnectingHr || devices.isReconnectingHr) {
      hrLabel = devices.isReconnectingHr ? 'Reconnecting...' : 'Connecting...';
      hrColor = Colors.amber;
    } else {
      hrLabel = 'Tap to pair';
      hrColor = Colors.white38;
    }

    final wPerKg = settings.wPerKg;
    final ftpLabel = wPerKg != null
        ? '${settings.ftpW} W · ${wPerKg.toStringAsFixed(2)} W/kg'
        : '${settings.ftpW} W';

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Row(
        children: [
          Expanded(
            child: _StatusChip(
              icon: Icons.pedal_bike,
              label: trainerLabel,
              color: trainerColor,
              onTap: openPairing,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: _StatusChip(
              icon: Icons.favorite,
              label: hrLabel,
              color: hrColor,
              onTap: openPairing,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: _StatusChip(
              icon: Icons.bolt,
              label: ftpLabel,
              color: Theme.of(context).colorScheme.primary,
              onTap: () => ref.read(navigationIndexProvider.notifier).state =
                  HomeTab.settings,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _StatusChip({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: 0.25)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The strip in its attention state: amber, not red — nothing is broken, the
/// trainer simply is not paired yet, and Pair is one tap away.
class _PairTrainerBanner extends StatelessWidget {
  final String message;
  final VoidCallback onPair;

  const _PairTrainerBanner({required this.message, required this.onPair});

  @override
  Widget build(BuildContext context) {
    const color = Colors.amber;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: 0.25)),
        ),
        child: Row(
          children: [
            const Icon(Icons.pedal_bike, size: 14, color: color),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                message,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ),
            const SizedBox(width: 6),
            FilledButton(
              onPressed: onPair,
              style: FilledButton.styleFrom(
                backgroundColor: color,
                foregroundColor: Colors.black,
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
                textStyle: GoogleFonts.inter(
                    fontSize: 12, fontWeight: FontWeight.w700),
              ),
              child: const Text('Pair'),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Just Ride (secondary action) ──

class _JustRideButton extends ConsumerStatefulWidget {
  const _JustRideButton();

  @override
  ConsumerState<_JustRideButton> createState() => _JustRideButtonState();
}

class _JustRideButtonState extends ConsumerState<_JustRideButton> {
  /// Guards Just Ride: startRide awaits a real BLE subscribe round-trip, so
  /// an unguarded double-tap would start two rides and push two screens.
  bool _starting = false;

  @override
  Widget build(BuildContext context) {
    // Just Ride records the trainer's power and nothing else, so with no
    // trainer it has no job at all: greyed out, and the tap that lands on it
    // anyway says why.
    final canStart = ref.watch(canStartSessionProvider);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: canStart ? null : () => _showTrainerRequired(context),
      child: FloatingActionButton.extended(
        onPressed: (_starting || !canStart) ? null : _startJustRide,
        backgroundColor: const Color(0xFF2C2C2C),
        foregroundColor: canStart ? Colors.white70 : Colors.white24,
        elevation: 2,
        disabledElevation: 0,
        icon: const Icon(Icons.pedal_bike, size: 20),
        label: Text(
          'Just Ride',
          style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: canStart ? Colors.white24 : Colors.white12),
        ),
      ),
    );
  }

  Future<void> _startJustRide() async {
    if (_starting) return;
    setState(() => _starting = true);
    try {
      final started = await ref
          .read(activeRideProvider.notifier)
          .startRide(mode: RideMode.free);
      if (!mounted) return;
      if (!started) {
        _showTrainerRequired(context);
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const LiveRideScreen()),
      );
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }
}

// ── Launch flows ──

/// A greyed-out button that does nothing is worse than no button: every
/// refused start says the same sentence and offers Pair as one tap.
void _showTrainerRequired(BuildContext context) {
  // Held now: the card that was tapped can be scrolled out of the list before
  // the rider reaches for Pair, and a deactivated element cannot look its
  // Navigator up any more.
  final navigator = Navigator.of(context);
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: const Text(trainerRequiredMessage),
        action: SnackBarAction(
          label: 'Pair',
          onPressed: () => navigator.push(
            MaterialPageRoute(builder: (_) => const DevicePairingScreen()),
          ),
        ),
      ),
    );
}

/// The cached interval blocks behind a workout's preview, used for the mini
/// bar chart and — for absolute-watt workouts — for IF/TSS at the rider's
/// current FTP.
List<BikeInterval> _previewIntervals(LibraryItem item) {
  final raw = decodePreviewPoints(item);
  if (raw == null) return const [];
  try {
    return raw
        .whereType<Map>()
        .map(BikeInterval.fromPreviewPoint)
        .where((i) => i.durationSeconds > 0)
        .toList();
  } catch (_) {
    return const [];
  }
}

/// Workout numbers for cards and sheets: the builder's cached IF/TSS for
/// %FTP workouts, recomputed at the rider's FTP when the workout is written
/// in absolute watts.
({double? intensityFactor, double? tss, bool absolute}) _workoutNumbers(
    LibraryItem item, int ftp) {
  final meta = item.metadata;
  final absolute = meta?['hasAbsoluteTargets'] == true;
  if (!absolute) {
    return (
      intensityFactor: (meta?['intensityFactor'] as num?)?.toDouble(),
      tss: (meta?['tssEstimate'] as num?)?.toDouble(),
      absolute: false,
    );
  }
  final intervals = _previewIntervals(item);
  if (intervals.isEmpty) {
    return (intensityFactor: null, tss: null, absolute: true);
  }
  final stats = WorkoutStats.forIntervals(intervals, ftp);
  return (
    intensityFactor: stats.intensityFactor,
    tss: stats.tss,
    absolute: true,
  );
}

Future<void> _launchRide(
  BuildContext context,
  WidgetRef ref,
  LibraryItem item, {
  required RideMode mode,
  LibraryItem? routeItem,
}) async {
  if (item.filePath == null) return;
  try {
    final file = await WorkoutParser.parseFile(item.filePath!);
    RideFile? routeFile;
    if (routeItem?.filePath != null) {
      routeFile = await WorkoutParser.parseFile(routeItem!.filePath!);
    }
    // Arm the ghost (§9) for the route being ridden, and only when it has a
    // PR trace. A missing or unreadable trace simply means no ghost.
    final ghost = mode == RideMode.sim ? GhostTrace.decode(item.prTrace) : null;
    final started = await ref.read(activeRideProvider.notifier).startRide(
          mode: mode,
          rideFile: file,
          routeFile: routeFile,
          ghost: ghost,
        );
    if (!context.mounted) return;
    if (!started) {
      // The engine refused: the trainer went away between tap and start.
      _showTrainerRequired(context);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const LiveRideScreen()),
    );
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to load file: $e')),
      );
    }
  }
}

/// Workout tap → bottom sheet: Start Workout + optional route attachment
/// for the virtual map.
Future<void> _showWorkoutSheet(
    BuildContext context, WidgetRef ref, LibraryItem item) async {
  final meta = item.metadata;
  final routes = (ref.read(routesProvider).valueOrNull ?? [])
      .where((r) => r.isDownloaded)
      .toList();
  LibraryItem? selectedRoute;

  final description = meta?['description'] as String?;
  final dur = (meta?['totalDurationSeconds'] as num?)?.toInt() ?? 0;
  final ftp = ref.read(settingsProvider).ftpW;
  final numbers = _workoutNumbers(item, ftp);
  final intensity = numbers.intensityFactor;
  final tss = numbers.tss;

  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: const Color(0xFF2C2C2C),
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                item.displayName,
                style: Theme.of(ctx).textTheme.titleLarge,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (description != null && description.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  description,
                  style: GoogleFonts.inter(
                      fontSize: 12, color: Colors.white54, height: 1.4),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (dur > 0)
                    _InfoChip(icon: Icons.timer_outlined, text: _fmtDur(dur)),
                  if (numbers.absolute)
                    _InfoChip(icon: Icons.flash_on, text: 'watts'),
                  if (intensity != null)
                    _InfoChip(
                        icon: Icons.speed,
                        text: 'IF ${intensity.toStringAsFixed(2)}'),
                  if (tss != null)
                    _InfoChip(icon: Icons.bolt, text: 'TSS ${tss.round()}'),
                ],
              ),
              if (numbers.absolute) ...[
                const SizedBox(height: 8),
                Text(
                  'Targets are fixed watts, not a share of your FTP. '
                  'IF and TSS are estimates at your current FTP of $ftp W.',
                  style: GoogleFonts.inter(
                      fontSize: 11, color: Colors.white38, height: 1.4),
                ),
              ],
              const SizedBox(height: 18),
              Text(
                'VIRTUAL MAP ROUTE (OPTIONAL)',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF22D3EE),
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 6),
              if (routes.isEmpty)
                Text(
                  'No downloaded routes — sync the Routes tab first.',
                  style:
                      GoogleFonts.inter(fontSize: 12, color: Colors.white38),
                )
              else
                // One row, whatever the library holds: the choosing happens
                // on its own searchable screen.
                _RouteAttachmentRow(
                  route: selectedRoute,
                  onTap: () async {
                    final pick = await Navigator.of(ctx).push<RoutePick>(
                      MaterialPageRoute(
                        builder: (_) =>
                            RoutePickerScreen(selected: selectedRoute),
                      ),
                    );
                    if (pick == null) return; // backed out: keep the choice
                    setSheetState(() => selectedRoute = pick.route);
                  },
                ),
              const SizedBox(height: 18),
              _SheetStartButton(
                label: 'Start Workout',
                onStart: () {
                  Navigator.pop(ctx);
                  _launchRide(context, ref, item,
                      mode: RideMode.erg, routeItem: selectedRoute);
                },
                onBlocked: () {
                  // The snackbar lives on the screen behind the sheet, so
                  // the sheet has to get out of its way first.
                  Navigator.pop(ctx);
                  _showTrainerRequired(context);
                },
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Route tap → bottom sheet: Start Free Ride (SIM), with the current
/// trainer difficulty and a jump to Settings to change it.
Future<void> _showRouteSheet(
    BuildContext context, WidgetRef ref, LibraryItem item) async {
  final meta = item.metadata;
  final difficulty = ref.read(settingsProvider).trainerDifficultyPct;

  final dist = (meta?['distanceKm'] as num?)?.toDouble() ?? 0;
  final elev = (meta?['elevationGain'] as num?)?.toInt() ?? 0;

  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: const Color(0xFF2C2C2C),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              item.displayName,
              style: Theme.of(ctx).textTheme.titleLarge,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (dist > 0)
                  _InfoChip(
                      icon: Icons.straighten,
                      text: '${dist.toStringAsFixed(1)} km'),
                if (elev > 0)
                  _InfoChip(icon: Icons.landscape, text: '$elev m gain'),
                if (item.bestTimeSeconds != null)
                  _InfoChip(
                      icon: Icons.emoji_events,
                      text: 'PR ${_fmtDur(item.bestTimeSeconds!)}'),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                const Icon(Icons.tune, size: 16, color: Colors.white38),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Trainer difficulty: $difficulty%',
                    style: GoogleFonts.inter(
                        fontSize: 13, color: Colors.white54),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    ref.read(navigationIndexProvider.notifier).state =
                        HomeTab.settings;
                  },
                  child: const Text('Change in Settings'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _SheetStartButton(
              label: 'Start Free Ride',
              onStart: () {
                Navigator.pop(ctx);
                _launchRide(context, ref, item, mode: RideMode.sim);
              },
              onBlocked: () {
                Navigator.pop(ctx);
                _showTrainerRequired(context);
              },
            ),
          ],
        ),
      ),
    ),
  );
}

/// Both sheets' start button. It goes properly disabled while no trainer is
/// paired, and the tap that lands on it anyway is caught and explained.
class _SheetStartButton extends ConsumerWidget {
  final String label;
  final VoidCallback onStart;
  final VoidCallback onBlocked;

  const _SheetStartButton({
    required this.label,
    required this.onStart,
    required this.onBlocked,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canStart = ref.watch(canStartSessionProvider);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: canStart ? null : onBlocked,
      child: SizedBox(
        width: double.infinity,
        height: 52,
        child: FilledButton.icon(
          onPressed: canStart ? onStart : null,
          icon: const Icon(Icons.play_arrow, size: 24),
          label: Text(label),
          style: FilledButton.styleFrom(
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14)),
            textStyle:
                GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.w700),
          ),
        ),
      ),
    );
  }
}

String _fmtDur(int s) {
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = s % 60;
  if (h > 0) return '${h}h ${m}m';
  if (s < 600) return '${m}m ${sec.toString().padLeft(2, '0')}s';
  return '${m}m';
}

// ── Rich card (instant from cache) ──

class _RichCard extends StatelessWidget {
  final LibraryItem item;

  /// The rider's FTP — absolute-watt workouts are drawn and scored against
  /// it (§6).
  final int ftp;

  /// Whether a session can start at all right now (trainer connected). False
  /// greys the play button out; the tap still explains itself.
  final bool canStart;
  final VoidCallback? onStart;

  const _RichCard({
    required this.item,
    required this.ftp,
    required this.canStart,
    this.onStart,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isRoute = item.type == LibraryItemType.route;
    final meta = item.metadata;
    final preview = decodePreviewPoints(item);

    return GestureDetector(
      onTap: item.isDownloaded ? onStart : null,
      child: Container(
        decoration: BoxDecoration(
          color: theme.cardColor,
          borderRadius: BorderRadius.circular(14),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Mini visualizer (instant from cached preview_points)
            SizedBox(
              height: 64,
              width: double.infinity,
              child: preview != null && preview.isNotEmpty
                  ? CustomPaint(
                      painter: isRoute
                          ? MiniRoutePainter(points: preview)
                          : _MiniBarPainter(
                              bars: _previewIntervals(item), ftp: ftp),
                    )
                  : item.hasCachedPreview
                      ? const SizedBox.shrink()
                      : Center(
                          child: SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.5,
                              color: Colors.white.withValues(alpha: 0.12),
                            ),
                          ),
                        ),
            ),

            // Info row
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 10, 12),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: item.isDownloaded
                          ? theme.colorScheme.primary.withValues(alpha: 0.15)
                          : Colors.white.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(
                      isRoute ? Icons.terrain : Icons.fitness_center,
                      color: item.isDownloaded
                          ? theme.colorScheme.primary
                          : Colors.white38,
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: 12),

                  // Title + chips
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.displayName,
                          style: theme.textTheme.titleLarge
                              ?.copyWith(fontSize: 14),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        _buildChips(meta, isRoute),
                      ],
                    ),
                  ),

                  _buildTrailing(theme, isRoute),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChips(Map<String, dynamic>? meta, bool isRoute) {
    final chips = <Widget>[];

    if (meta != null) {
      if (isRoute) {
        final dist = (meta['distanceKm'] as num?)?.toDouble() ?? 0;
        if (dist > 0) {
          chips.add(_InfoChip(text: '${dist.toStringAsFixed(1)} km'));
        }
        final elev = (meta['elevationGain'] as num?)?.toInt() ?? 0;
        if (elev > 0) chips.add(_InfoChip(text: '$elev m'));
      } else {
        final dur = (meta['totalDurationSeconds'] as num?)?.toInt() ?? 0;
        if (dur > 0) chips.add(_InfoChip(text: _fmtDur(dur)));
        // Absolute-watt workouts say so, and their IF/TSS are computed
        // against the rider's current FTP.
        final numbers = _workoutNumbers(item, ftp);
        if (numbers.absolute) chips.add(const _InfoChip(text: 'watts'));
        final intensity = numbers.intensityFactor;
        if (intensity != null) {
          chips.add(_InfoChip(text: 'IF ${intensity.toStringAsFixed(2)}'));
        }
        final tss = numbers.tss;
        if (tss != null) chips.add(_InfoChip(text: 'TSS ${tss.round()}'));
      }
    }

    if (chips.isEmpty) {
      return Text(
        item.isDownloaded ? 'Ready to ride' : 'Syncing...',
        style: GoogleFonts.inter(fontSize: 11, color: Colors.white38),
      );
    }

    return Wrap(spacing: 4, runSpacing: 4, children: chips);
  }

  Widget _buildTrailing(ThemeData theme, bool isRoute) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Completion count badge
        if (item.completionCount > 0) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.green.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.check_circle,
                    size: 12, color: Colors.green.shade400),
                const SizedBox(width: 3),
                Text(
                  '${item.completionCount}x',
                  style: GoogleFonts.inter(
                      fontSize: 10, color: Colors.green.shade400),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
        ],

        // Route PR badge (best time)
        if (isRoute && item.bestTimeSeconds != null) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.amber.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.emoji_events,
                    size: 12, color: Colors.amber.shade400),
                const SizedBox(width: 3),
                Text(
                  _fmtDur(item.bestTimeSeconds!),
                  style: GoogleFonts.inter(
                      fontSize: 10, color: Colors.amber.shade400),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
        ],

        // Play icon — dimmed, never hidden, while there is no trainer to
        // record with.
        if (item.isDownloaded)
          Icon(
            Icons.play_circle_filled,
            color: canStart ? theme.colorScheme.primary : Colors.white24,
            size: 28,
          ),
      ],
    );
  }
}

// ── Small info chip ──

class _InfoChip extends StatelessWidget {
  final IconData? icon;
  final String text;

  const _InfoChip({this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: Colors.white38),
            const SizedBox(width: 3),
          ],
          Text(
            text,
            style: GoogleFonts.inter(fontSize: 10, color: Colors.white54),
          ),
        ],
      ),
    );
  }
}

// ── Chosen-route row (workout sheet) ──

class _RouteAttachmentRow extends StatelessWidget {
  /// The attached route, or null for "No route".
  final LibraryItem? route;
  final VoidCallback onTap;

  const _RouteAttachmentRow({required this.route, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final item = route;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white12),
        ),
        child: Row(
          children: [
            item == null
                ? const SizedBox(
                    width: 56,
                    height: 40,
                    child: Icon(Icons.block, size: 18, color: Colors.white24),
                  )
                : RouteThumbnail(item: item),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item?.displayName ?? 'No route',
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: item == null ? Colors.white70 : Colors.white,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item == null
                        ? 'Tap to pick a route'
                        : routeSummaryLine(item) ?? 'Tap to change',
                    style: GoogleFonts.inter(
                        fontSize: 11, color: Colors.white38),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, size: 20, color: Colors.white38),
          ],
        ),
      ),
    );
  }
}

// ── Mini bar chart painter (zone-colored, from cached preview_points) ──

class _MiniBarPainter extends CustomPainter {
  /// Interval blocks rebuilt from the cached preview points.
  final List<BikeInterval> bars;

  /// Absolute-watt blocks are drawn at the % of this FTP they represent, so
  /// zone colours still mean something.
  final int ftp;

  _MiniBarPainter({required this.bars, required this.ftp});

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty) return;

    int totalDur = 0;
    double maxP = 0;
    for (final b in bars) {
      totalDur += b.durationSeconds;
      final p = b.avgPct(ftp: ftp);
      if (p > maxP) maxP = p;
    }
    if (totalDur == 0) return;
    final norm = max(maxP, 100.0);

    const hPad = 6.0;
    const vPad = 8.0;
    const gap = 1.0;
    final drawW = size.width - hPad * 2;
    final drawH = size.height - vPad * 2;

    double x = hPad;
    for (final b in bars) {
      final d = b.durationSeconds;
      final p = b.avgPct(ftp: ftp);
      final color = PowerZones.colorForPct(p);

      final w = (d / totalDur) * drawW - gap;
      final h = (p / norm).clamp(0.0, 1.0) * drawH;
      if (w <= 0) continue;
      final rect = Rect.fromLTWH(x, size.height - vPad - h, w, h);
      canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(2)),
          Paint()..color = color.withValues(alpha: 0.45));
      canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(2)),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.5
            ..color = color.withValues(alpha: 0.3));
      x += w + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _MiniBarPainter old) => old.ftp != ftp;
}

// ── Empty/Error views ──

class _EmptyView extends StatelessWidget {
  final IconData icon;
  final String label;
  const _EmptyView({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon,
              size: 64,
              color: theme.colorScheme.primary.withValues(alpha: 0.3)),
          const SizedBox(height: 16),
          Text(label, style: theme.textTheme.titleLarge),
        ],
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ErrorView({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.cloud_off,
                size: 56,
                color: theme.colorScheme.error.withValues(alpha: 0.6)),
            const SizedBox(height: 16),
            Text('Failed to load', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(message,
                style: theme.textTheme.bodyMedium,
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}
