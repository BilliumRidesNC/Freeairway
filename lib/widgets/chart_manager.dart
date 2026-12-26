import 'dart:math' as math;
import 'package:flutter_map/flutter_map.dart' show LatLngBounds;
import '../services/chart_storage.dart';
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
  final bool online;
  final LatLngBounds? view;
  const ChartManager(this.base, this.regions, this.updates, this.demo, {super.key, this.view, this.online = true});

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
  int? free;
  int refreshId = 0;

  @override
  void initState() {
    super.initState();
    refreshSpace();
  }

  @override
  void didUpdateWidget(ChartManager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.updates.busy) refreshSpace();
  }

  Future<void> refreshSpace() async {
    final id = ++refreshId;
    final bytes = await availableBytes();
    if (mounted && id == refreshId) setState(() => free = bytes);
  }

  bool fillsGap(RegionChart pack) {
    final v = widget.view;
    if (v == null || pack.store.installed) return false;
    final b = pack.bounds;
    final s = math.max(v.southWest.latitude, b[1]);
    final n = math.min(v.northEast.latitude, b[3]);
    final w = math.max(v.southWest.longitude, b[0]);
    final e = math.min(v.northEast.longitude, b[2]);
    return s < n && w < e && !coverage(widget.regions, s, w, n, e).startsWith('Inside');
  }

  @override
  void dispose() {
    client?.close();
    super.dispose();
  }

  Future<void> change(RegionChart pack, String action) async {
    if (busy || (!widget.online && action == 'download')) return;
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
        final need = installBudget(pack.store.bytes, pack.store.index.length);
        final available = await availableBytes();
        if (!mounted) return;
        if (available != null && available < need) {
          message = 'Free another ${size(need - available)} before installing this chart.';
          return;
        }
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
        refreshSpace();
        if (message != null) {
          ScaffoldMessenger.of(context)..hideCurrentSnackBar()..showSnackBar(SnackBar(content: Text(message)));
        }
      }
    }
  }

  Widget card(RegionChart pack) {
    final store = pack.store;
    final installed = store.installed;
    final need = installBudget(store.bytes, store.index.length);
    final low = free != null && free! < need;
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
          Text(low ? 'Free another ${size(need - free!)} to install' : 'Allow ${size(need)} free to install',
            style: TextStyle(fontSize: 12, color: low ? Colors.amberAccent : Colors.white70)),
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
            onPressed: busy || (!widget.online && !installed) ? null : () {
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
    final gaps = widget.regions.where(fillsGap).toSet();
    final visible = widget.regions.where((p) => switch (filter) {
      'In view' => gaps.contains(p) || p == active,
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
          onChanged: busy || !widget.online || widget.demo ? null : widget.updates.toggle,
        ),
        if (widget.updates.busy) const LinearProgressIndicator(),
        Text(!widget.online ? 'Local only • Downloads and updates paused' : widget.demo ? 'Updates disabled in demo mode' : widget.updates.status,
          style: const TextStyle(color: Colors.amberAccent)),
        OutlinedButton.icon(
          onPressed: busy || !widget.online || widget.demo ? null : () => widget.updates.check(widget.base,widget.regions,manual:true),
          icon: const Icon(Icons.sync), label: const Text('Check now'),
        ),
        const SizedBox(height: 12),
        Text('${size(total)} of optional charts installed', style: const TextStyle(fontWeight: FontWeight.bold)),
        Row(children: [
          Expanded(child: Text(free == null ? 'Free space unavailable' : '${size(free!)} free on device')),
          IconButton(tooltip: 'Refresh storage', onPressed: busy ? null : refreshSpace,
            icon: const Icon(Icons.refresh)),
        ]),
        const Text('Use Wi-Fi. Install estimates include temporary files.'),
        if (gaps.isNotEmpty)
          TextButton.icon(onPressed: busy ? null : () => setState(() => filter = 'In view'),
            icon: const Icon(Icons.layers_outlined),
            label: Text('Show charts that add coverage here (${gaps.length})')),
        if (filter == 'In view' && gaps.isEmpty)
          const Text('No further packs add coverage here. Blank areas remain uncovered.'),
        const Card(child: ListTile(leading: Icon(Icons.lock_outline),
          title: Text('Charlotte • Triad • Raleigh'), subtitle: Text('Core • Available offline'))),
        if (widget.regions.isEmpty) const Text('Chart catalog unavailable. Bundled chart only.'),
        Wrap(spacing: 6, children: [
          for (final option in ['All', 'New Southeast', 'Installed', if (filter == 'In view') 'In view'])
            ChoiceChip(label: Text(option), selected: filter == option,
              onSelected: busy ? null : (_) => setState(() => filter = option)),
        ]),
        if (filter != 'In view' && widget.regions.isNotEmpty && visible.isEmpty)
          const Text('No matching optional charts in this edition.'),
        for (final pack in visible) card(pack),
      ])),
    ));
  }
}
