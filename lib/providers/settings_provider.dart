import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Rider profile settings, persisted to SharedPreferences.
class SettingsState {
  /// Functional Threshold Power in watts (50-500, default 200).
  final int ftpW;

  /// Rider weight in kg (30-200), null when unset.
  final double? weightKg;

  /// Max heart rate in bpm (100-230), null when unset.
  final int? maxHr;

  /// Free-ride trainer difficulty: how much of the real grade is felt (0-100%).
  final int trainerDifficultyPct;

  /// True once SharedPreferences has been read.
  final bool isLoaded;

  const SettingsState({
    this.ftpW = 200,
    this.weightKg,
    this.maxHr,
    this.trainerDifficultyPct = 100,
    this.isLoaded = false,
  });

  /// The metric the app is named after: FTP / weight, or null when weight
  /// is unset.
  double? get wPerKg =>
      (weightKg != null && weightKg! > 0) ? ftpW / weightKg! : null;

  SettingsState copyWith({
    int? ftpW,
    double? weightKg,
    int? maxHr,
    int? trainerDifficultyPct,
    bool? isLoaded,
    bool clearWeight = false,
    bool clearMaxHr = false,
  }) {
    return SettingsState(
      ftpW: ftpW ?? this.ftpW,
      weightKg: clearWeight ? null : (weightKg ?? this.weightKg),
      maxHr: clearMaxHr ? null : (maxHr ?? this.maxHr),
      trainerDifficultyPct: trainerDifficultyPct ?? this.trainerDifficultyPct,
      isLoaded: isLoaded ?? this.isLoaded,
    );
  }
}

class SettingsNotifier extends Notifier<SettingsState> {
  static const _keyFtp = 'profile_ftp_w';
  static const _keyWeight = 'profile_weight_kg';
  static const _keyMaxHr = 'profile_max_hr';
  static const _keyTrainerDifficulty = 'trainer_difficulty_pct';

  @override
  SettingsState build() {
    _load();
    return const SettingsState();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    state = SettingsState(
      ftpW: prefs.getInt(_keyFtp) ?? 200,
      weightKg: prefs.getDouble(_keyWeight),
      maxHr: prefs.getInt(_keyMaxHr),
      trainerDifficultyPct: prefs.getInt(_keyTrainerDifficulty) ?? 100,
      isLoaded: true,
    );
  }

  Future<void> setFtp(int watts) async {
    final v = watts.clamp(50, 500);
    state = state.copyWith(ftpW: v);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyFtp, v);
  }

  Future<void> setWeight(double? kg) async {
    final prefs = await SharedPreferences.getInstance();
    if (kg == null) {
      state = state.copyWith(clearWeight: true);
      await prefs.remove(_keyWeight);
      return;
    }
    final v = kg.clamp(30.0, 200.0);
    state = state.copyWith(weightKg: v);
    await prefs.setDouble(_keyWeight, v);
  }

  Future<void> setMaxHr(int? bpm) async {
    final prefs = await SharedPreferences.getInstance();
    if (bpm == null) {
      state = state.copyWith(clearMaxHr: true);
      await prefs.remove(_keyMaxHr);
      return;
    }
    final v = bpm.clamp(100, 230);
    state = state.copyWith(maxHr: v);
    await prefs.setInt(_keyMaxHr, v);
  }

  Future<void> setTrainerDifficulty(int pct) async {
    final v = pct.clamp(0, 100);
    state = state.copyWith(trainerDifficultyPct: v);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyTrainerDifficulty, v);
  }
}

final settingsProvider = NotifierProvider<SettingsNotifier, SettingsState>(
  SettingsNotifier.new,
);
