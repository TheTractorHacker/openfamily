import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:vector_map_tiles/vector_map_tiles.dart';

import '../services/map_style_preference.dart';
import '../services/map_style_service.dart';
import '../services/tile_config.dart';
import '../services/perf/perf_profile.dart';

/// Zoom offset of the vector base map (see [OpenFamilyTileLayer]): tiles of
/// zoom z-1 for a map at zoom z, as MapLibre / Mapbox GL draw these styles.
final TileOffset kVectorTileOffset = TileOffset.mapbox;

/// Tiles needed to cover a [viewport] (logical px) at a whole map [zoom] with
/// a tile zoom [offset] (0 = 256 px tiles, -1 = 512 px tiles). Used by the
/// perf test to show what the offset saves.
int tilesForViewport(Size viewport, {required int offset}) {
  final double tile = 256.0 * (1 << -offset);
  return (viewport.width / tile).ceil() * (viewport.height / tile).ceil();
}

/// Shared base-map layer for every FlutterMap in the app: crisp vector tiles
/// (OpenFreeMap by default, light/dark following the app theme), with
/// automatic fallback to the raster [TileConfig] URLs if the style cannot load.
class OpenFamilyTileLayer extends StatefulWidget {
  const OpenFamilyTileLayer({
    super.key,
    this.satellite = false,
    this.tileProvider,
    this.styleLoader,
    this.config,
    this.reducedData = false,
  });

  final bool satellite;

  /// When set (tests), a plain raster layer with this provider is used and no
  /// network style load happens.
  final TileProvider? tileProvider;

  /// Overridable style loader (tests).
  final MapStyleLoader? styleLoader;

  /// Defaults to [TileConfig.instance].
  final TileConfig? config;

  /// Smaller in-memory and on-disk caches.
  final bool reducedData;

  @override
  State<OpenFamilyTileLayer> createState() => _OpenFamilyTileLayerState();
}

class _OpenFamilyTileLayerState extends State<OpenFamilyTileLayer> {
  Future<Style>? _future;
  String? _futureUrl;

  Widget _raster(BuildContext context, String url) {
    return TileLayer(
      urlTemplate: url,
      userAgentPackageName: kMapUserAgentPackage,
      retinaMode: url.contains('{r}') && RetinaMode.isHighDensity(context),
      tileProvider: widget.tileProvider,
    );
  }

  @override
  Widget build(BuildContext context) {
    final TileConfig cfg = widget.config ?? TileConfig.instance;
    return ValueListenableBuilder<MapStylePreference>(
      valueListenable: MapStylePreferenceService.preference,
      builder: (BuildContext context, MapStylePreference pref, _) =>
          _buildLayer(context, cfg, pref),
    );
  }

  Widget _buildLayer(
      BuildContext context, TileConfig cfg, MapStylePreference pref) {
    final MapLayerChoice choice = resolveMapLayer(
      config: cfg,
      dark: pref.resolveDark(
          appIsDark: Theme.of(context).brightness == Brightness.dark),
      satellite: widget.satellite,
    );
    if (choice.kind == MapLayerKind.raster || widget.tileProvider != null) {
      return _raster(context, choice.rasterUrl ?? rasterFallbackUrl(cfg));
    }
    final String url = choice.styleUrl!;
    if (_futureUrl != url) {
      _futureUrl = url;
      _future = (widget.styleLoader ?? MapStyleService.instance.load)(url);
    }
    return FutureBuilder<Style>(
      // A new builder per style. Without it the first frame after a light/dark switch paired the old
      // style with the new layer key, and the map kept the old colours until the app restarted.
      key: ValueKey<String>(url),
      future: _future,
      builder: (BuildContext context, AsyncSnapshot<Style> snap) {
        if (snap.hasError) return _raster(context, rasterFallbackUrl(cfg));
        final Style? style = snap.data;
        if (style == null) return const SizedBox.shrink();
        final bool low = widget.reducedData;
        final PerfProfile profile = PerfProfile.current;
        return VectorTileLayer(
          key: ValueKey<String>(url),
          tileProviders: style.providers,
          theme: style.theme,
          sprites: style.sprites,
          layerMode: VectorTileLayerMode.vector,
          // Style-JSON vector tiles (OpenFreeMap / OpenMapTiles, any MapLibre
          // style) are made to be drawn at 512 px, one zoom level below the
          // map. Loading them at the 256 px default fetched, parsed and drew
          // four times as many tiles for the same screen, which is what made
          // zooming out (a new, bigger set of tiles per level) slow.
          tileOffset: kVectorTileOffset,
          // Bounded disk cache (default 50 MB, 25 MB in reduced-data mode).
          fileCacheMaximumSizeInBytes:
              low ? profile.tileDiskCacheBytes ~/ 2 : profile.tileDiskCacheBytes,
          fileCacheTtl: const Duration(days: 14),
          memoryTileCacheMaxSize:
              low ? profile.tileMemoryCacheBytes ~/ 2 : profile.tileMemoryCacheBytes,
          concurrency: Platform.isAndroid || Platform.isIOS
              ? profile.tileConcurrency
              : 1,
        );
      },
    );
  }
}
