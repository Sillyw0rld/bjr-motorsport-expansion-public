# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (c) 2026 Sillyw0rld
"""The zip for BeamJoy's `bj plugin install bjrme`, and the tools that run from inside the plugin folder."""
import contextlib
import io
import json
from pathlib import Path
import shutil
import stat
import sys
import tempfile
import unittest
import zipfile
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT), str(ROOT / 'tools')]
import build_release
import donor_registry
import generation_lock
import generator
import release_updates as U

RACEPREP = 'Resources/Server/RacePrep/'


class PluginZip(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix='rp plugin é ')
        tmp = Path(cls.tmp.name)
        cls.play = {}
        for system, exe in (('linux', 'bjrme-generator'), ('windows', 'bjrme-generator.exe')):
            native = tmp / system
            (native / '_internal').mkdir(parents=True)
            (native / exe).write_bytes(system.encode())
            (native / '_internal/lib').write_bytes(b'lib ' + system.encode())
            cls.play[system] = tmp / (system + '.zip')
            with contextlib.redirect_stdout(io.StringIO()):
                build_release.build(cls.play[system], generator_dir=native)
        cls.zip = tmp / 'out' / build_release.PLUGIN_ZIP
        with contextlib.redirect_stdout(io.StringIO()):
            build_release.build_plugin((cls.play['linux'], cls.play['windows']), cls.zip)

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def test_beamjoy_downloads_this_one(self):
        # the installer takes the release's first zip; GitHub lists them by name
        names = [f'bjrme-{e}-{s}-x64.zip' for e in ('play', 'custom') for s in ('linux', 'windows')]
        self.assertEqual(sorted(names + [build_release.PLUGIN_ZIP])[0], build_release.PLUGIN_ZIP)
        self.assertEqual(build_release.PLUGIN_ZIP, U.PLUGIN_ASSET)

    def test_layout_beamjoy_accepts(self):
        with zipfile.ZipFile(self.zip) as z, zipfile.ZipFile(self.play['linux']) as play, zipfile.ZipFile(self.play['windows']) as win:
            names = z.namelist()
            self.assertEqual({n.split('/')[2] for n in names if n.startswith('Resources/Server/')}, {'RacePrep'})
            self.assertEqual([n for n in names if n.startswith('Resources/Client/')], ['Resources/Client/BJR_RacePrep.zip'])
            self.assertFalse([n for n in names if '..' in n or '\\' in n or n.startswith('/')])
            self.assertLess(len(names), 1500, 'BeamJoy reads at most about 2000 entries')
            self.assertLess(max(map(len, names)), 170, 'Windows path limit, inside the installer\'s own work folder')
            # everything the Play edition's plugin has, unchanged
            for name in play.namelist():
                if name.startswith(RACEPREP) or name == 'Resources/Client/BJR_RacePrep.zip':
                    self.assertEqual(z.read(name), play.read(name), name)
                if name.startswith('BJRME-donors/default/'):
                    self.assertEqual(z.read(RACEPREP + name[len('BJRME-'):]), play.read(name), name)
            self.assertEqual(z.read(RACEPREP + 'generator/linux/bjrme-generator'), b'linux')
            self.assertEqual(z.read(RACEPREP + 'generator/linux/_internal/lib'), b'lib linux')
            self.assertEqual(z.read(RACEPREP + 'generator/windows/bjrme-generator.exe'), b'windows')
            self.assertEqual(z.read(RACEPREP + 'generator/windows/_internal/lib'), b'lib windows')
            mode = z.getinfo(RACEPREP + 'generator/linux/bjrme-generator').external_attr >> 16
            self.assertTrue(mode & stat.S_IXUSR and mode & stat.S_IXOTH, 'runnable once unpacked')
            manifest = json.loads(z.read(RACEPREP + 'plugin-release.json'))
            self.assertEqual(manifest['version'], json.loads(win.read('bjrme-release.json'))['version'])
            # these belong to the full download only
            self.assertFalse([n for n in names if n.startswith(('bjrme-', 'start-', 'BJRME-donors'))])

    def test_refuses_the_wrong_zips(self):
        linux, windows = self.play['linux'], self.play['windows']
        with self.assertRaisesRegex(ValueError, 'not the Play zip for linux'):
            build_release.build_plugin((windows, linux), self.zip.with_name('x.zip'))
        other = self.zip.with_name('other.zip')
        with zipfile.ZipFile(windows) as a, zipfile.ZipFile(other, 'w') as b:
            for name in a.namelist():
                data = a.read(name)
                if name == 'bjrme-release.json':
                    data = json.dumps({**json.loads(data), 'commit': 'f' * 40}).encode()
                b.writestr(name, data)
        with self.assertRaisesRegex(ValueError, 'different builds'):
            build_release.build_plugin((linux, other), self.zip.with_name('x.zip'))


