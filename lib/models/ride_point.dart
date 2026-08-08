/// One-second snapshot captured during an active ride.
class RidePoint {
  final int elapsedSeconds;
  final int powerW;
  final int cadenceRpm;
  final double speedKmh;
  final double? heartRate;
  final double gradePct;
  final int? targetPowerW;
  final double cumulativeDistanceKm;
  final double? latitude;
  final double? longitude;
  final double? altitude;

  const RidePoint({
    required this.elapsedSeconds,
    required this.powerW,
    required this.cadenceRpm,
    required this.speedKmh,
    this.heartRate,
    this.gradePct = 0,
    this.targetPowerW,
    required this.cumulativeDistanceKm,
    this.latitude,
    this.longitude,
    this.altitude,
  });
}
