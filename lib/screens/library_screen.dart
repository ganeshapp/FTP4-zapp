import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../models/library_item.dart';
import '../models/ride_file.dart';
import '../providers/library_provider.dart';
import '../providers/navigation_provider.dart';
import '../providers/ride_provider.dart';
import '../providers/settings_provider.dart';
import '../services/workout_parser.dart';
import '../theme/zones.dart';
import 'live_ride_screen.dart';

class LibraryScreen extends StatelessWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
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

        return RefreshIndicator(
          onRefresh: () => ref.read(itemsProvider.notifier).refreshFromCloud(),
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final item = items[index];
              return _RichCard(
                item: item,
                onStart: item.isDownloaded
                    ? () => item.type == LibraryItemType.workout
                        ? _showWorkoutSheet(context, ref, item)
                        : _showRouteSheet(context, ref, item)
                    : null,
              );
            },
          ),
        );
      },
    );
  }
}

// ── Launch flows ──

String _libDisplayName(LibraryItem item) {
  if (item.metadataJson != null) {
    try {
      final meta = jsonDecode(item.metadataJson!) as Map<String, dynamic>;
      if (meta['name'] != null) return meta['name'].toString();
    } catch (_) {}
  }
  return item.name
      .replaceAll(RegExp(r'\.(json|gpx)$'), '')
      .replaceAll('_', ' ');
}

Map<String, dynamic>? _libMeta(LibraryItem item) {
  if (item.metadataJson == null) return null;
  try {
    return jsonDecode(item.metadataJson!) as Map<String, dynamic>;
  } catch (_) {
    return null;
  }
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
    await ref.read(activeRideProvider.notifier).startRide(
          mode: mode,
          rideFile: file,
          routeFile: routeFile,
        );
    if (context.mounted) {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const LiveRideScreen()),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to load file: $e')),
      );
    }
  }
}

