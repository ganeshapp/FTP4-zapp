import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ftp4/providers/navigation_provider.dart';

/// §7: the Dashboard tab is gone, so the shell is three tabs with the
/// Library as home. Every jump goes through [HomeTab] — a stale literal
/// index would land out of range on a three-item BottomNavigationBar.
void main() {
  group('HomeTab', () {
    test('is exactly three tabs, Library first', () {
      expect(HomeTab.library, 0);
      expect(HomeTab.stats, 1);
      expect(HomeTab.settings, 2);
    });

    test('indices are distinct and inside the shell\'s range', () {
      const indices = [HomeTab.library, HomeTab.stats, HomeTab.settings];
      expect(indices.toSet().length, indices.length);
      for (final i in indices) {
        expect(i, inInclusiveRange(0, indices.length - 1));
      }
    });
  });

  group('navigationIndexProvider', () {
    test('opens on the Library', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(navigationIndexProvider), HomeTab.library);
    });

    test('the Settings jump used by the Library strip lands on Settings', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      container.read(navigationIndexProvider.notifier).state =
          HomeTab.settings;

      expect(container.read(navigationIndexProvider), 2);
    });
  });
}
