"""Independent retained-OSM/SQLite/PNG field-map checks, no QGIS/network.
python tools/validate_kenol.py
Builds attributed previews from the actual TMS PNG tiles, not a separate render.
"""
from collections import Counter
import hashlib
import io
import json
import math
from pathlib import Path
import sqlite3
import time
import xml.etree.ElementTree as ET

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[1]
GIS = ROOT / 'gis/kenol'
PACKAGE = ROOT / 'build/field-tests/kenol_test.mbtiles'


def digest(path):
    with path.open('rb') as file:
        return hashlib.file_digest(file, 'sha256').hexdigest()


def pixel(lon, lat, zoom):
    scale = 256 * 2 ** zoom
    return ((lon + 180) / 360 * scale,
            (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * scale)


def main():
    started = time.perf_counter()
    plan = json.loads((GIS / 'plan.json').read_text())
    acquisition = json.loads((GIS / 'acquisition.json').read_text())
    rendered = json.loads((GIS / 'render-manifest.json').read_text())
    assert PACKAGE.stat().st_size == rendered['bytes'] < 200000000
    assert digest(PACKAGE) == rendered['sha256']
    source = ROOT / acquisition['source_path']
    assert digest(source) == acquisition['sha256']
    with PACKAGE.open('rb') as file:
        header = file.read(100)
    assert header[:16] == b'SQLite format 3\0' and header[18:20] == b'\x01\x01'
    assert not any(Path(str(PACKAGE) + suffix).exists() for suffix in ('-wal', '-shm', '-journal'))
    w, s, e, n = plan['bounds_wsen']
    lon, lat = plan['public_town_reference_lon_lat']
    assert w < lon < e and s < lat < n
    root = ET.parse(source).getroot()
    nodes = {item.get('id'): (float(item.get('lon')), float(item.get('lat'))) for item in root.findall('node')}
    tagged = lambda element: {tag.get('k'): tag.get('v') for tag in element.findall('tag')}
    ways = root.findall('way')
    assert all(item.get('ref') in nodes for way in ways for item in way.findall('nd'))
    report = {'package': rendered['output'], 'sha256': digest(PACKAGE), 'bytes': PACKAGE.stat().st_size,
              'bounds_wsen': plan['bounds_wsen'], 'public_town_reference_inside': True,
              'all_source_way_node_references_resolved': True, 'all_png_tiles_decoded': 0,
              'tiles_by_zoom': {}, 'independent_source_pixel_checks': [], 'previews': []}
    uri = PACKAGE.resolve().as_uri() + '?mode=ro&immutable=1'
    with sqlite3.connect(uri, uri=True) as db:
        assert db.execute('PRAGMA integrity_check').fetchone()[0] == 'ok'
        report['integrity_check'] = 'ok'
        schema = list(db.execute("SELECT type,name,sql FROM sqlite_schema WHERE name NOT LIKE 'sqlite_%'"))
        assert all(kind in ('table', 'index') and 'VIRTUAL' not in (sql or '').upper() for kind, name, sql in schema)
        assert {name for kind, name, sql in schema if kind == 'table'} == {'metadata', 'tiles'}
        indexes = [index[1] for index in db.execute("PRAGMA index_list('tiles')") if index[2] == 1 and index[4] == 0]
        assert any([row[2] for row in db.execute(f'PRAGMA index_info("{index}")')] ==
                   ['zoom_level', 'tile_column', 'tile_row'] for index in indexes)
        meta_rows = list(db.execute('SELECT name,value FROM metadata'))
        metadata = dict(meta_rows)
        assert len(metadata) == len(meta_rows) <= 256
        assert all(isinstance(key, str) and isinstance(value, str) and len(key.encode()) <= 128 and len(value.encode()) <= 4096 for key, value in meta_rows)
        assert sum(len(value.encode()) for key, value in meta_rows) <= 65536
        assert metadata['format'] == 'png' and metadata['scheme'] == 'tms'
        assert metadata['minzoom'] == '13' and metadata['maxzoom'] == '17'
        assert tuple(map(float, metadata['bounds'].split(','))) == (w, s, e, n)
        assert tuple(map(float, metadata['center'].split(','))) == (lon, lat, 15)
        assert metadata['attribution'].startswith('\u00a9 OpenStreetMap contributors')
        assert all('\ufffd' not in value for value in metadata.values())
        assert 'https://www.openstreetmap.org/copyright' in metadata['attribution']
        assert 'ODbL' in metadata['description']
        report['metadata'] = metadata
        report['unique_tile_index'] = True
        report['schema'] = schema
        assert dict(db.execute('SELECT zoom_level,count(*) FROM tiles GROUP BY zoom_level')) == {
            int(z): value['tiles'] for z, value in plan['predicted_tiles_by_zoom'].items()}
        largest_tile = 0
        for z in range(13, 18):
            left, top = pixel(w, n, z)
            right, bottom = pixel(e, s, z)
            expected = {(x, y) for x in range(math.floor(left / 256), math.floor(right / 256) + 1)
                        for y in range(math.floor(top / 256), math.floor(bottom / 256) + 1)}
            actual = set()
            for column, row, data in db.execute('SELECT tile_column,tile_row,tile_data FROM tiles WHERE zoom_level=?', (z,)):
                assert type(column) is int and type(row) is int and isinstance(data, bytes)
                assert 0 <= column < 2 ** z and 0 <= row < 2 ** z
                assert 8 <= len(data) <= 2 * 1024 * 1024
                largest_tile = max(largest_tile, len(data))
                with Image.open(io.BytesIO(data)) as image:
                    assert image.format == 'PNG' and image.size == (256, 256)
                    image.load()
                actual.add((column, 2 ** z - 1 - row))
                report['all_png_tiles_decoded'] += 1
            assert actual == expected, f'XYZ/TMS extent/grid mismatch z{z}'
            report['tiles_by_zoom'][z] = len(actual)
            tx, ty = [int(value // 256) for value in pixel(lon, lat, z)]
            assert db.execute('SELECT 1 FROM tiles WHERE zoom_level=? AND tile_column=? AND tile_row=?',
                (z, tx, 2 ** z - 1 - ty)).fetchone()
            assert not db.execute('SELECT 1 FROM tiles WHERE zoom_level=? AND tile_column=? AND tile_row=?',
                (z, tx, ty)).fetchone(), 'XYZ rows accidentally treated as TMS'
        report['largest_tile_bytes'] = largest_tile
        assert report['all_png_tiles_decoded'] == plan['predicted_total_tiles']
        tiles = {}
        z = 17
        for x, row, data in db.execute('SELECT tile_column,tile_row,tile_data FROM tiles WHERE zoom_level=?', (z,)):
            with Image.open(io.BytesIO(data)) as image:
                tiles[x, 2 ** z - 1 - row] = image.convert('RGB')
        def nearby(point, target, radius=5):
            px, py = pixel(*point, z)
            for dx in range(-radius, radius + 1):
                for dy in range(-radius, radius + 1):
                    x, y = int(px) + dx, int(py) + dy
                    image = tiles.get((x // 256, y // 256))
                    if image is not None and all(abs(a - b) <= 3 for a, b in zip(image.getpixel((x % 256, y % 256)), target)):
                        return True
            return False
        # Actual raw OSM IDs/tags + independent spherical Mercator math + colors.
        for node_id, name, target in [
            ('6346921339', 'Kenol', (66, 92, 97)),
            ('3097283695', 'Kabati', (66, 92, 97)),
            ('6210281804', 'Boncare', (112, 88, 124)),
            ('6210281810', 'Glory Filling Station', (112, 88, 124)),
        ]:
            element = root.find(f"node[@id='{node_id}']")
            assert element is not None and tagged(element)['name'] == name
            point = nodes[node_id]
            assert w < point[0] < e and s < point[1] < n
            assert nearby(point, target), f'{name} does not hit actual marker pixels'
            report['independent_source_pixel_checks'].append({'type': 'node', 'osm_id': node_id, 'name': name, 'lon_lat': point, 'matched_rgb': target})
        for name, target in [
            ('Meru-Nairobi Highway', (237, 189, 122)),
            ('Embu-Nairobi Highway', (237, 189, 122)),
            ('C71', (244, 230, 167)),
            ('Old Road', (244, 230, 167)),
            ('Del Monte Kenya Pinneapple Farm', (216, 231, 198)),
            ('Kakuzi Plantation', (216, 231, 198)),
        ]:
            candidates = [(way.get('id'), nodes[item.get('ref')]) for way in ways if tagged(way).get('name') == name
                          for item in way.findall('nd') if w < nodes[item.get('ref')][0] < e and s < nodes[item.get('ref')][1] < n]
            matches = [(way_id, point) for way_id, point in candidates if nearby(point, target)]
            assert matches, f'Named-way geographic/color match failed: {name}'
            report['independent_source_pixel_checks'].append({'type': 'way', 'osm_id': matches[0][0], 'name': name, 'lon_lat': matches[0][1], 'matched_rgb': target})
        polygon_matches = Counter()
        for way in ways:
            values = tagged(way)
            kind = 'building' if values.get('building') else 'water' if values.get('natural') == 'water' else None
            if kind is None:
                continue
            refs = [item.get('ref') for item in way.findall('nd')]
            if len(refs) < 4 or refs[0] != refs[-1]:
                continue
            coordinates = [nodes[ref] for ref in refs[:-1]]
            point = tuple(sum(c[i] for c in coordinates) / len(coordinates) for i in range(2))
            if not (w < point[0] < e and s < point[1] < n):
                continue
            target = (217, 208, 197) if kind == 'building' else (165, 212, 228)
            if nearby(point, target, 2):
                polygon_matches[kind] += 1
        assert polygon_matches['building'] >= 3 and polygon_matches['water'] >= 3
        report['source_polygon_pixel_matches'] = dict(polygon_matches)
        font = ImageFont.truetype(str(ROOT / 'gis/fonts/DejaVuSans.ttf'), 15)
        def preview(name, zoom, box, title):
            x0, y0, x1, y1 = map(int, box)
            canvas = Image.new('RGB', (x1 - x0, y1 - y0), '#f5f3ed')
            for tx in range(x0 // 256, (x1 - 1) // 256 + 1):
                for ty in range(y0 // 256, (y1 - 1) // 256 + 1):
                    data = db.execute('SELECT tile_data FROM tiles WHERE zoom_level=? AND tile_column=? AND tile_row=?',
                        (zoom, tx, 2 ** zoom - 1 - ty)).fetchone()
                    assert data, 'Preview requested outside tile grid'
                    with Image.open(io.BytesIO(data[0])) as image:
                        canvas.paste(image.convert('RGB'), (tx * 256 - x0, ty * 256 - y0))
            framed = Image.new('RGB', (canvas.width, canvas.height + 82), 'white')
            framed.paste(canvas, (0, 40))
            draw = ImageDraw.Draw(framed)
            draw.text((10, 10), title + ' | north up, east right', font=font, fill='#283d38')
            draw.text((10, framed.height - 30), '© OpenStreetMap contributors | openstreetmap.org/copyright | ODbL 1.0', font=font, fill='#283d38')
            path = GIS / 'previews' / name
            framed.save(path)
            report['previews'].append({'path': path.relative_to(ROOT).as_posix(), 'zoom': zoom,
                'map_pixel_box': [x0, y0, x1, y1], 'dimensions': list(framed.size), 'sha256': digest(path)})
        left, top = pixel(w, n, 14)
        right, bottom = pixel(e, s, 14)
        preview('kenol-overview-z14.png', 14, [left, top, right, bottom], 'Kenol 10 x 10 km | actual MBTiles z14')
        cx, cy = pixel(lon, lat, 17)
        preview('kenol-centre-z17.png', 17, [cx - 768, cy - 640, cx + 768, cy + 640], 'Kenol public town centre | actual MBTiles z17, native pixels')
        cx, cy = pixel(*nodes['3097283695'], 17)
        preview('kabati-z17.png', 17, [cx - 640, cy - 512, cx + 640, cy + 512], 'Kabati OSM village | actual MBTiles z17, native pixels')
        # Centre 2x2 native-tile samples for every supported zoom.
        sheet = Image.new('RGB', (5 * 512, 512 + 90), 'white')
        draw = ImageDraw.Draw(sheet)
        for index, zoom in enumerate(range(13, 18)):
            px, py = pixel(lon, lat, zoom)
            tx, ty = int(px // 256), int(py // 256)
            draw.text((index * 512 + 10, 10), f'z{zoom} | native adjacent 256px tiles', font=font, fill='#283d38')
            for dx in range(2):
                for dy in range(2):
                    data = db.execute('SELECT tile_data FROM tiles WHERE zoom_level=? AND tile_column=? AND tile_row=?',
                        (zoom, tx - 1 + dx, 2 ** zoom - 1 - (ty - 1 + dy))).fetchone()
                    assert data
                    with Image.open(io.BytesIO(data[0])) as image:
                        sheet.paste(image.convert('RGB'), (index * 512 + dx * 256, 40 + dy * 256))
        draw.text((10, sheet.height - 30), '© OpenStreetMap contributors | https://www.openstreetmap.org/copyright | ODbL 1.0', font=font, fill='#283d38')
        sheet_path = GIS / 'previews/zoom-samples.png'
        sheet.save(sheet_path)
        report['previews'].append({'path': sheet_path.relative_to(ROOT).as_posix(), 'dimensions': list(sheet.size), 'sha256': digest(sheet_path)})
    report['elapsed_seconds'] = round(time.perf_counter() - started, 3)
    report['result'] = 'PASS'
    (GIS / 'validation.json').write_text(json.dumps(report, indent=2, ensure_ascii=False) + '\n', encoding='utf-8')
    print(json.dumps(report, indent=2, ensure_ascii=False))


if __name__ == '__main__':
    main()
