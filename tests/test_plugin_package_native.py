# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (c) 2026 Sillyw0rld
"""Installs the plugin zip the way BeamJoy does, then runs its generator; no network or server."""
import argparse
import io
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--archive', type=Path)
    args = parser.parse_args()
    if not args.archive:
        print('SKIP: native plugin gate requires --archive')
        return
    windows = sys.platform == 'win32'
    with zipfile.ZipFile(args.archive) as z:
        with zipfile.ZipFile(io.BytesIO(z.read('Resources/Client/BJR_RacePrep.zip'))) as client:
            native_parts = len(json.loads(client.read('lua/ge/extensions/raceprep/native-parts.json'))['parts'])
    with tempfile.TemporaryDirectory(prefix='rp plugin é ') as tmp:
        server = Path(tmp).resolve() / 'my server'
        work = server / 'Resources/Server/BeamJoyData/plugins'
        work.mkdir(parents=True)
        (server / 'Resources/Client').mkdir()
        shutil.copyfile(args.archive, work / 'pkg.zip')
        # the installer's own commands: unzip on Linux, .NET's ZipFile on Windows
        unpack = (['powershell', '-NoProfile', '-Command', "Add-Type -A System.IO.Compression.FileSystem; [IO.Compression.ZipFile]::ExtractToDirectory('pkg.zip','extract')"]
                  if windows else ['unzip', '-q', '-o', 'pkg.zip', '-d', 'extract'])
        subprocess.run(unpack, cwd=work, check=True, timeout=300)
        plugin = server / 'Resources/Server/RacePrep'
        shutil.move(work / 'extract/Resources/Server/RacePrep', plugin)
        shutil.move(work / 'extract/Resources/Client/BJR_RacePrep.zip', server / 'Resources/Client/BJR_RacePrep.zip')
        shutil.copyfile(ROOT / 'donors/default/engines/hawk_el_chapo.zip', server / 'Resources/Client/car.zip')
        exe = 'Resources/Server/RacePrep/generator/' + ('windows/bjrme-generator.exe' if windows else 'linux/bjrme-generator')
        result_file = 'Resources/Server/RacePrep/updater/last-run.json'
        def run():
            # what PartsUpdater.lua starts, from the server's folder, without Python
            done = subprocess.run([str(server / exe), '--beammp', '.', '--result', result_file], cwd=server,
                                  env=dict(os.environ, PATH='', PYTHONPATH='', PYTHONHOME=''),
                                  capture_output=True, text=True, encoding='utf8', timeout=600)
            assert done.returncode == 0, done.stdout + done.stderr
            return done.stdout, json.loads((server / result_file).read_text(encoding='utf8'))
        output, result = run()
        assert result['status'] == 'updated' and result['newCars'], result
        parts = re.search(r'Validated (\d+) parts', output)
        assert parts and int(parts.group(1)) - native_parts == 583, output
        output, result = run()
        assert result['status'] == 'up-to-date', result
        print('PASS: installed like BeamJoy does it, the plugin builds all 583 parts of a car, engine and drivetrain swaps included; the next start has nothing to do')


if __name__ == '__main__':
    main()
