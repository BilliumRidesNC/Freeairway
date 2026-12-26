import 'package:flutter/material.dart';
import '../models/airport_visibility.dart';

class AirportVisibilityControls extends StatefulWidget {
  const AirportVisibilityControls({super.key, required this.initial,
    required this.onChanged});
  final AirportVisibility initial;
  final ValueChanged<AirportVisibility> onChanged;

  @override
  State<AirportVisibilityControls> createState() => _AirportVisibilityControlsState();
}

class _AirportVisibilityControlsState extends State<AirportVisibilityControls> {
  late AirportVisibility _value = widget.initial;
  void _set(AirportVisibility value) {
    setState(() => _value = value);
    widget.onChanged(value);
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('AIRPORT VISIBILITY', style: TextStyle(fontSize: 12,
        fontWeight: FontWeight.bold, color: Colors.white54)),
      const Text('Interactive markers only. Search, official chart symbols, route and selected waypoints stay available.',
        style: TextStyle(fontSize: 11, color: Colors.white70)),
      for (final type in AirportType.values)
        CheckboxListTile(
          dense: true,
          title: Text(type.label),
          value: _value.types.contains(type),
          onChanged: (checked) {
            final types = Set<AirportType>.of(_value.types);
            if (checked == true) { types.add(type); } else { types.remove(type); }
            _set(AirportVisibility(types, smartLabels: _value.smartLabels));
          },
        ),
      SwitchListTile(
        dense: true, title: const Text('Smart marker density'),
        subtitle: const Text('Zoom in for more airports and navaids. Route and selected markers always stay visible.'),
        value: _value.smartLabels,
        onChanged: (value) => _set(AirportVisibility(_value.types, smartLabels: value)),
      ),
      Wrap(spacing: 8, children: [
        OutlinedButton(onPressed: () => _set(AirportVisibility.defaults()),
          child: const Text('Restore defaults')),
        OutlinedButton(onPressed: () => _set(AirportVisibility(AirportType.values,
          smartLabels: _value.smartLabels)), child: const Text('Show all airports')),
      ]),
    ],
  );
}
