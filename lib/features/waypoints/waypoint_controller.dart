import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'waypoint.dart';
import 'waypoint_backup.dart';
import 'waypoint_repository.dart';

Future<WaypointRepository> openPrivateWaypoints() async {
  final support = await getApplicationSupportDirectory();
  return WaypointRepository.open('${support.path}/waypoints/waypoints.sqlite');
}

/// App-session state, independent of map identity and keyed map widget lifetime.
class WaypointController extends ChangeNotifier {
  WaypointController({Future<WaypointRepository> Function()? open})
    : _open = open ?? openPrivateWaypoints;
  final Future<WaypointRepository> Function() _open;
  WaypointRepository? _repository;
  Future<void> _tail = Future.value();
  List<Waypoint> _items = [];
  List<Waypoint> get items => List.unmodifiable(_items);
  String? error;
  bool loading = false;
  bool _disposed = false;

  Future<T> _enqueue<T>(Future<T> Function() action) {
    if (_disposed) {
      return Future.error(
        const WaypointException('Waypoint session is closed.'),
      );
    }
    // Already accepted work finishes even if its widget unmounts meanwhile.
    final next = _tail.then((_) => action());
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<WaypointRepository> _ready() async => _repository ??= await _open();
  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> load() => _enqueue(() async {
    loading = true;
    error = null;
    _changed();
    try {
      _items = await (await _ready()).list();
    } catch (failure) {
      error = 'Waypoints unavailable: $failure';
    } finally {
      loading = false;
      _changed();
    }
  });

  List<Waypoint> matching(String query) {
    final key = normalizeWaypointName(query).toLowerCase();
    return items.where((w) => w.name.toLowerCase().contains(key)).toList();
  }

  Waypoint? byId(String id) => _items.where((w) => w.id == id).firstOrNull;
  Future<Waypoint> save(WaypointInput input, {String? id}) => _enqueue(
    () async {
      final repository = await _ready();
      final saved = id == null
          ? await repository.create(input)
          : await repository.update(id, input);
      _items = [..._items.where((w) => w.id != saved.id), saved]
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      // Use the committed result, not a fallible post-commit reload that could
      // misreport a successful save as a failure and invite duplicate creation.
      _changed();
      return saved;
    },
  );
  Future<void> delete(String id) => _enqueue(() async {
    await (await _ready()).delete(id);
    _items = _items.where((w) => w.id != id).toList();
    _changed();
  });

  Future<Uint8List> exportBackup(DateTime exportedAt) =>
      _enqueue(() async => (await _ready()).exportBackup(exportedAt));
  Future<WaypointRestorePlan> previewRestore(WaypointBackup backup) =>
      _enqueue(() async => (await _ready()).previewRestore(backup));
  Future<WaypointRestoreResult> restore(WaypointRestorePlan plan) =>
      _enqueue(() async {
        final result = await (await _ready()).restore(plan);
        _items = result.items.toList();
        error = null;
        _changed();
        return result;
      });

  @override
  void dispose() {
    _disposed = true;
    unawaited(_tail.then((_) async => _repository?.close()));
    super.dispose();
  }
}
