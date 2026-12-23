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
