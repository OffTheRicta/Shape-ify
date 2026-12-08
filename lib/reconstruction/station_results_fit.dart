import 'dart:math' as math;

import '../astronomy/sky.dart';
import '../measurement/observation.dart';
import 'chord_fit.dart';
import 'layout.dart';
import 'measured_ground.dart';
import 'spatial_fit.dart';

const _rad = math.pi / 180;

class StationResultsFit {
  final List<MeasuredGround?> orientations;
  final List<SpatialVector>? centresM;
  final List<SpatialVector>? displayAxes;
  final double? spatialRmsM, planarRmsM;
  final bool reflectionUnresolved;
  final String? unavailableReason;

  const StationResultsFit._(
    this.orientations, {
    this.centresM,
    this.displayAxes,
    this.spatialRmsM,
    this.planarRmsM,
    this.reflectionUnresolved = false,
    this.unavailableReason,
  });

  static final _catalog = {
    for (final star in SkyGuide.brightStars) star.name.toLowerCase(): star,
  };

  static SpatialVector? starDirection(Observation reading) {
    final star = _catalog[reading.starId.trim().toLowerCase()];
    if (star == null) return null;
    final ra =
        (star.raHours * 15 - SkyGuide.siderealDeg(reading.observedUtc)) * _rad;
    final dec = star.decDeg * _rad;
    return SpatialVector(
      math.cos(dec) * math.cos(ra),
      math.cos(dec) * math.sin(ra),
      math.sin(dec),
    );
  }

  static MeasuredGround? orientation(List<Observation> observations) {
    if (observations.length < 3) return null;
    final first = observations.first;
    final selected = <String, StarElevation>{};
    for (final reading in observations) {
      if (reading.simulated != first.simulated) return null;
      final direction = starDirection(reading);
      if (direction == null) continue;
      selected.putIfAbsent(
        reading.starId.trim().toLowerCase(),
        () => StarElevation(
          direction,
          reading.altitudeDeg,
          reading.angularUncertaintyDeg,
        ),
      );
    }
    return MeasuredGround.fit(selected.values.take(3).toList());
  }

