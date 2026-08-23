import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../models/ride_session.dart';
import '../providers/stats_provider.dart';
import '../services/database_service.dart';
import '../services/tcx_file_manager.dart';

class StatsScreen extends ConsumerWidget {
  const StatsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final sessionsAsync = ref.watch(statsProvider);
    final weeklySessions = ref.watch(weeklySessionsProvider);
    final monthlySessions = ref.watch(monthlySessionsProvider);
    final yearlySessions = ref.watch(yearlySessionsProvider);
    final lifetimeSessions = ref.watch(lifetimeSessionsProvider);

    return sessionsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Error: $e')),
      data: (sessions) {
        return RefreshIndicator(
          onRefresh: () => ref.read(statsProvider.notifier).refresh(),
          child: sessions.isEmpty
              ? _EmptyState(theme: theme)
              : _buildContent(context, theme, sessions, weeklySessions,
                  monthlySessions, yearlySessions, lifetimeSessions),
        );
      },
    );
  }

  Widget _buildContent(
    BuildContext context,
    ThemeData theme,
    List<RideSession> sessions,
    List<RideSession> weekly,
    List<RideSession> monthly,
    List<RideSession> yearly,
    List<RideSession> lifetime,
  ) {
    return CustomScrollView(
      slivers: [
        // Volume cards — 2×2 grid
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
            child: Column(
              children: [
                Row(
                  children: [
                    _VolumeCard(
                      label: 'This Week',
                      sessions: weekly,
                      icon: Icons.calendar_today,
                    ),
                    const SizedBox(width: 12),
                    _VolumeCard(
                      label: 'This Month',
                      sessions: monthly,
                      icon: Icons.date_range,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    _VolumeCard(
                      label: 'This Year',
                      sessions: yearly,
                      icon: Icons.event_note,
                    ),
                    const SizedBox(width: 12),
                    _VolumeCard(
                      label: 'Lifetime',
                      sessions: lifetime,
                      icon: Icons.all_inclusive,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),

        // Section title
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
            child: Text('Ride History', style: theme.textTheme.titleLarge),
          ),
        ),

        // History list
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverList.separated(
            itemCount: sessions.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              return _HistoryCard(session: sessions[index]);
            },
          ),
        ),

        const SliverToBoxAdapter(child: SizedBox(height: 20)),
      ],
    );
  }
}

// ── Empty state ──

class _EmptyState extends StatelessWidget {
  final ThemeData theme;
  const _EmptyState({required this.theme});

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        const SizedBox(height: 120),
        Icon(Icons.bar_chart,
            size: 64, color: theme.colorScheme.primary.withValues(alpha: 0.3)),
        const SizedBox(height: 16),
        Text('No rides yet',
            style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
        const SizedBox(height: 8),
        Text('Complete a ride to see your stats here.',
            style: theme.textTheme.bodyMedium, textAlign: TextAlign.center),
      ],
    );
  }
}

// ── Volume card (distance + time + TSS) ──

class _VolumeCard extends StatelessWidget {
  final String label;
  final List<RideSession> sessions;
  final IconData icon;

  const _VolumeCard({
    required this.label,
    required this.sessions,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final distance = totalDistanceKm(sessions);
    final duration = totalDurationSeconds(sessions);
    final tss = totalTss(sessions);

    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: theme.cardColor,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: theme.colorScheme.primary, size: 16),
                const SizedBox(width: 6),
                Text(label,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(fontSize: 12, color: Colors.white54)),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              '${distance.toStringAsFixed(1)} km',
              style: theme.textTheme.headlineMedium,
            ),
            const SizedBox(height: 2),
            Text(
              '${_fmtDuration(duration)} · ${tss.round()} TSS',
              style: theme.textTheme.bodyMedium
                  ?.copyWith(fontSize: 13, color: Colors.white38),
            ),
          ],
        ),
      ),
    );
  }

  String _fmtDuration(int totalSeconds) {
    final h = totalSeconds ~/ 3600;
    final m = (totalSeconds % 3600) ~/ 60;
    if (h > 0) return '${h}h ${m}m';
    return '${m}m';
  }
}

// ── History card ──

class _HistoryCard extends ConsumerStatefulWidget {
  final RideSession session;
  const _HistoryCard({required this.session});

  @override
  ConsumerState<_HistoryCard> createState() => _HistoryCardState();
}

class _HistoryCardState extends ConsumerState<_HistoryCard> {
  RideSession get session => widget.session;

