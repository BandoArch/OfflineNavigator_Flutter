"""One bounded raw OSM extraction; no retries, tile downloads or national extract.
python tools/fetch_kenol.py --plan   # calculate only
python tools/fetch_kenol.py --fetch  # one POST; refuses existing/partial acquisition
"""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import math
from pathlib import Path
import time
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
GIS = ROOT / 'gis/kenol'
DATA = ROOT / 'build/field-tests/kenol'
ENDPOINT = 'https://overpass-api.de/api/interpreter'
CENTER = (37.12277, -0.9393)  # Public town reference, NEVER a device location.
A = 6378137.0
F = 1 / 298.257223563
E2 = F * (2 - F)
CAP = 64 * 1024 * 1024


def digest(path):
    with path.open('rb') as file:
        return hashlib.file_digest(file, 'sha256').hexdigest()


def meridian_distance(lat1, lat2):
    """Simpson integration of WGS84 meridional radius, 64 panels (metres)."""
    start, end = map(math.radians, (lat1, lat2))
    step = (end - start) / 64
    def radius(phi):
        return A * (1 - E2) / (1 - E2 * math.sin(phi) ** 2) ** 1.5
    return step / 3 * sum(radius(start + i * step) * (1 if i in (0, 64) else 4 if i % 2 else 2) for i in range(65))


def latitude_at(metres):
    low, high = CENTER[1] - 0.1, CENTER[1] + 0.1
    for _ in range(60):
        middle = (low + high) / 2
        if meridian_distance(CENTER[1], middle) < metres:
            low = middle
        else:
            high = middle
    return (low + high) / 2


def make_plan():
    lon, lat = CENTER
    phi = math.radians(lat)
    parallel_radius = A / math.sqrt(1 - E2 * math.sin(phi) ** 2) * math.cos(phi)
    half_lon = math.degrees(5000 / parallel_radius)
    west, south, east, north = (round(lon - half_lon, 9), round(latitude_at(-5000), 9),
                                round(lon + half_lon, 9), round(latitude_at(5000), 9))
    counts = {}
    for z in range(13, 18):
        def tile(x, y):
            return ((x + 180) / 360 * 2 ** z,
                    (1 - math.asinh(math.tan(math.radians(y))) / math.pi) / 2 * 2 ** z)
        left, top = tile(west, north)
        right, bottom = tile(east, south)
        counts[str(z)] = {'columns': math.floor(right) - math.floor(left) + 1,
                          'rows': math.floor(bottom) - math.floor(top) + 1}
        counts[str(z)]['tiles'] = counts[str(z)]['columns'] * counts[str(z)]['rows']
    bbox = f'{south},{west},{north},{east}'
    query = f'''[out:xml][timeout:180][maxsize:134217728];
(
  node({bbox});
  way({bbox});
  rel["type"="multipolygon"]({bbox});
);
(._; >>;);
out meta;
'''
    plan = {
        'public_town_reference_lon_lat': CENTER,
        'reference_is_not_device_location': True,
        'ellipsoid': 'WGS84 a=6378137 m, inverse flattening=298.257223563',
        'extent_method': '10000 m along centre meridian (Simpson integration of WGS84 M); 10000 m along centre latitude parallel (N*cos(phi)); rectangular lon/lat bbox, not a geodesic square',
        'bounds_wsen': [west, south, east, north],
        'meridian_height_m': meridian_distance(south, north),
        'centre_parallel_width_m': math.radians(east - west) * parallel_radius,
        'zoom_min': 13, 'zoom_max': 17, 'predicted_tiles_by_zoom': counts,
        'predicted_total_tiles': sum(item['tiles'] for item in counts.values()),
        'estimated_png_average_bytes_range': [4000, 40000],
        'output_hard_stop_bytes': 200000000,
        'source_download_cap_bytes': CAP, 'endpoint': ENDPOINT,
        'query': query,
        'scope_note': 'Nodes, ways and multipolygon relations; recurse down to complete member geometry. Route and administrative-boundary relations intentionally excluded; no rendered public raster tiles.'
    }
    return plan


