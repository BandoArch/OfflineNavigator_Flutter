import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import 'waypoint.dart';
import 'waypoint_controller.dart';
import 'waypoint_backup_documents.dart';
import 'waypoint_backup_screen.dart';

String waypointCoordinates(Waypoint w) =>
    'Lat ${w.latitude.toStringAsFixed(7)}, Lon ${w.longitude.toStringAsFixed(7)}';
const outsideWaypointCoverage =
    'Outside current map coverage. Waypoint is saved; choose a map covering these coordinates to view it.';

class WaypointListScreen extends StatefulWidget {
  const WaypointListScreen({
    super.key,
    required this.controller,
    required this.center,
    required this.covers,
    this.backupTransfer,
  });
  final WaypointController controller;
  final LatLng center;
  final bool Function(Waypoint) covers;
  final WaypointBackupTransfer? backupTransfer;
  @override
  State<WaypointListScreen> createState() => _WaypointListScreenState();
}

class _WaypointListScreenState extends State<WaypointListScreen> {
  String _query = '';
  Future<void> _new() async {
    final result = await Navigator.push<Waypoint>(
      context,
      MaterialPageRoute(
        builder: (_) => WaypointEditorScreen(
          controller: widget.controller,
          center: widget.center,
        ),
      ),
    );
    if (mounted && result != null) Navigator.pop(context, result);
  }

