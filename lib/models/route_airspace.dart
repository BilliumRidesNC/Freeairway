import 'dart:math' as math;
import 'package:latlong2/latlong.dart';
import 'airspace_pack.dart';

/// Ground-test only: intersections of the displayed Web Mercator route and
/// full-resolution projected FAA rings. Not an operational trajectory.
enum RouteCoverage { withinRegion, partial, outside, unsupported }
enum AltitudeAssessment { possibleOverlap, outsideReportedMsl, unresolved, exclusion }

class AirspaceEncounter {
  final String name, airspaceClass, lower, upper, hours, remarks;
  final bool exclusion;
  final List<List<LatLng>> spans;
  AirspaceEncounter(AirspaceFeature feature, this.spans)
      : name = feature.name, airspaceClass = feature.airspaceClass,
        lower = feature.lower, upper = feature.upper, hours = feature.hours,
        remarks = feature.remarks, exclusion = feature.exclusion;

  AltitudeAssessment assess(double? feetMsl) {
    if (exclusion) return AltitudeAssessment.exclusion;
    if (feetMsl == null || !feetMsl.isFinite || feetMsl < 0) {
      return AltitudeAssessment.unresolved;
    }
    final floor = _msl(lower);
    final ceiling = _msl(upper, allowUnlimited: true);
    // A known upper or lower bound can rule out an overlap only when both
    // bounds are resolved. SFC is not zero MSL; no terrain or pressure model.
    if (floor == null || ceiling == null || floor > ceiling) {
      return AltitudeAssessment.unresolved;
    }
    return feetMsl < floor || feetMsl > ceiling
        ? AltitudeAssessment.outsideReportedMsl
        : AltitudeAssessment.possibleOverlap; // Treat exact limits conservatively.
  }
}

double? _msl(String label, {bool allowUnlimited = false}) {
  final parts = label.split(' • ');
  if (parts.length > 2 ||
      (parts.length == 2 && !{'inclusive', 'exclusive'}.contains(parts[1]))) {
    return null;
  }
  if (allowUnlimited && parts.first == 'Unlimited') return double.infinity;
  final match = RegExp(r'^(\d+(?:\.\d+)?) FT MSL$').firstMatch(parts.first);
  final number = match == null ? null : double.tryParse(match[1]!);
  return number != null && number.isFinite ? number : null;
}

class LegAirspaceReview {
  final RouteCoverage coverage;
  final List<AirspaceEncounter> encounters;
  const LegAirspaceReview(this.coverage, this.encounters);
}

class RouteAirspaceRequest {
  final AirspacePack pack;
  final List<LatLng> points;
  const RouteAirspaceRequest(this.pack, this.points);
}

const _eps = 1e-10;
const _radians = math.pi / 180;
class _P {
  final double x, y;
  const _P(this.x, this.y);
  _P operator -(_P b) => _P(x - b.x, y - b.y);
  _P at(_P b, double t) => _P(x + (b.x-x)*t, y + (b.y-y)*t);
  double cross(_P b) => x*b.y - y*b.x;
  double dot(_P b) => x*b.x + y*b.y;
}

_P _project(LatLng p) {
  final lat = p.latitude.clamp(-85.05112878, 85.05112878) * _radians;
  return _P(p.longitude * _radians, math.log(math.tan(math.pi/4 + lat/2)));
}
LatLng _unproject(_P p) =>
    LatLng((2*math.atan(math.exp(p.y))-math.pi/2)/_radians, p.x/_radians);

/// Intersect a segment with an inclusive rectangular coverage envelope.
(double, double)? _clip(_P a, _P b, _P sw, _P ne) {
  var lo = 0.0, hi = 1.0;
  final d = b-a;
  for (final pair in [(-d.x, a.x-sw.x), (d.x, ne.x-a.x),
                       (-d.y, a.y-sw.y), (d.y, ne.y-a.y)]) {
    final (p, q) = pair;
    if (p.abs() <= _eps) {
      if (q < -_eps) return null;
    } else {
      final t = q/p;
      if (p < 0) {
        lo = math.max(lo,t);
      } else {
        hi = math.min(hi,t);
      }
      if (lo > hi) return null;
    }
  }
  return (lo,hi);
}

bool _onEdge(_P p, _P a, _P b) {
  final d = b-a, v = p-a;
  final length2 = d.dot(d);
  if (length2 <= _eps*_eps) return v.dot(v) <= _eps*_eps;
  return d.cross(v).abs() <= _eps*math.sqrt(length2) &&
      v.dot(d) >= -_eps*math.sqrt(length2) &&
      v.dot(d) <= length2 + _eps*math.sqrt(length2);
}

