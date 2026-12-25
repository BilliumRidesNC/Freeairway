import 'package:flutter/material.dart';

/// One inline action, never a stack of tile error snackbars.
class ChartPrompt extends StatelessWidget {
  const ChartPrompt({super.key, required this.message, required this.label,
    required this.onAction, required this.onClose});

  final String message, label;
  final VoidCallback onAction, onClose;

  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xF5101820),
    borderRadius: BorderRadius.circular(10),
    child: Row(children: [
      const SizedBox(width: 10),
      Expanded(flex: 3, child: Text(message,
          style: const TextStyle(fontSize: 12, color: Colors.amberAccent))),
      Flexible(flex: 2, child: TextButton(
        style: TextButton.styleFrom(foregroundColor: Colors.cyanAccent),
        onPressed: onAction, child: Text(label, textAlign: TextAlign.center),
      )),
      IconButton(tooltip: 'Dismiss map notice', onPressed: onClose,
          icon: const Icon(Icons.close, color: Colors.white70, size: 17)),
    ]),
  );
}
