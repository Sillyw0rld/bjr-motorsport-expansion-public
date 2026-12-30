# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (c) 2026 Sillyw0rld
"""Run the shipped Angular controller without the game or a browser."""
from pathlib import Path
import subprocess
import unittest


class MenuTest(unittest.TestCase):
    def test_controller(self):
        subprocess.run(['node', 'tests/bjr_menu.cjs'], check=True,
                       cwd=Path(__file__).resolve().parents[1])


if __name__ == '__main__':
    unittest.main()
