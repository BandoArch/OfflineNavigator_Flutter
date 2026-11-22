import 'package:material_ui/material_ui.dart';

import '../map_storage/android_document_import.dart';
import '../map_storage/map_library.dart';
import '../map_storage/map_record.dart';

class MapLibraryScreen extends StatefulWidget {
  const MapLibraryScreen({
    super.key,
    required this.library,
    required this.onSelect,
    required this.onDelete,
  });
  final MapLibrary library;
  final Future<void> Function(MapRecord) onSelect, onDelete;
  @override
  State<MapLibraryScreen> createState() => _MapLibraryScreenState();
}

class _MapLibraryScreenState extends State<MapLibraryScreen> {
  bool _busy = false, _canCancel = false;
  ImportCancellation? _cancel;
  String? _status;
  double? _progress;

  void _message(Object error) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _import() async {
    setState(() {
      _busy = true;
      _canCancel = false;
      _progress = null;
    });
    final cancel = _cancel = ImportCancellation();
    try {
      final source = await AndroidDocumentImport.pick(
        status: (text) {
          if (mounted) setState(() => _status = text);
        },
      );
      if (source == null) return;
      if (mounted) {
        setState(() {
          _canCancel = true;
          _status = 'Copying into private map storage…';
        });
      }
      final record = await widget.library.importMap(
        source,
        cancel: cancel,
        progress: (copied, total) {
          if (mounted) {
            setState(() {
              _progress = total == null || total == 0 ? null : copied / total;
              _status = total == copied
                  ? 'Validating SQLite and representative raster images…'
                  : 'Copied ${(copied / 1048576).toStringAsFixed(1)} MiB';
            });
          }
        },
      );
      _message(
        'Imported ${record.title}. Select it in the library to view it.',
      );
    } catch (error) {
      _message(error);
    } finally {
      await AndroidDocumentImport.clearPickerCache();
      if (mounted) {
        setState(() {
          _busy = false;
          _canCancel = false;
          _status = null;
        });
      }
    }
  }

  Future<void> _delete(MapRecord record) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete imported map?'),
        content: Text(
          '${record.title}\n\nOnly the application-owned map copy is removed. The original document is not changed. If active, Thika will be opened first.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.onDelete(record);
    } catch (error) {
      _message(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _select(MapRecord record) async {
    setState(() => _busy = true);
    try {
      await widget.onSelect(record);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      _message(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(title: const Text('Map library')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: FilledButton.icon(
                onPressed: _busy ? null : _import,
                icon: const Icon(Icons.file_open_outlined),
                label: const Text('Import map'),
              ),
            ),
            if (_busy)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  children: [
                    LinearProgressIndicator(value: _progress),
                    const SizedBox(height: 8),
                    Text(_status ?? 'Opening local map…'),
                    if (_canCancel)
                      TextButton(
                        onPressed: () {
                          _cancel?.cancel();
                          setState(
                            () => _status = 'Cancelling after the current read/validation finishes…',
                          );
                        },
                        child: const Text('Cancel import'),
                      ),
                  ],
                ),
              ),
            if (widget.library.warning != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(widget.library.warning!),
              ),
            Expanded(
              child: ListView(
                children: widget.library.maps.map((record) {
                  final info = record.info;
                  return Card(
                    margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            record.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Text(
                            '${record.bundled ? 'Bundled · protected' : 'Imported'} · ${(record.bytes / 1048576).toStringAsFixed(2)} MiB · ${info.format.toUpperCase()} · z${info.minZoom}–${info.maxZoom}',
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '${info.derivedBounds ? 'Tile-derived bounds' : 'Package bounds'} W/S/E/N: ${info.west.toStringAsFixed(5)}, ${info.south.toStringAsFixed(5)}, ${info.east.toStringAsFixed(5)}, ${info.north.toStringAsFixed(5)}',
                          ),
                          const SizedBox(height: 6),
                          Text(
                            info.attribution?.isNotEmpty == true
                                ? info.attribution!
                                : 'Attribution not provided by package.',
                            maxLines: 5,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Wrap(
                            spacing: 12,
                            children: [
                              TextButton(
                                onPressed: _busy ? null : () => _select(record),
                                child: Text(
                                  record.id == widget.library.selectedId
                                      ? 'Selected · reopen'
                                      : 'View map',
                                ),
                              ),
                              if (!record.bundled)
                                TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _delete(record),
                                  child: const Text('Delete'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
