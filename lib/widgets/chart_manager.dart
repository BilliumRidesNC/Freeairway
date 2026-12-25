import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import '../models/chart_pack.dart';
import '../services/east_pack.dart';

class ChartManager extends StatefulWidget {
  final ChartPack base;
  final EastPack? east;
  const ChartManager(this.base, this.east, {super.key});

  @override
  State<ChartManager> createState() => _ChartManagerState();
}

class _ChartManagerState extends State<ChartManager> {
  bool busy = false;
  String? message;

  Future<void> change(EastPack pack, bool remove) async {
    if (busy) return;
    setState(() { busy = true; message = null; });
    try {
      if (remove) {
        final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
          title: const Text('Remove NC East?'),
          content: const Text('The original Charlotte excerpt and saved routes will stay on this device.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
          ],
        ));
        if (ok != true) return;
        await pack.remove();
        message = 'NC East removed. The bundled map is still available.';
      } else {
        final file = await openFile();
        if (file == null) return;
        await pack.install(file.openRead());
        message = 'Verified and installed. Choose View sectional to open the map.';
      }
    } on FormatException {
      message = 'File does not match this build. Extract NC-East.fapack from the matching ZIP and try again.';
    } catch (_) {
      message = 'Could not complete the change. Check free storage and file access.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pack = widget.east;
    final now = DateTime.now().toUtc();
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Regional charts')),
        body: SafeArea(child: ListView(padding: const EdgeInsets.all(16), children: [
          Text('FAA Charlotte • ${widget.base.currency(now)}', style: const TextStyle(color: Colors.amberAccent)),
          const Text('24 Dec 2026 – 18 Feb 2027 • 0901Z\nGround test only. Both excerpts use the same edition.'),
          const SizedBox(height: 18),
          const Card(child: ListTile(
            leading: Icon(Icons.lock_outline),
            title: Text('Charlotte • Triad • Raleigh'),
            subtitle: Text('Included with FreeAirway • Always offline'),
          )),
          if (pack == null) const Text('Extension index unavailable. Bundled chart only.')
          else Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('NC East', style: Theme.of(context).textTheme.titleLarge),
              Text('${pack.installed ? "Installed" : pack.damaged ? "Needs repair" : "Optional"} • ${(pack.bytes / 1048576).toStringAsFixed(1)} MiB'),
              const SizedBox(height: 8),
              Text('Raleigh toward Greenville and New Bern • ${pack.count} additional NC catalog points inside the excerpt.'),
              const Text('35.0–36.2° N • Extends east to 76.55° W. Partial coverage only.'),
              const SizedBox(height: 12),
              if (!pack.installed) const Text('Extract NC-East.fapack from this build’s chart ZIP. Allow twice the pack size for installation.'),
              if (busy) const LinearProgressIndicator()
              else ...[
                if (!pack.installed) FilledButton.icon(onPressed: () => change(pack, false),
                  icon: const Icon(Icons.file_open_outlined), label: const Text('Import NC-East.fapack')),
                if (pack.installed || pack.damaged)
                  TextButton(onPressed: () => change(pack, true), child: const Text('Remove NC East')),
              ],
              if (message != null) Text(message!, style: const TextStyle(color: Colors.amberAccent)),
            ],
          ))),
          OutlinedButton(onPressed: busy ? null : () => Navigator.pop(context, true),
            child: const Text('View sectional')),
          const Text('Updates require the matching app build and chart file. Blank areas have no sectional coverage.'),
        ])),
      ),
    );
  }
}
