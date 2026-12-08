import 'dart:math' as math;

class SpatialVector {
  final double x, y, z;
  const SpatialVector(this.x, this.y, this.z);
  static const zero = SpatialVector(0, 0, 0);
  static const pole = SpatialVector(0, 0, 1);

  SpatialVector operator +(SpatialVector b) =>
      SpatialVector(x + b.x, y + b.y, z + b.z);
  SpatialVector operator -(SpatialVector b) => this + b.scale(-1);
  SpatialVector scale(double n) => SpatialVector(x * n, y * n, z * n);
  double dot(SpatialVector b) => x * b.x + y * b.y + z * b.z;
  SpatialVector cross(SpatialVector b) =>
      SpatialVector(y * b.z - z * b.y, z * b.x - x * b.z, x * b.y - y * b.x);
  double get length => math.sqrt(dot(this));
  SpatialVector get unit => scale(1 / length);
}
