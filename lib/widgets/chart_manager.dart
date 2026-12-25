import '../services/cycle_updates.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../models/chart_pack.dart';
import '../services/region_chart.dart';

class ChartManager extends StatefulWidget {
  final ChartPack base;
  final List<RegionChart> regions;
  final CycleUpdates updates;
  final bool demo;
  const ChartManager(this.base, this.regions, this.updates, this.demo, {super.key});

  @override
  State<ChartManager> createState() => _ChartManagerState();
}

class _ChartManagerState extends State<ChartManager> {
  RegionChart? active;
  String filter = 'All';
  http.Client? client;
  int received = 0;
  bool cancelled = false;
  bool get busy => active != null || widget.updates.busy;
  String size(int n) => '${(n / 1048576).toStringAsFixed(1)} MiB';

  @override
  void dispose() {
    client?.close();
    super.dispose();
  }

  Future<void> change(RegionChart pack, String action) async {
    if (busy) return;
    widget.updates.managing = true;
    setState(() { active = pack; received = 0; cancelled = false; });
    String? message;
    try {
      if (action == 'remove') {
        final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
          title: Text('Remove ${pack.name}?'),
          content: const Text('The included Charlotte chart, other packs and saved routes will stay on this device.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
          ],
        ));
        if (ok != true) return;
        await pack.store.remove();
        message = '${pack.name} removed.';
      } else {
        if (action == 'import') {
          final file = await openFile();
          if (file == null) return;
          await pack.store.install(file.openRead());
        } else {
          client = http.Client();
          await pack.download(client!, (bytes) {
            if (cancelled) throw const FormatException();
            if (mounted && (bytes == pack.store.bytes || bytes - received >= 512 * 1024)) {
              setState(() => received = bytes);
            }
          });
        }
        message = '${pack.name} verified and ready offline.';
      }
    } on FormatException {
      message = 'Verification failed. Use the matching chart file for this build.';
    } catch (_) {
      message = 'Could not complete the change. Check connection and free space, then retry.';
    } finally {
      widget.updates.managing = false;
      client?.close();
      client = null;
      if (mounted) {
        if (cancelled) message = 'Download cancelled.';
        setState(() => active = null);
        if (message != null) {
          ScaffoldMessenger.of(context)..hideCurrentSnackBar()..showSnackBar(SnackBar(content: Text(message)));
        }
      }
    }
  }

  Widget card(RegionChart pack) {
    final store = pack.store;
    final installed = store.installed;
    final selected = active == pack;
    final downloading = selected && client != null && received < store.bytes;
    return Card(child: Padding(padding: const EdgeInsets.fromLTRB(16,12,10,8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(pack.name, style: Theme.of(context).textTheme.titleMedium),
        Text('${size(store.bytes)} • ${store.count} catalog points • ${installed ? "Offline" : store.damaged ? "Needs repair" : "Available"}',
          style: TextStyle(color: installed ? Colors.cyanAccent : Colors.white70, fontSize: 12)),
        if (southeastBounds.containsKey(pack.id))
          const Text('Sectional imagery only • Ground testing', style: TextStyle(color: Colors.amberAccent)),
        if (!installed && !selected)
          Text('Allow ${size(store.bytes * 2)} free to install', style: const TextStyle(fontSize: 12)),
        if (pack.importOnly)
          const Text('Test import only • Not included in automatic updates. '
              'Unavailable after the next chart change. Chart imagery only.',
              style: TextStyle(color: Colors.amberAccent)),
        if (selected) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(value: downloading ? received / store.bytes : null),
          if (downloading) TextButton(onPressed: () {
            cancelled = true;
            client?.close();
          }, child: Text('Cancel • ${size(received)} received'))
          else const Text('Updating offline charts…'),
        ] else Wrap(alignment: WrapAlignment.end, spacing: 8, children: [
          if (installed || store.damaged)
            TextButton(onPressed: busy ? null : () => change(pack, 'remove'), child: const Text('Remove')),
          if (!installed)
            TextButton(onPressed: busy ? null : () => change(pack, 'import'), child: const Text('Import')),
          if (installed || !pack.importOnly) FilledButton.icon(
            onPressed: busy ? null : () {
              if (installed) {
                Navigator.pop(context, pack);
              } else {
                change(pack,'download');
              }
            },
            icon: Icon(installed ? Icons.map_outlined : Icons.download_outlined, size: 18),
            label: Text(installed ? 'View chart' : 'Download'),
          ),
        ]),
      ]),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.regions.where((r) => r.store.installed).fold<int>(0,(n,r) => n + r.store.bytes);
    final visible = widget.regions.where((p) => switch (filter) {
      'Installed' => p.store.installed || p == active,
      'New Southeast' => southeastBounds.containsKey(p.id),
      _ => true,
    }).toList();
    return PopScope(canPop: active == null, child: Scaffold(
      appBar: AppBar(title: const Text('Regional charts')),
      body: SafeArea(child: ListView(padding: const EdgeInsets.all(14), children: [
        Text('FAA VFR excerpts • ${widget.base.currency(DateTime.now().toUtc())}',
          style: const TextStyle(color: Colors.amberAccent)),
        Text('${widget.base.dateLabel}\nGround testing only • Partial coverage'),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Automatic sectional updates'),
          subtitle: const Text('Wi-Fi while the app is open. Updates the core and installed regions together. Keep room for a second copy.'),
          value: widget.updates.enabled,
          onChanged: busy || widget.demo ? null : widget.updates.toggle,
        ),
        if (widget.updates.busy) const LinearProgressIndicator(),
        Text(widget.demo ? 'Updates disabled in demo mode' : widget.updates.status,
          style: const TextStyle(color: Colors.amberAccent)),
        OutlinedButton.icon(
          onPressed: busy || widget.demo ? null : () => widget.updates.check(widget.base,widget.regions,manual:true),
          icon: const Icon(Icons.sync), label: const Text('Check now'),
        ),
        const SizedBox(height: 12),
        Text('${size(total)} of optional charts installed', style: const TextStyle(fontWeight: FontWeight.bold)),
        const Text('Use Wi-Fi. Allow twice the listed size during installation. Regions overlap.'),
        const Card(child: ListTile(leading: Icon(Icons.lock_outline),
          title: Text('Charlotte • Triad • Raleigh'), subtitle: Text('Core • Available offline'))),
        if (widget.regions.isEmpty) const Text('Chart catalog unavailable. Bundled chart only.'),
        Wrap(spacing: 6, children: [
          for (final option in ['All', 'New Southeast', 'Installed'])
            ChoiceChip(label: Text(option), selected: filter == option,
              onSelected: busy ? null : (_) => setState(() => filter = option)),
        ]),
        if (widget.regions.isNotEmpty && visible.isEmpty)
          const Text('No matching optional charts in this edition.'),
        for (final pack in visible) card(pack),
      ])),
    ));
  }
}
