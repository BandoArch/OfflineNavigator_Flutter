import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_mbtiles/flutter_map_mbtiles.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offline_navigator/features/map_storage/demo_package.dart';
import 'package:offline_navigator/features/map_storage/thika_package.dart';
import 'package:offline_navigator/features/map_storage/map_record.dart';

import '../waypoints/waypoint.dart';
import '../waypoints/waypoint_controller.dart';
import '../waypoints/waypoint_markers.dart';
import '../waypoints/waypoint_screens.dart';
import '../location/location_controller.dart';
import '../location/location_model.dart';
import '../location/location_widgets.dart';

/// Exact tile-edge coverage of the bundled synthetic z4..6 tile pyramid.
class DemoCoverage {
  static const center = LatLng(0, 0);
  static final bounds = LatLngBounds(
    const LatLng(-21.94304553, -22.5),
    const LatLng(21.94304553, 22.5),
  );
  static const minZoom = 4.0;
  static const maxZoom = 6.0;
  static const initialZoom = 5.0;
}

/// Geographic coverage comes from the validated package, not a GPS position.
class ThikaCoverage {
  static const center = LatLng(-1.043395, 37.054365);
  static final bounds = LatLngBounds(
    const LatLng(-1.05126, 37.04403),
    const LatLng(-1.03553, 37.06470),
  );
  static const minZoom = 14.0;
  static const maxZoom = 17.0;
  static const initialZoom = 16.0;
}

class MapScreen extends StatefulWidget {
  const MapScreen({
    super.key,
    this.loadProvider,
    this.mapBuilder,
    this.syntheticDemo = false,
    this.record,
    this.onLibrary,
    this.notice,
    this.waypoints,
    this.location,
  });

  final MapRecord? record;
  final VoidCallback? onLibrary;
  final String? notice;
  final WaypointController? waypoints;
  final LocationController? location;

  /// A002 remains accessible explicitly, never presented as real geography.
  final bool syntheticDemo;

  /// Injection points allow deterministic UI tests without loading native SQLite.
  final Future<MbTilesTileProvider> Function()? loadProvider;
  final Widget Function(MbTilesTileProvider)? mapBuilder;

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  final _controller = MapController();
  MbTilesTileProvider? _provider;
  Object? _error;
  bool _loading = true;
  bool _layerMounted = false;
  bool _tileFailed = false;
  bool _mapReady = false;
  int _seenRecenter = 0;
  LocationFix? _lastFollowFix;

  LatLng get _center => widget.record != null
      ? LatLng(widget.record!.info.latitude, widget.record!.info.longitude)
      : widget.syntheticDemo
      ? DemoCoverage.center
      : ThikaCoverage.center;
  LatLngBounds get _bounds => widget.record != null
      ? LatLngBounds(
          LatLng(widget.record!.info.south, widget.record!.info.west),
          LatLng(widget.record!.info.north, widget.record!.info.east),
        )
      : widget.syntheticDemo
      ? DemoCoverage.bounds
      : ThikaCoverage.bounds;
  double get _minZoom =>
      widget.record?.info.minZoom.toDouble() ??
      (widget.syntheticDemo ? DemoCoverage.minZoom : ThikaCoverage.minZoom);
  double get _maxZoom =>
      widget.record?.info.maxZoom.toDouble() ??
      (widget.syntheticDemo ? DemoCoverage.maxZoom : ThikaCoverage.maxZoom);
  double get _initialZoom =>
      widget.record?.info.zoom ??
      (widget.syntheticDemo
          ? DemoCoverage.initialZoom
          : ThikaCoverage.initialZoom);

