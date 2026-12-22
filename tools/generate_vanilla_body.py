#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (c) 2026 Sillyw0rld
"""Generate experimental native body parts into a scratch client folder.

Original vehicle archives and production catalogues are never changed. This
uses each vehicle's existing empty Additional Modification slot. The body
leaf sets a fixed part-level scalenodeWeight; mass/CG proof is required before
these entries can join the released catalogue.
"""
import argparse
import hashlib
import json
from pathlib import Path
import sys
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from plan_vanilla_validation import decode, inventory, VEHICLES
from jbeam_reader import loads as read_jbeam

SCALES = {'street': .96, 'sport': .93, 'race': .85}


def modification_slot(main):
    for section in ('slots2', 'slots'):
        rows = main.get(section, [])
        if not rows:
            continue
        fields = rows[0]
        for row in rows[1:]:
            if not isinstance(row, list):
                continue
            values = dict(zip(fields, row))
            name = values.get('name', values.get('type'))
            description = values.get('description')
            allowed = values.get('allowTypes', [name])
            if (description == 'Additional Modification' and name in allowed
                    and not values.get('default') and not values.get('denyTypes')):
                return name
    return None


# Lighter nodes on unchanged springs/dampers broke native cars apart at spawn
# (2026-10-17: ETK 800 178 beams, SBR 134, ATV wheels 80, Vivace/Tograc 129:
# subframe mounts, tank -> fuel leak, glass, mirrors; Codex's mass/CG proof did
# not look at beams). Scaling every spring and damper by the same factor keeps
# each beam's natural frequency and damping ratio, so the car is exactly as
# stable as stock and keeps its ride height, sag and roll per g; only its mass
# changes. Measured: all four models 0 broken beams, mass x0.850 exactly.
STIFFNESS_KEYS = (
    'beamSpring', 'beamDamp', 'beamDampRebound', 'beamDampFast', 'beamDampReboundFast',
    'beamLimitSpring', 'beamLimitDamp', 'beamLimitDampRebound', 'spring', 'damp',
    # generated tyres and hubs (pressureWheels), from BeamNG's wheels.lua
    'hubBeamDamp', 'hubBeamSpring', 'hubPeripheryBeamDamp', 'hubPeripheryBeamSpring',
    'hubReinfBeamDamp', 'hubReinfBeamSpring', 'hubSideBeamDamp', 'hubSideBeamSpring',
    'hubStabilizerBeamDamp', 'hubStabilizerBeamSpring', 'hubTreadBeamDamp', 'hubTreadBeamSpring',
    'hubcapAttachBeamDamp', 'hubcapAttachBeamSpring', 'hubcapBeamDamp', 'hubcapBeamSpring',
    'hubcapSupportBeamDamp', 'hubcapSupportBeamSpring', 'tireSupportBeamDamp', 'tireSupportBeamSpring',
    'wheelPeripheryBeamDamp', 'wheelPeripheryBeamSpring', 'wheelPeripheryReinfBeamDamp',
    'wheelPeripheryReinfBeamSpring', 'wheelReinfBeamDamp', 'wheelReinfBeamDampExpansion',
    'wheelReinfBeamSpring', 'wheelReinfBeamSpringExpansion', 'wheelReinforcementBeamDamp',
    'wheelReinforcementBeamDampExpansion', 'wheelReinforcementBeamSpring',
    'wheelReinforcementBeamSpringExpansion', 'wheelSideBeamDamp', 'wheelSideBeamDampExpansion',
    'wheelSideBeamSpring', 'wheelSideBeamSpringExpansion', 'wheelSideReinfBeamDamp',
    'wheelSideReinfBeamDampExpansion', 'wheelSideReinfBeamSpring', 'wheelSideReinfBeamSpringExpansion',
    'wheelTreadBeamDamp', 'wheelTreadBeamDampExpansion', 'wheelTreadBeamSpring',
    'wheelTreadBeamSpringExpansion', 'wheelTreadReinfBeamDamp', 'wheelTreadReinfBeamSpring',
    'wheelTreadReinforcementBeamDamp', 'wheelTreadReinforcementBeamSpring')


def parts_for(model, slot, reach=1.0):
    """reach: share of the car's mass the part-level node scaling reaches (measured
    per model, tools/native_body_reach.json). On 0.40 part of every native car is
    outside it, so the scaled nodes are scaled harder to remove the advertised
    share of the whole car; the catalogue keeps the advertised stage."""
    ident = hashlib.sha256(model.encode()).hexdigest()[:12]
    root = 'rp_native_' + ident
    body = 'rp_body_' + ident
    holder = root + '_holder'
    parts = {holder: {'information': {'authors': 'Sillyw0rld', 'name': 'BJR:ME upgrades'},
                      'slotType': slot,
                      'slots': [['type', 'default', 'description'], [body, '', 'Body: weight reduction']]}}
    catalog = {holder: {'kind': 'bodyHolder', 'model': model, 'name': 'BJR:ME upgrades', 'native': True}}
    for stage, scale in SCALES.items():
        title = f'{stage.title()} body: -{round(100*(1-scale))}% weight'
        name = body + '_' + stage
        nodes = round(1 - (1 - scale) / reach, 4)  # whole car ends at `scale`
        parts[name] = {'information': {'authors': 'Sillyw0rld', 'name': title},
                       'slotType': body, 'scalenodeWeight': nodes,
                       **{'scale'+k: nodes for k in STIFFNESS_KEYS},
                       'raceprepBody': {'scale': scale},
                       'controller': [['fileName'], ['raceprepWeight']]}
        catalog[name] = {'kind': 'body', 'model': model, 'name': title,
                         'stage': stage, 'scale': scale, 'native': True}
    return parts, catalog, {'holderSlot': slot, 'holder': holder, 'bodySlot': body}


REACH = Path(__file__).resolve().parent / 'native_body_reach.json'


def generate(vehicles, output, only=None, reach=None):
    if reach is None:
        reach = json.loads(REACH.read_text()).get('reach', {}) if REACH.exists() else {}
    manifest = {'schema': 1, 'status': 'experimental; not deployed', 'models': {}, 'parts': {}, 'unsupported': {}}
    for family in inventory(vehicles)['models']:
        model = family['model']
        if only and model not in only:
            continue
        archive = Path(vehicles) / (model + '.zip')
        try:
            with zipfile.ZipFile(archive) as z:
                main = read_jbeam(z.read(f'vehicles/{model}/{model}.jbeam'))[model]
            slot = modification_slot(main)
        except (KeyError, ValueError, OSError) as exc:
            manifest['unsupported'][model] = str(exc)
            continue
        if not slot:
            manifest['unsupported'][model] = 'No compatible empty Additional Modification slot'
            continue
        parts, catalog, info = parts_for(model, slot, reach.get(model, 1.0))
        folder = Path(output) / 'vehicles' / model / 'raceprep'
        folder.mkdir(parents=True, exist_ok=True)
        (folder / 'rp_native_body.jbeam').write_text(json.dumps(parts, indent=2) + '\n')
        manifest['models'][model] = info
        manifest['parts'].update(catalog)
    Path(output).mkdir(parents=True, exist_ok=True)
    (Path(output) / 'native-body-manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
    return manifest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--vehicles', type=Path, default=VEHICLES)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--model', action='append')
    args = parser.parse_args()
    result = generate(args.vehicles, args.output, args.model)
    print(json.dumps({'models': len(result['models']), 'unsupported': result['unsupported']}))


if __name__ == '__main__':
    main()
