import 'package:flutter/material.dart';
import '../models/region_selection.dart';

class RegionControls extends StatefulWidget {
  final RegionSelection initial;
  final Map<String, String> descriptions;
  final ValueChanged<RegionSelection> onChanged;
  const RegionControls({super.key, required this.initial, required this.descriptions,
    required this.onChanged});

  @override
  State<RegionControls> createState() => _RegionControlsState();
}

class _RegionControlsState extends State<RegionControls> {
  late RegionSelection selection = widget.initial;

  void update(RegionSelection next) {
    setState(() => selection = next);
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = selection.enabled;
    final states = selection.available;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SwitchListTile(
        title: Text(states.length == 51 ? 'All States' : 'All available regions'),
        subtitle: Text('Airports and navaids • ${enabled.length} of ${states.length} regions'
            '${states.contains("DC") ? " including DC" : ""}'),
        value: selection.all,
        onChanged: (value) => update(selection.toggleAll(value)),
      ),
      const Text('Close to apply changes. Turning off All States restores your previous selection.',
          style: TextStyle(fontSize: 12, color: Colors.white70)),
      for (final state in states)
        SwitchListTile(
          key: ValueKey('region-$state'),
          dense: true,
          title: Text(state == 'DC' ? 'DC / Washington' : state),
          subtitle: Text('${widget.descriptions[state] ?? ""}'
              '${regionIsRequired(state, enabled, states) ? " • Included with VA" : ""}'),
          value: enabled.contains(state),
          onChanged: regionIsRequired(state, enabled, states) ||
              (!selection.all && selection.custom.length == 1 && selection.custom.contains(state))
              ? null : (value) => update(selection.toggle(state, value)),
        ),
    ]);
  }
}
