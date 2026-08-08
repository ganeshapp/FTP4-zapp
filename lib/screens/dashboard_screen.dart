import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../providers/ble_provider.dart';
import '../providers/navigation_provider.dart';
import '../providers/ride_provider.dart';
import '../providers/settings_provider.dart';
import 'live_ride_screen.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  /// Guards JUST RIDE: startRide awaits a real BLE subscribe round-trip, so
  /// an unguarded double-tap would start two rides and push two screens.
  bool _starting = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final devices = ref.watch(connectedDevicesProvider);
    final settings = ref.watch(settingsProvider);

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 12),
          _DeviceStatusCard(
            icon: Icons.pedal_bike,
            title: 'Smart Trainer',
            subtitle: _deviceSubtitle(
              connected: devices.isTrainerConnected,
              connecting: devices.isConnectingTrainer,
              reconnecting: devices.isReconnectingTrainer,
              name: devices.trainer?.platformName,
            ),
            statusColor: _deviceColor(
              connected: devices.isTrainerConnected,
              connecting: devices.isConnectingTrainer,
              reconnecting: devices.isReconnectingTrainer,
            ),
            trailingIcon: devices.isTrainerConnected
                ? Icons.bluetooth_connected
                : Icons.bluetooth_disabled,
          ),
          const SizedBox(height: 12),
          _DeviceStatusCard(
            icon: Icons.favorite,
            title: 'Heart Rate Sensor',
            subtitle: _deviceSubtitle(
              connected: devices.isHrConnected,
              connecting: devices.isConnectingHr,
              reconnecting: devices.isReconnectingHr,
              name: devices.hrSensor?.platformName,
            ),
            statusColor: _deviceColor(
              connected: devices.isHrConnected,
              connecting: devices.isConnectingHr,
              reconnecting: devices.isReconnectingHr,
            ),
            trailingIcon: devices.isHrConnected
                ? Icons.bluetooth_connected
                : Icons.bluetooth_disabled,
          ),
          const SizedBox(height: 12),

          // FTP + W/kg tile (tap → Settings)
          GestureDetector(
            onTap: () =>
                ref.read(navigationIndexProvider.notifier).state = 3,
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: theme.cardColor,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color:
                          theme.colorScheme.primary.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(Icons.bolt,
                        color: theme.colorScheme.primary, size: 24),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('FTP', style: theme.textTheme.bodyMedium),
                        const SizedBox(height: 2),
                        Text(
                          '${settings.ftpW} W',
                          style: GoogleFonts.inter(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text('W/kg', style: theme.textTheme.bodyMedium),
                      const SizedBox(height: 2),
                      Text(
                        settings.wPerKg != null
                            ? settings.wPerKg!.toStringAsFixed(2)
                            : '--',
                        style: GoogleFonts.inter(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          const Spacer(),
          Center(
            child: Column(
              children: [
                Icon(
                  Icons.play_circle_outline,
                  size: 64,
                  color: theme.colorScheme.primary.withValues(alpha: 0.3),
                ),
                const SizedBox(height: 12),
                Text(
                  'Pick a workout or route from the Library,\n'
                  'or Just Ride to record with zero trainer control.',
                  style: theme.textTheme.bodyLarge,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
          const Spacer(),

          // Just Ride button
          SizedBox(
            width: double.infinity,
            height: 54,
            child: FilledButton.icon(
              onPressed: _starting ? null : _startJustRide,
              icon: const Icon(Icons.pedal_bike, size: 24),
              label: const Text('JUST RIDE'),
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                textStyle: GoogleFonts.inter(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Future<void> _startJustRide() async {
    if (_starting) return;
    setState(() => _starting = true);
    try {
      await ref
          .read(activeRideProvider.notifier)
          .startRide(mode: RideMode.free);
      if (mounted) {
        await Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const LiveRideScreen()),
        );
      }
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  String _deviceSubtitle({
    required bool connected,
    required bool connecting,
    required bool reconnecting,
    String? name,
  }) {
    if (reconnecting) return 'Reconnecting...';
    if (connecting) return 'Connecting...';
    if (connected) {
      return (name != null && name.isNotEmpty) ? name : 'Connected';
    }
    return 'Not connected';
  }

  Color _deviceColor({
    required bool connected,
    required bool connecting,
    required bool reconnecting,
  }) {
    if (reconnecting || connecting) return Colors.amber;
    if (connected) return Colors.green;
    return Colors.grey;
  }
}

class _DeviceStatusCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color statusColor;
  final IconData trailingIcon;

  const _DeviceStatusCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.statusColor,
    required this.trailingIcon,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: statusColor.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: statusColor, size: 24),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleLarge),
                const SizedBox(height: 2),
                Text(subtitle,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: statusColor,
                    )),
              ],
            ),
          ),
          Icon(trailingIcon,
              color: statusColor.withValues(alpha: 0.6), size: 20),
        ],
      ),
    );
  }
}