// 0 outside, 1 interior, 2 boundary.
int _ringLocation(_P p, List<_P> ring) {
  var inside = false;
  for (var i=1; i<ring.length; i++) {
    final a=ring[i-1], b=ring[i];
    if (_onEdge(p,a,b)) return 2;
    if ((a.y>p.y)!=(b.y>p.y) &&
        p.x < (b.x-a.x)*(p.y-a.y)/(b.y-a.y)+a.x) inside=!inside;
  }
  return inside ? 1 : 0;
}

bool _inPolygon(_P p, List<List<_P>> rings) {
  final outer = _ringLocation(p, rings.first);
  if (outer == 0) return false;
  if (outer == 2) return true;
  for (final ring in rings.skip(1)) {
    final hole = _ringLocation(p, ring);
    if (hole == 2) return true; // boundary contact is a review item
    if (hole == 1) return false;
  }
  return true;
}

void _edgeCuts(_P a, _P b, _P c, _P d, List<double> cuts) {
  final r=b-a, s=d-c, w=c-a;
  final rr=r.dot(r), ss=s.dot(s);
  if (rr <= _eps*_eps) return;
  final cross=r.cross(s);
  if (cross.abs() <= 1e-12*math.sqrt(rr*ss)) {
    if (w.cross(r).abs() <= _eps*math.sqrt(rr)) {
      for (final t in [w.dot(r)/rr, (d-a).dot(r)/rr]) {
        if (t >= -_eps && t <= 1+_eps) cuts.add(t.clamp(0.0,1.0).toDouble());
      }
    }
    return;
  }
  final t=w.cross(s)/cross, u=w.cross(r)/cross;
  if (t >= -_eps && t <= 1+_eps && u >= -_eps && u <= 1+_eps) {
    cuts.add(t.clamp(0.0,1.0).toDouble());
  }
}

List<List<LatLng>> _intersect(_P a, _P b, List<List<_P>> rings) {
  final cuts = <double>[0,1];
  for (final ring in rings) {
    for (var i=1;i<ring.length;i++) {
      _edgeCuts(a,b,ring[i-1],ring[i],cuts);
    }
  }
  cuts.sort();
  final distinct = <double>[];
  for (final t in cuts) {
    if (distinct.isEmpty || t-distinct.last > _eps) distinct.add(t);
  }
  final result = <List<LatLng>>[];
  final covered = <double>[];
  for (var i=1;i<distinct.length;i++) {
    final lo=distinct[i-1], hi=distinct[i];
    if (_inPolygon(a.at(b,(lo+hi)/2),rings)) {
      result.add([_unproject(a.at(b,lo)),_unproject(a.at(b,hi))]);
      covered.addAll([lo,hi]);
    }
  }
  // Retain isolated tangent contacts, including at leg endpoints.
  for (final t in distinct) {
    if (!covered.contains(t) && _inPolygon(a.at(b,t),rings)) {
      final p = _unproject(a.at(b,t));
      result.add([p,p]);
    }
  }
  return result;
}

/// Suitable for Flutter compute on a background isolate. Review all B/C/D
/// classes regardless of display filters. Coverage is never a clearance.
List<LegAirspaceReview> reviewRouteAirspace(RouteAirspaceRequest request) {
  final pack=request.pack, points=request.points;
  final sw=_project(LatLng(pack.bounds[1],pack.bounds[0]));
  final ne=_project(LatLng(pack.bounds[3],pack.bounds[2]));
  final projected = [
    for (final feature in pack.features)
      [for (final poly in feature.polygons)
        [for (final ring in poly) ring.map(_project).toList()]]
  ];
  final result=<LegAirspaceReview>[];
  for (var i=1;i<points.length;i++) {
    final start=points[i-1], end=points[i];
    if (!start.longitude.isFinite || !end.longitude.isFinite ||
        !start.latitude.isFinite || !end.latitude.isFinite ||
        start.latitude.abs()>85 || end.latitude.abs()>85 ||
        start.longitude.abs()>180 || end.longitude.abs()>180 ||
        (start.longitude-end.longitude).abs()>180) {
      result.add(const LegAirspaceReview(RouteCoverage.unsupported, []));
      continue;
    }
    final a=_project(start), b=_project(end);
    final clip=_clip(a,b,sw,ne);
    if (clip==null) {
      result.add(const LegAirspaceReview(RouteCoverage.outside, []));
      continue;
    }
    final (lo,hi)=clip;
    final coverage=pack.covers(start)&&pack.covers(end)
        ? RouteCoverage.withinRegion : RouteCoverage.partial;
    final ca=a.at(b,lo), cb=a.at(b,hi);
    final encounters=<AirspaceEncounter>[];
    for (var j=0;j<pack.features.length;j++) {
      final spans=<List<LatLng>>[];
      for (final rings in projected[j]) {
        spans.addAll(_intersect(ca,cb,rings));
      }
      if (spans.isNotEmpty) encounters.add(AirspaceEncounter(pack.features[j],spans));
    }
    result.add(LegAirspaceReview(coverage,encounters));
  }
  return result;
}
