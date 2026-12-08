import 'dart:math' as math;

import 'spatial_vector.dart';

class StationChord {
  final int from, to;
  final double metres, uncertaintyMetres;

  const StationChord(this.from, this.to, this.metres, this.uncertaintyMetres);
}

class ChordLayout {
  final List<SpatialVector> centres;
  final List<double> residualsMetres;
  final double weightedSquaredError;

  const ChordLayout._(
    this.centres,
    this.residualsMetres,
    this.weightedSquaredError,
  );

  List<SpatialVector> get reflectedCentres => [
    for (final p in centres) SpatialVector(p.x, p.y, -p.z),
  ];
}

/// Both fits use the same scalar edges and reported uncertainties. The first
/// three stations fix the coordinate gauge. The two sides of their plane
/// remain distance-equivalent. Tile orientations are not position inputs.
class ChordComparison {
  final ChordLayout planar, spatial;
  final List<int> referenceStations;

  const ChordComparison._(this.planar, this.spatial, this.referenceStations);

  /// The initial implementation needs a complete graph and a resolved
  /// reference triangle. Incomplete or degenerate input returns no layout.
  static ChordComparison? fit(int count, List<StationChord> input) {
    final chords = input;
    if (count < 3 || chords.length != count * (count - 1) ~/ 2) return null;
    final distances = List.generate(count, (_) => List.filled(count, 0.0));
    var span = 0.0;
    for (final edge in chords) {
      final a = edge.from, b = edge.to;
      if (a < 0 ||
          a >= count ||
          b < 0 ||
          b >= count ||
          a == b ||
          !edge.metres.isFinite ||
          edge.metres <= 0 ||
          !edge.uncertaintyMetres.isFinite ||
          edge.uncertaintyMetres <= 0 ||
          distances[a][b] != 0) {
        return null;
      }
      distances[a][b] = distances[b][a] = edge.metres;
      span = math.max(span, edge.metres);
    }
    double d(int a, int b) => distances[a][b] / span;
    double square(double x) => x * x;
    final uncertainty = List.generate(count, (_) => List.filled(count, 0.0));
    for (final edge in chords) {
      uncertainty[edge.from][edge.to] = uncertainty[edge.to][edge.from] =
          edge.uncertaintyMetres / span;
    }
    var best = 0.0;
    var reference = <int>[];
    for (var i = 0; i < count; i++) {
      for (var j = i + 1; j < count; j++) {
        for (var k = j + 1; k < count; k++) {
          final a = d(i, j), b = d(i, k), c = d(j, k);
          final h = (a + b + c) / 2;
          final areaSquared = h * (h - a) * (h - b) * (h - c);
          final penalty =
              1 + uncertainty[i][j] + uncertainty[i][k] + uncertainty[j][k];
          final score = areaSquared / square(penalty);
          if (score > best) {
            best = score;
            reference = [i, j, k];
          }
        }
      }
    }
    if (best <= 1e-14) return null;
    final order = [
      ...reference,
      for (var i = 0; i < count; i++)
        if (!reference.contains(i)) i,
    ];
    double orderedDistance(int a, int b) => d(order[a], order[b]);
    final ab = orderedDistance(0, 1),
        ac = orderedDistance(0, 2),
        bc = orderedDistance(1, 2);
    final cx = (square(ab) + square(ac) - square(bc)) / (2 * ab);
    final cySquared = square(ac) - square(cx);
    if (cySquared <= 1e-12) return null;
    final cy = math.sqrt(cySquared);
    final seed = [
      SpatialVector.zero,
      SpatialVector(ab, 0, 0),
      SpatialVector(cx, cy, 0),
    ];
    for (var i = 3; i < count; i++) {
      final ai = orderedDistance(0, i),
          bi = orderedDistance(1, i),
          ci = orderedDistance(2, i);
      final x = (square(ab) + square(ai) - square(bi)) / (2 * ab);
      final y = (square(ac) + square(ai) - square(ci) - 2 * cx * x) / (2 * cy);
      final z = math.sqrt(math.max(0, square(ai) - square(x) - square(y)));
      double errorFor(double height) {
        final point = SpatialVector(x, y, height);
        var error = 0.0;
        for (var j = 3; j < i; j++) {
          error += square((point - seed[j]).length - orderedDistance(j, i));
        }
        return error;
      }

      seed.add(SpatialVector(x, y, errorFor(z) <= errorFor(-z) ? z : -z));
    }
    final weights = [
      for (final edge in chords) square(span / edge.uncertaintyMetres),
    ];
    if (weights.any((w) => !w.isFinite || w <= 0)) return null;
    final totalWeight = weights.reduce((a, b) => a + b);
    if (!totalWeight.isFinite) return null;

    final orderedChords = [
      for (final edge in chords)
        StationChord(
          order.indexOf(edge.from),
          order.indexOf(edge.to),
          edge.metres,
          edge.uncertaintyMetres,
        ),
    ];
    ChordLayout solve({
      required bool planar,
      required List<SpatialVector> start,
    }) {
      List<double> residuals(List<SpatialVector> points) => [
        for (final edge in orderedChords)
          (points[edge.from] - points[edge.to]).length - edge.metres / span,
      ];
      double cost(List<double> errors) {
        var sum = 0.0;
        for (var i = 0; i < errors.length; i++) {
          sum += weights[i] * square(errors[i]);
        }
        return sum;
      }

      var points = [
        for (final p in start) planar ? SpatialVector(p.x, p.y, 0) : p,
      ];
      var errors = residuals(points);
      var score = cost(errors);
      for (var iteration = 0; iteration < 600; iteration++) {
        final gradients = List.filled(count, SpatialVector.zero);
        for (var i = 0; i < orderedChords.length; i++) {
          final e = orderedChords[i];
          final delta = points[e.from] - points[e.to];
          if (delta.length < 1e-12) continue;
          final g = delta.unit.scale(errors[i] * weights[i] / totalWeight);
          gradients[e.from] += g;
          gradients[e.to] -= g;
        }
        var step = count.toDouble();
        var improved = false;
        for (var attempt = 0; attempt < 14; attempt++) {
          final trial = [
            SpatialVector.zero,
            for (var i = 1; i < count; i++)
              points[i] -
                  SpatialVector(
                    gradients[i].x,
                    i == 1 ? 0 : gradients[i].y,
                    planar || i < 3 ? 0 : gradients[i].z,
                  ).scale(step),
          ];
          final nextErrors = residuals(trial);
          final nextScore = cost(nextErrors);
          if (nextScore < score - 1e-12 * math.max(1, score)) {
            points = trial;
            errors = nextErrors;
            score = nextScore;
            improved = true;
            break;
          }
          step /= 2;
        }
        if (!improved) break;
      }
      return ChordLayout._(
        List.unmodifiable([
          for (var i = 0; i < count; i++) points[order.indexOf(i)].scale(span),
        ]),
        List.unmodifiable(errors.map((e) => e * span)),
        score,
      );
    }

    final planar = solve(planar: true, start: seed);
    final spatial = solve(planar: false, start: seed);
    // A planar layout is also a valid candidate in 3D.
    return ChordComparison._(
      planar,
      spatial.weightedSquaredError < planar.weightedSquaredError
          ? spatial
          : planar,
      List.unmodifiable(reference),
    );
  }
}