  @override
  void initState() {
    super.initState();
    _seenRecenter = widget.location?.recenterRevision ?? 0;
    widget.location?.addListener(_locationChanged);
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final loader =
          widget.loadProvider ??
          (widget.syntheticDemo ? DemoPackage.open : ThikaPackage.open);
      final provider = await loader();
      if (!mounted) {
        provider.dispose();
        return;
      }
      setState(() {
        _provider = provider;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  @override
  void didUpdateWidget(covariant MapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.location != widget.location) {
      oldWidget.location?.removeListener(_locationChanged);
      widget.location?.addListener(_locationChanged);
      _seenRecenter = widget.location?.recenterRevision ?? 0;
      _lastFollowFix = null;
    }
  }

  @override
  void dispose() {
    widget.location?.removeListener(_locationChanged);
    // TileLayer owns disposal of a mounted provider; an unmounted one is ours.
    if (!_layerMounted) _provider?.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.waypoints == null
      ? _buildScreen(context)
      : AnimatedBuilder(
          animation: widget.waypoints!,
          builder: (context, _) => _buildScreen(context),
        );

  Widget _buildScreen(BuildContext context) {
    final provider = _provider;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Offline Navigator'),
        actions: [
          if (widget.location != null)
            IconButton(
              tooltip: 'My location',
              icon: const Icon(Icons.my_location),
              onPressed:
                  _mapReady &&
                      !_loading &&
                      _error == null &&
                      !widget.location!.busy
                  ? _locate
                  : null,
            ),
          if (widget.waypoints != null)
            IconButton(
              tooltip: 'Waypoints',
              icon: const Icon(Icons.location_on_outlined),
              onPressed: _mapReady && !_loading && _error == null
                  ? _showWaypoints
                  : null,
            ),
          if (widget.onLibrary != null)
            IconButton(
              tooltip: 'Map library',
              icon: const Icon(Icons.map_outlined),
              onPressed: widget.onLibrary,
            ),
          if (!widget.syntheticDemo && widget.onLibrary == null)
            IconButton(
              tooltip: 'Open synthetic test map',
              icon: const Icon(Icons.science_outlined),
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => const MapScreen(syntheticDemo: true),
                ),
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.error_outline, size: 48),
                      const SizedBox(height: 12),
                      const Text('Could not open the local map'),
                      const SizedBox(height: 8),
                      SelectableText('$_error', textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: _load,
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              )
            : Stack(
                children: [
                  Positioned.fill(
                    child: widget.mapBuilder != null
                        ? widget.mapBuilder!(provider!)
                        : _buildMap(provider!),
                  ),
                  Positioned(
                    left: 12,
                    right: 12,
                    top: 12,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Chip(
                          avatar: const Icon(
                            Icons.check_circle_outline,
                            size: 18,
                          ),
                          label: Text(
                            _tileFailed
                                ? 'Tile error — choose/reopen in library'
                                : 'Local MBTiles loaded',
                          ),
                        ),
                        if (widget.location != null)
                          LocationPanel(
                            session: widget.location!,
                            bounds: _bounds,
                            onLocate: _locate,
                            onFollow: _toggleFollow,
                            onSettings: _locationSettings,
                          ),
                        if (widget.waypoints?.error != null)
                          const Card(
                            child: Padding(
                              padding: EdgeInsets.all(8),
                              child: Text(
                                'Waypoint loading failed — open Waypoints to retry.',
                              ),
                            ),
                          ),
                        if (widget.notice != null)
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text(
                                widget.notice!,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Positioned(
                    left: 12,
                    right: 76,
                    bottom: 12,
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: _mapNotice(context),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 12,
                    bottom: 12,
                    child: Column(
                      children: [
                        FloatingActionButton.small(
                          heroTag: 'zoomIn',
                          tooltip: 'Zoom in',
                          onPressed: () => _zoom(1),
                          child: const Icon(Icons.add),
                        ),
                        const SizedBox(height: 8),
                        FloatingActionButton.small(
                          heroTag: 'zoomOut',
                          tooltip: 'Zoom out',
                          onPressed: () => _zoom(-1),
                          child: const Icon(Icons.remove),
                        ),
                        const SizedBox(height: 8),
                        FloatingActionButton.small(
                          heroTag: 'recenter',
                          tooltip: 'Recenter local map (not GPS)',
                          onPressed: () {
                            widget.location?.cancelFollow();
                            _controller.move(_center, _initialZoom);
                          },
                          child: const Icon(Icons.center_focus_strong),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _mapNotice(BuildContext context) {
    final record = widget.record;
    if (record == null || widget.syntheticDemo) {
      return Text(
        widget.syntheticDemo
            ? 'SYNTHETIC TEST DATA — not a real map or GPS position. '
                  'Blank edges are outside the bundled tile coverage.'
            : 'Thika extract only · Offline · No routing\n'
                  '© OpenStreetMap contributors\n'
                  'https://www.openstreetmap.org/copyright\n'
                  'Blank edges: outside local coverage',
        style: Theme.of(context).textTheme.bodySmall,
      );
    }
    // Untrusted long names must not push the attribution out of sight.
    return DefaultTextStyle(
      style:
          Theme.of(context).textTheme.bodySmall ??
          const TextStyle(fontSize: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(record.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          const Text('Offline map · No routing'),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 80),
            child: SingleChildScrollView(
              child: Text(
                record.info.attribution?.isNotEmpty == true
                    ? record.info.attribution!
                    : 'Attribution not provided by package.',
              ),
            ),
          ),
          const Text('Blank areas may have no packaged tiles'),
        ],
      ),
    );
  }

  void _locationChanged() {
    if (!mounted) return;
    setState(() {});
    // Never move a camera during build or on an off-screen/paused map.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_mapReady) return;
      final location = widget.location;
      if (location == null || !location.current) return;
      final requested = _seenRecenter != location.recenterRevision;
      if (requested) _seenRecenter = location.recenterRevision;
      if (requested || (location.follow && _lastFollowFix != location.fix)) {
        _lastFollowFix = location.fix;
        if (!_centerDevice()) location.cancelFollow();
      }
    });
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  bool _centerDevice() {
    final location = widget.location!;
    if (!location.current) return false;
    final fix = location.fix!;
    if (!fix.renderable) {
      _message(polarLocation);
      return false;
    }
    final point = LatLng(fix.latitude, fix.longitude);
    if (!_bounds.contains(point)) {
      _message(outsideLocationCoverage);
      return false;
    }
    _controller.move(point, _controller.camera.zoom.clamp(_minZoom, _maxZoom));
    return true;
  }

  Future<void> _locate() async {
    final location = widget.location!;
    if (location.busy) return;
    if (!location.enabled) {
      final agreed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Use device location?'),
          content: const SingleChildScrollView(
            child: Text(
              'Request Android foreground location access to show your position and '
              'estimated accuracy on the offline map. Approximate access works too. '
              'Updates stop when the app is not resumed or the map is covered by another screen. '
              'No location history is saved or uploaded by this app. Android may use GPS '
              'and other system location providers. No background access is requested. '
              'Outside this small map extract, coordinates are shown but the camera stays on the map.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Not now'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Enable location'),
            ),
          ],
        ),
      );
      if (!mounted || agreed != true) return;
    }
    if (location.current) {
      location.requestRecenter();
    } else {
      await location.enable();
    }
  }

  void _toggleFollow() {
    final location = widget.location!;
    if (location.follow) {
      location.cancelFollow();
      return;
    }
    if (_centerDevice()) location.setFollow(true);
  }

  Future<void> _locationSettings(bool app) async {
    if (!await widget.location!.openSettings(app: app) && mounted) {
      _message(
        'Could not open Android settings. Open them manually, then Retry location.',
      );
    }
  }

  bool _covers(Waypoint waypoint) =>
      _bounds.contains(LatLng(waypoint.latitude, waypoint.longitude));

  Future<void> _openWaypoints(Widget screen) async {
    widget.location?.setMapActive(false);
    try {
      final result = await Navigator.push<Waypoint>(
        context,
        MaterialPageRoute(builder: (_) => screen),
      );
      if (mounted && result != null) _focusWaypoint(result);
    } finally {
      if (mounted) widget.location?.setMapActive(true);
    }
  }

  Future<void> _showWaypoints() => _openWaypoints(
    WaypointListScreen(
      controller: widget.waypoints!,
      center: _controller.camera.center,
      covers: _covers,
    ),
  );

  Future<void> _waypointDetails(Waypoint waypoint) => _openWaypoints(
    WaypointDetailsScreen(
      controller: widget.waypoints!,
      id: waypoint.id,
      covers: _covers,
    ),
  );

  void _focusWaypoint(Waypoint waypoint) {
    widget.location?.cancelFollow();
    if (!_covers(waypoint)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text(outsideWaypointCoverage)));
      return;
    }
    _controller.move(
      LatLng(waypoint.latitude, waypoint.longitude),
      _controller.camera.zoom.clamp(_minZoom, _maxZoom),
    );
  }

  void _zoom(int step) {
    widget.location?.cancelFollow();
    final zoom = (_controller.camera.zoom + step).clamp(_minZoom, _maxZoom);
    _controller.move(_controller.camera.center, zoom);
  }

  Widget _buildMap(MbTilesTileProvider provider) {
    _layerMounted = true;
    return FlutterMap(
      mapController: _controller,
      options: MapOptions(
        onMapReady: () {
          if (mounted) setState(() => _mapReady = true);
        },
        onPositionChanged: (_, hasGesture) {
          if (hasGesture) widget.location?.cancelFollow();
        },
        initialCenter: _center,
        initialZoom: _initialZoom,
        minZoom: _minZoom,
        maxZoom: _maxZoom,
        cameraConstraint: CameraConstraint.containCenter(bounds: _bounds),
        backgroundColor: const Color(0xFFB9C9C3),
      ),
      children: [
        TileLayer(
          tileProvider: provider,
          tileBounds: _bounds,
          minNativeZoom: _minZoom.toInt(),
          maxNativeZoom: _maxZoom.toInt(),
          errorTileCallback: (tile, error, stackTrace) {
            debugPrint('Local MBTiles tile error: $error');
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && !_tileFailed) setState(() => _tileFailed = true);
            });
          },
        ),
        if (widget.waypoints != null)
          WaypointMarkers(
            waypoints: widget.waypoints!.items,
            bounds: _bounds,
            onTap: _waypointDetails,
          ),
        // Keep the device dot visible when it coincides with a waypoint, but
        // let every touch through to waypoint buttons and map gestures.
        if (widget.location != null)
          IgnorePointer(
            child: LocationLayers(session: widget.location!, bounds: _bounds),
          ),
      ],
    );
  }
}
