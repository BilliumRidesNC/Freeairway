/// Technical input envelope, not aircraft performance limits, certification,
/// or a recommendation. Values outside this broad envelope are unavailable.
const minCruiseTasKt = .01;
const maxCruiseTasKt = 2000.0;
const minCruiseGph = .01;
const maxCruiseGph = 10000.0;
const maxManualWindKt = 500.0;

bool validCruiseTas(double? v) =>
    v != null && v.isFinite && v >= minCruiseTasKt && v <= maxCruiseTasKt;
bool validCruiseRate(double? v) =>
    v != null && v.isFinite && v >= minCruiseGph && v <= maxCruiseGph;
bool validManualWindSpeed(double? v) =>
    v != null && v.isFinite && v >= 0 && v <= maxManualWindKt;

/// Reject underflow masquerading as explicit zero, including allowances.
double? parsePlanningNumber(String raw) {
  final input = raw.trim();
  final value = double.tryParse(input);
  if (value == null || !value.isFinite) return null;
  if (value == 0 && RegExp(r'[1-9]').hasMatch(input.split(RegExp('[eE]')).first)) {
    return null;
  }
  return value;
}
