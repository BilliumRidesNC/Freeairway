/// Region switches are geographic discovery preferences. DC is an explicit
/// companion to Virginia because the FAA assigns IAD/DCA to DC.
Set<String> effectiveRegionStates(Iterable<String> selected, Iterable<String> available) {
  final known = available.toSet();
  final result = selected.toSet();
  if (result.contains('VA') && known.contains('DC')) result.add('DC');
  return result;
}

bool regionIsRequired(String state, Set<String> selected, Iterable<String> available) =>
    state == 'DC' && selected.contains('VA') && available.contains('DC');

/// Keep the last custom selection when the nationwide override is active.
class RegionSelection {
  final Set<String> available;
  final Set<String> custom;
  final bool all;
  RegionSelection._(this.available, this.custom, this.all);

  factory RegionSelection.restore(Iterable<String> states, Iterable<String> saved) {
    final known = states.toSet();
    final chosen = saved.map((s) => s.toUpperCase()).where(known.contains).toSet();
    if (known.isNotEmpty && (chosen.isEmpty ||
        effectiveRegionStates(chosen, known).containsAll(known))) {
      return RegionSelection._(known, {known.contains('NC') ? 'NC' : known.first},
          chosen.isNotEmpty || saved.contains('@all'));
    }
    return RegionSelection._(known, chosen, saved.contains('@all'));
  }

  Set<String> get enabled => all ? available : effectiveRegionStates(custom, available);
  List<String> get saved => [if (all) '@all', ...custom];

  RegionSelection toggleAll(bool value) => RegionSelection._(available, custom, value);

  RegionSelection toggle(String state, bool value) {
    final next = Set<String>.of(all ? available : custom);
    if (!available.contains(state) || regionIsRequired(state, next, available)) return this;
    if (value) {
      next.add(state);
    } else {
      next.remove(state);
    }
    if (next.isEmpty) return this;
    if (effectiveRegionStates(next, available).containsAll(available)) return toggleAll(true);
    return RegionSelection._(available, next, false);
  }
}
