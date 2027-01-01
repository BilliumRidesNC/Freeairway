import 'database_currency.dart';

enum WindowState {
  unknown('Dates unavailable'),
  future('Not yet effective'),
  transition('Cycle change day • verify'),
  active('Within dates'),
  soon('Expires within 7 days'),
  expired('Expired');
  const WindowState(this.label);
  final String label;
}

String utcLabel(DateTime value) =>
    '${value.toUtc().toIso8601String().substring(0,16).replaceFirst('T',' ')} UTC';

class DataWindow {
  final DateTime? start, end;
  final bool dateOnly;
  const DataWindow(this.start, this.end, {this.dateOnly = false});

  factory DataWindow.nasr(String? cycle) {
    if (databaseCurrency(cycle, DateTime.now()) == DatabaseCurrency.unknown) {
      return const DataWindow(null,null);
    }
    final day = DateTime.parse('${cycle}T00:00:00Z');
    return DataWindow(day, day.add(const Duration(days:28)), dateOnly:true);
  }

  WindowState at(DateTime now) {
    final a = start, b = end;
    if (a == null || b == null || !a.isBefore(b)) return WindowState.unknown;
    if (now.isBefore(a)) return WindowState.future;
    if (!now.isBefore(b)) return WindowState.expired;
    if (dateOnly && now.isBefore(a.add(const Duration(days:1)))) return WindowState.transition;
    if (b.difference(now) <= const Duration(days:7)) return WindowState.soon;
    return WindowState.active;
  }

  String dates(DateTime now) {
    if (at(now) == WindowState.unknown) return 'No verified dates';
    if (dateOnly) {
      return 'Cycle ${utcLabel(start!).substring(0,10)} • local cutoff ${utcLabel(end!)}';
    }
    return '${utcLabel(start!)} to ${utcLabel(end!)}';
  }
}

/// The clipboard report is built only from fixed labels, dates, counts and flags.
/// Never serialize app state, raw exception text or location identifiers.
class AlphaStatus {
  final DateTime now;
  final DataWindow nasr, airspace, charts;
  final DateTime? registry;
  final bool online, demo, packIssue, checking, routeError, saveError, tileError;
  final int installed, damaged, failedWx;
  final ({int targets, int added, int removed, int unresolved, int deferred})? wxScope;
  const AlphaStatus({this.wxScope,required this.now,required this.nasr,required this.airspace,
    required this.charts,required this.registry,required this.online,required this.demo,
    required this.packIssue,required this.checking,required this.routeError,
    required this.saveError,required this.tileError,required this.installed,
    required this.damaged,required this.failedWx});

  static const build = String.fromEnvironment('FA_BUILD',defaultValue:'local');
  static const revision = String.fromEnvironment('FA_REV',defaultValue:'unversioned');
  String get registryLabel => registry == null ? 'Unavailable' :
      '${utcLabel(registry!).substring(0,10)}${registry!.isAfter(now) ? " • future date" : ""}';
  Map<String,DataWindow> get windows => {
    'Airports & navaids':nasr, 'US static airspace':airspace, 'VFR sectionals':charts,
  };
  String get report => [
    'FreeAirway 2.23E • Android ground test • build $build • $revision',
    'Device clock ${utcLabel(now)}',
    for (final e in windows.entries)
      '${e.key} • ${e.value.at(now).label} • ${e.value.dates(now)}',
    'Registry snapshot • $registryLabel',
    'Online enabled $online • demo weather $demo',
    'Waypoint load issue $packIssue • chart verification pending $checking',
    'Optional charts installed $installed • damaged $damaged',
    'Route restore error $routeError • save error $saveError',
    'Map tile failure $tileError • failed station requests $failedWx',
    if (wxScope case final scope?)
      'METAR targets ${scope.targets} • deferred ${scope.deferred} • last target change '
      '+${scope.added} / -${scope.removed} • left failed or deferred ${scope.unresolved}',
  ].join('\n');
}
