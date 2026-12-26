import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/alpha_status.dart';

const networkNotice = '''Online mode requests street or satellite tiles from OpenStreetMap or Esri. Tile requests indicate the area you view.

NOAA Aviation Weather Center receives station IDs for the map, selection, route and 25 NM corridor. These can reveal planned travel. Optional winds aloft sends the selected point’s coordinates to Open-Meteo.

Chart checks and downloads request edition and region files from GitHub. Online services receive your IP address. External links open in your browser.

Routes, snapshots, aircraft profiles and preferences are saved on this device. Standard device backup settings may apply. Aircraft lookup uses the bundled registry. FreeAirway does not automatically upload diagnostics.''';

const localNotice = 'Local only uses installed sectionals and waypoint data. No new online map, weather or chart requests. Uncovered areas may be blank.';

/// Do not construct the map or its HTTP providers before a choice is known.
class NetworkGate extends StatefulWidget {
  final Future<bool?> Function() read;
  final Future<void> Function(bool) write;
  final Widget Function(bool) builder;
  const NetworkGate({super.key,required this.read,required this.write,required this.builder});
  @override
  State<NetworkGate> createState() => _NetworkGateState();
}

class _NetworkGateState extends State<NetworkGate> {
  bool? online;
  bool busy = true;
  bool failed = false;
  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      online = await widget.read();
    } catch (_) {
      failed = true;
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _choose(bool value) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await widget.write(value);
      online = value;
    } catch (_) {
      failed = true;
      if (!value) online = false;
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    if (busy) return const Scaffold(body: Center(child:CircularProgressIndicator()));
    if (online != null) return widget.builder(online!);
    return Scaffold(body:SafeArea(child:Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, children:[
      Expanded(child:ListView(padding:const EdgeInsets.all(22),children:[
      const Text('FreeAirway • Android alpha',style:TextStyle(color:Colors.cyanAccent)),
      const SizedBox(height:14),
      Text('Data & privacy',style:Theme.of(context).textTheme.headlineMedium),
      const SizedBox(height:12),
      const Text('Ground and simulator testing only. Never use for flight operations.',
          style:TextStyle(color:Colors.amberAccent,fontWeight:FontWeight.bold)),
      const SizedBox(height:16),
      const Text(networkNotice),
      const SizedBox(height:16),
      const Text(localNotice),
      const SizedBox(height:12),
      const Text('Change this later in Layers → Data & privacy.'),
      ])),
      const Divider(height:1),
      ConstrainedBox(
        constraints: BoxConstraints(maxHeight:MediaQuery.sizeOf(context).height * .46),
        child:SingleChildScrollView(padding:const EdgeInsets.fromLTRB(20,8,20,10),
          child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      if (failed) const Text('Preference storage unavailable. Retry or continue locally for this session.',
          style:TextStyle(color:Colors.amberAccent)),
      const SizedBox(height:12),
      FilledButton(onPressed:()=>_choose(true),child:const Text('Enable online services')),
      OutlinedButton(onPressed:()=>_choose(false),child:const Text('Use local data only')),
      ]))),
    ])));
  }
}

class AlphaStatusPage extends StatefulWidget {
  final AlphaStatus Function() status;
  final Future<void> Function(bool) change;
  const AlphaStatusPage({super.key,required this.status,required this.change});
  @override
  State<AlphaStatusPage> createState() => _AlphaStatusPageState();
}

class _AlphaStatusPageState extends State<AlphaStatusPage> with WidgetsBindingObserver {
  late final Timer timer;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    timer = Timer.periodic(const Duration(seconds:15), (_) => setState(() {}));
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) setState(() {});
  }
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    timer.cancel();
    super.dispose();
  }

  Future<void> _change(bool value) async {
    setState(() => busy=true);
    try {
      await widget.change(value);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('Could not save your choice. Mode unchanged.')));
    } finally {
      if (mounted) setState(() => busy=false);
    }
  }

  Future<void> _copy(String text) async {
    var message = 'Report copied. Paste it only where you intend to share it.';
    try {
      await Clipboard.setData(ClipboardData(text:text));
    } catch (_) {
      message = 'Copy failed. Select the report text to copy manually.';
    }
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final s=widget.status();
    final report=s.report;
    return Scaffold(
      appBar:AppBar(title:const Text('Data & privacy')),
      body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
        const Text('GROUND TEST ONLY',style:TextStyle(color:Colors.amberAccent)),
        const SizedBox(height:8),
        Text('Database dates',style:Theme.of(context).textTheme.titleLarge),
        Text('Based on device time • ${utcLabel(s.now)}. Dates do not verify coverage or live FAA status.'),
        for (final e in s.windows.entries) Card(child:ListTile(
          title:Text(e.key),
          subtitle:Text('${e.value.at(s.now).label}\n${e.value.dates(s.now)}',
            style:TextStyle(color:e.value.at(s.now)==WindowState.active ? Colors.white70 : Colors.amberAccent)),
        )),
        if (s.packIssue) const Text('Waypoint data incomplete or unavailable.',style:TextStyle(color:Colors.amberAccent)),
        if (s.checking) const Text('Verifying installed charts…'),
        if (s.damaged>0) Text('${s.damaged} chart packs need repair.',style:const TextStyle(color:Colors.amberAccent)),
        Text('Aircraft registry • snapshot ${s.registryLabel}'),
        const Text('The airport cycle uses a 28-day UTC date cutoff. Airports, navaids, airspace and registry require a new build. Only sectionals support in-app edition updates.'),
        const SizedBox(height:18),
        Text('Privacy',style:Theme.of(context).textTheme.titleLarge),
        SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Online services'),
          subtitle:Text(s.online ? 'Online requests allowed' : 'Local only'),
          value:s.online,onChanged:busy ? null : _change),
        const Text(localNotice),
        const Text('Requests already sent cannot be recalled. Returning online starts street maps and resumes enabled updates.'),
        const SizedBox(height:12),
        const Text(networkNotice),
        const Divider(height:32),
        Text('Diagnostics',style:Theme.of(context).textTheme.titleLarge),
        const Text('Review before copying. The report excludes route points, station IDs, coordinates, aircraft details and device identifiers. Copying uses your system clipboard. Nothing is sent automatically.'),
        const SizedBox(height:12),
        SelectableText(report,style:const TextStyle(fontFamily:'monospace',fontSize:13)),
        OutlinedButton.icon(onPressed:()=>_copy(report),icon:const Icon(Icons.copy),
            label:const Text('Copy diagnostic report')),
      ])));
  }
}
