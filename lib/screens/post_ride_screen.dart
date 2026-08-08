import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../models/library_item.dart';
import '../models/ride_session.dart';
import '../providers/library_provider.dart';
import '../providers/ride_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/stats_provider.dart';
import '../services/database_service.dart';
import '../services/strava_service.dart';
import '../services/tcx_file_manager.dart';
import '../services/tcx_generator.dart';

class PostRideScreen extends ConsumerStatefulWidget {
  const PostRideScreen({super.key});

  @override
  ConsumerState<PostRideScreen> createState() => _PostRideScreenState();
}

class _PostRideScreenState extends ConsumerState<PostRideScreen> {
  bool _uploading = false;
  bool _uploaded = false;
  int? _savedSessionId;
  bool _ftpOffered = false;

  /// Synchronous guard set before any await in the three actions so a
  /// double-tap (or Upload + Save & Exit inside the same async gap) can
  /// never run two flows concurrently.
  bool _busy = false;

  /// In-flight save, memoized so concurrent callers await the SAME insert
  /// instead of both passing the `_savedSessionId == null` check.
  Future<int?>? _saveFuture;

  /// Pre-ride library-item snapshot taken before recordCompletion, so
  /// Discard can revert the badge/best-time bump.
  LibraryItem? _completionBackup;
  LibraryItemType? _completionType;

