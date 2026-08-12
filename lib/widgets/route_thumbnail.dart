import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import '../models/library_item.dart';

/// The cached `preview_points` behind a library item, or null when it has
/// none — a corrupt cache is treated as "no preview" rather than allowed to
/// take a screen down.
List<dynamic>? decodePreviewPoints(LibraryItem item) {
  if (item.previewPoints == null) return null;
  try {
    return jsonDecode(item.previewPoints!) as List<dynamic>;
  } catch (_) {
    return null;
  }
}

/// One line of route facts for cards and pickers: `12.4 km · 210 m gain`.
/// Null when the route has no cached metadata yet.
String? routeSummaryLine(LibraryItem item) {
  final meta = item.metadata;
  if (meta == null) return null;
  final parts = <String>[];
  final dist = (meta['distanceKm'] as num?)?.toDouble() ?? 0;
  if (dist > 0) parts.add('${dist.toStringAsFixed(1)} km');
  final elev = (meta['elevationGain'] as num?)?.toInt() ?? 0;
  if (elev > 0) parts.add('$elev m gain');
  return parts.isEmpty ? null : parts.join(' · ');
}

/// A route's outline drawn from its cached preview points — the same mini
/// map on Library cards and in the route picker.
class RouteThumbnail extends StatelessWidget {
  final LibraryItem item;
  final double width;
  final double height;

  const RouteThumbnail({
    super.key,
    required this.item,
    this.width = 56,
    this.height = 40,
  });

  @override
  Widget build(BuildContext context) {
    final points = decodePreviewPoints(item);

    return SizedBox(
      width: width,
      height: height,
      child: points == null || points.length < 2
          ? const Icon(Icons.terrain, size: 18, color: Colors.white24)
          : CustomPaint(painter: MiniRoutePainter(points: points, pad: 4)),
    );
  }
}

// ── Mini route map painter (from cached preview_points) ──

class MiniRoutePainter extends CustomPainter {
  /// Cached preview points: `[[lat, lon]]`, downsampled to ≤80.
  final List<dynamic> points;

  /// Breathing room around the outline; small tiles need less of it.
  final double pad;

  MiniRoutePainter({required this.points, this.pad = 10});

  static const _cyan = Color(0xFF22D3EE);

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;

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
  bool shouldRepaint(covariant MiniRoutePainter old) =>
      old.points != points || old.pad != pad;
}