  /// Which export files this session actually has on disk. Legacy sessions
  /// saved before FIT export have only a TCX; so does a session whose FIT
  /// generation failed. Each action is offered only when its file exists.
  bool _fitAvailable = false;
  bool _tcxAvailable = false;

  @override
  void initState() {
    super.initState();
    _loadExportAvailability();
  }

  @override
  void didUpdateWidget(covariant _HistoryCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The list rebuilds without keys after a delete/refresh, so this element
    // may be handed a different session: re-check which files it has.
    if (oldWidget.session.id != session.id) _loadExportAvailability();
  }

  Future<void> _loadExportAvailability() async {
    final id = session.id;
    if (id == null) return;
    final hasFit = await TcxFileManager.hasFit(id);
    final hasTcx = await TcxFileManager.hasTcx(id);
    if (!mounted || id != session.id) return;
    setState(() {
      _fitAvailable = hasFit;
      _tcxAvailable = hasTcx;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final typeIcon = switch (session.type) {
      'route' => Icons.terrain,
      'free' => Icons.pedal_bike,
      _ => Icons.fitness_center,
    };

    return GestureDetector(
      onLongPress: () => _showActionsMenu(context),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: theme.cardColor,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            // Type icon
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                typeIcon,
                color: theme.colorScheme.primary,
                size: 20,
              ),
            ),
            const SizedBox(width: 14),

            // Details
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    session.title,
                    style: theme.textTheme.titleLarge?.copyWith(fontSize: 15),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _fmtDate(session.date),
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(fontSize: 12, color: Colors.white38),
                  ),
                ],
              ),
            ),

            // Metrics column: avg power + TSS
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  session.avgPower != null
                      ? '${session.avgPower!.round()} W'
                      : '--',
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  session.tss != null
                      ? 'TSS ${session.tss!.round()} · ${session.distanceKm.toStringAsFixed(1)} km'
                      : '${session.distanceKm.toStringAsFixed(1)} km',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w400,
                    color: Colors.white54,
                  ),
                ),
              ],
            ),

            // 3-dot menu
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert, size: 18, color: Colors.white30),
              color: const Color(0xFF2C2C2C),
              onSelected: (v) {
                if (v == 'save_fit') _saveFit(context);
                if (v == 'share_fit') _shareFit(context);
                if (v == 'save_tcx') _saveTcx(context);
                if (v == 'share_tcx') _shareTcx(context);
                if (v == 'delete') _deleteRide(context);
              },
              itemBuilder: (_) => [
                if (_fitAvailable && TcxFileManager.supportsDownloads)
                  const PopupMenuItem(
                    value: 'save_fit',
                    child: Row(
                      children: [
                        Icon(Icons.download, size: 18, color: Colors.white70),
                        SizedBox(width: 8),
                        Text('Save FIT to Downloads'),
                      ],
                    ),
                  ),
                if (_fitAvailable && TcxFileManager.supportsShare)
                  const PopupMenuItem(
                    value: 'share_fit',
                    child: Row(
                      children: [
                        Icon(Icons.ios_share, size: 18, color: Colors.white70),
                        SizedBox(width: 8),
                        Text('Share FIT'),
                      ],
                    ),
                  ),
                if (_tcxAvailable && TcxFileManager.supportsDownloads)
                  const PopupMenuItem(
                    value: 'save_tcx',
                    child: Row(
                      children: [
                        Icon(Icons.download, size: 18, color: Colors.white70),
                        SizedBox(width: 8),
                        Text('Save TCX to Downloads'),
                      ],
                    ),
                  ),
                if (_tcxAvailable && TcxFileManager.supportsShare)
                  const PopupMenuItem(
                    value: 'share_tcx',
                    child: Row(
                      children: [
                        Icon(Icons.ios_share, size: 18, color: Colors.white70),
                        SizedBox(width: 8),
                        Text('Share TCX'),
                      ],
                    ),
                  ),
                const PopupMenuItem(
                  value: 'delete',
                  child: Row(
                    children: [
                      Icon(Icons.delete_outline, size: 18, color: Colors.red),
                      SizedBox(width: 8),
                      Text('Delete Ride', style: TextStyle(color: Colors.red)),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _showActionsMenu(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF2C2C2C),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            if (_fitAvailable && TcxFileManager.supportsDownloads)
              ListTile(
                leading: const Icon(Icons.download, color: Colors.white70),
                title: const Text('Save FIT to Downloads'),
                subtitle: const Text('FIT file in your Downloads folder'),
                onTap: () {
                  Navigator.pop(ctx);
                  _saveFit(context);
                },
              ),
            if (_fitAvailable && TcxFileManager.supportsShare)
              ListTile(
                leading: const Icon(Icons.ios_share, color: Colors.white70),
                title: const Text('Share FIT'),
                subtitle: Text(TcxFileManager.supportsDownloads
                    ? 'Send the FIT to another app'
                    : 'iOS has no Downloads folder — share to keep the file'),
                onTap: () {
                  Navigator.pop(ctx);
                  _shareFit(context);
                },
              ),
            if (_tcxAvailable && TcxFileManager.supportsDownloads)
              ListTile(
                leading: const Icon(Icons.download, color: Colors.white70),
                title: const Text('Save TCX to Downloads'),
                subtitle: const Text('TCX file in your Downloads folder'),
                onTap: () {
                  Navigator.pop(ctx);
                  _saveTcx(context);
                },
              ),
            if (_tcxAvailable && TcxFileManager.supportsShare)
              ListTile(
                leading: const Icon(Icons.ios_share, color: Colors.white70),
                title: const Text('Share TCX'),
                subtitle: Text(TcxFileManager.supportsDownloads
                    ? 'Send the TCX to another app'
                    : 'iOS has no Downloads folder — share to keep the file'),
                onTap: () {
                  Navigator.pop(ctx);
                  _shareTcx(context);
                },
              ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title:
                  const Text('Delete Ride', style: TextStyle(color: Colors.red)),
              subtitle: const Text('Remove from history'),
              onTap: () {
                Navigator.pop(ctx);
                _deleteRide(context);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteRide(BuildContext context) async {
    if (session.id == null) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF2C2C2C),
        title: const Text('Delete Ride?'),
        content: const Text(
            'This will permanently remove this ride from your history.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      await DatabaseService.deleteSession(session.id!);
      await TcxFileManager.delete(session.id!);
      ref.invalidate(statsProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Ride deleted.'),
            backgroundColor: Colors.green.shade700,
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Delete failed: $e'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    }
  }

  /// Export name: `FTP4_<ride name>_<yyyy-MM-dd>`.
  String get _exportName {
    final d = session.date;
    final datePart = '${d.year}-${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
    return 'FTP4_${session.title}_$datePart';
  }

  /// True when this session still has its TCX on disk (older rides saved
  /// before TCX persistence, or a failed write, have none).
  Future<bool> _hasTcx(BuildContext context) async {
    if (session.id == null) return false;
    final exists = await TcxFileManager.hasTcx(session.id!);
    if (!exists && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('TCX file not available for this session.'),
          backgroundColor: Colors.orange,
        ),
      );
    }
    return exists;
  }

  /// True when this session still has its FIT on disk (legacy sessions and
  /// failed FIT generations have none).
  Future<bool> _hasFit(BuildContext context) async {
    if (session.id == null) return false;
    final exists = await TcxFileManager.hasFit(session.id!);
    if (!exists && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('FIT file not available for this session.'),
          backgroundColor: Colors.orange,
        ),
      );
    }
    return exists;
  }

  Future<void> _saveFit(BuildContext context) async {
    try {
      if (!await _hasFit(context)) return;
      final path =
          await TcxFileManager.exportFitToDownloads(session.id!, _exportName);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Saved to $path'),
            backgroundColor: Colors.green.shade700,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Save failed: $e'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    }
  }

  Future<void> _shareFit(BuildContext context) async {
    // iPad anchors the share popover to a rectangle.
    final box = context.findRenderObject() as RenderBox?;
    final origin = (box != null && box.hasSize)
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    try {
      if (!await _hasFit(context)) return;
      await TcxFileManager.shareFit(session.id!, _exportName,
          sharePositionOrigin: origin);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Share failed: $e'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    }
  }

  Future<void> _saveTcx(BuildContext context) async {
    try {
      if (!await _hasTcx(context)) return;
      final path =
          await TcxFileManager.exportTcxToDownloads(session.id!, _exportName);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Saved to $path'),
            backgroundColor: Colors.green.shade700,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Save failed: $e'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    }
  }

  Future<void> _shareTcx(BuildContext context) async {
    // iPad anchors the share popover to a rectangle.
    final box = context.findRenderObject() as RenderBox?;
    final origin = (box != null && box.hasSize)
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    try {
      if (!await _hasTcx(context)) return;
      await TcxFileManager.shareTcx(session.id!, _exportName,
          sharePositionOrigin: origin);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Share failed: $e'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    }
  }

  String _fmtDate(DateTime dt) {
    const months = [
      '', 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${dt.day} ${months[dt.month]} ${dt.year}, '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }
}