/// Workout tap → bottom sheet: Start Workout + optional route attachment
/// for the virtual Strava map.
Future<void> _showWorkoutSheet(
    BuildContext context, WidgetRef ref, LibraryItem item) async {
  final meta = _libMeta(item);
  final routes = (ref.read(routesProvider).valueOrNull ?? [])
      .where((r) => r.isDownloaded)
      .toList();
  LibraryItem? selectedRoute;

  final description = meta?['description'] as String?;
  final dur = (meta?['totalDurationSeconds'] as num?)?.toInt() ?? 0;
  final intensity = (meta?['intensityFactor'] as num?)?.toDouble();
  final tss = (meta?['tssEstimate'] as num?)?.toDouble();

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
                _libDisplayName(item),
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
                  if (intensity != null)
                    _InfoChip(
                        icon: Icons.speed,
                        text: 'IF ${intensity.toStringAsFixed(2)}'),
                  if (tss != null)
                    _InfoChip(icon: Icons.bolt, text: 'TSS ${tss.round()}'),
                ],
              ),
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
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 180),
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        _RouteChoiceTile(
                          label: 'No route',
                          selected: selectedRoute == null,
                          onTap: () =>
                              setSheetState(() => selectedRoute = null),
                        ),
                        for (final r in routes)
                          _RouteChoiceTile(
                            label: _libDisplayName(r),
                            selected: selectedRoute == r,
                            onTap: () =>
                                setSheetState(() => selectedRoute = r),
                          ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _launchRide(context, ref, item,
                        mode: RideMode.erg, routeItem: selectedRoute);
                  },
                  icon: const Icon(Icons.play_arrow, size: 24),
                  label: const Text('Start Workout'),
                  style: FilledButton.styleFrom(
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                    textStyle: GoogleFonts.inter(
                        fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                ),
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
  final meta = _libMeta(item);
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
              _libDisplayName(item),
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
                    ref.read(navigationIndexProvider.notifier).state = 3;
                  },
                  child: const Text('Change in Settings'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: FilledButton.icon(
                onPressed: () {
                  Navigator.pop(ctx);
                  _launchRide(context, ref, item, mode: RideMode.sim);
                },
                icon: const Icon(Icons.play_arrow, size: 24),
                label: const Text('Start Free Ride'),
                style: FilledButton.styleFrom(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                  textStyle: GoogleFonts.inter(
                      fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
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
  final VoidCallback? onStart;

  const _RichCard({required this.item, this.onStart});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isRoute = item.type == LibraryItemType.route;
    final meta = _libMeta(item);
    final preview = _decodePreview();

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
                          ? _MiniRoutePainter(points: preview)
                          : _MiniBarPainter(bars: preview),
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
                          _libDisplayName(item),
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

  List<dynamic>? _decodePreview() {
    if (item.previewPoints == null) return null;
    try {
      return jsonDecode(item.previewPoints!) as List<dynamic>;
    } catch (_) {
      return null;
    }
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
        final intensity = (meta['intensityFactor'] as num?)?.toDouble();
        if (intensity != null) {
          chips.add(_InfoChip(text: 'IF ${intensity.toStringAsFixed(2)}'));
        }
        final tss = (meta['tssEstimate'] as num?)?.toDouble();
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

        // Play icon
        if (item.isDownloaded)
          Icon(Icons.play_circle_filled,
              color: theme.colorScheme.primary, size: 28),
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

// ── Route choice tile (workout sheet) ──

class _RouteChoiceTile extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _RouteChoiceTile({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              size: 18,
              color: selected ? const Color(0xFF22D3EE) : Colors.white30,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: selected ? Colors.white : Colors.white70,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Mini bar chart painter (zone-colored, from cached preview_points) ──

class _MiniBarPainter extends CustomPainter {
  /// Cached preview bars: `[{d, p, t}]` — duration, avg %FTP, type.
  final List<dynamic> bars;
  _MiniBarPainter({required this.bars});

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty) return;

    int totalDur = 0;
    double maxP = 0;
    for (final b in bars) {
      final d = ((b as Map)['d'] as num?)?.toInt() ?? 0;
      final p = (b['p'] as num?)?.toDouble() ?? 0;
      totalDur += d;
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
      final d = ((b as Map)['d'] as num?)?.toInt() ?? 0;
      final p = (b['p'] as num?)?.toDouble() ?? 0;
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
  bool shouldRepaint(covariant _MiniBarPainter old) => false;
}

// ── Mini route map painter (from cached preview_points) ──

class _MiniRoutePainter extends CustomPainter {
  /// Cached preview points: `[[lat, lon]]`, downsampled to ≤80.
  final List<dynamic> points;
  _MiniRoutePainter({required this.points});

  static const _cyan = Color(0xFF22D3EE);

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;

    const pad = 10.0;
    final drawW = size.width - pad * 2;
    final drawH = size.height - pad * 2;

    double minLat = (points.first as List)[0].toDouble();
    double maxLat = minLat;
    double minLon = (points.first as List)[1].toDouble();
    double maxLon = minLon;

    for (final p in points) {
      final lat = (p as List)[0].toDouble();
      final lon = p[1].toDouble();
      if (lat < minLat) minLat = lat;
      if (lat > maxLat) maxLat = lat;
      if (lon < minLon) minLon = lon;
      if (lon > maxLon) maxLon = lon;
    }

    final latRange = (maxLat - minLat).clamp(1e-6, double.infinity);
    final lonRange = (maxLon - minLon).clamp(1e-6, double.infinity);
    final scale = min(drawW / lonRange, drawH / latRange);
    final offsetX = pad + (drawW - lonRange * scale) / 2;
    final offsetY = pad + (drawH - latRange * scale) / 2;

    final path = Path();
    for (var i = 0; i < points.length; i++) {
      final lat = (points[i] as List)[0].toDouble();
      final lon = (points[i] as List)[1].toDouble();
      final x = offsetX + (lon - minLon) * scale;
      final y = offsetY + (maxLat - lat) * scale;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = _cyan.withValues(alpha: 0.2)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );

    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = _cyan.withValues(alpha: 0.6),
    );
  }

  @override
  bool shouldRepaint(covariant _MiniRoutePainter old) => false;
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