class InstalledPlugin(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix='rp plugin é ')
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.plugin = self.root / RACEPREP
        self.plugin.mkdir(parents=True)
        (self.root / 'Resources/Client').mkdir()

    def test_donors_from_the_plugin_folder(self):
        donors = self.root / 'BJRME-donors'
        shutil.copytree(ROOT / 'donors/default', self.plugin / 'donors/default')
        registry = donor_registry.load(donors)
        self.assertEqual((registry['edition'], registry['counts']['default']), ('play', 21))
        # the administrator's own donors still work beside them
        own = donors / 'custom/engines'
        own.mkdir(parents=True)
        self.assertEqual(donor_registry.default_folder(donors), self.plugin / 'donors/default')
        # a full download keeps to its own folder: Custom ships none on purpose
        (self.root / 'bjrme-release.json').write_text('{}')
        self.assertEqual(donor_registry.load(donors)['edition'], 'custom')
        (self.root / 'bjrme-release.json').unlink()
        (donors / 'default').mkdir()
        self.assertEqual(donor_registry.default_folder(donors), donors / 'default')

    def test_finds_its_server(self):
        for exe in (self.root / 'bjrme-generator/bjrme-generator', self.plugin / 'generator/linux/bjrme-generator'):
            self.assertEqual(generator.server_root(exe), self.root)

    def test_waits_for_a_running_generator(self):
        busy = generation_lock.GenerationRunning('busy')
        with patch.object(generator.time, 'sleep'):
            calls = [busy, busy, {'status': 'up-to-date', 'newCars': []}]
            def update():
                step = calls.pop(0)
                if isinstance(step, Exception):
                    raise step
                return step
            # the build it waited for changed the zip after this server read it
            self.assertEqual(generator.update_when_free(update, 60)['status'], 'updated')
            calls = [{'status': 'up-to-date'}]
            self.assertEqual(generator.update_when_free(update, 60)['status'], 'up-to-date')
            calls = [busy, {'status': 'updated'}]
            with self.assertRaises(generation_lock.GenerationRunning):
                generator.update_when_free(update, 0)
            calls = [generation_lock.GenerationBusy('left behind'), {'status': 'updated'}]
            with self.assertRaisesRegex(generation_lock.GenerationBusy, 'left behind'):
                generator.update_when_free(update, 60)

    def test_a_live_lock_is_running(self):
        state = self.plugin / 'updater'
        with generation_lock.generation_lock(state):
            with self.assertRaises(generation_lock.GenerationRunning):
                with generation_lock.generation_lock(state):
                    pass
        (state / 'generation.lock').mkdir()
        with self.assertRaises(generation_lock.GenerationBusy) as caught:
            with generation_lock.generation_lock(state):
                pass
        self.assertNotIsInstance(caught.exception, generation_lock.GenerationRunning)

    def test_update_check_says_what_to_do(self):
        (self.plugin / 'updates.json').write_text('{"enabled": true, "repository": "author/project"}')
        (self.plugin / 'plugin-release.json').write_text('{"version": "2.42.0.10"}')
        def latest(tag):
            return json.dumps({'tag_name': tag, 'draft': False, 'prerelease': False, 'assets': []}).encode()
        with patch.object(U, 'fetch', return_value=latest('v2.43.0.20')):
            result = U.check(self.root)
            self.assertEqual(result['status'], 'available')
            self.assertIn(U.PLUGIN_ASSET, result['message'])
            self.assertIn('stop the server', result['message'])
            # nothing can be staged without the launcher
            self.assertIsNone(result['asset'])
            self.assertNotEqual(U.run(self.root, 'stage')['status'], 'staged')
        with patch.object(U, 'fetch', return_value=latest('v2.42.0.10')):
            result = U.check(self.root)
            self.assertEqual(result['status'], 'up-to-date')
            self.assertNotIn('To update', result['message'])


if __name__ == '__main__':
    unittest.main()
