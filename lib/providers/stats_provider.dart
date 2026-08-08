import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/ride_session.dart';
import '../services/database_service.dart';

class StatsNotifier extends AsyncNotifier<List<RideSession>> {
  @override
  Future<List<RideSession>> build() => DatabaseService.getAllSessions();

  Future<void> refresh() async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(() => DatabaseService.getAllSessions());
  }
}

final statsProvider =
    AsyncNotifierProvider<StatsNotifier, List<RideSession>>(
  StatsNotifier.new,
);

/// The current calendar day. Re-fires as each midnight passes (the timer
/// also fires on app resume when the deadline elapsed while suspended), so
/// the period providers below cannot serve yesterday's buckets after the
/// app sits resident across a week/month/year boundary.
final currentDayProvider = Provider<DateTime>((ref) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final untilNextDay =
      today.add(const Duration(days: 1)).difference(now) +
          const Duration(seconds: 1);
  final timer = Timer(untilNextDay, ref.invalidateSelf);
  ref.onDispose(timer.cancel);
  return today;
});

/// Derived: sessions from the current ISO week (Mon-Sun).
final weeklySessionsProvider = Provider<List<RideSession>>((ref) {
  final sessions = ref.watch(statsProvider).valueOrNull ?? [];
  final today = ref.watch(currentDayProvider);
  final monday = today.subtract(Duration(days: today.weekday - 1));
  final weekStart = DateTime(monday.year, monday.month, monday.day);
  return sessions.where((s) => !s.date.isBefore(weekStart)).toList();
});

/// Derived: sessions from the current calendar month.
final monthlySessionsProvider = Provider<List<RideSession>>((ref) {
  final sessions = ref.watch(statsProvider).valueOrNull ?? [];
  final today = ref.watch(currentDayProvider);
  final monthStart = DateTime(today.year, today.month);
  return sessions.where((s) => !s.date.isBefore(monthStart)).toList();
});

/// Derived: sessions from the current calendar year.
final yearlySessionsProvider = Provider<List<RideSession>>((ref) {
  final sessions = ref.watch(statsProvider).valueOrNull ?? [];
  final today = ref.watch(currentDayProvider);
  final yearStart = DateTime(today.year);
  return sessions.where((s) => !s.date.isBefore(yearStart)).toList();
});

/// Derived: all sessions ever (lifetime).
final lifetimeSessionsProvider = Provider<List<RideSession>>((ref) {
  return ref.watch(statsProvider).valueOrNull ?? [];
});

// ── Volume aggregation helpers (pure) ──

double totalDistanceKm(List<RideSession> sessions) =>
    sessions.fold(0.0, (sum, s) => sum + s.distanceKm);

int totalDurationSeconds(List<RideSession> sessions) =>
    sessions.fold(0, (sum, s) => sum + s.durationSeconds);

double totalTss(List<RideSession> sessions) =>
    sessions.fold(0.0, (sum, s) => sum + (s.tss ?? 0));
