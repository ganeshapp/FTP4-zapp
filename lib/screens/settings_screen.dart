import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';
import '../providers/ble_provider.dart';
import '../providers/settings_provider.dart';
import '../services/ble_service.dart';
import '../widgets/metric_info.dart';
import 'about_screen.dart';
import 'device_pairing_screen.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  Future<void> _editFtp() async {
    final settings = ref.read(settingsProvider);
    final result = await _showNumberInput(
      title: 'FTP',
      unit: 'W',
      current: settings.ftpW.toDouble(),
      min: 50,
      max: 500,
    );
    if (result != null) {
      await ref.read(settingsProvider.notifier).setFtp(result.round());
    }
  }

  Future<void> _editWeight() async {
    final settings = ref.read(settingsProvider);
    final result = await _showNumberInput(
      title: 'Weight',
      unit: 'kg',
      current: settings.weightKg,
      min: 30,
      max: 200,
    );
    if (result != null) {
      await ref.read(settingsProvider.notifier).setWeight(result);
    }
  }

  Future<void> _editMaxHr() async {
    final settings = ref.read(settingsProvider);
    final result = await _showNumberInput(
      title: 'Max HR',
      unit: 'bpm',
      current: settings.maxHr?.toDouble(),
      min: 100,
      max: 230,
    );
    if (result != null) {
      await ref.read(settingsProvider.notifier).setMaxHr(result.round());
    }
  }

  Future<double?> _showNumberInput({
    required String title,
    required String unit,
    required double? current,
    required double min,
    required double max,
  }) async {
    final controller = TextEditingController(
        text: current != null
            ? (current == current.roundToDouble()
                ? current.round().toString()
                : current.toStringAsFixed(1))
            : '');
    return showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF2C2C2C),
        title: Text('Set $title'),
        content: TextField(
          controller: controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          autofocus: true,
          decoration: InputDecoration(
            suffixText: unit,
            hintText: 'Enter $title',
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final val = double.tryParse(controller.text);
              if (val != null && val >= min && val <= max) {
                Navigator.pop(ctx, val);
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final devices = ref.watch(connectedDevicesProvider);
    final settings = ref.watch(settingsProvider);

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        // ── FTP hero card: the metric the app is named after ──
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: theme.cardColor,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Expanded(
                child: _HeroMetric(
                  label: 'FTP',
                  value: '${settings.ftpW} W',
                  valueColor: Colors.white,
                  alignment: CrossAxisAlignment.start,
                  infoKey: MetricInfo.ftp,
                ),
              ),
              Container(width: 1, height: 44, color: Colors.white12),
              Expanded(
                child: _HeroMetric(
                  label: 'W/KG',
                  value: settings.wPerKg != null
                      ? settings.wPerKg!.toStringAsFixed(2)
                      : '--',
                  valueColor: theme.colorScheme.primary,
                  alignment: CrossAxisAlignment.end,
                  infoKey: MetricInfo.wPerKg,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),

        // ── Devices ──
        _SettingsSection(
          title: 'Devices',
          children: [
            _DeviceTile(
              icon: Icons.pedal_bike,
              label: 'Smart Trainer',
              device: devices.trainer,
              state: devices.trainerState,
              isConnecting: devices.isConnectingTrainer,
              isReconnecting: devices.isReconnectingTrainer,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const DevicePairingScreen()),
              ),
              onDisconnect: () => ref
                  .read(connectedDevicesProvider.notifier)
                  .disconnectDevice(BleDeviceRole.trainer),
            ),
            const Divider(height: 1, indent: 56),
            _DeviceTile(
              icon: Icons.favorite,
              label: 'HR Sensor',
              device: devices.hrSensor,
              state: devices.hrSensorState,
              isConnecting: devices.isConnectingHr,
              isReconnecting: devices.isReconnectingHr,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const DevicePairingScreen()),
              ),
              onDisconnect: () => ref
                  .read(connectedDevicesProvider.notifier)
                  .disconnectDevice(BleDeviceRole.heartRate),
            ),
          ],
        ),
        const SizedBox(height: 24),

        // ── Profile ──
        _SettingsSection(
          title: 'Profile',
          children: [
            _SettingsTile(
              icon: Icons.bolt,
              title: 'FTP',
              subtitle: '${settings.ftpW} W',
              onTap: _editFtp,
            ),
            const Divider(height: 1, indent: 56),
            _SettingsTile(
              icon: Icons.monitor_weight_outlined,
              title: 'Weight',
              subtitle: settings.weightKg != null
                  ? '${settings.weightKg!.toStringAsFixed(1)} kg'
                  : 'Tap to set',
              onTap: _editWeight,
            ),
            const Divider(height: 1, indent: 56),
            _SettingsTile(
              icon: Icons.favorite_border,
              title: 'Max HR',
              subtitle: settings.maxHr != null
                  ? '${settings.maxHr} bpm'
                  : 'Tap to set',
              onTap: _editMaxHr,
            ),
            const Divider(height: 1, indent: 56),
            _TrainerDifficultyTile(
              value: settings.trainerDifficultyPct,
              onChanged: (v) =>
                  ref.read(settingsProvider.notifier).setTrainerDifficulty(v),
            ),
          ],
        ),
        const SizedBox(height: 24),

        // ── About ──
        _SettingsSection(
          title: 'About',
          children: [
            _SettingsTile(
              icon: Icons.info_outline,
              title: 'About FTP4',
              subtitle: 'v1.2.0',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const AboutScreen()),
              ),
            ),
            const Divider(height: 1, indent: 56),
            _SettingsTile(
              icon: Icons.route,
              title: 'Workout Builder',
              subtitle: 'gapp.in/FTP4',
              onTap: () => launchUrl(
                Uri.parse('https://www.gapp.in/FTP4/'),
                mode: LaunchMode.externalApplication,
              ),
            ),
            const Divider(height: 1, indent: 56),
            _SettingsTile(
              icon: Icons.code,
              title: 'Developer',
              subtitle: 'gapp.in',
              onTap: () => launchUrl(
                Uri.parse('https://www.gapp.in'),
                mode: LaunchMode.externalApplication,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ── FTP / W-per-kg hero halves (tap for the plain-language explanation) ──

class _HeroMetric extends StatelessWidget {
  final String label;
  final String value;
  final Color valueColor;
  final CrossAxisAlignment alignment;
  final String infoKey;

  const _HeroMetric({
    required this.label,
    required this.value,
    required this.valueColor,
    required this.alignment,
    required this.infoKey,
  });

  @override
  Widget build(BuildContext context) {
    final atEnd = alignment == CrossAxisAlignment.end;
    return GestureDetector(
      onTap: () => showMetricInfo(context, infoKey),
      behavior: HitTestBehavior.opaque,
      child: Column(
        crossAxisAlignment: alignment,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment:
                atEnd ? MainAxisAlignment.end : MainAxisAlignment.start,
            children: [
              Text(
                label,
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: Colors.white38,
                  letterSpacing: 1,
                ),
              ),
              const SizedBox(width: 4),
              const MetricInfoCue(),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: GoogleFonts.inter(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Trainer difficulty slider tile (free-ride felt gradient, 0–100%) ──

class _TrainerDifficultyTile extends StatelessWidget {
  final int value;
  final ValueChanged<int> onChanged;

  const _TrainerDifficultyTile({
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.tune, color: Colors.white70),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Trainer Difficulty',
                        style: theme.textTheme.titleLarge
                            ?.copyWith(fontSize: 16)),
                    Text(
                      'How much of the real grade you feel on free rides',
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(fontSize: 12, color: Colors.white38),
                    ),
                  ],
                ),
              ),
              Text(
                '$value%',
                style: GoogleFonts.inter(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: theme.colorScheme.primary,
                ),
              ),
            ],
          ),
          Slider(
            value: value.toDouble(),
            min: 0,
            max: 100,
            divisions: 20,
            label: '$value%',
            onChanged: (v) => onChanged(v.round()),
          ),
        ],
      ),
    );
  }
}

