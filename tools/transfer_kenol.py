"""Transfer validated field DATA only to the authorized Samsung's Downloads.
No install, location/settings/permission requests or app/UI automation.
Uses a unique owned staging file and mv -n; never clobbers a phone file.
"""
import hashlib
import json
from pathlib import Path
import shlex
import subprocess
import time
import uuid

ROOT = Path(__file__).resolve().parents[1]
GIS = ROOT / 'gis/kenol'
ADB = 'adb'  # Resolve from the caller's PATH.


def main():
    record = GIS / 'android-transfer.json'
    assert not record.exists(), 'Transfer already recorded; no automatic repeat'
    manifest = json.loads((GIS / 'render-manifest.json').read_text())
    validation = json.loads((GIS / 'validation.json').read_text())
    package = ROOT / manifest['output']
    with package.open('rb') as file:
        checksum = hashlib.file_digest(file, 'sha256').hexdigest()
    assert validation['result'] == 'PASS' and checksum == manifest['sha256'] == validation['sha256']
    def adb(*args, check=True):
        return subprocess.run([str(ADB), *args], capture_output=True, text=True, timeout=120, check=check)
    def shell(command, check=True):
        return adb('shell', command, check=check)
    def exists(path):
        result = shell(f'test -e {shlex.quote(path)} || test -L {shlex.quote(path)}', check=False)
        assert result.returncode in (0, 1), 'Could not safely check destination'
        return result.returncode == 0
    assert adb('get-state').stdout.strip() == 'device', 'Exactly one authorized device required'
    model = shell('getprop ro.product.model').stdout.strip()
    assert model == 'SM-A566B', 'Stop: connected device is not the authorized Samsung model'
    remote = '/sdcard/Download/kenol_test.mbtiles'
    base_existed = exists(remote)
    if base_existed:
        print('Existing kenol_test.mbtiles preserved; selecting a checksummed alternative name.')
        remote = f'/sdcard/Download/kenol_test_{checksum[:12]}.mbtiles'
    assert not exists(remote), 'Destination already exists; stopped without overwriting it'
    staging = f'/sdcard/Download/.kenol-upload-{uuid.uuid4().hex}.part'
    created = False
    started = time.perf_counter()
    try:
        # Reserve only our unique staging path with shell noclobber enabled.
        shell(f'set -C; : > {shlex.quote(staging)}')
        created = True
        transfer = adb('push', str(package), staging)
        uploaded = shell(f'sha256sum {shlex.quote(staging)}').stdout.split()[0]
        assert uploaded == checksum, 'Phone staging checksum mismatch; no final file delivered'
        shell(f'mv -n {shlex.quote(staging)} {shlex.quote(remote)}')
        assert not exists(staging), 'Destination appeared during transfer; existing file was not overwritten'
        final = shell(f'sha256sum {shlex.quote(remote)}').stdout.split()[0]
        assert final == checksum
        result = {'device_model': model, 'authorization_state': 'device',
            'local_path': manifest['output'], 'remote_path': remote,
            'bytes': package.stat().st_size, 'sha256_local_and_phone': checksum,
            'base_destination_preexisted': base_existed,
            'delivery': 'PASS: adb push to unique staging, checksum, mv -n, final checksum',
            'elapsed_seconds': round(time.perf_counter() - started, 3),
            'app_import_or_activation': 'NOT PERFORMED: user must use Android Map Library',
            'gps_acceptance': 'NOT TESTED by this transfer',
            'privacy': 'No device location, UI capture, raw phone logs or private database accessed; no permission/settings changes'}
        record.write_text(json.dumps(result, indent=2) + '\n', encoding='utf-8')
        print(json.dumps(result, indent=2))
    finally:
        if created and exists(staging):
            shell(f'rm -f {shlex.quote(staging)}')  # only this invocation's owned temporary file


if __name__ == '__main__':
    main()
