"""Independent source/SQLite/PNG checks and tiled preview; Python + Pillow only.
Run: python tools/test_thika_mbtiles.py
"""
import hashlib
import io
import json
import math
from pathlib import Path
import sqlite3
import unittest
import xml.etree.ElementTree as ET
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = ROOT / 'assets/maps/thika_demo.mbtiles'
BOUNDS = (37.04403, -1.05126, 37.06470, -1.03553)


def pixel(lon, lat, z):
    scale = 256 * 2 ** z
    return ((lon + 180) / 360 * scale,
            (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * scale)


class ThikaTests(unittest.TestCase):
    def test_package_metadata_and_orientation(self):
        manifest = json.loads((ROOT / 'gis/manifest.json').read_text())
        self.assertEqual(hashlib.sha256(PACKAGE.read_bytes()).hexdigest(), manifest['sha256'])
        self.assertEqual(PACKAGE.stat().st_size, manifest['bytes'])
        self.assertIn(manifest['sha256'], (ROOT / 'lib/features/map_storage/thika_package.dart').read_text())
        with sqlite3.connect(f'file:{PACKAGE.as_posix()}?mode=ro', uri=True) as db:
            self.assertEqual(db.execute('PRAGMA integrity_check').fetchone()[0], 'ok')
            metadata = dict(db.execute('SELECT name,value FROM metadata'))
            self.assertEqual(metadata['format'], 'png')
            self.assertEqual(tuple(map(float, metadata['bounds'].split(','))), BOUNDS)
            self.assertEqual((metadata['minzoom'], metadata['maxzoom']), ('14', '17'))
            self.assertIn('OpenStreetMap', metadata['attribution'])
            self.assertEqual(dict(db.execute('SELECT zoom_level,count(*) FROM tiles GROUP BY zoom_level')),
                             {14: 2, 15: 6, 16: 20, 17: 48})
            for z in range(14, 18):
                left, top = pixel(BOUNDS[0], BOUNDS[3], z)
                right, bottom = pixel(BOUNDS[2], BOUNDS[1], z)
                expected = {(x, y) for x in range(int(left // 256), int(right // 256) + 1)
                            for y in range(int(top // 256), int(bottom // 256) + 1)}
                actual = set()
                for x, row, data in db.execute('SELECT tile_column,tile_row,tile_data FROM tiles WHERE zoom_level=?', (z,)):
                    xyz_y = (2 ** z - 1) - row
                    actual.add((x, xyz_y))
                    with Image.open(io.BytesIO(data)) as image:
                        self.assertEqual(image.format, 'PNG')
                        self.assertEqual(image.size, (256, 256))
                        image.load()
                self.assertEqual(actual, expected)  # rejects an XYZ-as-TMS export

    def test_real_features_align_with_rendered_pixels(self):
        z = 17
        with sqlite3.connect(f'file:{PACKAGE.as_posix()}?mode=ro', uri=True) as db:
            tiles = {}
            for x, row, data in db.execute('SELECT tile_column,tile_row,tile_data FROM tiles WHERE zoom_level=?', (z,)):
                tiles[x, 2 ** z - 1 - row] = Image.open(io.BytesIO(data)).convert('RGB')
        minx = min(x for x, y in tiles); miny = min(y for x, y in tiles)
        maxx = max(x for x, y in tiles); maxy = max(y for x, y in tiles)
        mosaic = Image.new('RGB', ((maxx-minx+1)*256, (maxy-miny+1)*256))
        for (x, y), image in tiles.items():
            mosaic.paste(image, ((x-minx)*256, (y-miny)*256))
        # Adjacent tiles are pasted without scaling or overlap; inspect this image for seams.
        left, top = pixel(BOUNDS[0], BOUNDS[3], z)
        right, bottom = pixel(BOUNDS[2], BOUNDS[1], z)
        mosaic.crop((int(left-minx*256), int(top-miny*256), int(right-minx*256), int(bottom-miny*256))).save(ROOT / 'gis/previews/thika-z17-tiles.png')
        source = ET.parse(ROOT / 'gis/source/thika.osm').getroot()
        nodes = {n.get('id'): (float(n.get('lon')), float(n.get('lat'))) for n in source.findall('node')}
        tagged = lambda e: {t.get('k'): t.get('v') for t in e.findall('tag')}
        self.assertEqual(hashlib.sha256((ROOT / 'gis/source/thika.osm').read_bytes()).hexdigest(),
                         '7a5a290476ee3f36ca0dfff5bfb5ed23be4654bdf7f5cfa9fa00dcadf32b5447')
        # Verify named source geometry hits cartographic colors at independently projected points.
        def nearby_color(lon, lat, predicate):
            x, y = pixel(lon, lat, z); x -= minx*256; y -= miny*256
            for dx in range(-5, 6):
                for dy in range(-5, 6):
                    xx, yy = int(x)+dx, int(y)+dy
                    if 0 <= xx < mosaic.width and 0 <= yy < mosaic.height:
                        if predicate(*mosaic.getpixel((xx, yy))):
                            return True
            return False
        def check_way(name, predicate):
            points = [nodes[n.get('ref')] for way in source.findall('way') if tagged(way).get('name') == name
                      for n in way.findall('nd') if n.get('ref') in nodes]
            supported = [(lon,lat) for lon,lat in points if BOUNDS[0]<lon<BOUNDS[2] and BOUNDS[1]<lat<BOUNDS[3]]
            self.assertTrue(supported)
            self.assertTrue(any(nearby_color(lon,lat,predicate) for lon,lat in supported), name)
        check_way('Thika Road', lambda r,g,b: r>210 and 155<g<215 and b<160)
        check_way('Komu', lambda r,g,b: b>130 and b>r+25 and g>r+15)
        node = source.find("node[@id='6054437310']")
        self.assertEqual(tagged(node)['name'], 'Trojan Petrol Station')
        self.assertTrue(nearby_color(*nodes['6054437310'], lambda r,g,b: b>r and r>g))
        print('Source-checked Trojan Petrol Station lon/lat:', nodes['6054437310'])


if __name__ == '__main__':
    unittest.main()
