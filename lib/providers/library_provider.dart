import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import '../models/library_item.dart';
import '../services/database_service.dart';
import '../services/github_service.dart';
import '../services/library_sync_service.dart';

/// Manages the library list: serves cached items instantly, then syncs with
/// GitHub in the background using SHA comparison.
class LibraryListNotifier extends AsyncNotifier<List<LibraryItem>> {
  LibraryItemType get _type => LibraryItemType.workout;

  /// The in-flight sync, shared by the background sync and pull-to-refresh
  /// so two syncs can never run concurrently (their onProgress callbacks
  /// would interleave partial lists of different lengths).
  Future<void>? _syncFuture;

  @override
  Future<List<LibraryItem>> build() async {
    final cached = await LibrarySyncService.getCached(_type);
    // Trigger background sync without blocking the initial load
    _backgroundSync();
    return cached;
  }

  void _backgroundSync() {
    _syncFuture ??=
        _doBackgroundSync().whenComplete(() => _syncFuture = null);
  }

  Future<void> _doBackgroundSync() async {
    try {
      final synced = await LibrarySyncService.syncWithGitHub(
        type: _type,
        onProgress: (partial) {
          state = AsyncValue.data(partial);
        },
      );
      state = AsyncValue.data(synced);
    } catch (e) {
      // If sync fails, keep the cached data that's already loaded
      final current = state.valueOrNull;
      if (current == null || current.isEmpty) {
        state = AsyncValue.error(e, StackTrace.current);
      }
    }
  }

  /// Pull-to-refresh: joins the in-flight sync when one is already running
  /// (e.g. the launch-time background sync) instead of racing a second one.
  Future<void> refreshFromCloud() {
    return _syncFuture ??=
        _doRefresh().whenComplete(() => _syncFuture = null);
  }

  Future<void> _doRefresh() async {
    state = const AsyncValue.loading();
    try {
      final cached = await LibrarySyncService.getCached(_type);
      if (cached.isNotEmpty) {
        state = AsyncValue.data(cached);
      }
      final synced = await LibrarySyncService.syncWithGitHub(
        type: _type,
        onProgress: (partial) {
          state = AsyncValue.data(partial);
        },
      );
      state = AsyncValue.data(synced);
    } catch (e) {
      final cached = await LibrarySyncService.getCached(_type);
      if (cached.isNotEmpty) {
        state = AsyncValue.data(cached);
      } else {
        state = AsyncValue.error(e, StackTrace.current);
      }
    }
  }

  /// Reload cached rows from the DB (e.g. after recordCompletion bumps a
  /// badge) without hitting the network.
  Future<void> reloadFromCache() async {
    final cached = await LibrarySyncService.getCached(_type);
    state = AsyncValue.data(cached);
  }

  Future<void> downloadFile(String fileName, String downloadUrl) async {
    final content = await GitHubService.downloadFileContent(downloadUrl);

    final dir = await getApplicationDocumentsDirectory();
    final subDir = _type == LibraryItemType.workout ? 'workouts' : 'routes';
    final folder = Directory(p.join(dir.path, subDir));
    if (!folder.existsSync()) folder.createSync(recursive: true);

    final filePath = p.join(folder.path, fileName);
    await File(filePath).writeAsString(content);

    final existing = await DatabaseService.getLibraryItemByName(fileName);
    if (existing?.id != null) {
      await DatabaseService.updateFilePath(existing!.id!, filePath);
    } else {
      await DatabaseService.upsertLibraryItem(
        LibraryItem(name: fileName, type: _type, filePath: filePath),
      );
    }

    final updated = await LibrarySyncService.getCached(_type);
    state = AsyncValue.data(updated);
  }
}

class WorkoutsNotifier extends LibraryListNotifier {
  @override
  LibraryItemType get _type => LibraryItemType.workout;
}

class RoutesNotifier extends LibraryListNotifier {
  @override
  LibraryItemType get _type => LibraryItemType.route;
}

final workoutsProvider =
    AsyncNotifierProvider<WorkoutsNotifier, List<LibraryItem>>(
  WorkoutsNotifier.new,
);

final routesProvider =
    AsyncNotifierProvider<RoutesNotifier, List<LibraryItem>>(
  RoutesNotifier.new,
);
