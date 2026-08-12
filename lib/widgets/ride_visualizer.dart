import 'dart:math';
import 'package:flutter/material.dart';
import '../models/ride_file.dart';
import '../models/ride_point.dart';
import '../providers/ride_provider.dart';
import '../theme/zones.dart';

/// Live-progress visualizer for the ride dashboard (h ≈ 140):
/// * ERG — zone-colored interval profile with trapezoid ramps, a thin white
///   current-position line and a red progress dot (time-based).
/// * Free Ride — top-down route map stacked over a smoothed-elevation area
///   chart with a red playhead (distance-based).
/// * Just Ride — live power sparkline of the last 5 minutes.
class RideVisualizer extends StatelessWidget {
  final ActiveRideState state;

  /// The rider's FTP: absolute-watt blocks (§6) are drawn at the % of it
  /// they represent, so the profile keeps its zone colours.
  final int ftp;

  const RideVisualizer({super.key, required this.state, required this.ftp});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 140,
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(12),
      ),
      clipBehavior: Clip.antiAlias,
      child: _buildContent(),
    );
  }

  Widget _buildContent() {
    switch (state.mode) {
      case RideMode.erg:
        return CustomPaint(
          size: Size.infinite,
          painter: IntervalProfilePainter(
            intervals: state.rideFile?.intervals ?? const [],
            progress: state.progress,
            ftp: ftp,
          ),
        );
      case RideMode.sim:
        final route = state.rideFile;
        final points = route?.gpxPoints;
        if (route == null || points == null || points.length < 2) {
          return const SizedBox.shrink();
        }
        return Column(
          children: [
            Expanded(
              flex: 3,
              child: CustomPaint(
                size: Size.infinite,
                painter: RouteMapPainter(
                  points: points,
                  progress: state.progress,
                  ghostProgress: state.ghostProgress,
                ),
              ),
            ),
            Expanded(
              flex: 2,
              child: CustomPaint(
                size: Size.infinite,
                painter: ElevationProfilePainter(
                  points: points,
                  smoothedElevations: route.smoothedElevations,
                  progress: state.progress,
                ),
              ),
            ),
          ],
        );
      case RideMode.free:
        return CustomPaint(
          size: Size.infinite,
          painter: PowerSparklinePainter(telemetry: state.telemetry),
        );
    }
  }
}

// ── ERG: zone-colored trapezoid interval profile ──

class IntervalProfilePainter extends CustomPainter {
  final List<BikeInterval> intervals;
  final double progress;

  /// Absolute-watt blocks have no %FTP of their own; they are drawn at the
  /// % of this FTP they work out to.
  final int ftp;

  IntervalProfilePainter({
    required this.intervals,
    required this.progress,
    required this.ftp,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (intervals.isEmpty) return;
    final totalDuration =
        intervals.fold<int>(0, (sum, i) => sum + i.durationSeconds);
    if (totalDuration == 0) return;

    const hPad = 8.0;
    const vPad = 16.0;
    final drawW = size.width - hPad * 2;
    final drawH = size.height - vPad * 2;
    final baseY = size.height - vPad;

    // Normalize heights against the workout's max %FTP (floor 100 so a
    // recovery-only file doesn't fill the whole panel).
    final maxPct =
        max(intervals.map((i) => i.maxPct(ftp: ftp)).reduce(max), 100.0);

    double x = hPad;
    for (final iv in intervals) {
      final w = iv.durationSeconds / totalDuration * drawW;
      final hStart = (iv.pctAt(0, ftp: ftp) / maxPct).clamp(0.0, 1.0) * drawH;
      final hEnd = (iv.pctAt(1, ftp: ftp) / maxPct).clamp(0.0, 1.0) * drawH;
      final color = PowerZones.colorForPct(iv.avgPct(ftp: ftp));

      // Trapezoid: ramps rise/fall linearly across the block.
      final path = Path()
        ..moveTo(x, baseY)
        ..lineTo(x, baseY - hStart)
        ..lineTo(x + w, baseY - hEnd)
        ..lineTo(x + w, baseY)
        ..close();

      canvas.drawPath(path, Paint()..color = color.withValues(alpha: 0.55));
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = color.withValues(alpha: 0.85),
      );
      x += w;
    }

    // Thin white current-position line + red progress dot.
    final dotX = hPad + progress.clamp(0.0, 1.0) * drawW;
    canvas.drawLine(
      Offset(dotX, vPad),
      Offset(dotX, baseY),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.7)
        ..strokeWidth = 1,
    );
    canvas.drawCircle(Offset(dotX, baseY), 5, Paint()..color = Colors.red);
    canvas.drawCircle(
      Offset(dotX, baseY),
      7,
      Paint()
        ..color = Colors.red.withValues(alpha: 0.3)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
  }

