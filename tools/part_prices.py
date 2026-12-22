# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (c) 2026 Sillyw0rld
"""Career prices for generated upgrade parts.

Stock career prices a part from its jbeam ``information.value`` (default 100
when absent — ``career/modules/partShopping.lua``). Most generated parts have
no value, so every generated part gets one here:

    value = max(minValue, round(carValue * fraction))

``fraction`` comes from ``tools/part_prices.json`` by part kind and tier
(street / sport / race / tyre compound); the car's own export ``Value`` makes
a Civic's parts cheaper than a hypercar's. Parts that already carry a numeric
``information.value`` (brake templates, drivetrain conversion parts) keep it.

The pass rewrites nothing else: ``"value":N`` is injected as text at the start
of each part's ``information`` object, so generated files keep their exact
formatting. The Lua port (generator/partprices.lua) must stay byte-identical.
"""
import math
import json
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
# the frozen generator keeps its data under _internal/tools, not next to this module
from runtime_paths import TOOLS  # noqa: E402
TABLE_PATH = TOOLS / 'part_prices.json'

# Generated upgrade catalogues that map part names to kind/tier rows.
UPGRADE_PARTS = 'lua/ge/extensions/raceprep/upgrade-parts.json'
ENGINE_PARTS = 'lua/common/raceprep/engine-parts.json'

TIERS = {'stock', 'street', 'sport', 'race'}

_PART_KEY = re.compile(r'"([^"\n]+)"\s*:')


def load_table(path=None):
    """The tunable price table; see tools/part_prices.json for the schema."""
    data = json.loads(Path(path or TABLE_PATH).read_text())
    if data.get('schemaVersion') != 1:
        raise ValueError('unsupported part_prices schema')
    return data


def resolve(name, parts, swaps):
    """Map a generated part name to its (kind, tier) price row.

    The catalogues are authoritative where they list the part (tyre/brake/
    aero/body rows carry kind + compound/level/kit/stage; the swaps map names
    the swap engine part). Everything else is classified by name.
    """
    row = parts.get(name)
    if isinstance(row, dict):
        kind = row.get('kind') or 'default'
        for key in ('compound', 'level', 'kit', 'stage'):
            if row.get(key):
                return kind, str(row[key])
        return kind, 'default'
    if name in swaps:
        return 'swap', 'default'
    if name.startswith('rp_engine_'):
        if name.endswith('_hub'):
            return 'engineHub', 'default'
        kind = 'induction' if '_induction_' in name else 'engine'
        tier = name.rsplit('_', 1)[-1]
        return kind, tier if tier in TIERS else 'default'
    if name.startswith('rp_swap_'):
        return 'swapPart', 'default'
    if name.startswith('rp_dt_'):
        return 'drivetrain', 'default'
    if name.endswith('_holder'):
        return 'bodyHolder', 'default'
    return 'default', 'default'


def price(kind, tier, car_value, table):
    fractions = table['fractions']
    row = fractions.get(kind) or fractions['default']
    frac = row.get(tier)
    if frac is None:
        frac = row.get('default', fractions['default']['default'])
    value = int(float(car_value) * float(frac) + 0.5)
    return max(int(table.get('minValue', 25)), value)


def scan_parts(text):
    """Yield (part_name, information_brace_index) for every top-level object
    key whose object contains a direct-child "information" object. Depth is
    tracked string-aware; generated files contain no comments."""
    out = []
    depth = 0
    i, n = 0, len(text)
    part_name = None
    while i < n:
        c = text[i]
        if c == '"':
            j = i + 1
            while j < n:
                if text[j] == '\\':
                    j += 2
                    continue
                if text[j] == '"':
                    break
                j += 1
            k = j + 1
            while k < n and text[k] in ' \t\r\n':
                k += 1
            if k < n and text[k] == ':':
                if depth == 1:
                    part_name = text[i + 1:j]
                elif depth == 2 and text[i + 1:j] == 'information' and part_name is not None:
                    m = k + 1
                    while m < n and text[m] in ' \t\r\n':
                        m += 1
                    if m < n and text[m] == '{':
                        out.append((part_name, m))
                i = k + 1
                continue
            i = j + 1
        elif c == '{':
            depth += 1
            i += 1
        elif c == '}':
            depth -= 1
            i += 1
        else:
            i += 1
    return out


def apply(root, car_values, table, parts=None, swaps=None):
    """Inject information.value into every generated part under ``root``.

    ``root`` is the output folder containing ``vehicles/<model>/``; prices use
    ``car_values[model]`` (``defaultCarValue`` when absent/zero). ``parts`` and
    ``swaps`` are the catalogue rows for tier resolution; by default they are
    read from the output itself. Returns {'parts', 'injected', 'kept'}.
    """
    root = Path(root)
    if parts is None:
        data = json.loads((root / UPGRADE_PARTS).read_text())
        parts = data.get('parts') or {}
    if swaps is None:
        data = json.loads((root / ENGINE_PARTS).read_text())
        swaps = data.get('swaps') or {}
    counts = {'parts': 0, 'injected': 0, 'kept': 0}
    vehicles = root / 'vehicles'
    if not vehicles.is_dir():
        return counts
    for path in sorted(vehicles.rglob('rp_*.jbeam')):
        model = path.relative_to(vehicles).parts[0]
        car_value = car_values.get(model) or table['defaultCarValue']
        text = path.read_text()
        if path.name == 'rp_generic_parts.jbeam':
            # Native source information may contain URLs or nested author
            # metadata. These strict JSON clones already carry fixed prices.
            for part in json.loads(text).values():
                value = part.get('information', {}).get('value')
                if not isinstance(value, (int, float)) or isinstance(value, bool) or not math.isfinite(value) or value <= 0:
                    raise ValueError('Invalid generic part price: '+str(path))
                counts['parts'] += 1
                counts['kept'] += 1
            continue
        if '//' in text or '/*' in text:
            raise ValueError('commented generated file unsupported: ' + str(path))
        edits = []
        for name, info_brace in scan_parts(text):
            counts['parts'] += 1
            # generated information blocks are flat: the first } ends the object
            end = text.find('}', info_brace)
            if '"value"' in text[info_brace:end]:
                counts['kept'] += 1
                continue
            kind, tier = resolve(name, parts, swaps)
            edits.append((info_brace + 1, '"value":%d,' % price(kind, tier, car_value, table)))
            counts['injected'] += 1
        for pos, snippet in reversed(edits):
            text = text[:pos] + snippet + text[pos:]
        if edits:
            path.write_text(text)
    return counts
