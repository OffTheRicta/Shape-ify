import 'package:flutter_test/flutter_test.dart';
import 'package:roundhound/reconstruction/chord_fit.dart';
import 'package:roundhound/reconstruction/spatial_fit.dart';

List<StationChord> edges(double height) {
  final points = [
    SpatialVector.zero,
    const SpatialVector(10, 0, 0),
    const SpatialVector(2, 9, 0),
    SpatialVector(3, 2, height),
  ];
  return [
    for (var i = 0; i < points.length; i++)
      for (var j = i + 1; j < points.length; j++)
        StationChord(i, j, (points[i] - points[j]).length, .02),
  ];
}

void main() {
  test('nonplanar distances have two distance-equivalent display faces', () {
    final chords = edges(4);
    final fit = ChordComparison.fit(4, chords)!;
    expect(fit.spatial.centres[3].z, closeTo(4, 1e-8));
    expect(fit.spatial.reflectedCentres[3].z, closeTo(-4, 1e-8));
    expect(fit.spatial.weightedSquaredError, lessThan(1e-8));
    expect(fit.planar.weightedSquaredError, greaterThan(1));
    for (final edge in chords) {
      final reflected = fit.spatial.reflectedCentres;
      expect(
        (reflected[edge.from] - reflected[edge.to]).length,
        closeTo(edge.metres, 1e-8),
      );
    }
  });

  test('planar inputs fit both models without added height', () {
    final fit = ChordComparison.fit(4, edges(0))!;
    expect(fit.planar.weightedSquaredError, lessThan(1e-8));
    expect(fit.spatial.centres[3].z, closeTo(0, 1e-7));
  });

  test('contradictory links leave visible residuals', () {
    final chords = edges(4);
    chords[2] = const StationChord(0, 3, 1, .02);
    chords[4] = const StationChord(1, 3, 1, .02);
    final fit = ChordComparison.fit(4, chords)!;
    expect(fit.spatial.residualsMetres.any((r) => r.abs() > .5), isTrue);
    expect(fit.spatial.weightedSquaredError, greaterThan(1));
  });

  test('missing or repeated edges leave the layout unresolved', () {
    final chords = edges(4);
    expect(ChordComparison.fit(4, chords.take(5).toList()), isNull);
    chords[5] = chords[0];
    expect(ChordComparison.fit(4, chords), isNull);
  });
}
