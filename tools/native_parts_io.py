# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (c) 2026 Sillyw0rld
"""Installed-archive adapter for native_parts (no game or mod file edits)."""
import json
import hashlib
import re
import os
from pathlib import Path
import zipfile
from jbeam_reader import loads
from native_parts import generate


def discover(resources, archives=None):
    cars = {}
    for path in sorted(Path(resources).glob('*.zip') if archives is None else archives):
        try:
            with zipfile.ZipFile(path) as z:
                configs = {}
                for name in sorted(z.namelist()):
                    bits = name.split('/')
                    if len(bits) != 3 or bits[0] != 'vehicles' or not re.fullmatch(r'[A-Za-z0-9_-]+',bits[1]) or bits[1] == 'common' or not bits[2].endswith('.pc'):
                        continue
                    try:
                        pc = loads(z.read(name))
                    except ValueError:
                        continue
                    if not isinstance(pc, dict) or not isinstance(pc.get('parts'), dict) or 'Camso_Engine' in pc['parts']:
                        continue
                    configs.setdefault(bits[1], {})[bits[2][:-3]] = pc
                for model, model_configs in configs.items():
                    if model not in cars:
                        config = min(model_configs)
                        cars[model] = {'archive': str(path), 'config': config, 'pc': model_configs[config],
                                       'configs': model_configs, 'info': {}, 'native': True}
        except (OSError, zipfile.BadZipFile):
            continue
    return cars


def sources(path, model, common_resources=None, emit=print, shared=None):
    parts = {}
    archives = [Path(path)]
    common = Path(common_resources or Path(path).parent) / 'common.zip'
    if not common.is_file() and os.environ.get('RACEPREP_NATIVE_SOURCES'):
        common=Path(os.environ['RACEPREP_NATIVE_SOURCES'])/'common.zip'
    if common.is_file() and common != Path(path):
        archives.append(common)
    common_parts = {}
    conflicts = set()
    for archive in archives:
        with zipfile.ZipFile(archive) as z:
            for member in sorted(z.namelist()):
                if not member.endswith('.jbeam') or not (member.startswith('vehicles/'+model+'/') or member.startswith('vehicles/common/')):
                    continue
                try:
                    # Keep the parsed common definitions for this generation
                    # only. Resolve collisions and compatible slots per model.
                    key = (archive, member)
                    reuse = shared is not None and archive == common and member.startswith('vehicles/common/')
                    if reuse and key in shared:
                        data = shared[key]
                    else:
                        data = loads(z.read(member))
                        if reuse:
                            shared[key] = data
                except ValueError:
                    if emit:
                        emit('hidden: '+model+'/'+member+': source parse failed')
                    continue
                for name, part in data.items():
                    if not isinstance(part, dict):
                        continue
                    target = common_parts if member.startswith('vehicles/common/') else parts
                    if name in conflicts:
                        continue
                    if name in target and target[name] != part:
                        del target[name]
                        conflicts.add(name)
                        if emit:
                            emit('hidden: '+model+'/'+name+': conflicting source identity')
                        continue
                    target[name] = part
    # Include common parts only through a slot offered by this model's tree.
    offered = set()
    def slots(p):
        for section in ('slots', 'slots2'):
            rows = p.get(section, [])
            if not rows or not isinstance(rows[0], list):
                continue
            header = rows[0]
            for row in rows[1:]:
                if not isinstance(row, list):
                    continue
                r = dict(zip(header, row))
                allow = r.get('allowTypes', [r.get('type', r.get('name'))])
                offered.update(allow if isinstance(allow, list) else [allow])
    for p in parts.values():
        slots(p)
    for _ in range(20):
        selected = {n:p for n,p in common_parts.items() if isinstance(p.get('slotType'), str) and p['slotType'] in offered and n not in parts}
        if not selected:
            break
        parts.update(selected)
        for p in selected.values():
            slots(p)
    return parts


def run(resources, output, common_resources=None, emit=print, tyre_donors=None):
    output = Path(output)
    path = output/'lua/ge/extensions/raceprep/upgrade-parts.json'
    catalog = json.loads(path.read_text())
    hidden, count = [], 0
    shared = {}
    for model, car in sorted(discover(resources).items()):
        installed = sources(car['archive'], model, common_resources, emit, shared)
        result = generate(model, installed, emit)
        if tyre_donors is not None:
            import native_tyre_runtime
            active = native_tyre_runtime.fitted_sources(installed, car['configs'].values())
            candidates = native_tyre_runtime.generate(model, installed, tyre_donors, emit, active=active)
            native_tyre_runtime.write(output, model, candidates)
        hidden.extend(result['hidden'])
        if result['parts']:
            target = output/'vehicles'/model/'raceprep/rp_generic_parts.jbeam'
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(json.dumps(result['parts'], sort_keys=True, indent=2)+'\n')
            overlap = set(catalog['parts']) & set(result['catalog'])
            if overlap:
                raise ValueError('generated identity collision: '+str(sorted(overlap)))
            catalog['parts'].update(result['catalog'])
            count += len(result['parts'])
    if count:
        path.write_text(json.dumps(catalog, indent=2)+'\n')
    return {'parts': count, 'hidden': hidden}


def fingerprint(path):
    """Hash generator inputs, not gigabytes of texture/mesh payload."""
    rows=[]
    with zipfile.ZipFile(path) as z:
        for name in sorted(z.namelist()):
            if name.endswith(('.jbeam','.pc','.json')):
                rows.append([name,hashlib.sha256(z.read(name)).hexdigest()])
    return hashlib.sha256(json.dumps(rows).encode()).hexdigest()
