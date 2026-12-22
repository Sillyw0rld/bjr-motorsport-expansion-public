#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (c) 2026 Sillyw0rld
"""Read installed vanilla archives and propose a reproducible rig fleet.

Metadata ranks configurations for review; it is never treated as measured PI.
Does not launch the game, write profiles, generate upgrades or deploy anything.
"""
import argparse
import csv
import json
import os
from pathlib import Path
import re
import zipfile


def beamng_dir():
    """BeamNG.drive's game folder: BEAMNG_DIR if set, else the Steam library that has it."""
    if os.environ.get('BEAMNG_DIR'):
        return Path(os.environ['BEAMNG_DIR'])
    home = Path.home()
    steam = [home / '.local/share/Steam', home / '.steam/steam',
             Path(os.environ.get('PROGRAMFILES(X86)', 'C:/Program Files (x86)')) / 'Steam']
    for root in steam:
        try:
            text = (root / 'steamapps/libraryfolders.vdf').read_text(errors='replace')
        except OSError:
            continue
        for library in re.findall(r'"path"\s+"([^"]+)"', text):
            game = Path(library.replace('\\\\', '\\')) / 'steamapps/common/BeamNG.drive'
            if game.is_dir():
                return game
    return steam[0] / 'steamapps/common/BeamNG.drive'


VEHICLES = beamng_dir() / 'content/vehicles'
LIGHT_TRUCKS = {'hopper', 'pickup', 'roamer', 'van', 'rockbouncer'}
SPECIAL = re.compile(r'drag|drift|derby|beater|stripped|rolling|crawler|crawl|offroad|off_road|rally|baja|stunt|police|taxi|gambler|tutorial|traffic|worn|bare|rock_rac|trail', re.I)
RACE = re.compile(r'race|racing|track|touring|hillclimb|timeattack|time_attack|cup|gtx', re.I)
SPORT = re.compile(r'sport|gti|gtr|gtz|gt_?|rs_|_rs|turbo|super|ttsport', re.I)


def decode(raw):
    """BeamNG metadata JSON permits comments/trailing commas; keep strings intact."""
    text = raw.decode('utf-8-sig') if isinstance(raw, bytes) else raw
    quoted = r'"(?:[^"\\]|\\.)*"'
    text = re.sub(quoted + r'|//[^\n]*|/\*.*?\*/',
                  lambda m: m[0] if m[0].startswith('"') else ' ', text, flags=re.S)
    text = re.sub(quoted + r'|,\s*(?=[}\]])',
                  lambda m: m[0] if m[0].startswith('"') else '', text)
    return json.loads(text)


def number(value, default=0):
    return float(value) if isinstance(value, (int, float)) and not isinstance(value, bool) else default


def performance(c):
    return number(c.get('power_hp')) / max(1, number(c.get('weight_kg'), 1500))


def select(configs, offroad=False):
    """Three distinct review candidates, excluding specialized/auxiliary builds."""
    road = [c for c in configs if not c['auxiliary'] and
            (offroad or (not SPECIAL.search(c['config']) and 'N2O' not in (c.get('induction') or '')))]
    factory = [c for c in road if c['config_type'] == 'Factory']
    if len(road) < 3 or (not factory and not offroad):
        return [], 'Fewer than three usable configurations or no factory baseline; manual review required.'
    slow = min(factory or road, key=lambda c: (number(c.get('power_hp'), float('inf')), number(c.get('value'), float('inf')), c['config']))
    race_pool = [c for c in road if c is not slow and RACE.search(c['config'])]
    race = max(race_pool or [c for c in road if c is not slow],
               key=lambda c: (performance(c), number(c.get('top_speed_ms')), c['config']))
    remaining = [c for c in factory if c is not slow and c is not race]
    remaining = remaining or [c for c in road if c is not slow and c is not race]
    sport = [c for c in remaining if SPORT.search(c['config']) and performance(c)<=performance(race)]
    target = (performance(slow) + performance(race)) / 2
    medium = min(sport or remaining, key=lambda c: (abs(performance(c)-target), c['config']))
    return [dict(slow, variation='slow', reason='Lowest published factory power; cheapest trim breaks ties.' if factory else 'Only custom configurations exist; lowest-power config used as baseline.'),
            dict(medium, variation='medium', reason='Named sport road config nearest the midpoint power/weight.' if sport else 'No named sport config; road config nearest the midpoint power/weight.'),
            dict(race, variation='race', reason='Race/track config with highest published power/weight.' if race_pool else 'No road-course race config; fastest usable config proxy by published power/weight.')], None


