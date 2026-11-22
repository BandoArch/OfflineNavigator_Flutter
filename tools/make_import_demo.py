"""Create a distinct, legitimate manual-import test copy; never alters the bundle.

python tools/make_import_demo.py
Copy build/a004-manual/thika_import_check.mbtiles to Android Downloads yourself,
then select it using Import map. Geometry/tiles/attribution are unchanged.
"""
import hashlib
from pathlib import Path
import shutil
import sqlite3

root = Path(__file__).resolve().parents[1]
source = root / 'assets/maps/thika_demo.mbtiles'
target = root / 'build/a004-manual/thika_import_check.mbtiles'
if target.exists():
    raise SystemExit(f'Refusing to replace existing {target}')
target.parent.mkdir(parents=True, exist_ok=True)
shutil.copyfile(source, target)
db = sqlite3.connect(target)
try:
    db.execute("UPDATE metadata SET value='Thika extract — import check copy' WHERE name='name'")
    db.commit()
    db.execute('VACUUM')
finally:
    db.close()
print(target)
print('bytes:', target.stat().st_size)
print('sha256:', hashlib.sha256(target.read_bytes()).hexdigest())
print('This is the existing limited Thika dataset with a test package name, not expanded geography.')
