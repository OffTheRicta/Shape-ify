import 'dart:math' as math;

import 'spatial_fit.dart' show SpatialVector;

/// One measured elevation and its expected direction in a shared star frame.
/// The caller must establish that frame and account for timing uncertainty.
class StarElevation {
  final SpatialVector starDirection;
  final double degrees, uncertaintyDeg;

  const StarElevation(this.starDirection, this.degrees, this.uncertaintyDeg);
}

/// An orientation constraint only. Elevations contain no station position.
class MeasuredGround {
  final SpatialVector up;
  final List<double> elevationResidualsDeg;

  const MeasuredGround._(this.up, this.elevationResidualsDeg);

  static const _rad = math.pi / 180;

  double tiltTo(MeasuredGround other) =>
      math.atan2(up.cross(other.up).length, up.dot(other.up)) / _rad;

  static MeasuredGround? fit(List<StarElevation> readings) {
    if (readings.length != 3 ||
        readings.any(
          (r) =>
              !r.degrees.isFinite ||
              r.degrees.abs() >= 90 ||
              !r.uncertaintyDeg.isFinite ||
              r.uncertaintyDeg <= 0 ||
              !r.starDirection.length.isFinite ||
              r.starDirection.length < 1e-9,
        )) {
      return null;
    }
    final directions = readings.map((r) => r.starDirection.unit).toList();
    final [a, b, c] = directions;
    final determinant = a.dot(b.cross(c));
    if (determinant.abs() < .05) return null;
    final sines = readings.map((r) => math.sin(r.degrees * _rad)).toList();
    final seed =
        (b.cross(c).scale(sines[0]) +
                c.cross(a).scale(sines[1]) +
                a.cross(b).scale(sines[2]))
            .scale(1 / determinant);
    if (seed.length < .5 || seed.length > 1.5) return null;
    var up = seed.unit;
    final weights = [
      for (final reading in readings)
        1 / math.pow(math.max(.01, reading.uncertaintyDeg), 2),
    ];

    double angle(SpatialVector direction, SpatialVector normal) =>
        math.asin(direction.dot(normal).clamp(-1.0, 1.0));
    double cost(SpatialVector normal) {
      var sum = 0.0;
      for (var i = 0; i < directions.length; i++) {
        final error = angle(directions[i], normal) - readings[i].degrees * _rad;
        sum += weights[i] * error * error;
      }
      return sum;
    }

    var error = cost(up);
    for (var iteration = 0; iteration < 50; iteration++) {
      var gradient = SpatialVector.zero;
      for (var i = 0; i < directions.length; i++) {
        final dot = directions[i].dot(up).clamp(-1.0, 1.0);
        final residual = math.asin(dot) - readings[i].degrees * _rad;
        final derivative = directions[i] - up.scale(dot);
        gradient += derivative.scale(
          weights[i] * residual / math.sqrt(math.max(1e-9, 1 - dot * dot)),
        );
      }
      if (gradient.length < 1e-12) break;
      var step = .5 / weights.reduce((a, b) => a + b);
      var improved = false;
      for (var attempt = 0; attempt < 16; attempt++) {
        final trial = (up - gradient.scale(step)).unit;
        final nextError = cost(trial);
        if (nextError < error) {
          up = trial;
          error = nextError;
          improved = true;
          break;
        }
        step /= 2;
      }
      if (!improved) break;
    }
    final residuals = [
      for (var i = 0; i < directions.length; i++)
        angle(directions[i], up) / _rad - readings[i].degrees,
    ];
    if (residuals.any((r) => r.abs() > 8)) return null;
    return MeasuredGround._(up, List.unmodifiable(residuals));
  }
}