def inventory(root):
    models, excluded, errors = [], [], []
    for path in sorted(Path(root).glob('*.zip')):
        with zipfile.ZipFile(path) as z:
            names = set(z.namelist())
            for member in sorted(names):
                if not (member.startswith('vehicles/') and member.count('/') == 2 and member.endswith('/info.json')):
                    continue
                model = member.split('/')[1]
                try:
                    info = decode(z.read(member))
                except (ValueError, UnicodeError) as exc:
                    errors.append({'archive': path.name, 'member': member, 'error': str(exc)})
                    continue
                typ = info.get('Type')
                if typ != 'Car' and model not in LIGHT_TRUCKS:
                    excluded.append({'model': model, 'type': typ, 'reason': 'Not a car/light truck/ATV: props, trailers, buses and heavy vehicles excluded.'})
                    continue
                configs = []
                for name in sorted(names):
                    if not (name.startswith(f'vehicles/{model}/info_') and name.count('/') == 2 and name.endswith('.json')):
                        continue
                    config = name.rsplit('/', 1)[1][5:-5]
                    if f'vehicles/{model}/{config}.pc' not in names:
                        continue
                    try:
                        r = decode(z.read(name))
                    except (ValueError, UnicodeError) as exc:
                        errors.append({'archive': path.name, 'member': name, 'error': str(exc)})
                        continue
                    configs.append({'model': model, 'config': config, 'archive': str(path),
                                    'config_type': r.get('Config Type'), 'auxiliary': r.get('isAuxiliary', False),
                                    'power_hp': r.get('Power'), 'weight_kg': r.get('Weight'),
                                    'top_speed_ms': r.get('Top Speed'), 'value': r.get('Value'),
                                    'drivetrain': r.get('Drivetrain'), 'fuel': r.get('Fuel Type'),
                                    'propulsion': r.get('Propulsion'), 'induction': r.get('Induction Type'),
                                    'transmission': r.get('Transmission')})
                chosen, reason = select(configs, offroad=model in {'atv','utv','rockbouncer'})
                models.append({'model': model, 'type': typ, 'selected': chosen, 'review': reason, 'configs': configs})
    return {'schema': 1, 'status': 'proposal; configuration review and first-run checks required',
            'native_upgrade_policy': 'Race Prep upgrades only, per owner',
            'models': models, 'excluded': excluded, 'errors': errors}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--vehicles', type=Path, default=VEHICLES)
    p.add_argument('--output', type=Path, required=True)
    args = p.parse_args()
    report = inventory(args.vehicles)
    args.output.mkdir(parents=True, exist_ok=True)
    (args.output/'inventory.json').write_text(json.dumps(report, indent=2)+'\n')
    selected = [c for m in report['models'] for c in m['selected']]
    fields = ['model', 'variation', 'config', 'drivetrain', 'propulsion', 'fuel', 'induction', 'transmission', 'power_hp', 'weight_kg', 'reason']
    with (args.output/'proposed-configs.csv').open('w') as f:
        w = csv.DictWriter(f, fieldnames=fields, extrasaction='ignore'); w.writeheader(); w.writerows(selected)
    print(json.dumps({'models': len(report['models']), 'selected_configs': len(selected), 'metadata_errors': len(report['errors']), 'output': str(args.output)}))


if __name__ == '__main__':
    main()
