import 'dart:io';

import 'package:flutter_map_mbtiles/flutter_map_mbtiles.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../map_storage/android_document_import.dart';
import '../map_storage/demo_package.dart';
import '../map_storage/thika_package.dart';
import '../map_storage/map_library.dart';
import '../map_storage/map_record.dart';
import 'map_library_screen.dart';
import 'map_screen.dart';
import '../waypoints/waypoint_controller.dart';
import '../location/android_location_provider.dart';
import '../location/location_controller.dart';

class LibraryHome extends StatefulWidget {
  const LibraryHome({
    super.key,
    this.createLibrary,
    this.openMap,
    this.createWaypoints,
    this.createLocation,
  });
  final LocationController Function()? createLocation;
  final WaypointController Function()? createWaypoints;
  final Future<MapLibrary> Function()? createLibrary;
  final Future<(MapRecord, MbTilesTileProvider)> Function(
    MapLibrary,
    MapRecord,
  )?
  openMap;
  @override
  State<LibraryHome> createState() => _LibraryHomeState();
}

class _LibraryHomeState extends State<LibraryHome> with WidgetsBindingObserver {
  MapLibrary? _library;
  MapRecord? _active;
  MbTilesTileProvider? _provider;
  Object? _error;
  String? _notice;
  bool _switching = false;
  bool _providerHandedOff = false;
  int _generation = 0;
  late final WaypointController _waypoints;
  late final LocationController _location;

  @override
  void initState() {
    super.initState();
    _location =
        widget.createLocation?.call() ??
        LocationController(provider: AndroidLocationProvider());
    _location.setForeground(
      WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
    );
    WidgetsBinding.instance.addObserver(this);
    _waypoints = widget.createWaypoints?.call() ?? WaypointController();
    _waypoints.load();
    _start();
  }

  Future<void> _start() async {
    try {
      final library = await (widget.createLibrary ?? _createLibrary)();
      var record = library.selected;
      (MapRecord, MbTilesTileProvider) opened;
      try {
        opened = await _open(library, record);
      } catch (error) {
        if (record.id == 'thika') rethrow;
        _notice =
            'Saved map could not be opened ($error). Restored bundled Thika.';
        record = library.maps.firstWhere((m) => m.id == 'thika');
        opened = await _open(library, record);
      }
      try {
        await library.select(opened.$1.id);
      } catch (_) {
        opened.$2.dispose();
        rethrow;
      }
      if (!mounted) {
        opened.$2.dispose();
        return;
      }
      setState(() {
        _library = library;
        _active = opened.$1;
        _provider = opened.$2;
        _error = null;
      });
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  Future<(MapRecord, MbTilesTileProvider)> _open(
    MapLibrary library,
    MapRecord record,
  ) => widget.openMap?.call(library, record) ?? library.open(record);

  Future<void> _select(MapRecord record) async {
    if (_switching) return;
    _switching = true;
    MbTilesTileProvider? candidate;
    try {
      final opened = await _open(_library!, record);
      candidate = opened.$2;
      if (!mounted) return;
      await _library!.select(record.id);
      if (!mounted) return;
      _location.cancelFollow();
      setState(() {
        _active = opened.$1;
        _provider = candidate;
        _providerHandedOff = false;
        _notice = null;
        _generation++;
      });
      candidate = null; // new keyed MapScreen now owns it
      await WidgetsBinding.instance.endOfFrame;
    } finally {
      candidate?.dispose();
      _switching = false;
    }
  }

  Future<void> _delete(MapRecord record) async {
    if (_active?.id == record.id) {
      await _select(_library!.maps.firstWhere((m) => m.id == 'thika'));
      // The old keyed TileLayer is unmounted/closed before removing its file.
      await WidgetsBinding.instance.endOfFrame;
    }
    await _library!.remove(record.id);
  }

  Future<void> _showLibrary() async {
    _location.setMapActive(false);
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => MapLibraryScreen(
            library: _library!,
            onSelect: _select,
            onDelete: _delete,
          ),
        ),
      );
    } finally {
      if (mounted) _location.setMapActive(true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      _location.setForeground(state == AppLifecycleState.resumed);

  @override
  void dispose() {
    // A pre-opened candidate may not yet have reached its MapScreen.
    if (!_providerHandedOff) _provider?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _location.dispose();
    _waypoints.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_active == null || _provider == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Offline Navigator')),
        body: SafeArea(
          child: Center(
            child: _error == null
                ? const CircularProgressIndicator()
                : Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Could not load the map library: $_error'),
                        FilledButton(
                          onPressed: () {
                            setState(() => _error = null);
                            _start();
                          },
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      );
    }
    final provider = _provider!;
    return MapScreen(
      key: ValueKey('${_active!.id}:$_generation'),
      record: _active,
      waypoints: _waypoints,
      location: _location,
      loadProvider: () async {
        _providerHandedOff = true;
        return provider;
      },
      onLibrary: _showLibrary,
      notice: _notice ?? _library?.warning,
      syntheticDemo: _active!.id == 'synthetic',
    );
  }
}

Future<MapLibrary> _createLibrary() async {
  final support = await getApplicationSupportDirectory();
  final root = Directory('${support.path}/map-library');
  await root.create(recursive: true);
  // Picker cache is temporary only; recover space after an interrupted pick.
  await AndroidDocumentImport.clearPickerCache();
  final library = MapLibrary(root, freeBytes: AndroidDocumentImport.freeBytes);
  await library.provision('thika', ThikaPackage.asset, ThikaPackage.checksum);
  await library.provision('synthetic', DemoPackage.asset, DemoPackage.checksum);
  await library.initialize(
    bundles: [
      MapRecord(
        id: 'thika',
        hash: ThikaPackage.checksum,
        bytes: await File('${root.path}/thika.mbtiles').length(),
        bundled: true,
        info: const MapInfo(
          name: 'Thika extract demo',
          format: 'png',
          west: 37.04403,
          south: -1.05126,
          east: 37.06470,
          north: -1.03553,
          minZoom: 14,
          maxZoom: 17,
          longitude: 37.054365,
          latitude: -1.043395,
          zoom: 16,
          attribution: '© OpenStreetMap contributors\nhttps://www.openstreetmap.org/copyright',
        ),
      ),
      MapRecord(
        id: 'synthetic',
        hash: DemoPackage.checksum,
        bytes: await File('${root.path}/synthetic.mbtiles').length(),
        bundled: true,
        info: const MapInfo(
          name: 'Synthetic tile orientation test (NOT a real map)',
          format: 'png',
          west: -22.5,
          south: -21.94304553,
          east: 22.5,
          north: 21.94304553,
          minZoom: 4,
          maxZoom: 6,
          longitude: 0,
          latitude: 0,
          zoom: 5,
          attribution: 'SYNTHETIC TEST DATA — not real geographic information',
        ),
      ),
    ],
  );
  return library;
}
