"""Independent SQLite/PNG fixture validation: python tools/test_demo_mbtiles.py"""
import hashlib
import io
import sqlite3
import unittest
from pathlib import Path

from PIL import Image

FIXTURE = Path(__file__).resolve().parents[1] / 'assets/maps/synthetic_test.mbtiles'
SHA256 = '7514d639fe71117368899e75db63456d541b2549731d80056c450ae3cf84b761'


class FixtureTests(unittest.TestCase):
    def test_integrity_and_metadata(self):
        self.assertEqual(hashlib.sha256(FIXTURE.read_bytes()).hexdigest(), SHA256)
        with sqlite3.connect(FIXTURE) as db:
            self.assertEqual(db.execute('PRAGMA integrity_check').fetchone()[0], 'ok')
            metadata = dict(db.execute('SELECT name, value FROM metadata'))
            self.assertEqual(metadata['version'], '1.3')
            self.assertEqual(metadata['format'], 'png')
            self.assertEqual(metadata['bounds'], '-22.5,-21.94304553,22.5,21.94304553')
            self.assertEqual((metadata['minzoom'], metadata['maxzoom']), ('4', '6'))
            self.assertEqual(dict(db.execute('SELECT zoom_level, count(*) FROM tiles GROUP BY zoom_level')),
                             {4: 4, 5: 16, 6: 64})
            self.assertEqual(db.execute('SELECT count(*) FROM tiles').fetchone()[0], 84)
            for z, x, tms_y, data in db.execute('SELECT * FROM tiles'):
                xyz_y = (2 ** z - 1) - tms_y  # independent lookup inversion
                self.assertIn(xyz_y, range({4: 7, 5: 14, 6: 28}[z],
                                           {4: 9, 5: 18, 6: 36}[z]))
                with Image.open(io.BytesIO(data)) as image:
                    self.assertEqual(image.size, (256, 256))
                    self.assertEqual(image.format, 'PNG')
                    self.assertEqual(image.getpixel((128, 30)), (12, 92, 80))  # north arrow

    def test_xyz_tms_north_south_and_neighbors(self):
        with sqlite3.connect(FIXTURE) as db:
            def fetch(x, xyz_y):
                row = 15 - xyz_y  # z4; north xyz=7 -> TMS=8, south xyz=8 -> TMS=7
                data = db.execute('SELECT tile_data FROM tiles WHERE zoom_level=4 '
                                  'AND tile_column=? AND tile_row=?', (x, row)).fetchone()[0]
                return Image.open(io.BytesIO(data)).copy()
            north_west, south_west = fetch(7, 7), fetch(7, 8)
            north_east = fetch(8, 7)
            self.assertNotEqual(north_west.tobytes(), south_west.tobytes())
            self.assertNotEqual(north_west.tobytes(), north_east.tobytes())
            self.assertEqual(north_west.getpixel((128, 30)), south_west.getpixel((128, 30)))
            self.assertEqual(north_west.size, north_east.size)


if __name__ == '__main__':
    unittest.main()