  void _find(Waypoint waypoint) {
    if (!widget.covers(waypoint)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text(outsideWaypointCoverage)));
      return;
    }
    Navigator.pop(context, waypoint);
  }

  Future<void> _details(Waypoint waypoint) async {
    final result = await Navigator.push<Waypoint>(
      context,
      MaterialPageRoute(
        builder: (_) => WaypointDetailsScreen(
          controller: widget.controller,
          id: waypoint.id,
          covers: widget.covers,
        ),
      ),
    );
    if (mounted && result != null) _find(result);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final controller = widget.controller;
      final items = controller.matching(_query);
      return Scaffold(
        appBar: AppBar(
          title: const Text('Waypoints'),
          actions: [
            IconButton(
              tooltip: 'Waypoint backups',
              onPressed: controller.loading || controller.error != null
                  ? null
                  : () => Navigator.push<void>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => WaypointBackupScreen(
                          controller: controller,
                          transfer: widget.backupTransfer,
                        ),
                      ),
                    ),
              icon: const Icon(Icons.backup_outlined),
            ),
            IconButton(
              tooltip: 'New waypoint',
              onPressed: controller.loading ? null : _new,
              icon: const Icon(Icons.add_location_alt_outlined),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: TextField(
                  key: const Key('waypoint-search'),
                  maxLength: waypointNameLimit,
                  decoration: const InputDecoration(
                    labelText: 'Find by name',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (value) => setState(() => _query = value),
                ),
              ),
              if (controller.loading) const LinearProgressIndicator(),
              if (controller.error != null)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      Text(controller.error!),
                      TextButton(
                        onPressed: controller.loading ? null : controller.load,
                        child: const Text('Retry waypoints'),
                      ),
                    ],
                  ),
                ),
              if (!controller.loading && items.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    controller.error != null
                        ? 'Saved data has not been reset.'
                        : _query.isEmpty
                        ? 'No saved waypoints. Tap New waypoint to use the map center (not GPS).'
                        : 'No matching waypoints.',
                  ),
                ),
              Expanded(
                child: ListView.builder(
                  itemCount: items.length,
                  itemBuilder: (context, index) {
                    final waypoint = items[index];
                    return ListTile(
                      key: ValueKey('waypoint-row-${waypoint.id}'),
                      title: Text(
                        waypoint.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${waypointCoordinates(waypoint)}${widget.covers(waypoint) ? '' : '\nOutside current map coverage'}',
                      ),
                      onTap: () => _details(waypoint),
                      trailing: IconButton(
                        tooltip: 'Find ${waypoint.name}',
                        icon: const Icon(Icons.center_focus_strong),
                        onPressed: () => _find(waypoint),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class WaypointEditorScreen extends StatefulWidget {
  const WaypointEditorScreen({
    super.key,
    required this.controller,
    required this.center,
    this.waypoint,
  });
  final WaypointController controller;
  final LatLng center;
  final Waypoint? waypoint;
  @override
  State<WaypointEditorScreen> createState() => _WaypointEditorScreenState();
}

class _WaypointEditorScreenState extends State<WaypointEditorScreen> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name, _latitude, _longitude, _notes;
  bool _saving = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    final waypoint = widget.waypoint;
    _name = TextEditingController(text: waypoint?.name ?? '');
    _latitude = TextEditingController(
      text: (waypoint?.latitude ?? widget.center.latitude).toString(),
    );
    _longitude = TextEditingController(
      text: (waypoint?.longitude ?? widget.center.longitude).toString(),
    );
    _notes = TextEditingController(text: waypoint?.notes ?? '');
  }

  @override
  void dispose() {
    _name.dispose();
    _latitude.dispose();
    _longitude.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final input = WaypointInput(
        name: _name.text,
        latitude: double.parse(_latitude.text.trim()),
        longitude: double.parse(_longitude.text.trim()),
        notes: _notes.text,
      );
      final result = await widget.controller.save(
        input,
        id: widget.waypoint?.id,
      );
      if (mounted) Navigator.pop(context, result);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String? _coordinate(String? text, double limit) {
    final value = double.tryParse(text?.trim() ?? '');
    return value == null || !value.isFinite || value.abs() > limit
        ? 'Enter a finite number between −$limit and +$limit.'
        : null;
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: Scaffold(
      appBar: AppBar(
        title: Text(widget.waypoint == null ? 'New waypoint' : 'Edit waypoint'),
      ),
      body: SafeArea(
        child: Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                'WGS84 decimal degrees · latitude, then longitude. '
                '${widget.waypoint == null ? 'Initial position is the current map center, not GPS.' : 'Editing the saved geographic coordinates, not GPS.'} '
                'Use a decimal point.',
              ),
              const SizedBox(height: 16),
              TextFormField(
                key: const Key('waypoint-name'),
                controller: _name,
                enabled: !_saving,
                maxLength: waypointNameLimit,
                decoration: const InputDecoration(labelText: 'Name'),
                validator: (value) => normalizeWaypointName(value ?? '').isEmpty
                    ? 'Enter a waypoint name.'
                    : null,
              ),
              TextFormField(
                key: const Key('waypoint-latitude'),
                controller: _latitude,
                enabled: !_saving,
                decoration: const InputDecoration(
                  labelText: 'Latitude (degrees)',
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                validator: (value) => _coordinate(value, waypointLatitudeLimit),
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const Key('waypoint-longitude'),
                controller: _longitude,
                enabled: !_saving,
                decoration: const InputDecoration(
                  labelText: 'Longitude (degrees)',
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                validator: (value) => _coordinate(value, 180),
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const Key('waypoint-notes'),
                controller: _notes,
                enabled: !_saving,
                maxLength: waypointNotesLimit,
                minLines: 2,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: 'Notes (optional)',
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'Saving…' : 'Save waypoint'),
              ),
              TextButton(
                onPressed: _saving ? null : () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class WaypointDetailsScreen extends StatefulWidget {
  const WaypointDetailsScreen({
    super.key,
    required this.controller,
    required this.id,
    required this.covers,
  });
  final WaypointController controller;
  final String id;
  final bool Function(Waypoint) covers;
  @override
  State<WaypointDetailsScreen> createState() => _WaypointDetailsScreenState();
}

class _WaypointDetailsScreenState extends State<WaypointDetailsScreen> {
  bool _busy = false;
  String? _error;
  Future<void> _edit(Waypoint waypoint) async {
    await Navigator.push<Waypoint>(
      context,
      MaterialPageRoute(
        builder: (_) => WaypointEditorScreen(
          controller: widget.controller,
          center: LatLng(waypoint.latitude, waypoint.longitude),
          waypoint: waypoint,
        ),
      ),
    );
  }

  Future<void> _delete(Waypoint waypoint) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete waypoint?'),
        content: Text(
          'Delete “${waypoint.name}”?\n${waypointCoordinates(waypoint)}\nThis cannot be undone.',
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
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.controller.delete(waypoint.id);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final waypoint = widget.controller.byId(widget.id);
      return PopScope(
        canPop: !_busy,
        child: Scaffold(
          appBar: AppBar(title: const Text('Waypoint details')),
          body: SafeArea(
            child: waypoint == null
                ? const Center(
                    child: Text(
                      'Waypoint no longer exists. Return to the list.',
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      SelectableText(
                        waypoint.name,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 12),
                      SelectableText(waypointCoordinates(waypoint)),
                      if (waypoint.notes != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: SelectableText(waypoint.notes!),
                        ),
                      Text('Created (local): ${waypoint.createdAt.toLocal()}'),
                      Text(
                        'Modified (local): ${waypoint.modifiedAt.toLocal()}',
                      ),
                      if (!widget.covers(waypoint))
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Text(outsideWaypointCoverage),
                        ),
                      if (_error != null)
                        Text(
                          _error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: _busy
                            ? null
                            : () {
                                if (widget.covers(waypoint)) {
                                  Navigator.pop(context, waypoint);
                                } else {
                                  setState(
                                    () => _error = outsideWaypointCoverage,
                                  );
                                }
                              },
                        icon: const Icon(Icons.center_focus_strong),
                        label: const Text('Find on map'),
                      ),
                      TextButton.icon(
                        onPressed: _busy ? null : () => _edit(waypoint),
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('Edit waypoint'),
                      ),
                      TextButton.icon(
                        onPressed: _busy ? null : () => _delete(waypoint),
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('Delete waypoint'),
                      ),
                    ],
                  ),
          ),
        ),
      );
    },
  );
}
