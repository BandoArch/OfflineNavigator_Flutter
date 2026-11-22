import 'package:material_ui/material_ui.dart';

import 'waypoint.dart';
import 'waypoint_backup.dart';
import 'waypoint_backup_documents.dart';
import 'waypoint_controller.dart';

const waypointBackupPrivacy =
    'Backups contain saved location names, coordinates and notes. '
    'They are not encrypted. Choose a trusted local destination; a cloud document '
    'provider may upload files under its own policy. No app sync is performed.';

class WaypointBackupScreen extends StatefulWidget {
  const WaypointBackupScreen({
    super.key,
    required this.controller,
    this.transfer,
  });
  final WaypointController controller;
  final WaypointBackupTransfer? transfer;
  @override
  State<WaypointBackupScreen> createState() => _WaypointBackupScreenState();
}

class _WaypointBackupScreenState extends State<WaypointBackupScreen> {
  late final WaypointBackupTransfer _transfer;
  bool _busy = false, _confirming = false;
  WaypointRestorePlan? _plan;
  String? _message;

  @override
  void initState() {
    super.initState();
    _transfer =
        widget.transfer ??
        WaypointBackupTransfer(
          widget.controller,
          AndroidWaypointBackupDocuments(),
        );
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await operation();
    } catch (error) {
      if (mounted) {
        setState(() {
          _plan = null;
          _message = error is WaypointException ? error.message : 'Backup operation failed. Existing saved waypoints were not replaced. Try again.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool?> _confirm(WidgetBuilder builder) async {
    if (_busy || _confirming || !mounted) return false;
    _confirming = true;
    try {
      return await showDialog<bool>(context: context, builder: builder);
    } finally {
      _confirming = false;
    }
  }

  Future<void> _export() async {
    // Consent before fetching saved locations or opening an external destination.
    final yes = await _confirm(
      (context) => AlertDialog(
        title: const Text('Export saved locations?'),
        content: const SingleChildScrollView(
          child: Text(waypointBackupPrivacy),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Choose destination'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await _run(() async {
      final result = await _transfer.export();
      if (mounted) {
        setState(
          () => _message = result == null
              ? 'Export canceled. Saved waypoints are unchanged.'
              : 'Exported ${result.count} waypoints (${result.bytes} bytes). The document provider confirmed the write completed.',
        );
      }
    });
  }

  Future<void> _preview() => _run(() async {
    setState(() => _plan = null);
    final plan = await _transfer.preview();
    if (mounted) {
      setState(() {
        _plan = plan;
        _message = plan == null
            ? 'Restore selection canceled. No saved data was changed.'
            : null;
      });
    }
  });

  Future<void> _restore() async {
    final plan = _plan;
    if (plan == null || !plan.fits) return;
    final yes = await _confirm(
      (context) => AlertDialog(
        title: const Text('Confirm non-destructive restore?'),
        content: Text(
          'Add ${plan.additions.length}; skip ${plan.identical} identical; '
          'keep ${plan.conflicts.length} conflicting saved records unchanged. '
          'Nothing is deleted or overwritten.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Restore now'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await _run(() async {
      final result = await widget.controller.restore(plan);
      if (mounted) {
        setState(() {
          _plan = null;
          _message =
              'Restored ${result.imported}; skipped ${result.skipped} identical; '
              'kept ${result.conflicts} conflicting saved records unchanged.';
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Waypoint backups')),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: 1 + (plan?.conflicts.length ?? 0),
                  itemBuilder: (context, index) {
                    if (index > 0) {
                      final conflict = plan!.conflicts[index - 1];
                      return ListTile(
                        title: Text('Saved: ${conflict.savedName}'),
                        subtitle: Text(
                          'Backup: ${conflict.backupName}\nSame ID, different content. Saved version will be kept.',
                        ),
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(waypointBackupPrivacy),
                        const SizedBox(height: 12),
                        const Text(
                          'JSON v1 · up to 16 MiB / 10,000 waypoints. '
                          'Only saved waypoints are included, never live GPS fixes or maps. '
                          'Android may cache a selected file before the app can check its size. '
                          'Use Back in the system picker to cancel. Native copying has no app progress/cancel control.',
                        ),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: _busy ? null : _export,
                          icon: const Icon(Icons.save_alt),
                          label: const Text('Export waypoints'),
                        ),
                        TextButton.icon(
                          onPressed: _busy ? null : _preview,
                          icon: const Icon(Icons.restore),
                          label: const Text('Import waypoint backup'),
                        ),
                        if (_busy) ...[
                          const LinearProgressIndicator(),
                          const Text(
                            'Working… If Android is copying or saving, wait for it to finish. Do not close the app.',
                          ),
                        ],
                        if (_message != null)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text(_message!),
                          ),
                        if (plan != null) ...[
                          const Divider(),
                          const Text(
                            'Restore preview',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          Text(
                            'Backup records: ${plan.backup.waypoints.length}\n'
                            'New: ${plan.additions.length}\nIdentical (skip): ${plan.identical}\n'
                            'Conflicts (keep saved): ${plan.conflicts.length}',
                          ),
                          const Text(
                            'New IDs are added. Existing IDs are never overwritten. '
                            'Conflicts include any text, coordinate or timestamp difference. '
                            'Different IDs remain separate even if their names/coordinates match.',
                          ),
                          if (!plan.fits)
                            const Text(
                              'This restore would exceed 10,000 saved waypoints. Nothing can be imported.',
                            ),
                          if (plan.conflicts.isNotEmpty)
                            const Text(
                              'Conflicting records are listed below. All saved versions will be kept.',
                            ),
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => setState(() {
                                    _plan = null;
                                    _message = 'Restore preview discarded. No saved data was changed.';
                                  }),
                            child: const Text('Discard preview'),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
              if (plan != null)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: FilledButton(
                    onPressed: _busy || !plan.fits ? null : _restore,
                    child: const Text('Review and restore'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
