import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

/// The caller keys this by map source. Each mounted TileLayer owns and
/// disposes its provider, including the long-lived HTTP client.
class NetworkBasemap extends StatelessWidget {
  const NetworkBasemap({
    super.key,
    required this.url,
    required this.satellite,
    required this.onFailure,
    this.createProvider,
  });

  final String url;
  final bool satellite;
  final VoidCallback onFailure;
  final TileProvider Function()? createProvider;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      if (satellite)
        _OnlineLayer(key: const ValueKey('overview'), source: this, overview: true),
      _OnlineLayer(key: const ValueKey('detail'), source: this, overview: false),
    ],
  );
}

class _OnlineLayer extends StatefulWidget {
  const _OnlineLayer({super.key, required this.source, required this.overview});
  final NetworkBasemap source;
  final bool overview;

  @override
  State<_OnlineLayer> createState() => _OnlineLayerState();
}

class _OnlineLayerState extends State<_OnlineLayer> {
  late final TileProvider provider =
      widget.source.createProvider?.call() ?? NetworkTileProvider();

  @override
  Widget build(BuildContext context) {
    final overview = widget.overview;
    // Hold a camera-aligned regional view through changes of detail zoom.
    // Limit magnification and never prefetch a ring of overview tiles.
    return TileLayer(
      urlTemplate: widget.source.url,
      userAgentPackageName: 'com.billium.freeairway',
      tileProvider: provider,
      maxNativeZoom: overview ? 5 : 19,
      maxZoom: overview ? 12 : double.infinity,
      panBuffer: overview ? 0 : 1,
      keepBuffer: overview ? 0 : 1,
      tileDisplay: overview
          ? const TileDisplay.instantaneous()
          : const TileDisplay.fadeIn(duration: Duration(milliseconds: 100)),
      errorTileCallback: (_, __, ___) {
        if (!overview && mounted) widget.source.onFailure();
      },
    );
  }
}
