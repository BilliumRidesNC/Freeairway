import 'package:flutter/material.dart';

/// Stateful within the layer sheet: changes apply immediately to the map,
/// but the modal route is never dismissed by a filter toggle.
class AirspaceLayerControls extends StatefulWidget {
  final bool available;
  final bool enabled;
  final Set<String> classes;
  final ValueChanged<bool> onEnabledChanged;
  final ValueChanged<Set<String>> onClassesChanged;

  const AirspaceLayerControls({
    super.key,
    required this.available,
    required this.enabled,
    required this.classes,
    required this.onEnabledChanged,
    required this.onClassesChanged,
  });

  @override
  State<AirspaceLayerControls> createState() => _AirspaceLayerControlsState();
}

class _AirspaceLayerControlsState extends State<AirspaceLayerControls> {
  late bool _enabled = widget.enabled;
  late Set<String> _classes = Set.of(widget.classes);

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('AIRSPACE OVERLAY', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white54)),
      SwitchListTile(
        title: const Text('FAA vector airspace (preview)'),
        subtitle: Text(widget.available
            ? 'Regional B/C/D only • offline • ground test'
            : 'Airspace pack unavailable in this build'),
        value: _enabled,
        onChanged: !widget.available ? null : (value) {
          setState(() => _enabled = value);
          widget.onEnabledChanged(value);
        },
      ),
      if (_enabled) ...[
        for (final entry in [('B', 'Class B — solid blue'), ('C', 'Class C — solid magenta'), ('D', 'Class D — dashed blue')])
          CheckboxListTile(
            dense: true,
            title: Text(entry.$2, style: TextStyle(
              color: entry.$1 == 'C' ? const Color(0xFFCF62B4) : const Color(0xFF4D9BFF),
            )),
            value: _classes.contains(entry.$1),
            onChanged: !widget.available ? null : (enabled) {
              setState(() {
                if (enabled == true) {
                  _classes.add(entry.$1);
                } else {
                  _classes.remove(entry.$1);
                }
              });
              widget.onClassesChanged(Set.of(_classes));
            },
          ),
        const Text('Gray dotted line: regional selection envelope. Amber dotted: exclusion record. Class E and special-use airspace not included. Verify official FAA information.', style: TextStyle(fontSize: 11, color: Colors.amberAccent)),
      ],
    ],
  );
}
