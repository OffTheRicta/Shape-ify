import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:roundhound/reconstruction/measured_ground.dart';
import 'package:roundhound/reconstruction/spatial_fit.dart';

const _stars = [
  SpatialVector(.5, 0, 1),
  SpatialVector(0, .5, 1),
  SpatialVector(-.6, -.3, 1),
];

MeasuredGround _fit(SpatialVector up) => MeasuredGround.fit([
  for (final star in _stars)
    StarElevation(star, math.asin(star.unit.dot(up.unit)) * 180 / math.pi, .5),
])!;

void main() {
  test('parallel measured normals remain parallel in the same star frame', () {
    const up = SpatialVector(.1, .25, 1);
    expect(_fit(up).tiltTo(_fit(up)), closeTo(0, 1e-9));
  });

  test(
    'recovers irregular tilts with the same fit and no station coordinates',
    () {
      const normals = [
        SpatialVector(.1, .25, 1),
        SpatialVector(-.19, .05, 1),
        SpatialVector(.05, -.33, 1),
      ];
      final fits = normals.map(_fit).toList();
      for (var i = 0; i < normals.length; i++) {
        expect((fits[i].up - normals[i].unit).length, lessThan(1e-9));
        for (var j = i + 1; j < normals.length; j++) {
          final expected =
              math.acos(normals[i].unit.dot(normals[j].unit)) * 180 / math.pi;
          expect(fits[i].tiltTo(fits[j]), closeTo(expected, 1e-8));
        }
      }
    },
  );

  test('coplanar star directions cannot resolve a ground normal', () {
    expect(
      MeasuredGround.fit(const [
        StarElevation(SpatialVector(1, 0, 0), 20, .5),
        StarElevation(SpatialVector(0, 1, 0), 25, .5),
        StarElevation(SpatialVector(1, 1, 0), 30, .5),
      ]),
      isNull,
    );
  });
}
