import 'package:flutter/material.dart';

class MapInfoPanel extends StatefulWidget {
  final String summary;
  final Widget details;
  final VoidCallback? onCharts;
  final bool verifying;
  const MapInfoPanel({this.verifying = false, this.onCharts,super.key, required this.summary, required this.details});

  @override
  State<MapInfoPanel> createState() => _MapInfoPanelState();
}

class _MapInfoPanelState extends State<MapInfoPanel> {
  bool open = false;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Material(
      color: const Color(0xEE0A0F14),
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
        if (open) ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .25),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
            child: widget.details,
          ),
        ),
        Row(mainAxisSize: MainAxisSize.min, children: [
        Flexible(child: Semantics(
          button: true, expanded: open,
          label: open ? 'Collapse map information' : 'Expand map information',
          child: InkWell(
            onTap: () => setState(() => open = !open),
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (widget.verifying) const Padding(
                  padding: EdgeInsets.only(right: 8),
                  child: SizedBox.square(dimension: 14, child: CircularProgressIndicator(
                    strokeWidth: 2, semanticsLabel: 'Verifying offline charts')),
                ),
                Flexible(child: Text(open ? 'Map information' : widget.summary,
                  textAlign: TextAlign.right, style: const TextStyle(fontSize: 11, color: Colors.amberAccent))),
                const SizedBox(width: 8),
                Icon(open ? Icons.expand_more : Icons.info_outline, size: 20, color: Colors.white),
              ]),
            ),
          ),
        )),
        if (widget.onCharts != null)
          TextButton(onPressed: widget.onCharts, child: const Text('Charts')),
        ]),
      ]),
    ),
  );
}
