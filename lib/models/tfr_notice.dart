import 'dart:convert';

import 'package:latlong2/latlong.dart';

/// Normalized ground-test data only. No state here establishes clearance.
enum TfrPhase {
  upcoming,
  withinWindow,
  betweenWindows,
  expired,
  uncertain,
  cancelled,
  replaced,
}

enum TfrTiming { fixed, estimatedEnd, event, unknown }

/// The simulator uses whole UTC seconds. DateTime.parse alone rolls invalid
/// dates (e.g. February 30) into the following month.
DateTime tfrUtc(Object? value) {
  if (value is String && value.length == 20 && value.endsWith('Z')) {
    final time = DateTime.tryParse(value);
    if (time != null &&
        time.isUtc &&
        time.toIso8601String() == '${value.substring(0, 19)}.000Z') {
      return time;
    }
  }
  throw const FormatException('Expected a valid UTC instant');
}

String tfrField(Object? value) {
  if (value is String && value.trim().isNotEmpty) return value;
  throw const FormatException('Missing notice field');
}

typedef TfrWindow = ({DateTime start, DateTime end});

/// Basic coordinate checks only. Topology and route review belong to IV-4C.3C.
sealed class TfrShape {
  static LatLng? _point(Object? pair) {
    if (pair case [num lon, num lat]) {
      if (lon.abs() <= 180 && lat.abs() <= 90) {
        return LatLng(lat.toDouble(), lon.toDouble());
      }
    }
    return null;
  }

  static TfrShape? read(Object? geometry) {
    if (geometry is! Map) return null;
    if (geometry['type'] == 'Circle') {
      final center = _point(geometry['center']);
      final radius = geometry['radiusNm'];
      if (center != null && radius is num && radius.isFinite && radius > 0) {
        return TfrCircle(center, radius.toDouble());
      }
    } else if (geometry['type'] == 'Polygon') {
      // Never discard holes or extra components to make a shape fit.
      final rings = geometry['coordinates'];
      if (rings is! List || rings.length != 1 || rings.first is! List) {
        return null;
      }
      final points = <LatLng>[];
      for (final pair in rings.first as List) {
        final point = _point(pair);
        if (point == null) return null;
        points.add(point);
      }
      if (points.length >= 4 &&
          points.first == points.last &&
          points.toSet().length >= 3) {
        return TfrPolygon(List.unmodifiable(points));
      }
    }
    return null;
  }
}

final class TfrCircle extends TfrShape {
  final LatLng center;
  final double radiusNm;
  TfrCircle(this.center, this.radiusNm);
}

final class TfrPolygon extends TfrShape {
  final List<LatLng> ring;
  TfrPolygon(this.ring);
}

class TfrNotice {
  final String id, text, lower, upper, applicability, exceptions;
  final DateTime issued;
  final TfrTiming timing;
  final List<TfrWindow> windows;
  final TfrShape? shape;

  // Preserve unrecognized components and the original schedule description.
  final String sourceJson;

  TfrNotice._(this.id, this.issued, this.text, this.lower, this.upper,
      this.applicability, this.exceptions, this.timing, this.windows,
      this.shape, this.sourceJson);

  factory TfrNotice.fromSimulation(Map<String, dynamic> row) {
    final timing = switch (row['timing']) {
      'fixed' => TfrTiming.fixed,
      'estimatedEnd' => TfrTiming.estimatedEnd,
      'event' => TfrTiming.event,
      _ => TfrTiming.unknown,
    };
    final windows = <TfrWindow>[];
    final intervals = row['windows'];
    if (intervals is! List) throw const FormatException('Missing schedule');
    for (final interval in intervals) {
      if (interval is! Map) throw const FormatException('Invalid window');
      final start = tfrUtc(interval['start']);
      final end = tfrUtc(interval['end']);
      if (!start.isBefore(end) ||
          (windows.isNotEmpty && start.isBefore(windows.last.end))) {
        throw const FormatException('Invalid or overlapping UTC windows');
      }
      windows.add((start: start, end: end));
    }
    if (windows.isEmpty &&
        (timing == TfrTiming.fixed || timing == TfrTiming.estimatedEnd)) {
      throw const FormatException('Missing effective window');
    }
    return TfrNotice._(
      tfrField(row['id']),
      tfrUtc(row['issued']),
      tfrField(row['text']),
      tfrField(row['lower']),
      tfrField(row['upper']),
      tfrField(row['applicability']),
      tfrField(row['exceptions']),
      timing,
      List.unmodifiable(windows),
      TfrShape.read(row['geometry']),
      jsonEncode(row),
    );
  }

  /// Evaluate on every read, even when the feed stops. A time window alone
  /// cannot establish activity, applicability or a safe route.
  TfrPhase phaseAt(DateTime instant) {
    if (timing == TfrTiming.event || timing == TfrTiming.unknown ||
        instant.isBefore(issued)) {
      return TfrPhase.uncertain;
    }
    if (instant.isBefore(windows.first.start)) return TfrPhase.upcoming;
    for (final window in windows) {
      if (instant.isBefore(window.start)) return TfrPhase.betweenWindows;
      if (instant.isBefore(window.end)) return TfrPhase.withinWindow;
    }
    return timing == TfrTiming.fixed ? TfrPhase.expired : TfrPhase.uncertain;
  }
}
