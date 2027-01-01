import 'dart:async';
import 'dart:convert';

import '../models/tfr_notice.dart';

enum TfrSync {
  unavailable,
  loading,
  simulated,
  partial,
  invalid,
  stale,
  outOfOrder,
  timeout,
  failed,
}

/// A cumulative, ordered simulator journal for one fixed coverage scope.
/// Missing IDs are never cancellations. Only explicit changes retire a notice.
class TfrJournal {
  final DateTime asOf;
  final List<String> events;
  final Map<String, TfrNotice> notices;
  final Map<String, String> replacements;
  final Map<String, String> cancellations;
  final bool incomplete;

  TfrJournal._(this.asOf, this.events, this.notices, this.replacements,
      this.cancellations, this.incomplete);

  TfrPhase? phaseAt(String id, DateTime instant) {
    if (instant.isBefore(asOf)) return TfrPhase.uncertain;
    if (cancellations.containsKey(id)) return TfrPhase.cancelled;
    if (replacements.containsKey(id)) return TfrPhase.replaced;
    return notices[id]?.phaseAt(instant);
  }

  static TfrJournal _read(DateTime asOf, List rows) {
    final events = <String>[];
    final notices = <String, TfrNotice>{};
    final replacements = <String, String>{};
    final cancellations = <String, String>{};
    bool open(String key) => notices.containsKey(key) &&
        !replacements.containsKey(key) && !cancellations.containsKey(key);
    DateTime? previous;
    for (final row in rows) {
      if (row is! Map<String, dynamic> || row['sequence'] is! int ||
          row['sequence'] != events.length + 1) {
        throw const FormatException('Non-contiguous journal');
      }
      final id = tfrField(row['id']);
      final issued = tfrUtc(row['issued']);
      final text = tfrField(row['text']);
      if (id.trim() != id || issued.isAfter(asOf) ||
          (previous != null && issued.isBefore(previous))) {
        throw const FormatException('Invalid identity or publication order');
      }
      previous = issued;
      events.add(jsonEncode(row));
      final action = row['action'];
      if (action != 'replace' && row.containsKey('replaces')) {
        throw const FormatException('Unexpected replacement target');
      }
      switch (action) {
        case 'cancel':
          if (!open(id)) throw const FormatException('Unknown cancellation');
          cancellations[id] = text;
          continue;
        case 'amend':
          if (!open(id)) throw const FormatException('Unknown amendment');
        case 'issue':
        case 'replace':
          if (notices.containsKey(id)) {
            throw const FormatException('Duplicate notice identity');
          }
          if (action == 'replace') {
            final original = tfrField(row['replaces']);
            if (!open(original)) {
              throw const FormatException('Unknown replacement target');
            }
            replacements[original] = id;
          }
        default:
          throw const FormatException('Unknown notice action');
      }
      notices[id] = TfrNotice.fromSimulation(row);
    }
    final incomplete = notices.values.any((n) => open(n.id) && (n.shape == null ||
        n.timing == TfrTiming.unknown || n.applicability.trim().toLowerCase() == 'unknown'));
    return TfrJournal._(asOf, List.unmodifiable(events),
        Map.unmodifiable(notices), Map.unmodifiable(replacements),
        Map.unmodifiable(cancellations), incomplete);
  }

  bool _extends(TfrJournal old) {
    if (asOf.isBefore(old.asOf) || events.length < old.events.length ||
        (asOf == old.asOf && events.length != old.events.length)) {
      return false;
    }
    for (var i = 0; i < old.events.length; i++) {
      if (events[i] != old.events[i]) return false;
    }
    return true;
  }
}

/// Deliberately has no HTTP client, credentials, live mode or verified state.
/// All timeouts and age limits are injected simulation parameters.
class SimulatedTfrFeed {
  final Future<String> Function() retrieve;
  final DateTime Function() clock;
  final Duration maxAge, timeout;
  final String scope;

  SimulatedTfrFeed({
    required this.retrieve,
    required this.clock,
    required this.maxAge,
    required this.timeout,
    required this.scope,
  }) {
    if (scope.trim().isEmpty || maxAge <= Duration.zero ||
        timeout <= Duration.zero) {
      throw ArgumentError('Invalid simulation configuration');
    }
  }

  int _generation = 0;
  TfrSync _status = TfrSync.unavailable;
  TfrJournal? _lastComplete;
  TfrJournal? get lastComplete => _lastComplete;

  // Partial results may add information but cannot retire known notices.
  DateTime? _latestSource;
  int _seenRows = 0;
  TfrJournal? _partial;
  TfrJournal? get partial => _partial;
  List<String> _reviewText = const [];
  List<String> get reviewText => _reviewText;

  TfrSync get status {
    final cached = _lastComplete;
    if (_status == TfrSync.simulated && cached != null) {
      final age = clock().difference(cached.asOf);
      if (age.isNegative || age >= maxAge) return TfrSync.stale;
    }
    return _status;
  }

  Future<void> refresh() async {
    final request = ++_generation;
    _status = TfrSync.loading;
    try {
      final body = await retrieve().timeout(timeout);
      if (request != _generation) return;
      _status = _apply(jsonDecode(body));
    } on TimeoutException {
      if (request == _generation) _status = TfrSync.timeout;
    } on FormatException {
      if (request == _generation) _status = TfrSync.invalid;
    } on Exception {
      if (request == _generation) _status = TfrSync.failed;
    }
  }

  TfrSync _apply(Object? value) {
    if (value is! Map || value['format'] != 'freeairway-sim-tfr-v1' ||
        value['scope'] != scope || value['events'] is! List) {
      return TfrSync.invalid;
    }
    final asOf = tfrUtc(value['asOf']);
    final age = clock().difference(asOf);
    if (age.isNegative || age >= maxAge) return TfrSync.stale;
    final prior = _lastComplete;
    final latest = _latestSource;
    if (latest != null && asOf.isBefore(latest)) {
      return TfrSync.outOfOrder;
    }
    final rows = value['events'] as List;
    // A failure at a newer source time cannot be resolved by replaying an
    // older complete response or dropping the new events from the journal.
    _latestSource = asOf;
    if (rows.length > _seenRows) _seenRows = rows.length;
    final readable = <String>[
      for (final row in rows)
        if (row is Map && row['text'] is String) row['text'] as String,
    ];
    final TfrJournal candidate;
    try {
      candidate = TfrJournal._read(asOf, rows);
    } on FormatException {
      _reviewText = List.unmodifiable({..._reviewText, ...readable});
      rethrow;
    }
    final pending = _partial;
    if (rows.length < _seenRows ||
        (prior != null && !candidate._extends(prior)) ||
        (pending != null &&
            !pending.notices.keys.every(candidate.notices.containsKey))) {
      return TfrSync.outOfOrder;
    }
    if (value['complete'] != true || value['count'] is! int ||
        value['count'] != rows.length || candidate.incomplete) {
      _partial = candidate;
      _reviewText = List.unmodifiable({..._reviewText, ...readable});
      return TfrSync.partial;
    }
    _lastComplete = candidate;
    _partial = null;
    _reviewText = const [];
    return TfrSync.simulated;
  }
}
