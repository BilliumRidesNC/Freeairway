import 'package:flutter/material.dart';

class RouteSummaryMetrics extends StatelessWidget {
  const RouteSummaryMetrics({super.key, required this.distance, required this.ete, required this.fuel});
  final String distance, ete, fuel;

  Widget metric(String label, String value) => Expanded(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(label, style: const TextStyle(fontSize: 9.5, color: Colors.white54)),
          Text(value, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
        ]),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Row(children: [
    metric('DIST', distance),
    metric('ETE STILL', ete),
    metric('FUEL STILL', fuel),
  ]);
}
