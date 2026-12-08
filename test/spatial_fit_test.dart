import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roundhound/astronomy/sky.dart';
import 'package:roundhound/measurement/observation.dart';
import 'package:roundhound/reconstruction/layout.dart';
import 'package:roundhound/reconstruction/spatial_fit.dart';
import 'package:roundhound/reconstruction/station_results_fit.dart';
import 'package:roundhound/ui/result_plots.dart';

List<Observation> readings(
  String station,
  double latitude,
  double longitude, {
  bool magnetic = false,
}) {
  final time = DateTime.utc(2026, 11, 25);
  return [
    for (final (i, star) in [
      SkyGuide.brightStars[0],
      SkyGuide.brightStars[2],
      SkyGuide.brightStars[3],
    ].indexed)
      () {
        final utc = time.add(Duration(minutes: i * 18));
        final target = SkyGuide.horizontal(star, latitude, longitude, utc);
        return Observation(
          id: '$station$i',
          observer: station,
          starId: star.name,
          method: 'Synthetic catalogue fixture',
          notes: '',
          observedUtc: utc,
          latitude: latitude,
          longitude: longitude,
          elevationM: 0,
          instrumentHeightM: 0,
          altitudeDeg: target.altitudeDeg,
          azimuthDeg: SkyGuide.wrap(target.azimuthDeg - (magnetic ? 24 : 0)),
          angularUncertaintyDeg: .1,
          positionUncertaintyM: 5,
          nakedEyeConfirmed: false,
          simulated: true,
          azimuthReference: magnetic ? 'magnetic' : 'true',
        );
      }(),
  ];
}

void main() {
  test('phone results preserve measured tilts when GPS changes', () {
    final source = readings('A', -33, 151, magnetic: true);
    final shifted = [
      for (final item in source)
        Observation.fromJson({
          ...item.toJson(),
          'latitude': 17,
          'longitude': -70,
          'elevationM': 5100,
          'positionUncertaintyM': 3000,
        }),
    ];
    final original = StationResultsFit.orientation(source)!;
    final changed = StationResultsFit.orientation(shifted)!;
    expect(original.tiltTo(changed), closeTo(0, 1e-9));
    expect(original.elevationResidualsDeg, everyElement(closeTo(0, 1e-6)));
  });

  test(
    'phone placement can report centres with an unresolved measured tilt',
    () {
      final results = StationResultsFit.solve(
        StationLayout.arrange([
          ...readings('A', 0, 0),
          ...readings('B', 0, 20),
          readings('C', 30, 10).first,
        ]),
      );
      expect(results.centresM, hasLength(3));
      expect(results.orientations[2], isNull);
      expect(results.spatialRmsM, closeTo(0, 1e-5));
    },
  );

  test('timestamped magnetic rays recover the local up direction', () {
    final fit = StationOrientation.fit(
      readings('A', -33, 151, magnetic: true),
    )!;
    final latitude = -33 * math.pi / 180;
    final longitude = 151 * math.pi / 180;
    final expected = SpatialVector(
      math.cos(latitude) * math.cos(longitude),
      math.cos(latitude) * math.sin(longitude),
      math.sin(latitude),
    );
    expect(fit.magnetic, isTrue);
    expect((fit.up - expected).length, lessThan(1e-8));
    expect(fit.residualsDeg, everyElement(lessThan(1e-5)));
  });

  test('fits relative 3D positions with mutually consistent GPS baselines', () {
    final fit = SpatialFit.solve(
      StationLayout.arrange([
        ...readings('A', 0, 0),
        ...readings('B', 0, 90, magnetic: true),
        ...readings('C', 45, 40),
      ]),
    );
    final centres = fit.centresM!;
    final trend = fit.groundAngleTrend!;
    expect(trend.spanM, greaterThan(9000000));
    expect(trend.angleDeg, closeTo(90, 4));
    expect(trend.rmsDeg, lessThan(4));
    expect(fit.baselineRmsM, lessThan(.01));
    expect(fit.bearingRmsDeg, lessThan(.00001));
    expect(
      (centres[1] - centres[0]).length,
      closeTo(6378137 * math.sqrt2, .01),
    );
    expect((centres[0] + centres[1] + centres[2]).length, lessThan(1e-8));
  });

  test('withholds a layout when the GPS baseline is unresolved', () {
    final fit = SpatialFit.solve(
      StationLayout.arrange([
        ...readings('A', 0, 0),
        ...readings('B', 0, .000001),
        ...readings('C', 45, 40),
      ]),
    );
    expect(fit.centresM, isNull);
    expect(fit.groundAngleTrend, isNull);
    expect(fit.unavailableReason, contains('GPS uncertainty'));
  });

  test('rejects repeated catalogue targets', () {
    final reading = readings('A', 0, 0).first;
    expect(StationOrientation.fit([reading, reading, reading]), isNull);
  });

  test('rejects 3D positions when only two stations are available', () {
    final fit = SpatialFit.solve(
      StationLayout.arrange([...readings('A', 0, 0), ...readings('B', 0, 90)]),
    );
    expect(fit.centresM, isNull);
    expect(fit.unavailableReason, contains('three stations'));
  });

  test('withholds positions when bearings leave a rotation freedom', () {
    final fit = SpatialFit.solve(
      StationLayout.arrange([
        ...readings('A', 0, 0),
        ...readings('B', 0, 20),
        ...readings('C', 0, 40),
      ]),
    );
    expect(fit.centresM, isNull);
    expect(fit.unavailableReason, contains('unresolved'));
  });

  testWidgets('Results shows the fitted workspace for a complete session', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ResultPlots(
              stations: StationLayout.arrange([
                ...readings('A', 0, 0),
                ...readings('B', 0, 90, magnetic: true),
                ...readings('C', 45, 40),
              ]),
              onCheckAgain: () {},
            ),
          ),
        ),
      ),
    );
    final workspace = find.text('Continue to 3D workspace');
    expect(find.text('Flat observations'), findsOneWidget);
    expect(find.text('Simulated observations'), findsOneWidget);
    expect(find.textContaining('Sirius ·'), findsOneWidget);
    await tester.ensureVisible(workspace);
    await tester.tap(workspace);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('Every phone builds the same picture')).dy,
      greaterThanOrEqualTo(0),
    );
    expect(find.textContaining('3D station fit'), findsOneWidget);
    expect(find.textContaining('Baseline RMS disagreement'), findsOneWidget);
    expect(find.text('3 fitted pairs'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
