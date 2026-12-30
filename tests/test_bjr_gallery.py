# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (c) 2026 Sillyw0rld
"""Keep the player gallery navigable on case-sensitive GitHub paths."""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]


class Gallery(unittest.TestCase):
    def test_release_screenshot_paths(self):
        # Only the original files go in server updates. The full gallery lives on GitHub.
        shipped = set('''
            achievements-titles challenges crews driver-card
            hall-of-fame licence-progress race-hud race-rules-upgrades
            race-weekend results reward-card seasons-crews
            setup-gearing start-race-presets track-settings upgrades-automation
            upgrades-dyno upgrades-workshop vehicle-selector-pi
        '''.split())
        self.assertEqual({p.name for p in (ROOT / 'docs/screenshots').iterdir()},
                         {name + '.webp' for name in shipped})

    def test_player_links_and_images(self):
        readme = (ROOT / 'README.md').read_text()
        folder = ROOT / 'docs/artwork/menus'
        self.assertIn('/tree/main/docs/artwork/menus)', readme)
        gallery = (folder / 'README.md').read_text()
        images = {folder / path for path in re.findall(r'!\[.*?\]\(([^)]+[.]webp)\)', gallery)}
        links = {path.stem for path in images}
        core = {'grid', 'results', 'challenges', 'race-weekend', 'upgrades-workshop',
                'setup', 'licence-progress', 'crews', 'seasons-drivers', 'championship',
                'settings', 'panel', 'panel-staff', 'vehicle-selector-pi', 'grid-pi', 'selector-etki', 'selector-automation',
                'upgrades-dyno',
                'upgrades-brakes', 'upgrades-automation', 'upgrades-width', 'upgrades-body'}
        self.assertFalse(core - links, 'Missing panels: ' + str(sorted(core - links)))
        images.update(ROOT / path for path in re.findall(r'!\[.*?\]\((docs/[^)]+[.]webp)\)', readme))
        for path in images:
            with self.subTest(image=path.name):
                image = path.read_bytes()
                self.assertEqual(image[:4], b'RIFF')
                self.assertEqual(image[8:12], b'WEBP')
                self.assertEqual(int.from_bytes(image[4:8], 'little') + 8, len(image))


if __name__ == '__main__':
    unittest.main()