  @override
  Widget build(BuildContext context) {
    final ride = ref.watch(activeRideProvider);
    if (ride == null) {
      return const Scaffold(body: Center(child: Text('No ride data')));
    }

    final ftp = ref.watch(settingsProvider).ftpW;
    final np = ride.normalizedPowerW;
    final intensityFactor = RideMath.intensityFactor(np, ftp);
    final tss = RideMath.tss(ride.elapsedSeconds, np, ftp);

    return PopScope(
      canPop: false,
      child: Stack(
        children: [
          Scaffold(
            backgroundColor: const Color(0xFF121212),
            appBar: AppBar(
              title: const Text('Ride Summary'),
              automaticallyImplyLeading: false,
            ),
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  // Title
                  Text(
                    ride.displayName,
                    style: GoogleFonts.inter(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    switch (ride.mode) {
                      RideMode.erg => 'Workout (ERG)',
                      RideMode.sim => 'Free Ride',
                      RideMode.free => 'Just Ride',
                    },
                    style:
                        GoogleFonts.inter(fontSize: 14, color: Colors.white54),
                  ),
                  const SizedBox(height: 20),

                  // Summary grid — 2 columns
                  Expanded(
                    child: GridView.count(
                      crossAxisCount: 2,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: 1.9,
                      children: [
                        _SummaryTile(
                          icon: Icons.timer,
                          label: 'Duration',
                          value: _fmtDuration(ride.elapsedSeconds),
                        ),
                        _SummaryTile(
                          icon: Icons.straighten,
                          label: 'Distance',
                          value:
                              '${ride.totalDistanceKm.toStringAsFixed(2)} km',
                        ),
                        _SummaryTile(
                          icon: Icons.bolt,
                          label: 'Avg Power',
                          value: ride.avgPowerW > 0
                              ? '${ride.avgPowerW.round()} W'
                              : '--',
                        ),
                        _SummaryTile(
                          icon: Icons.electric_bolt,
                          label: 'NP',
                          value: np > 0 ? '${np.round()} W' : '--',
                        ),
                        _SummaryTile(
                          icon: Icons.speed,
                          label: 'IF',
                          value: np > 0
                              ? intensityFactor.toStringAsFixed(2)
                              : '--',
                        ),
                        _SummaryTile(
                          icon: Icons.local_fire_department,
                          label: 'TSS',
                          value: np > 0 ? '${tss.round()}' : '--',
                        ),
                        _SummaryTile(
                          icon: Icons.battery_charging_full,
                          label: 'Work',
                          value: '${ride.workKj.toStringAsFixed(0)} kJ',
                        ),
                        _SummaryTile(
                          icon: Icons.favorite,
                          label: 'Avg / Max HR',
                          value: ride.avgHr > 0
                              ? '${ride.avgHr.round()} / ${ride.maxHr.round()}'
                              : '--',
                        ),
                        _SummaryTile(
                          icon: Icons.autorenew,
                          label: 'Avg Cadence',
                          value: ride.avgCadenceRpm > 0
                              ? '${ride.avgCadenceRpm.round()} rpm'
                              : '--',
                        ),
                        _SummaryTile(
                          icon: Icons.landscape,
                          label: 'Elev. Gain',
                          value:
                              '${ride.elevationGain.toStringAsFixed(0)} m',
                        ),
                      ],
                    ),
                  ),

                  // Action buttons
                  Column(
                    children: [
                      // Upload to Strava
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: FilledButton.icon(
                          onPressed: (_busy || _uploaded)
                              ? null
                              : () => _uploadToStrava(ride),
                          icon: _uploaded
                              ? const Icon(Icons.check, size: 20)
                              : const Icon(Icons.upload, size: 20),
                          label: Text(_uploaded
                              ? 'Uploaded to Strava'
                              : 'Upload to Strava'),
                          style: FilledButton.styleFrom(
                            backgroundColor:
                                _uploaded ? Colors.green : Colors.deepOrange,
                            disabledBackgroundColor: Colors.green.shade800,
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12)),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      // Save & Discard row
                      Row(
                        children: [
                          Expanded(
                            child: SizedBox(
                              height: 48,
                              child: OutlinedButton(
                                onPressed:
                                    _busy ? null : () => _discard(context),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.red,
                                  side: const BorderSide(color: Colors.red),
                                  shape: RoundedRectangleBorder(
                                      borderRadius:
                                          BorderRadius.circular(12)),
                                ),
                                child: const Text('Discard'),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            flex: 2,
                            child: SizedBox(
                              height: 48,
                              child: FilledButton.icon(
                                onPressed: _busy
                                    ? null
                                    : () => _saveAndExit(context, ride),
                                icon: const Icon(Icons.save, size: 20),
                                label: const Text('Save & Exit'),
                                style: FilledButton.styleFrom(
                                  backgroundColor: Colors.green,
                                  shape: RoundedRectangleBorder(
                                      borderRadius:
                                          BorderRadius.circular(12)),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                  ),
                ],
              ),
            ),
          ),

          // Loading overlay during Strava upload
          if (_uploading)
            Container(
              color: Colors.black.withValues(alpha: 0.7),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(color: Colors.deepOrange),
                    const SizedBox(height: 20),
                    Text(
                      'Uploading to Strava...',
                      style: GoogleFonts.inter(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ── Actions ──

  Future<void> _saveAndExit(BuildContext context, ActiveRideState s) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final sessionId = await _ensureSaved(s);
      if (sessionId == null) return;
      await _maybeOfferFtpUpdate(s);
      ref.read(activeRideProvider.notifier).clear();
      if (context.mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Saves the session + TCX file once, records completion, and caches the
  /// session id for subsequent operations (idempotent, including under
  /// concurrent callers: the in-flight future is memoized).
  Future<int?> _ensureSaved(ActiveRideState s) {
    return _saveFuture ??=
        _doSave(s).catchError((Object e, StackTrace st) {
      _saveFuture = null; // a failed save may be retried
      return Future<int?>.error(e, st);
    });
  }

  Future<int?> _doSave(ActiveRideState s) async {
    if (_savedSessionId != null) return _savedSessionId;

    final ftp = ref.read(settingsProvider).ftpW;
    final np = s.normalizedPowerW;
    final now = DateTime.now();

    final session = RideSession(
      date: now,
      fileName: s.rideFile?.name ?? 'just_ride',
      type: s.sessionType,
      durationSeconds: s.elapsedSeconds,
      distanceKm: s.totalDistanceKm,
      avgPower: s.avgPowerW > 0 ? s.avgPowerW : null,
      npPower: np > 0 ? np : null,
      tss: np > 0 ? RideMath.tss(s.elapsedSeconds, np, ftp) : null,
      avgHr: s.avgHr > 0 ? s.avgHr : null,
      avgCadence: s.avgCadenceRpm > 0 ? s.avgCadenceRpm : null,
      avgSpeed: s.avgSpeedKmh > 0 ? s.avgSpeedKmh : null,
      elevationGain: s.elevationGain,
    );
    _savedSessionId = await DatabaseService.insertSession(session);

    // Persist the TCX file for future export from history.
    if (_savedSessionId != null && s.telemetry.isNotEmpty) {
      final startTime = now.subtract(Duration(seconds: s.elapsedSeconds));
      final tcx = TcxGenerator.generate(
        startTime: startTime,
        telemetry: s.telemetry,
        totalDistanceM: s.totalDistanceKm * 1000,
        totalTimeSeconds: s.elapsedSeconds,
      );
      await TcxFileManager.save(_savedSessionId!, tcx);
    }

    // Completion tracking: bump the library badge (and route best time
    // when the route was actually completed). Snapshot the item first so
    // Discard can revert the bump.
    if (s.rideFile != null) {
      final type = s.mode == RideMode.erg
          ? LibraryItemType.workout
          : LibraryItemType.route;
      _completionBackup =
          await DatabaseService.getLibraryItemByName(s.rideFile!.name);
      _completionType = type;
      await DatabaseService.recordCompletion(
        fileName: s.rideFile!.name,
        type: type,
        elapsedSeconds: s.elapsedSeconds,
        routeCompleted: s.routeCompleted,
      );
      if (type == LibraryItemType.workout) {
        await ref.read(workoutsProvider.notifier).reloadFromCache();
      } else {
        await ref.read(routesProvider.notifier).reloadFromCache();
      }
    }

    // Refresh the stats screen provider.
    ref.invalidate(statsProvider);

    return _savedSessionId;
  }

  /// FTP auto-detection (§6): best 20-min × 0.95 (or best 60 s × 0.75 for
  /// ramp tests). Only ever offers to raise, never lowers.
  Future<void> _maybeOfferFtpUpdate(ActiveRideState s) async {
    if (_ftpOffered) return;
    _ftpOffered = true;

    final estimated = RideMath.estimateFtp(
      telemetry: s.telemetry,
      displayName: s.displayName,
    );
    final current = ref.read(settingsProvider).ftpW;
    if (estimated == null || estimated <= current) return;
    if (!mounted) return;

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF2C2C2C),
        title: const Text('New FTP detected'),
        content: Text(
            'New FTP detected: $estimated W (was $current W). Update profile?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () {
              ref.read(settingsProvider.notifier).setFtp(estimated);
              Navigator.pop(ctx);
            },
            child: const Text('Update'),
          ),
        ],
      ),
    );
  }

  Future<void> _uploadToStrava(ActiveRideState s) async {
    if (_busy) return;
    // Guard + overlay BEFORE the first await (isLinked is two platform
    // channel reads) so a double-tap cannot start a second flow.
    setState(() {
      _busy = true;
      _uploading = true;
    });

    try {
      final linked = await StravaService.isLinked;
      if (!linked) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Link your Strava account in Settings first.'),
              backgroundColor: Colors.red,
            ),
          );
        }
        return;
      }

      // Save the session first so we can mark it as uploaded.
      final sessionId = await _ensureSaved(s);

      final startTime =
          DateTime.now().subtract(Duration(seconds: s.elapsedSeconds));
      final tcx = TcxGenerator.generate(
        startTime: startTime,
        telemetry: s.telemetry,
        totalDistanceM: s.totalDistanceKm * 1000,
        totalTimeSeconds: s.elapsedSeconds,
      );

      await StravaService.uploadTcx(
        tcxContent: tcx,
        activityName: 'FTP4 ${s.displayName}',
      );

      if (sessionId != null) {
        await DatabaseService.markUploadedToStrava(sessionId);
        if (!mounted) return;
        ref.invalidate(statsProvider);
      }
      if (!mounted) return;

      setState(() => _uploaded = true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Successfully uploaded to Strava!'),
          backgroundColor: Colors.green.shade700,
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Strava upload failed: $e'),
            backgroundColor: Colors.red.shade700,
            duration: const Duration(seconds: 5),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _uploading = false;
        });
      }
    }
  }

  Future<void> _discard(BuildContext context) async {
    if (_busy) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF2C2C2C),
        title: const Text('Discard Ride?'),
        content:
            const Text('This will permanently delete this session\'s data.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    setState(() => _busy = true);
    try {
      // Upload-to-Strava may already have saved the session; the dialog
      // promises permanent deletion, so actually delete it (and revert the
      // completion badge / route best-time bump).
      if (_savedSessionId != null) {
        await DatabaseService.deleteSession(_savedSessionId!);
        await TcxFileManager.delete(_savedSessionId!);

        final backup = _completionBackup;
        if (backup != null) {
          await DatabaseService.restoreCompletion(
            fileName: backup.name,
            completionCount: backup.completionCount,
            bestTimeSeconds: backup.bestTimeSeconds,
          );
          if (_completionType == LibraryItemType.workout) {
            await ref.read(workoutsProvider.notifier).reloadFromCache();
          } else if (_completionType == LibraryItemType.route) {
            await ref.read(routesProvider.notifier).reloadFromCache();
          }
        }

        _savedSessionId = null;
        _saveFuture = null;
        ref.invalidate(statsProvider);
      }
    } catch (_) {
      // Best-effort cleanup; still exit the post-ride screen.
    }

    ref.read(activeRideProvider.notifier).clear();
    if (context.mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  // ── Formatters ──

  String _fmtDuration(int totalSeconds) {
    final h = totalSeconds ~/ 3600;
    final m = (totalSeconds % 3600) ~/ 60;
    final s = totalSeconds % 60;
    if (h > 0) return '${h}h ${m}m ${s}s';
    return '${m}m ${s.toString().padLeft(2, '0')}s';
  }
}

// ── Summary tile ──

class _SummaryTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _SummaryTile({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E1E),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: Colors.white38),
              const SizedBox(width: 6),
              Text(label,
                  style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: Colors.white38)),
            ],
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: GoogleFonts.inter(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