  static StationResultsFit solve(List<StationPoint> stations) {
    final normals = List<MeasuredGround?>.unmodifiable(
      stations.map((s) => orientation(s.observations)),
    );
    StationResultsFit pending(String reason) =>
        StationResultsFit._(normals, unavailableReason: reason);
    if (stations.length < 3) {
      return pending('At least three stations are needed for a chord layout.');
    }
    final observations = stations.map((s) => s.observation).toList();
    final simulated = observations.first.simulated;
    if (stations.any(
      (s) => s.observations.any((o) => o.simulated != simulated),
    )) {
      return pending('Real and simulated readings require separate layouts.');
    }
    if (observations.any(
      (o) =>
          !o.latitude.isFinite ||
          !o.longitude.isFinite ||
          !o.elevationM.isFinite ||
          o.latitude.abs() > 90 ||
          o.longitude.abs() > 180 ||
          !o.positionUncertaintyM.isFinite ||
          o.positionUncertaintyM <= 0,
    )) {
      return pending(
        'One or more stations lack a usable GPS position and uncertainty.',
      );
    }
    final fixes = observations.map(SpatialFit.gpsDatumPoint).toList();
    final chords = <StationChord>[];
    for (var i = 0; i < fixes.length; i++) {
      for (var j = i + 1; j < fixes.length; j++) {
        final distance = (fixes[i] - fixes[j]).length;
        final uncertainty =
            observations[i].positionUncertaintyM +
            observations[j].positionUncertaintyM;
        if (distance <= uncertainty) {
          return pending(
            'Some stations are closer than their combined GPS uncertainty.',
          );
        }
        chords.add(StationChord(i, j, distance, uncertainty));
      }
    }
    final fit = ChordComparison.fit(stations.length, chords);
    if (fit == null) {
      return pending('The chord lengths leave station positions unresolved.');
    }

    // The GPS frame is applied after the scalar fit. It supplies the
    // orientation of the display and compares the two distance-equivalent faces.
    final [a, b, c] = fit.referenceStations;
    final along = (fixes[b] - fixes[a]).unit;
    final perpendicular = along.cross(fixes[c] - fixes[a]).unit;
    final across = perpendicular.cross(along);
    SpatialVector inDatum(SpatialVector point) =>
        along.scale(point.x) +
        across.scale(point.y) +
        perpendicular.scale(point.z);
    double registrationRms(List<SpatialVector> points) {
      var squareError = 0.0;
      for (var i = 0; i < fixes.length; i++) {
        final delta = inDatum(points[i] - points[a]) - (fixes[i] - fixes[a]);
        squareError += delta.dot(delta);
      }
      return math.sqrt(squareError / fixes.length);
    }

    final direct = fit.spatial.centres,
        reflected = fit.spatial.reflectedCentres;
    final directError = registrationRms(direct),
        reflectedError = registrationRms(reflected);
    final raw = directError <= reflectedError ? direct : reflected;
    final points = raw.map(inDatum).toList();
    final centroid = points.reduce((a, b) => a + b).scale(1 / points.length);
    final lat = observations[a].latitude * _rad;
    final lon = observations[a].longitude * _rad;
    final up = SpatialVector(
      math.cos(lat) * math.cos(lon),
      math.cos(lat) * math.sin(lon),
      math.sin(lat),
    );
    final east = SpatialVector(-math.sin(lon), math.cos(lon), 0);
    double rms(ChordLayout layout) => math.sqrt(
      layout.residualsMetres.fold(0.0, (sum, r) => sum + r * r) / chords.length,
    );
    final uncertainty = observations
        .map((o) => o.positionUncertaintyM)
        .reduce(math.max);
    return StationResultsFit._(
      normals,
      centresM: List.unmodifiable(points.map((p) => p - centroid)),
      displayAxes: List.unmodifiable([east, up.cross(east), up]),
      spatialRmsM: rms(fit.spatial),
      planarRmsM: rms(fit.planar),
      reflectionUnresolved:
          points.length > 3 &&
          (directError - reflectedError).abs() <= uncertainty,
    );
  }

  ({double spanM, double angleDeg, double rmsDeg})? get groundAngleTrend {
    final centres = centresM;
    if (centres == null) return null;
    final pairs = <({double distance, double angle})>[];
    for (var i = 0; i < centres.length; i++) {
      for (var j = i + 1; j < centres.length; j++) {
        if (orientations[i] == null || orientations[j] == null) continue;
        final distance = (centres[j] - centres[i]).length;
        final dot = orientations[i]!.up.dot(orientations[j]!.up);
        pairs.add((
          distance: distance,
          angle: math.acos(dot.clamp(-1.0, 1.0)) / _rad,
        ));
      }
    }
    if (pairs.isEmpty) return null;
    final span = pairs.map((pair) => pair.distance).reduce(math.max);
    if (span <= 0) return null;
    // Fit through the origin. Two normals at the same location have zero
    // modelled angular separation. Normalise baselines to the group span.
    var xy = 0.0, xx = 0.0;
    for (final pair in pairs) {
      final fraction = pair.distance / span;
      xy += fraction * pair.angle;
      xx += fraction * fraction;
    }
    final angle = xy / xx;
    final squaredError = pairs.fold(0.0, (sum, pair) {
      final residual = pair.angle - angle * pair.distance / span;
      return sum + residual * residual;
    });
    return (
      spanM: span,
      angleDeg: angle,
      rmsDeg: math.sqrt(squaredError / pairs.length),
    );
  }

  List<double?> get commonPlaneDifferencesDeg {
    final usable = orientations.whereType<MeasuredGround>().toList();
    final sum = usable.fold(SpatialVector.zero, (v, item) => v + item.up);
    if (usable.length < 2 || sum.length < 1e-9) {
      return List.filled(orientations.length, null);
    }
    final up = sum.unit;
    return [
      for (final item in orientations)
        if (item == null)
          null
        else
          math.atan2(item.up.cross(up).length, item.up.dot(up)) / _rad,
    ];
  }
}
