"""The vehicle selector badge script must turn every rating tag the selector
shows into a coloured badge: one rating ("[C 478]") and a car tile's range
("[A 601–671]", and across two classes the mirrored "[E 230 | 556 B]"). A tag it does not match stays plain text,
which is how range tiles lost their badges in BJR:ME."""
import json
import re
import shutil
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MODULE = 'client/lua/ge/extensions/raceprep/selectorBadges.lua'


def script():
    lua = f"package.path='client/lua/?.lua;'..package.path io.write(dofile('{MODULE}').js())"
    return subprocess.run(['luajit', '-e', lua], cwd=ROOT, check=True, capture_output=True, text=True).stdout


@unittest.skipUnless(shutil.which('luajit') and shutil.which('node'), 'needs luajit and node')
class SelectorBadges(unittest.TestCase):
    def test_tags_the_selector_shows(self):
        js = script()
        m = re.search(r'var RE=(/.*?/);\n', js)
        self.assertIsNotNone(m, 'badge regex not found')
        cases = {
            'Civetta Scintilla  [A 612]': ['Civetta Scintilla', 'A', '612', None, None, None],
            'Civetta Scintilla  [A 601–671]': ['Civetta Scintilla', 'A', '601', '671', None, None],
            'Civetta Scintilla  [A 601 | 716 S]': ['Civetta Scintilla', 'A', '601', None, '716', 'S'],
            'Autobello Piccolina  [E 230 | 556 B]': ['Autobello Piccolina', 'E', '230', None, '556', 'B'],
            'Civetta Scintilla  [A 601 – S 716]': None,   # the old two-chip text is not a tag any more
            'Hawk TrackEater  [P 985]': ['Hawk TrackEater', 'P', '985', None, None, None],
            'Kart  [— Not rated yet]': None,
            'Scintilla [A 612] (Performance Class: Class A)': None,
        }
        node = (f'const RE={m.group(1)};const cases={json.dumps(list(cases))};'
                'console.log(JSON.stringify(cases.map(s=>{const r=RE.exec(s);return r?r.slice(1).map(x=>x===undefined?null:x):null})))')
        got = json.loads(subprocess.run(['node', '-e', node], check=True, capture_output=True, text=True).stdout)
        for (text, want), result in zip(cases.items(), got):
            self.assertEqual(result, want, text)

    def test_badge_shows_the_range_and_both_classes(self):
        js = script()
        # two classes: low class left, both numbers in the middle, high class right
        self.assertIn("m[6]?cls(m[2])+'<span class=\"p\">'+m[3]+'<span class=\"v\">|</span>'+m[5]+'</span>'+cls(m[6])", js)
        # one class: the number part carries the range end
        self.assertIn(":cls(m[2])+'<span class=\"p\">'+m[3]+(m[4]?'\\u2013'+m[4]:'')+'</span>'", js)
        # the two-class tag is drawn tighter (class "m") so the car name keeps room
        self.assertIn("nb.className=m[6]?'rp-badge m':'rp-badge'", js)
        self.assertIn('.rp-badge.m .c,.rp-badge.m .p{padding:0 .26em}', js)
        self.assertIn('#raceprep-bjr-root', js)  # never restyles the BJR:ME window

    def test_colours_cover_every_class(self):
        js = script()
        for cls in 'EDCBASRPX':
            self.assertRegex(js, cls + r":\['#[0-9a-f]{6}','#[0-9a-f]{6}'\]")


if __name__ == '__main__':
    unittest.main(verbosity=2)
