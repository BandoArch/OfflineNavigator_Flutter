import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import 'location_controller.dart';
import 'location_model.dart';

const outsideLocationCoverage =
    'Outside current map coverage. Choose an offline map covering this position; '
    'the camera has not been moved.';
const polarLocation =
    'Valid global position, outside Web Mercator latitude limits. Cannot draw or recenter it.';

class LocationLayers extends StatelessWidget {
  const LocationLayers({
    super.key,
    required this.session,
    required this.bounds,
  });
  final LocationController session;
  final LatLngBounds bounds;
  @override
  Widget build(BuildContext context) {
    final fix = session.fix;
    if (fix == null || !fix.renderable) return const SizedBox.shrink();
    final point = LatLng(fix.latitude, fix.longitude);
    if (!bounds.contains(point)) return const SizedBox.shrink();
    final color = session.current ? const Color(0xff006bd6) : Colors.grey;
    return Stack(
      children: [
        CircleLayer(
          circles: [
            CircleMarker(
              key: const Key('device-accuracy'),
              point: point,
              radius: fix.accuracy,
              useRadiusInMeter: true,
              color: color.withValues(alpha: 0.14),
              borderColor: color.withValues(alpha: 0.65),
              borderStrokeWidth: 1.5,
            ),
          ],
        ),
        MarkerLayer(
          rotate: true,
          markers: [
            Marker(
              key: const Key('device-position-marker'),
              point: point,
              width: 32,
              height: 32,
              alignment: Alignment.center,
              child: Tooltip(
                message: session.current
                    ? 'Current device position'
                    : 'Last-known device position (not live)',
                child: Semantics(
                  label: session.current
                      ? 'Current device position'
                      : 'Last-known device position, not live',
                  child: Container(
                    key: const Key('device-position-dot'),
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 3),
                      boxShadow: const [
                        BoxShadow(color: Colors.black38, blurRadius: 4),
                      ],
                    ),
                    child: const Icon(
                      Icons.person,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class LocationPanel extends StatelessWidget {
  const LocationPanel({
    super.key,
    required this.session,
    required this.bounds,
    required this.onLocate,
    required this.onFollow,
    required this.onSettings,
  });
  final LocationController session;
  final LatLngBounds bounds;
  final VoidCallback onLocate, onFollow;
  final void Function(bool app) onSettings;

  String get _status => switch (session.phase) {
    LocationPhase.off => 'Device location off',
    LocationPhase.checking => 'Checking foreground location access…',
    LocationPhase.acquiring =>
      'Waiting for a fresh device fix (${session.firstFixTimeout.inSeconds}s limit)…',
    LocationPhase.current =>
      session.current
          ? 'Current device position'
          : 'Last-known position — stale',
    LocationPhase.stale => 'Last-known position — stale; waiting for updates',
    LocationPhase.paused => 'Positioning paused — last-known only',
    LocationPhase.serviceDisabled => 'Android location services are disabled',
    LocationPhase.denied => 'Location permission denied or revoked',
    LocationPhase.deniedForever =>
      'Location permission blocked — use App permissions',
    LocationPhase.timedOut =>
      'No fresh fix before timeout. Try outdoors, then Retry.',
    LocationPhase.error => 'Device positioning unavailable',
  };

  @override
  Widget build(BuildContext context) {
    if (!session.enabled && session.problem == null) {
      return const SizedBox.shrink();
    }
    final fix = session.fix;
    final coverage = fix == null
        ? null
        : !fix.renderable
        ? polarLocation
        : !bounds.contains(LatLng(fix.latitude, fix.longitude))
        ? outsideLocationCoverage
        : null;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.36,
      ),
      child: Card(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: DefaultTextStyle(
              style:
                  Theme.of(context).textTheme.bodySmall ??
                  const TextStyle(fontSize: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _status,
                    key: const Key('location-status'),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Text(switch (session.precision) {
                    LocationPrecision.approximate =>
                      'Approximate access — large uncertainty is expected',
                    LocationPrecision.precise =>
                      'Precise access — accuracy still varies',
                    LocationPrecision.unknown =>
                      'Location precision not yet known',
                  }),
                  if (fix != null) ...[
                    Text(
                      'Lat ${fix.latitude.toStringAsFixed(6)} · Lon ${fix.longitude.toStringAsFixed(6)}',
                    ),
                    Text(
                      '±${fix.accuracy.toStringAsFixed(1)} m estimate · age ${fix.age(session.now).inSeconds}s',
                    ),
                    Text(
                      'Fix ${fix.timestamp.toLocal().toIso8601String()} (local)',
                    ),
                  ],
                  if (coverage != null) Text(coverage),
                  if (session.problem != null) Text(session.problem!),
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      TextButton(
                        onPressed: session.busy ? null : onLocate,
                        child: Text(
                          session.current ? 'Recenter me' : 'Retry location',
                        ),
                      ),
                      IconButton(
                        tooltip: session.follow
                            ? 'Stop following'
                            : 'Follow device position',
                        onPressed: session.current ? onFollow : null,
                        icon: Icon(
                          session.follow
                              ? Icons.gps_fixed
                              : Icons.gps_not_fixed,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Stop device location',
                        onPressed: session.stop,
                        icon: const Icon(Icons.location_disabled),
                      ),
                      PopupMenuButton<bool>(
                        tooltip: 'Location settings',
                        onSelected: onSettings,
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: true,
                            child: Text('App permissions'),
                          ),
                          PopupMenuItem(
                            value: false,
                            child: Text('Android location services'),
                          ),
                        ],
                      ),
                      if (session.follow) const Text('Following'),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
