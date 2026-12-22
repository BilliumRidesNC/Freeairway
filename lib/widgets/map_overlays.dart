import 'package:flutter/material.dart';

/// Keep the right-side map controls below the actual search field, even when
/// the warning wraps or system text scaling changes its height.
class MapHeaderLayout extends StatelessWidget {
  const MapHeaderLayout({
    super.key,
    this.warning,
    required this.search,
    this.tapHint,
    required this.controls,
  });

  final Widget? warning;
  final Widget search;
  final Widget? tapHint;
  final Widget controls;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (warning != null) warning!,
          search,
          const SizedBox(height: 8),
          Flexible(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: tapHint ?? const SizedBox.shrink()),
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: SingleChildScrollView(
                    primary: false,
                    child: controls,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Flutter now keeps snackbars with actions visible by default. Explicitly
/// opt into timeout while preserving both Undo and a manual close affordance.
SnackBar routeEditSnackBar({
  required String message,
  required VoidCallback onUndo,
  Duration duration = const Duration(seconds: 3),
}) {
  return SnackBar(
    content: Text(message, style: const TextStyle(color: Colors.white)),
    backgroundColor: const Color(0xFF101820),
    action: SnackBarAction(
      label: 'UNDO',
      textColor: const Color(0xFF00E5FF),
      onPressed: onUndo,
    ),
    duration: duration,
    persist: false,
    showCloseIcon: true,
    closeIconColor: Colors.white70,
  );
}
