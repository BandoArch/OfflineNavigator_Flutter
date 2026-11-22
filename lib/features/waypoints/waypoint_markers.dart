import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import 'waypoint.dart';

class WaypointMarkers extends StatelessWidget {
  const WaypointMarkers({
    super.key,
    required this.waypoints,
    required this.bounds,
    required this.onTap,
  });
  final List<Waypoint> waypoints;
  final LatLngBounds bounds;
  final void Function(Waypoint) onTap;
  @override
  Widget build(BuildContext context) => MarkerLayer(
    rotate: true,
    markers: [
      for (final waypoint in waypoints)
        if (bounds.contains(LatLng(waypoint.latitude, waypoint.longitude)))
          Marker(
            key: ValueKey('waypoint-marker-${waypoint.id}'),
            point: LatLng(waypoint.latitude, waypoint.longitude),
            width: 48,
            height: 48,
            alignment: Alignment.center,
            child: Material(
              color: Colors.white.withValues(alpha: 0.92),
              shape: const CircleBorder(),
              child: IconButton(
                tooltip: 'Waypoint: ${waypoint.name}',
                onPressed: () => onTap(waypoint),
                icon: const Icon(
                  Icons.adjust,
                  color: Color(0xff9a492d),
                  size: 28,
                ),
              ),
            ),
          ),
    ],
  );
}
