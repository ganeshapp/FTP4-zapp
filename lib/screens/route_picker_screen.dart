import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../models/library_item.dart';
import '../providers/library_provider.dart';
import '../widgets/route_thumbnail.dart';

/// What the picker hands back: [route] is null for "No route". A picker the
/// rider backs out of pops nothing at all, so the current choice stands.
class RoutePick {
  final LibraryItem? route;
  const RoutePick(this.route);
}

/// Routes whose name matches [query], case-insensitively. An empty query
/// keeps the list as it is (already sorted by name).
List<LibraryItem> filterRoutes(List<LibraryItem> routes, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return routes;
  return routes
      .where((r) => r.displayName.toLowerCase().contains(q))
      .toList();
}

/// Full-screen route chooser for the workout sheet's virtual map.
///
/// A radio list is pleasant with three routes and unusable with fifty, so
/// picking a route gets a screen of its own: a search field, the same
/// thumbnails and facts the Library shows, and "No route" pinned above the
/// list so clearing the choice never means scrolling for it.
class RoutePickerScreen extends ConsumerStatefulWidget {
  /// The currently attached route, ticked in the list. Null means "No route".
  final LibraryItem? selected;

  const RoutePickerScreen({super.key, this.selected});

  @override
  ConsumerState<RoutePickerScreen> createState() => _RoutePickerScreenState();
}

class _RoutePickerScreenState extends ConsumerState<RoutePickerScreen> {
  final _controller = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _pick(LibraryItem? route) =>
      Navigator.of(context).pop(RoutePick(route));

  @override
  Widget build(BuildContext context) {
    final routesAsync = ref.watch(routesProvider);
    final routes = (routesAsync.valueOrNull ?? [])
        .where((r) => r.isDownloaded)
        .toList();
    final matches = filterRoutes(routes, _query);
    final selectedName = widget.selected?.name;

    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      appBar: AppBar(
        title: const Text('Virtual Map Route'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _controller,
              autocorrect: false,
              textInputAction: TextInputAction.search,
              style: GoogleFonts.inter(fontSize: 14, color: Colors.white),
              decoration: InputDecoration(
                hintText: 'Search routes',
                hintStyle:
                    GoogleFonts.inter(fontSize: 14, color: Colors.white38),
                prefixIcon:
                    const Icon(Icons.search, size: 20, color: Colors.white38),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close,
                            size: 18, color: Colors.white38),
                        onPressed: () {
                          _controller.clear();
                          setState(() => _query = '');
                        },
                      ),
                filled: true,
                fillColor: const Color(0xFF1E1E1E),
                contentPadding: const EdgeInsets.symmetric(vertical: 4),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
          ),

          // "No route" is pinned above the list: clearing the attachment must
          // never mean scrolling back through fifty routes to find it.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _RouteTile(
              title: 'No route',
              subtitle: 'Ride the workout without a map',
              selected: selectedName == null,
              onTap: () => _pick(null),
              leading: const SizedBox(
                width: 56,
                height: 40,
                child: Icon(Icons.block, size: 18, color: Colors.white24),
              ),
            ),
          ),
          const Divider(height: 16, color: Colors.white12),

          Expanded(
            child: routes.isEmpty && routesAsync.isLoading
                // A pull-to-refresh in the Library can be mid-flight; that is
                // not the same as owning no routes.
                ? const Center(child: CircularProgressIndicator())
                : matches.isEmpty
                    ? _EmptyMatches(
                        query: _query, hasRoutes: routes.isNotEmpty)
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                        itemCount: matches.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final route = matches[index];
                          return _RouteTile(
                            title: route.displayName,
                            subtitle: routeSummaryLine(route),
                            selected: route.name == selectedName,
                            onTap: () => _pick(route),
                            leading: RouteThumbnail(item: route),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

// ── One row of the picker ──

class _RouteTile extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool selected;
  final Widget leading;
  final VoidCallback onTap;

  const _RouteTile({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.leading,
    required this.onTap,
  });

  static const _cyan = Color(0xFF22D3EE);

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? _cyan.withValues(alpha: 0.10)
              : Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? _cyan.withValues(alpha: 0.5) : Colors.white12,
          ),
        ),
        child: Row(
          children: [
            leading,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? Colors.white : Colors.white70,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: GoogleFonts.inter(
                          fontSize: 11, color: Colors.white38),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
            if (selected)
              const Icon(Icons.check_circle, size: 20, color: _cyan),
          ],
        ),
      ),
    );
  }
}

// ── Nothing to show ──

class _EmptyMatches extends StatelessWidget {
  final String query;
  final bool hasRoutes;

  const _EmptyMatches({required this.query, required this.hasRoutes});

  @override
  Widget build(BuildContext context) {
    final message = hasRoutes
        ? 'No route matches "${query.trim()}"'
        : 'No downloaded routes — sync the Routes tab first.';

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(fontSize: 13, color: Colors.white38),
        ),
      ),
    );
  }
}