  @override
  bool shouldRepaint(covariant IntervalProfilePainter old) =>
      old.progress != progress ||
      old.intervals != intervals ||
      old.ftp != ftp;
}

// ── Free Ride: top-down route map (north-up, aspect-corrected) ──

class RouteMapPainter extends CustomPainter {
  final List<GpxPoint> points;
  final double progress;

  /// 0.0–1.0 position of the ghost — the best-ever ride on this route —
  /// drawn as a dimmer second dot. Null when there is no PR to race (§9).
  final double? ghostProgress;

  RouteMapPainter({
    required this.points,
    required this.progress,
    this.ghostProgress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;

    const pad = 10.0;
    final drawW = size.width - pad * 2;
    final drawH = size.height - pad * 2;

    double minLat = points.first.lat, maxLat = points.first.lat;
    double minLon = points.first.lon, maxLon = points.first.lon;
    for (final p in points) {
      if (p.lat < minLat) minLat = p.lat;
      if (p.lat > maxLat) maxLat = p.lat;
      if (p.lon < minLon) minLon = p.lon;
      if (p.lon > maxLon) maxLon = p.lon;
    }

    final latRange = (maxLat - minLat).clamp(1e-6, double.infinity);
    final lonRange = (maxLon - minLon).clamp(1e-6, double.infinity);

    final scale = min(drawW / lonRange, drawH / latRange);
    final offsetX = pad + (drawW - lonRange * scale) / 2;
    final offsetY = pad + (drawH - latRange * scale) / 2;

    Offset toCanvas(GpxPoint p) => Offset(
          offsetX + (p.lon - minLon) * scale,
          offsetY + (maxLat - p.lat) * scale, // flip Y so north is up
        );

    // Full route (dim).
    final routePath = Path()
      ..moveTo(toCanvas(points.first).dx, toCanvas(points.first).dy);
    for (var i = 1; i < points.length; i++) {
      final c = toCanvas(points[i]);
      routePath.lineTo(c.dx, c.dy);
    }
    canvas.drawPath(
      routePath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = Colors.white.withValues(alpha: 0.15),
    );

    // Completed portion (bright red glow).
    final totalDist = points.last.cumulativeDistanceM;
    final progressDist = progress.clamp(0.0, 1.0) * totalDist;

    final activePath = Path()
      ..moveTo(toCanvas(points.first).dx, toCanvas(points.first).dy);
    Offset dotPos = toCanvas(points.first);

    for (var i = 1; i < points.length; i++) {
      if (points[i].cumulativeDistanceM <= progressDist) {
        final c = toCanvas(points[i]);
        activePath.lineTo(c.dx, c.dy);
        dotPos = c;
      } else {
        final prev = points[i - 1];
        final segLen =
            points[i].cumulativeDistanceM - prev.cumulativeDistanceM;
        if (segLen > 0) {
          final t = (progressDist - prev.cumulativeDistanceM) / segLen;
          dotPos = Offset.lerp(
              toCanvas(prev), toCanvas(points[i]), t.clamp(0.0, 1.0))!;
          activePath.lineTo(dotPos.dx, dotPos.dy);
        }
        break;
      }
    }

    canvas.drawPath(
      activePath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5.0
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = Colors.red.withValues(alpha: 0.25)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    canvas.drawPath(
      activePath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = Colors.red,
    );

    // Ghost dot — your best-ever ride at this same moment. Drawn under the
    // red "you" dot, dimmer and white so the two are never confused.
    final ghost = ghostProgress;
    if (ghost != null) {
      final ghostPos = _positionAt(ghost.clamp(0.0, 1.0) * totalDist, toCanvas);
      canvas.drawCircle(
        ghostPos,
        9,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.22)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
      canvas.drawCircle(
          ghostPos, 4, Paint()..color = Colors.white.withValues(alpha: 0.55));
    }

    canvas.drawCircle(dotPos, 5, Paint()..color = Colors.red);
    canvas.drawCircle(
      dotPos,
      8,
      Paint()
        ..color = Colors.red.withValues(alpha: 0.3)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
  }

  /// Canvas position of a point [distM] metres along the route.
  Offset _positionAt(double distM, Offset Function(GpxPoint) toCanvas) {
    if (distM <= 0) return toCanvas(points.first);
    for (var i = 1; i < points.length; i++) {
      if (points[i].cumulativeDistanceM >= distM) {
        final prev = points[i - 1];
        final segLen = points[i].cumulativeDistanceM - prev.cumulativeDistanceM;
        if (segLen <= 0) return toCanvas(prev);
        final t = ((distM - prev.cumulativeDistanceM) / segLen).clamp(0.0, 1.0);
        return Offset.lerp(toCanvas(prev), toCanvas(points[i]), t)!;
      }
    }
    return toCanvas(points.last);
  }

  @override
  bool shouldRepaint(covariant RouteMapPainter old) =>
      old.progress != progress || old.ghostProgress != ghostProgress;
}

// ── Free Ride: smoothed-elevation area chart with red playhead ──

class ElevationProfilePainter extends CustomPainter {
  final List<GpxPoint> points;

  /// Smoothed values aligned to [points]; falls back to raw elevations.
  final List<double>? smoothedElevations;
  final double progress;

  ElevationProfilePainter({
    required this.points,
    required this.smoothedElevations,
    required this.progress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    final eles = (smoothedElevations != null &&
            smoothedElevations!.length == points.length)
        ? smoothedElevations!
        : points.map((p) => p.elevation).toList();

    const hPad = 8.0;
    const topPad = 8.0;
    const bottomPad = 4.0;
    final drawW = size.width - hPad * 2;
    final drawH = size.height - topPad - bottomPad;
    final baseY = size.height - bottomPad;

    final totalDist = points.last.cumulativeDistanceM;
    if (totalDist <= 0) return;

    double minE = eles.first, maxE = eles.first;
    for (final e in eles) {
      if (e < minE) minE = e;
      if (e > maxE) maxE = e;
    }
    final range = max(maxE - minE, 1.0);

    double xAt(int i) =>
        hPad + (points[i].cumulativeDistanceM / totalDist) * drawW;
    double yAt(int i) => topPad + (1 - (eles[i] - minE) / range) * drawH;

    // Filled area under the elevation line.
    final area = Path()..moveTo(xAt(0), baseY);
    for (var i = 0; i < points.length; i++) {
      area.lineTo(xAt(i), yAt(i));
    }
    area.lineTo(xAt(points.length - 1), baseY);
    area.close();
    canvas.drawPath(
      area,
      Paint()..color = const Color(0xFF22D3EE).withValues(alpha: 0.12),
    );

    // Elevation line on top.
    final line = Path()..moveTo(xAt(0), yAt(0));
    for (var i = 1; i < points.length; i++) {
      line.lineTo(xAt(i), yAt(i));
    }
    canvas.drawPath(
      line,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeJoin = StrokeJoin.round
        ..color = const Color(0xFF22D3EE).withValues(alpha: 0.6),
    );

    // Red playhead: vertical line + dot on the elevation line — the
    // "know what's coming" view.
    final progressDist = progress.clamp(0.0, 1.0) * totalDist;
    final px = hPad + progress.clamp(0.0, 1.0) * drawW;
    canvas.drawLine(
      Offset(px, topPad),
      Offset(px, baseY),
      Paint()
        ..color = Colors.red.withValues(alpha: 0.8)
        ..strokeWidth = 1.5,
    );

    // Interpolate current elevation for the dot.
    double dotY = yAt(0);
    for (var i = 1; i < points.length; i++) {
      if (points[i].cumulativeDistanceM >= progressDist) {
        final prevD = points[i - 1].cumulativeDistanceM;
        final segLen = points[i].cumulativeDistanceM - prevD;
        final t = segLen > 0
            ? ((progressDist - prevD) / segLen).clamp(0.0, 1.0)
            : 0.0;
        dotY = yAt(i - 1) + (yAt(i) - yAt(i - 1)) * t;
        break;
      }
      dotY = yAt(i);
    }
    canvas.drawCircle(Offset(px, dotY), 4, Paint()..color = Colors.red);
    canvas.drawCircle(
      Offset(px, dotY),
      6,
      Paint()
        ..color = Colors.red.withValues(alpha: 0.3)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
  }

  @override
  bool shouldRepaint(covariant ElevationProfilePainter old) =>
      old.progress != progress;
}

// ── Just Ride: power sparkline of the last 5 minutes ──

class PowerSparklinePainter extends CustomPainter {
  final List<RidePoint> telemetry;

  /// 5 minutes of 1 Hz samples.
  static const windowSeconds = 300;

  PowerSparklinePainter({required this.telemetry});

  @override
  void paint(Canvas canvas, Size size) {
    final samples = telemetry.length <= windowSeconds
        ? telemetry
        : telemetry.sublist(telemetry.length - windowSeconds);
    if (samples.length < 2) return;

    const hPad = 8.0;
    const vPad = 12.0;
    final drawW = size.width - hPad * 2;
    final drawH = size.height - vPad * 2;
    final baseY = size.height - vPad;

    var maxP = 100;
    for (final s in samples) {
      if (s.powerW > maxP) maxP = s.powerW;
    }

    // One x-slot per second of the 5-min window; the line grows from the
    // left until the window fills, then scrolls.
    final step = drawW / (windowSeconds - 1);

    double xAt(int i) => hPad + i * step;
    double yAt(int i) =>
        baseY - (samples[i].powerW / maxP).clamp(0.0, 1.0) * drawH;

    final line = Path()..moveTo(xAt(0), yAt(0));
    for (var i = 1; i < samples.length; i++) {
      line.lineTo(xAt(i), yAt(i));
    }

    // Soft fill under the line.
    final area = Path.from(line)
      ..lineTo(xAt(samples.length - 1), baseY)
      ..lineTo(xAt(0), baseY)
      ..close();
    canvas.drawPath(
      area,
      Paint()..color = const Color(0xFF22D3EE).withValues(alpha: 0.10),
    );

    canvas.drawPath(
      line,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeJoin = StrokeJoin.round
        ..color = const Color(0xFF22D3EE),
    );

    // Red dot at the live end of the line.
    final end = Offset(xAt(samples.length - 1), yAt(samples.length - 1));
    canvas.drawCircle(end, 4, Paint()..color = Colors.red);
    canvas.drawCircle(
      end,
      6,
      Paint()
        ..color = Colors.red.withValues(alpha: 0.3)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
  }

  @override
  bool shouldRepaint(covariant PowerSparklinePainter old) =>
      old.telemetry.length != telemetry.length;
}
