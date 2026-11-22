"""Generate a deterministic synthetic MBTiles 1.3 raster fixture (Pillow required).

Run: python tools/generate_demo_mbtiles.py
This is NOT geographic imagery or a map of any real place.
"""
import hashlib
import io
import math
import sqlite3
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

DEST = Path(__file__).resolve().parents[1] / 'assets/maps/synthetic_test.mbtiles'
COVERAGE = {4: (range(7, 9), range(7, 9)),
            5: (range(14, 18), range(14, 18)),
            6: (range(28, 36), range(28, 36))}
FONT = ImageFont.load_default()


def xyz_to_tms(z, y):
    return (1 << z) - 1 - y


def north_latitude(y, z):
    return math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * y / (1 << z)))))


def tile_png(z, x, y):
    image = Image.new('RGB', (256, 256), (238, 246, 238))
    draw = ImageDraw.Draw(image)
    draw.rectangle((0, 0, 255, 255), outline=(33, 76, 75), width=3)
    draw.rectangle((10, 10, 245, 245), outline=(85, 140, 131), width=1)
    draw.line((128, 0, 128, 255), fill=(190, 210, 200), width=1)
    draw.line((0, 128, 255, 128), fill=(190, 210, 200), width=1)
    draw.polygon(((128, 18), (113, 52), (143, 52)), fill=(12, 92, 80))
    draw.text((148, 23), 'N / TOP', fill=(12, 92, 80), font=FONT)
    draw.text((22, 76), 'SYNTHETIC TEST', fill=(16, 59, 53), font=FONT)
    draw.text((22, 101), 'NOT REAL MAP DATA', fill=(16, 59, 53), font=FONT)
    draw.text((22, 145), f'XYZ z={z} x={x} y={y}', fill=(16, 59, 53), font=FONT)
    draw.text((22, 167), f'TMS row={xyz_to_tms(z, y)}', fill=(16, 59, 53), font=FONT)
    draw.text((22, 218), 'W <       > E', fill=(16, 59, 53), font=FONT)
    output = io.BytesIO()
    image.save(output, format='PNG', optimize=False, compress_level=9)
    return output.getvalue()


def main():
    DEST.parent.mkdir(parents=True, exist_ok=True)
    # Build in memory then write once to avoid a partial output on failure.
    db = sqlite3.connect(':memory:')
    db.executescript('''CREATE TABLE metadata (name TEXT PRIMARY KEY, value TEXT);
        CREATE TABLE tiles (zoom_level INTEGER, tile_column INTEGER,
          tile_row INTEGER, tile_data BLOB,
          PRIMARY KEY (zoom_level, tile_column, tile_row));''')
    north = north_latitude(7, 4)
    south = north_latitude(9, 4)
    metadata = {'name': 'Synthetic tile orientation test (NOT a real map)',
                'type': 'baselayer', 'version': '1.3', 'format': 'png',
                'bounds': f'-22.5,{south:.8f},22.5,{north:.8f}',
                'center': '0,0,5', 'minzoom': '4', 'maxzoom': '6',
                'description': 'Synthetic test tiles; not Thika or geographic data'}
    db.executemany('INSERT INTO metadata VALUES (?, ?)', metadata.items())
    for z, (xs, ys) in COVERAGE.items():
        for x in xs:
            for y in ys:
                db.execute('INSERT INTO tiles VALUES (?, ?, ?, ?)',
                           (z, x, xyz_to_tms(z, y), tile_png(z, x, y)))
    db.commit()
    # VACUUM INTO ensures stable page order, without deleting a previous fixture.
    if DEST.exists():
        raise SystemExit(f'{DEST} exists: move it manually before regeneration')
    target = sqlite3.connect(str(DEST))
    db.backup(target)
    target.close()
    db.close()
    data = DEST.read_bytes()
    print(f'{DEST}: {len(data)} bytes; sha256 {hashlib.sha256(data).hexdigest()}')
    print(f'bounds: {metadata["bounds"]}; zoom 4..6; 84 PNG tiles')


if __name__ == '__main__':
    main()
