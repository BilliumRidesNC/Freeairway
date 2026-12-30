import 'package:flutter/material.dart';

import '../models/planning_numbers.dart';
import '../models/aircraft_planning.dart';

/// External changes bump revision; user keystrokes do not remount the field.
class CruiseInputs extends StatelessWidget {
  final AircraftPlanning planning;
  final int revision;
  final bool enabled;
  final ValueChanged<double?> onTasChanged, onRateChanged;
  final VoidCallback onConfirm;

  const CruiseInputs({super.key, required this.planning, required this.revision,
    required this.enabled, required this.onTasChanged, required this.onRateChanged, required this.onConfirm});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      // Keep the ancestors and position of both editors stable. Inserting a
      // warning above this unkeyed row can replace the active text input.
      if (planning.book.active == null)
        const Text('Custom cruise assumptions • enter aircraft-specific values.',
            style: TextStyle(fontSize: 11, color: Colors.white70)),
      const Text('Technical input range: 0.01–2000 KTAS / 0.01–10000 GPH; not aircraft limits.',
        style: TextStyle(fontSize: 10, color: Colors.white70)),
      Row(children: [
        Expanded(child: TextFormField(
          key: ValueKey('cruise-ktas-$revision'),
          enabled: enabled, initialValue: planning.ktas?.toString() ?? '',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'KTAS', isDense: true, border: OutlineInputBorder()),
          onChanged: (v) => onTasChanged(parsePlanningNumber(v)),
        )),
        const SizedBox(width: 10),
        Expanded(child: TextFormField(
          key: ValueKey('cruise-gph-$revision'),
          enabled: enabled, initialValue: planning.gph?.toString() ?? '',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'GPH', isDense: true, border: OutlineInputBorder()),
          onChanged: (v) => onRateChanged(parsePlanningNumber(v)),
        )),
      ]),
      if (planning.needsReview) ...[
        const SizedBox(height: 6),
        const Text('Unconfirmed cruise inputs. Check KTAS and GPH for this aircraft. '
          'Estimates are withheld until you confirm both values or apply profile defaults.',
          style: TextStyle(fontSize: 11, color: Colors.amberAccent)),
        OutlinedButton(
          onPressed: enabled && validCruiseTas(planning.ktas) && validCruiseRate(planning.gph)
              ? onConfirm : null,
          child: const Text('Confirm both cruise inputs'),
        ),
      ],
    ],
  );
}
