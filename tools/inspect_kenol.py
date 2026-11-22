"""Inspect retained raw Overpass geometry without any network request."""
from collections import Counter
import json
from pathlib import Path
import xml.etree.ElementTree as ET

from fetch_kenol import digest

ROOT = Path(__file__).resolve().parents[1]
GIS = ROOT / 'gis/kenol'
SOURCE = ROOT / 'build/field-tests/kenol/source.osm'


def inspect():
    plan = json.loads((GIS / 'plan.json').read_text())
    acquisition = json.loads((GIS / 'acquisition.json').read_text())
    assert digest(SOURCE) == acquisition['sha256']
    root = ET.parse(SOURCE).getroot()
    assert not root.findall('remark')
    elements = {kind: {e.get('id'): e for e in root.findall(kind)} for kind in ('node', 'way', 'relation')}
    tags = lambda e: {t.get('k'): t.get('v') for t in e.findall('tag')}
    missing_way_nodes = [(w.get('id'), n.get('ref')) for w in elements['way'].values()
                         for n in w.findall('nd') if n.get('ref') not in elements['node']]
    missing_members = [(r.get('id'), m.get('type'), m.get('ref')) for r in elements['relation'].values()
                       for m in r.findall('member') if m.get('ref') not in elements[m.get('type')]]
    timestamps = sorted(e.get('timestamp') for group in elements.values() for e in group.values() if e.get('timestamp'))
    w, s, e, n = plan['bounds_wsen']
    named = []
    for kind, group in elements.items():
        for obj in group.values():
            values = tags(obj)
            if not values.get('name'):
                continue
            cartographic = ('name', 'highway', 'ref', 'place', 'amenity', 'landuse', 'natural',
                            'leisure', 'building', 'waterway', 'shop', 'tourism', 'railway')
            record = {'type': kind, 'id': obj.get('id'),
                      'tags': {key: values[key] for key in cartographic if key in values}}
            if kind == 'node':
                lon, lat = float(obj.get('lon')), float(obj.get('lat'))
                record.update({'lon': lon, 'lat': lat, 'inside_requested_bounds': w <= lon <= e and s <= lat <= n})
            named.append(record)
    report = {
        'source_sha256': acquisition['sha256'],
        'object_counts': {kind: len(group) for kind, group in elements.items()},
        'way_node_reference_count': sum(len(o.findall('nd')) for o in elements['way'].values()),
        'missing_way_nodes': missing_way_nodes, 'missing_relation_members': missing_members,
        'relation_types': dict(Counter(tags(r).get('type', '(missing)') for r in elements['relation'].values())),
        'highway_categories': dict(Counter(tags(o)['highway'] for o in elements['way'].values() if 'highway' in tags(o))),
        'tagged_waterways': dict(Counter(tags(o)['waterway'] for o in elements['way'].values() if 'waterway' in tags(o))),
        'timestamp_range_utc': [timestamps[0], timestamps[-1]],
        'named_features': named,
    }
    (GIS / 'source-inspection.json').write_text(json.dumps(report, indent=2, ensure_ascii=False) + '\n', encoding='utf-8')
    print(json.dumps({k: v for k, v in report.items() if k != 'named_features'}, indent=2))
    print('Named features:')
    for item in named:
        print(json.dumps(item, ensure_ascii=False))
    assert not missing_way_nodes and not missing_members, 'Incomplete required geometry: stop before rendering'
    return report


if __name__ == '__main__':
    inspect()
