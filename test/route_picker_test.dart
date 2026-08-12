import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:ftp4/models/library_item.dart';
import 'package:ftp4/screens/route_picker_screen.dart';
import 'package:ftp4/widgets/route_thumbnail.dart';

LibraryItem _route(String fileName, String name,
        {double? distanceKm, int? elevationGain}) =>
    LibraryItem(
      name: fileName,
      type: LibraryItemType.route,
      filePath: '/tmp/$fileName',
      metadataJson: jsonEncode({
        'name': name,
        if (distanceKm != null) 'distanceKm': distanceKm,
        if (elevationGain != null) 'elevationGain': elevationGain,
      }),
    );

void main() {
  group('Route picker search', () {
    final routes = [
      _route('route1152412195.gpx', 'Hillview to Holland V'),
      _route('alpe.gpx', 'Alpe du Zwift'),
      _route('coast.gpx', 'East Coast Park Loop'),
    ];

    test('an empty query keeps every route, in order', () {
      expect(filterRoutes(routes, ''), routes);
      expect(filterRoutes(routes, '   '), routes);
    });

    test('matches the display name anywhere, ignoring case', () {
      expect(filterRoutes(routes, 'holland').single.name,
          'route1152412195.gpx');
      expect(filterRoutes(routes, 'ALPE').single.name, 'alpe.gpx');
      expect(filterRoutes(routes, 'l').length, 3);
    });

    test('a query nothing matches gives an empty list, not an error', () {
      expect(filterRoutes(routes, 'velodrome'), isEmpty);
      expect(filterRoutes(const [], 'anything'), isEmpty);
    });

    test('searching a file name the rider never sees finds nothing', () {
      // Riders search for "Hillview", not for route1152412195.gpx.
      expect(filterRoutes(routes, '1152412195'), isEmpty);
    });
  });

  group('Route row facts', () {
    test('reads distance and climb from the cached metadata', () {
      final item = _route('alpe.gpx', 'Alpe du Zwift',
          distanceKm: 12.42, elevationGain: 1036);
      expect(routeSummaryLine(item), '12.4 km · 1036 m gain');
    });

    test('a flat route drops the climb', () {
      final item = _route('flat.gpx', 'Flat', distanceKm: 20, elevationGain: 0);
      expect(routeSummaryLine(item), '20.0 km');
    });

    test('a route with no cached metadata has nothing to say', () {
      const bare = LibraryItem(name: 'x.gpx', type: LibraryItemType.route);
      expect(routeSummaryLine(bare), isNull);
    });
  });
}