def main():
    args = argparse.ArgumentParser()
    args.add_argument('--plan', action='store_true')
    args.add_argument('--fetch', action='store_true')
    options = args.parse_args()
    if options.plan == options.fetch:
        args.error('choose exactly one of --plan or --fetch')
    GIS.mkdir(parents=True, exist_ok=True)
    DATA.mkdir(parents=True, exist_ok=True)
    plan = make_plan()
    serialized = json.dumps(plan, indent=2) + '\n'
    path = GIS / 'plan.json'
    if path.exists():
        assert path.read_text(encoding='utf-8') == serialized, 'Existing plan differs; refusing overwrite'
    else:
        path.write_text(serialized, encoding='utf-8')
    query_path = GIS / 'overpass-query.txt'
    if query_path.exists():
        assert query_path.read_text(encoding='utf-8') == plan['query']
    else:
        query_path.write_text(plan['query'], encoding='utf-8')
    print(serialized, flush=True)
    if options.plan:
        return
    output = DATA / 'source.osm'
    partial = DATA / 'source.osm.part'
    provenance_path = GIS / 'acquisition.json'
    assert not any(p.exists() for p in (output, partial, provenance_path)), 'Acquisition already exists/was attempted; no automatic repeated requests'
    provenance = {'endpoint': ENDPOINT, 'method': 'POST', 'request_count': 1,
                  'retrieval_started_utc': datetime.now(timezone.utc).isoformat(),
                  'query_sha256': hashlib.sha256(plan['query'].encode()).hexdigest(),
                  'license': 'ODbL 1.0', 'attribution': '© OpenStreetMap contributors',
                  'copyright_url': 'https://www.openstreetmap.org/copyright',
                  'source_path': output.relative_to(ROOT).as_posix()}
    started = time.perf_counter()
    try:
        request = urllib.request.Request(ENDPOINT,
            data=urllib.parse.urlencode({'data': plan['query']}).encode(),
            headers={'User-Agent': 'OfflineNavigator-Kenol-FieldTest/1.0 (one-off bounded raw OSM GIS extraction)',
                     'Accept': 'application/xml', 'Accept-Encoding': 'identity'})
        with urllib.request.urlopen(request, timeout=240) as response, partial.open('xb') as file:
            provenance.update({'http_status': response.status,
                'response_headers': dict(response.headers), 'final_url': response.url})
            total = 0
            while chunk := response.read(65536):
                total += len(chunk)
                if total > CAP:
                    raise RuntimeError('Raw response exceeds 64 MiB cap; stopped, no retry or extent reduction')
                file.write(chunk)
        root = ET.parse(partial).getroot()
        assert root.tag == 'osm', 'Not OSM XML'
        remarks = [e.text for e in root.findall('remark')]
        assert not remarks, f'Overpass service error: {remarks}'
        provenance.update({'content_bytes': partial.stat().st_size,
            'sha256': digest(partial),
            'osm_base_utc': root.find('meta').get('osm_base') if root.find('meta') is not None else None,
            'generator': root.get('generator'), 'status': 'complete'})
        partial.replace(output)
    except Exception as error:
        provenance.update({'status': 'FAILED_STOPPED_NO_RETRY', 'error': str(error),
                           'partial_bytes': partial.stat().st_size if partial.exists() else 0})
        raise
    finally:
        provenance['elapsed_seconds'] = round(time.perf_counter() - started, 3)
        provenance['retrieval_finished_utc'] = datetime.now(timezone.utc).isoformat()
        provenance_path.write_text(json.dumps(provenance, indent=2) + '\n', encoding='utf-8')
        print(json.dumps(provenance, indent=2), flush=True)


if __name__ == '__main__':
    main()