// ── Device tile with live connection status ──

class _DeviceTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final BluetoothDevice? device;
  final BluetoothConnectionState state;
  final bool isConnecting;
  final bool isReconnecting;
  final VoidCallback onTap;
  final VoidCallback onDisconnect;

  const _DeviceTile({
    required this.icon,
    required this.label,
    required this.device,
    required this.state,
    required this.isConnecting,
    required this.isReconnecting,
    required this.onTap,
    required this.onDisconnect,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final connected = state == BluetoothConnectionState.connected;

    final Color statusColor;
    final String subtitle;
    if (isReconnecting) {
      statusColor = Colors.amber;
      subtitle = 'Reconnecting...';
    } else if (isConnecting) {
      statusColor = Colors.amber;
      subtitle = 'Connecting...';
    } else if (connected && device != null) {
      statusColor = Colors.green;
      final name = device!.platformName.isNotEmpty
          ? device!.platformName
          : device!.remoteId.str;
      subtitle = 'Connected · $name';
    } else {
      statusColor = Colors.grey;
      subtitle = 'Tap to pair';
    }

    return ListTile(
      leading: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: statusColor.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, color: statusColor, size: 20),
      ),
      title: Text(label,
          style: theme.textTheme.titleLarge?.copyWith(fontSize: 16)),
      subtitle: Text(subtitle,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: statusColor,
            fontSize: 13,
          )),
      trailing: isConnecting || isReconnecting
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : connected
              ? IconButton(
                  icon: Icon(Icons.link_off,
                      size: 18, color: Colors.red.shade400),
                  onPressed: onDisconnect,
                )
              : const Icon(Icons.chevron_right, color: Colors.white24),
      onTap: onTap,
    );
  }
}

// ── Reusable section / tile widgets ──

class _SettingsSection extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const _SettingsSection({
    required this.title,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title.toUpperCase(),
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.primary,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.2,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: theme.cardColor,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(children: children),
        ),
      ],
    );
  }
}

class _SettingsTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  const _SettingsTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      leading: Icon(icon, color: Colors.white70),
      title: Text(title,
          style: theme.textTheme.titleLarge?.copyWith(fontSize: 16)),
      subtitle: Text(subtitle, style: theme.textTheme.bodyMedium),
      trailing: const Icon(Icons.chevron_right, color: Colors.white24),
      onTap: onTap,
    );
  }
}
