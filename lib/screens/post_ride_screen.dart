import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../models/ghost_trace.dart';
import '../models/library_item.dart';
import '../models/ride_session.dart';
import '../providers/library_provider.dart';
import '../providers/ride_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/stats_provider.dart';
import '../services/database_service.dart';
import '../services/fit_generator.dart';
import '../services/tcx_file_manager.dart';
import '../services/tcx_generator.dart';
import '../widgets/metric_info.dart';

class PostRideScreen extends ConsumerStatefulWidget {
  const PostRideScreen({super.key});

  @override
  ConsumerState<PostRideScreen> createState() => _PostRideScreenState();
}

class _PostRideScreenState extends ConsumerState<PostRideScreen> {
  bool _fitExported = false;
  bool _tcxExported = false;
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
                          infoKey: MetricInfo.avgPower,
                        ),
                        _SummaryTile(
                          icon: Icons.electric_bolt,
                          label: 'NP',
                          value: np > 0 ? '${np.round()} W' : '--',
                          infoKey: MetricInfo.normalizedPower,
                        ),
                        _SummaryTile(
                          icon: Icons.speed,
                          label: 'IF',
                          value: np > 0
                              ? intensityFactor.toStringAsFixed(2)
                              : '--',
                          infoKey: MetricInfo.intensityFactor,
                        ),
                        _SummaryTile(
                          icon: Icons.local_fire_department,
                          label: 'TSS',
                          value: np > 0 ? '${tss.round()}' : '--',
                          infoKey: MetricInfo.trainingStressScore,
                        ),
                        _SummaryTile(
                          icon: Icons.battery_charging_full,
                          label: 'Work',
                          value: '${ride.workKj.toStringAsFixed(0)} kJ',
                          infoKey: MetricInfo.work,
                        ),
                        _SummaryTile(
                          icon: Icons.favorite,
                          label: 'Avg / Max HR',
                          value: ride.avgHr > 0
                              ? '${ride.avgHr.round()} / ${ride.maxHr.round()}'
                              : '--',
                          infoKey: MetricInfo.heartRate,
                        ),
                        _SummaryTile(
                          icon: Icons.autorenew,
                          label: 'Avg Cadence',
                          value: ride.avgCadenceRpm > 0
                              ? '${ride.avgCadenceRpm.round()} rpm'
                              : '--',
                          infoKey: MetricInfo.cadence,
                        ),
                        _SummaryTile(
                          icon: Icons.landscape,
                          label: 'Elev. Gain',
                          value:
                              '${ride.elevationGain.toStringAsFixed(0)} m',
                          infoKey: MetricInfo.elevationGain,
                        ),
                      ],
                    ),
                  ),

                  // Action buttons
                  Column(
                    children: [
                      // FIT export row (primary): the format Strava's manual
                      // upload tags as a Virtual Ride.
                      Row(
                        children: [
                          if (TcxFileManager.supportsDownloads) ...[
                            Expanded(
                              child: SizedBox(
                                height: 48,
                                child: FilledButton.icon(
                                  onPressed:
                                      _busy ? null : () => _saveFit(ride),
                                  icon: Icon(
                                      _fitExported
                                          ? Icons.check
                                          : Icons.download,
                                      size: 20),
                                  // Long label, narrow phone: shrink rather
                                  // than overflow.
                                  label: const FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text('Save FIT to Downloads'),
                                  ),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: const Color(0xFF22D3EE),
                                    foregroundColor: Colors.black,
                                    shape: RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadius.circular(12)),
                                  ),
                                ),
                              ),
                            ),
                            if (TcxFileManager.supportsShare) ...[
                              const SizedBox(width: 12),
                              SizedBox(
                                height: 48,
                                child: OutlinedButton.icon(
                                  onPressed:
                                      _busy ? null : () => _shareFit(ride),
                                  icon: const Icon(Icons.ios_share, size: 20),
                                  label: const Text('Share FIT'),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.white70,
                                    side:
                                        const BorderSide(color: Colors.white24),
                                    shape: RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadius.circular(12)),
                                  ),
                                ),
                              ),
                            ],
                          ] else
                            Expanded(
                              child: SizedBox(
                                height: 48,
                                child: FilledButton.icon(
                                  onPressed:
                                      _busy ? null : () => _shareFit(ride),
                                  icon: const Icon(Icons.ios_share, size: 20),
                                  label: const Text('Share FIT File'),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: const Color(0xFF22D3EE),
                                    foregroundColor: Colors.black,
                                    shape: RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadius.circular(12)),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      // TCX export row (fallback): the proven path, always
                      // one tap away in case a FIT upload is ever rejected.
                      Row(
                        children: [
                          if (TcxFileManager.supportsDownloads) ...[
                            Expanded(
                              child: SizedBox(
                                height: 48,
                                child: OutlinedButton.icon(
                                  onPressed:
                                      _busy ? null : () => _saveTcx(ride),
                                  icon: Icon(
                                      _tcxExported
                                          ? Icons.check
                                          : Icons.download,
                                      size: 20),
                                  label: const FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text('Save TCX to Downloads'),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.white70,
                                    side:
                                        const BorderSide(color: Colors.white24),
                                    shape: RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadius.circular(12)),
                                  ),
                                ),
                              ),
                            ),
                            if (TcxFileManager.supportsShare) ...[
                              const SizedBox(width: 12),
                              SizedBox(
                                height: 48,
                                child: OutlinedButton.icon(
                                  onPressed:
                                      _busy ? null : () => _shareTcx(ride),
                                  icon: const Icon(Icons.ios_share, size: 20),
                                  label: const Text('Share TCX'),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.white70,
                                    side:
                                        const BorderSide(color: Colors.white24),
                                    shape: RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadius.circular(12)),
                                  ),
                                ),
                              ),
                            ],
                          ] else
                            Expanded(
                              child: SizedBox(
                                height: 48,
                                child: OutlinedButton.icon(
                                  onPressed:
                                      _busy ? null : () => _shareTcx(ride),
                                  icon: const Icon(Icons.ios_share, size: 20),
                                  label: const Text('Share TCX File'),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.white70,
                                    side:
                                        const BorderSide(color: Colors.white24),
                                    shape: RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadius.circular(12)),
                                  ),
                                ),
                              ),
                            ),
                        ],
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

  /// Saves the session + TCX/FIT files once, records completion, and caches the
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
      // §2: history shows the route/workout name, not the file name.
      displayName: s.displayName,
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

    // Persist the TCX + FIT files for future export from history.
    if (_savedSessionId != null && s.telemetry.isNotEmpty) {
      final startTime = now.subtract(Duration(seconds: s.elapsedSeconds));
      final tcx = TcxGenerator.generate(
        startTime: startTime,
        telemetry: s.telemetry,
        totalDistanceM: s.totalDistanceKm * 1000,
        totalTimeSeconds: s.elapsedSeconds,
      );
      await TcxFileManager.save(_savedSessionId!, tcx);

      // FIT is best-effort: an encoder failure must never cost the rider the
      // session or its TCX — the FIT actions simply don't appear.
      try {
        final fit = FitGenerator.generate(
          startTime: startTime,
          telemetry: s.telemetry,
          totalDistanceM: s.totalDistanceKm * 1000,
          totalTimeSeconds: s.elapsedSeconds,
          elevationGainM: s.elevationGain,
        );
        await TcxFileManager.saveFit(_savedSessionId!, fit);
      } catch (_) {
        // The session and its TCX are already safe on disk.
      }
    }

    // Completion tracking (§4): only a genuinely finished ride earns the
    // badge — a route covered to ≥ 99%, a workout run to ≥ 99% of its
    // planned duration. Quitting early still saves to history. Snapshot the
    // item first so Discard can revert the bump.
    if (s.rideFile != null && s.earnsCompletion) {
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
        prTrace: _buildPrTrace(s),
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

  /// The ghost future rides race against (§9): cumulative metres, one sample
  /// per second, from a route that was actually finished. The database keeps
  /// it only if this ride turns out to be the new best.
  String? _buildPrTrace(ActiveRideState s) {
    if (!s.routeCompleted) return null;
    final metres = <double>[
      0,
      ...s.telemetry.map((t) => t.cumulativeDistanceKm * 1000),
    ];
    return GhostTrace.fromDistances(metres)?.toJson();
  }

  /// FTP auto-detection (§6): best 20-min × 0.95 (or best 60 s × 0.75 for
  /// ramp tests). Only ever offers to raise, never lowers.
  Future<void> _maybeOfferFtpUpdate(ActiveRideState s) async {
    if (_ftpOffered) return;
    _ftpOffered = true;

    final estimate = RideMath.estimateFtp(
      telemetry: s.telemetry,
      displayName: s.displayName,
    );
    final current = ref.read(settingsProvider).ftpW;
    if (estimate == null || estimate.ftpW <= current) return;
    if (!mounted) return;

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF2C2C2C),
        title: const Text('New FTP detected'),
        // Show the basis, not just a number: riders trust a figure they can
        // check (§6).
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${estimate.basis} → FTP ${estimate.ftpW} W '
              '(was $current W).',
              style: GoogleFonts.inter(fontSize: 15, color: Colors.white),
            ),
            const SizedBox(height: 10),
            Text(
              estimate.explanation,
              style: GoogleFonts.inter(
                  fontSize: 12, color: Colors.white54, height: 1.4),
            ),
            const SizedBox(height: 10),
            Text(
              'Update your profile?',
              style: GoogleFonts.inter(fontSize: 14, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () {
              ref.read(settingsProvider.notifier).setFtp(estimate.ftpW);
              Navigator.pop(ctx);
            },
            child: const Text('Update'),
          ),
        ],
      ),
    );
  }

  /// Export name shared by Save and Share: `FTP4_<ride>_<yyyy-MM-dd>`.
  String _exportName(ActiveRideState s) {
    final now = DateTime.now();
    final date = '${now.year}-${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
    return 'FTP4_${s.displayName}_$date';
  }

  /// A ride with no telemetry (stopped during the countdown, trainer never
  /// connected) has no TCX to export.
  Future<bool> _hasTcx(int sessionId) async {
    if (await TcxFileManager.hasTcx(sessionId)) return true;
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('This ride recorded no data to export.'),
          backgroundColor: Colors.orange,
        ),
      );
    }
    return false;
  }

  /// FIT generation is best-effort at save time; a ride whose FIT failed
  /// still has its TCX, so point the rider there.
  Future<bool> _hasFit(int sessionId) async {
    if (await TcxFileManager.hasFit(sessionId)) return true;
    if (mounted) {
      final tcxExists = await TcxFileManager.hasTcx(sessionId);
      if (!mounted) return false;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tcxExists
              ? 'FIT export is not available for this ride — use the TCX buttons instead.'
              : 'This ride recorded no data to export.'),
          backgroundColor: Colors.orange,
        ),
      );
    }
    return false;
  }

  /// Save the ride (so the FIT exists on disk) and copy it into the
  /// Downloads folder.
  Future<void> _saveFit(ActiveRideState s) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final sessionId = await _ensureSaved(s);
      if (sessionId == null) return;
      if (!await _hasFit(sessionId)) return;

      final path =
          await TcxFileManager.exportFitToDownloads(sessionId, _exportName(s));
      if (!mounted) return;
      setState(() => _fitExported = true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Saved to $path'),
          backgroundColor: Colors.green.shade700,
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Save failed: $e'),
            backgroundColor: Colors.red.shade700,
            duration: const Duration(seconds: 5),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareFit(ActiveRideState s) async {
    if (_busy) return;
    final origin = _shareOrigin();
    setState(() => _busy = true);
    try {
      final sessionId = await _ensureSaved(s);
      if (sessionId == null) return;
      if (!await _hasFit(sessionId)) return;
      await TcxFileManager.shareFit(sessionId, _exportName(s),
          sharePositionOrigin: origin);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Share failed: $e'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Save the ride (so the TCX exists on disk) and copy it into the
  /// Downloads folder.
  Future<void> _saveTcx(ActiveRideState s) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final sessionId = await _ensureSaved(s);
      if (sessionId == null) return;
      if (!await _hasTcx(sessionId)) return;

      final path =
          await TcxFileManager.exportTcxToDownloads(sessionId, _exportName(s));
      if (!mounted) return;
      setState(() => _tcxExported = true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Saved to $path'),
          backgroundColor: Colors.green.shade700,
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Save failed: $e'),
            backgroundColor: Colors.red.shade700,
            duration: const Duration(seconds: 5),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareTcx(ActiveRideState s) async {
    if (_busy) return;
    final origin = _shareOrigin();
    setState(() => _busy = true);
    try {
      final sessionId = await _ensureSaved(s);
      if (sessionId == null) return;
      if (!await _hasTcx(sessionId)) return;
      await TcxFileManager.shareTcx(sessionId, _exportName(s),
          sharePositionOrigin: origin);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Share failed: $e'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// iPad anchors the share popover to a rectangle; everywhere else this is
  /// ignored.
  Rect? _shareOrigin() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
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
      // Save/Share may already have saved the session; the dialog promises
      // permanent deletion, so actually delete it (and revert the completion
      // badge / route best-time bump).
      if (_savedSessionId != null) {
        await DatabaseService.deleteSession(_savedSessionId!);
        await TcxFileManager.delete(_savedSessionId!);

        final backup = _completionBackup;
        if (backup != null) {
          await DatabaseService.restoreCompletion(
            fileName: backup.name,
            completionCount: backup.completionCount,
            bestTimeSeconds: backup.bestTimeSeconds,
            prTrace: backup.prTrace,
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

  /// Glossary key: when set, the tile shows a `(?)` and tapping anywhere on
  /// it explains the metric in plain words.
  final String? infoKey;

  const _SummaryTile({
    required this.icon,
    required this.label,
    required this.value,
    this.infoKey,
  });

  @override
  Widget build(BuildContext context) {
    final hasInfo = MetricInfo.has(infoKey);

    return GestureDetector(
      onTap: hasInfo ? () => showMetricInfo(context, infoKey) : null,
      child: Container(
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
                Flexible(
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: Colors.white38)),
                ),
                if (hasInfo) ...[
                  const SizedBox(width: 4),
                  const MetricInfoCue(),
                ],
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
      ),
    );
  }
}
