/// Date-based FAA NASR cycle check. This is not a live FAA status lookup.
enum DatabaseCurrency { unknown, preview, transition, withinCycle, expired }

DatabaseCurrency databaseCurrency(String? cycle, DateTime now) {
  if (cycle == null || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(cycle)) {
    return DatabaseCurrency.unknown;
  }
  final effective = DateTime.tryParse('${cycle}T00:00:00Z');
  if (effective == null || effective.toIso8601String().substring(0, 10) != cycle) {
    return DatabaseCurrency.unknown;
  }
  final today = now.toUtc();
  final end = effective.add(const Duration(days: 28));
  if (today.isBefore(effective)) return DatabaseCurrency.preview;
  if (!today.isBefore(end)) return DatabaseCurrency.expired;
  // The exact publication time is not established by a date-only manifest.
  if (today.isBefore(effective.add(const Duration(days: 1)))) {
    return DatabaseCurrency.transition;
  }
  return DatabaseCurrency.withinCycle;
}

String databaseCurrencyLabel(DatabaseCurrency currency) {
  switch (currency) {
    case DatabaseCurrency.unknown:
      return 'FAA cycle unknown';
    case DatabaseCurrency.preview:
      return 'FAA preview — not effective';
    case DatabaseCurrency.transition:
      return 'FAA cycle transition — verify';
    case DatabaseCurrency.withinCycle:
      return 'FAA cycle within date window';
    case DatabaseCurrency.expired:
      return 'FAA database expired';
  }
}
