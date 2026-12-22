#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (c) 2026 Sillyw0rld
"""Generate additive native-only tyre prototypes; never modify factory archives.

Inputs are native canonical probes and the installed native/common archives.
Only tyre friction fields, contact width and tyre mesh lateral scale change.
The output is a scratch client tree until driving/KTS validation is complete.
Unsupported/integrated tyre layouts fail closed and remain in the audit.
"""
import argparse
import copy
import hashlib
import json
import math
from pathlib import Path
import re
import sys
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from audit_upgrade_sources import FIELDS
from generate_upgrade_tyres import (LABELS, OFFSETS, KTS_PRESETS,
    RATING_GRIP_SCALE, QUALITY_FIELDS, compound_means, compound_donor)
from jbeam_reader import loads
from plan_vanilla_validation import VEHICLES

ROOT = Path(__file__).resolve().parents[1]


def number(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


def title_of(part):
    return title_text(part.get('information', {}).get('name', ''))


def title_text(title):
    if isinstance(title, str):
        return title
    if isinstance(title, dict):
        context = title.get('ctx', {})
        if 'size' in context:
            return ' '.join(title_text(context.get(k, '')) for k in ('size', 'type'))
        return title_text(title.get('txt', ''))
    raise ValueError('Unknown native tyre title')


def pressure_fields(part):
    """Only simple inherited tyre defaults are supported, not wheel geometry."""
    rows = part.get('pressureWheels')
    if not isinstance(rows, list) or not rows or not isinstance(rows[0], list):
        raise ValueError('Missing native pressureWheels header')
    found = {}
    for row in rows[1:]:
        if not isinstance(row, dict):
            raise ValueError('Integrated wheel geometry requires a separate adapter')
        for key, value in row.items():
            # Native files sometimes repeat identical structural defaults.
            # They are harmless only when this adapter never rewrites them;
            # repeated mutable defaults could otherwise override our edit.
            if key in found and (found[key] != value or key in {*FIELDS,'tireWidth','hubWidth'}):
                raise ValueError('Repeated pressureWheels default: ' + key)
            found[key] = value
    return found


def slot_types(part):
    """Slot types a part offers (jbeam "slots" or "slots2")."""
    out = set()
    for key in ('slots', 'slots2'):
        rows = part.get(key)
        if not isinstance(rows, list) or not rows or not isinstance(rows[0], list):
            continue
        header = rows[0]
        for row in rows[1:]:
            if not isinstance(row, list) or not row:
                continue
            if key == 'slots':
                out.add(row[0])
            elif 'allowTypes' in header and len(row) > header.index('allowTypes'):
                allow = row[header.index('allowTypes')]
                out.update(allow if isinstance(allow, list) else [allow])
    return out


def rim_hubs(active_parts, index):
    """tyre slot type -> fitted rim's hubWidth (m) for one compiled config.

    A real width upgrade is a wider tyre on a matching wider rim: a stretched
    tyre on the stock rim is slower (Tire Rack). Width variants therefore
    widen hubWidth by the same offset as tireWidth."""
    hubs = {}
    for part_name in sorted(set(active_parts.values())):
        if part_name not in index:
            continue
        part = index[part_name][0]
        rows = part.get('pressureWheels')
        if not isinstance(rows, list):
            continue
        hub = [row['hubWidth'] for row in rows[1:] if isinstance(row, dict) and 'hubWidth' in row]
        if len(hub) != 1 or not number(hub[0]):
            continue
        for slot in slot_types(part):
            if re.match(r'^(?:tire|tyre)_', slot):
                if slot in hubs and hubs[slot] != hub[0]:
                    raise ValueError('Two fitted rims disagree on hubWidth for ' + slot)
                hubs[slot] = hub[0]
    return hubs


def compound_reference(title):
    name = title.lower().replace('_', ' ').replace('-', ' ')
    if any(word in name for word in ('rally', 'gravel', 'mud', 'offroad', 'off road', 'drag', 'drift')):
        raise ValueError('Specialized factory tyre needs its own compound adapter')
    if 'semi' in name and 'slick' in name:
        return 'semi_slick', False
    if 'sport' in name or 'performance' in name:
        return 'sport', False
    if 'race' in name or 'racing' in name or 'slick' in name:
        for grade in ('hard', 'medium', 'soft'):
            if grade in name:
                return 'race_' + grade, False
        return 'race_medium', True
    if 'standard' in name or 'heavy' in name or 'bias ply' in name:
        return 'standard', False
    raise ValueError('Unclassified native stock compound')


def source_record(model, part_name, part, provenance):
    slot = part.get('slotType', '')
    axle = re.match(r'^(?:tire|tyre)_([FR])_', slot)
    if not axle:
        raise ValueError('Not a separate front/rear tyre slot')
    fields = pressure_fields(part)
    for key in ('tireWidth', 'radius', *QUALITY_FIELDS):
        if not number(fields.get(key)) or fields[key] <= 0:
            raise ValueError('Missing or variable native tyre field: ' + key)
    title = title_of(part)
    size = re.search(r'(?<!\d)(\d{3})/\d+(?:R|/|x)', title, re.I)
    # A legacy letter size (e.g. F78-15) is not a metric section width.
    # Use the source's verified numeric contact width, never a guessed
    # letter-to-width table. Keep its provenance explicit for labels/audits.
    nominal = int(size[1]) if size else round(fields['tireWidth'] * 1000, 6)
    compound, assumed = compound_reference(title)
    return {**provenance, 'native': True, 'model': model, 'part': part_name,
        'axle': 'front' if axle[1] == 'F' else 'rear', 'slotType': slot,
        'title': title, 'compound': compound, 'compoundReferenceAssumed': assumed,
        'nominalWidthMM': nominal, 'sizeWidthSource': 'factory-size' if size else 'factory-contact-width',
        'tireWidthMM': fields['tireWidth'] * 1000,
        'radiusM': fields['radius'],
        'coefficients': {k: fields[k] for k in FIELDS if k in fields}}


def build(source, original, compound, offset, donors, means):
    width = round(source['tireWidthMM'] + offset, 6)
    nominal = source['nominalWidthMM'] + offset
    if width <= 0 or nominal <= 0:
        raise ValueError('Invalid native tyre width')
    result = copy.deepcopy(original)
    token = hashlib.sha256((source['model'] + '\0' + source['part']).encode()).hexdigest()[:16]
    suffix = str(offset).replace('-', 'm') if offset <= 0 else 'p' + str(offset)
    # Live KTS classifies by keyword and, for generated parts, effectively by the
    # internal name alone (the title does not reach it), so a stock clone must
    # name its source compound or KTS treats it as a Standard road tyre.
    # (2026-10-17: Sport clones ran as Standard and lost 35-45 PI.)
    keyword = 'race' if source['compound'].startswith('race') else source['compound']
    name = (f'rp_native_tyre_{token}_stock_{keyword}_{suffix}' if compound == 'stock'
            else f'rp_native_tyre_{token}_{compound}_{suffix}')
    stock_label = {'standard': 'Standard', 'sport': 'Sport', 'semi_slick': 'Semi-slick',
        'race_soft': 'Race slick (Soft)', 'race_medium': 'Race slick (Medium)', 'race_hard': 'Race slick (Hard)'}[source['compound']]
    if source['compoundReferenceAssumed']:
        stock_label = 'Race slick'  # the factory part does not identify a grade
    label = LABELS[compound] if compound != 'stock' else 'Stock (' + stock_label + ')'
    title = f"{nominal:g} mm {label} {source['axle'].title()} tyres"
    result['information'] = {**result.get('information', {}), 'name': title, 'isAuxiliary': True}
    # Same-compound quality stays the factory tyre's; other compounds use the
    # existing Automation donor ratios on this native tyre's own quality.
    donor = source if compound == 'stock' else compound_donor(source, compound, donors, means)
    values = {} if compound == 'stock' else dict(donor['coefficients'])
    if any(not number(v) for v in values.values()):
        raise ValueError('Incomplete compound coefficient set')
    values['tireWidth'] = width / 1000
    if offset:
        if not number(source.get('rimHubWidthMM')):
            raise ValueError('Fitted rim hubWidth unknown: width variants need the rim')
        values['hubWidth'] = round(source['rimHubWidthMM'] + offset, 6) / 1000
        # grip is per tread node: a wider tyre gains through lower load
        # sensitivity, scaled by stock width / new width (as for Automation)
        slope = values.get('loadSensitivitySlope')
        if slope is None:
            slope = (source.get('coefficients') or {}).get('loadSensitivitySlope')
        if not number(slope) or slope <= 0:
            raise ValueError('Native tyre has no loadSensitivitySlope for a width variant')
        values['loadSensitivitySlope'] = round(slope * source['tireWidthMM'] / width, 12)
    remaining = dict(values)
    for row in result['pressureWheels'][1:]:
        for key in list(remaining):
            if key in row:
                row[key] = remaining.pop(key)
    if remaining:
        result['pressureWheels'].append(remaining)
    changed = 0
    if offset:
        for row in result.get('flexbodies', [])[1:]:
            if not isinstance(row, list) or not row or not isinstance(row[0], str):
                continue
            groups = row[1] if len(row) > 1 and isinstance(row[1], list) else []
            tyre_group = any(isinstance(g, str) and re.match(r'^(?:tire|tyre)_', g, re.I) for g in groups)
            # Some factory tyre meshes are named for their car (e.g. Bolide),
            # so use the explicit tyre group as well as the mesh name.
            if 'rim' in row[0].lower() or not (tyre_group or re.match(r'^(?:tire|tyre)', row[0], re.I)):
                raise ValueError('Mixed tyre/rim mesh requires a separate adapter')
            if not isinstance(row[-1], dict):
                raise ValueError('Native tyre mesh has no local transform')
            transform = row[-1]
            rot = transform.get('rot', {})
            if rot.get('x', 0) != 0 or rot.get('y', 0) != 0 or rot.get('z', 0) not in (0, 180, -180):
                raise ValueError('Unsupported native tyre mesh rotation')
            scale = transform.get('scale', {})
            if not number(scale.get('x')):
                raise ValueError('Native tyre mesh has no numeric lateral scale')
            scale['x'] *= width / source['tireWidthMM']
            changed += 1
        if changed != 2:
            raise ValueError(f'Expected two independent native tyre meshes, got {changed}')
    metadata = {'native': True, 'kind': 'tyre', 'name': title, 'model': source['model'],
        'axle': source['axle'], 'compound': compound, 'stockPart': source['part'],
        'slotType': source['slotType'], 'offsetMM': offset, 'widthMM': nominal,
        'physicsWidthMM': width, 'nominalWidthMM': nominal,
        'sizeWidthSource': source.get('sizeWidthSource', 'factory-size'),
        **({'hubWidthMM': round(source['rimHubWidthMM'] + offset, 6)} if offset else {}),
        'compoundReference': source['compound'],
        'compoundReferenceAssumed': source['compoundReferenceAssumed'],
        'racingOnly': compound.startswith('race_'),
        'coefficients': {k: v for k, v in pressure_fields(result).items() if k in FIELDS},
        'sourceSha256': source['sourceSha256'],
        'donorModel': donor['model'], 'donorAxle': donor['axle'],
        'donorSha256': donor['sourceSha256'],
        **({'ktsCompound': KTS_PRESETS[compound]} if compound in KTS_PRESETS else {}),
        **({'ratingGripScale': round(RATING_GRIP_SCALE[compound], 6)} if compound in RATING_GRIP_SCALE else {})}
    return name, result, metadata


def read_sources(vehicles, models):
    index = {}
    for archive in [vehicles / 'common.zip', *(vehicles / (m + '.zip') for m in sorted(models))]:
        if not archive.is_file():
            raise ValueError('Missing factory archive: ' + str(archive))
        with zipfile.ZipFile(archive) as z:
            for member in sorted(z.namelist()):
                if not member.endswith('.jbeam'):
                    continue
                raw = z.read(member)
                if b'"pressureWheels"' not in raw:
                    continue
                for name, part in loads(raw).items():
                    if not isinstance(part, dict) or 'pressureWheels' not in part:
                        continue
                    record = (part, {'archive': str(archive), 'member': member,
                        'sourceSha256': hashlib.sha256(raw).hexdigest()})
                    if name in index and index[name][0] != part:
                        raise ValueError('Conflicting native part: ' + name)
                    index[name] = record
    return index


def generate(vehicles, folders, models, output, catalog_path, donor_path):
    catalog = json.loads(catalog_path.read_text())
    original_catalog = copy.deepcopy(catalog)
    donors = json.loads(donor_path.read_text())
    means = compound_means(donors)
    index = read_sources(vehicles, models)
    audit = {'schemaVersion': 1, 'prototype': True, 'configs': {}, 'sources': {}, 'unsupported': []}
    generated = {}
    seen = set()
    for folder in folders:
        for path in sorted(folder.glob('*.json')):
            probe = json.loads(path.read_text())
            model, config = probe.get('model'), probe.get('config')
            if model not in models:
                continue
            if probe.get('canonical', {}).get('engineKind', {}).get('kind') in (None, 'automation'):
                raise ValueError('Native-only probe guard rejected ' + str(path))
            key = model + '/' + config
            if key in seen:
                raise ValueError('Duplicate native config: ' + key)
            seen.add(key)
            axles = {}
            hubs = rim_hubs(probe['activeParts'], index)
            for part_name in sorted(set(probe['activeParts'].values())):
                if part_name not in index:
                    continue
                part, provenance = index[part_name]
                candidate = re.match(r'^(?:tire|tyre)_', part.get('slotType', ''))
                has_width = any(isinstance(row, dict) and 'tireWidth' in row for row in part['pressureWheels'][1:])
                if not candidate and not has_width:
                    continue  # brake/suspension defaults are not tyre parts
                try:
                    source = source_record(model, part_name, part, provenance)
                except ValueError as exc:
                    audit['unsupported'].append({'config': key, 'part': part_name, 'reason': str(exc)})
                    continue
                axle = source['axle']
                if axle in axles:
                    raise ValueError('Multiple native tyre sources for ' + key + '/' + axle)
                hub = hubs.get(source['slotType'])
                source['rimHubWidthMM'] = round(hub * 1000, 6) if number(hub) else None
                source_key = model + '/' + part_name
                if source_key in audit['sources']:
                    if audit['sources'][source_key].get('rimHubWidthMM') != source['rimHubWidthMM']:
                        raise ValueError('Tyre source ' + source_key + ' sits on rims of different hubWidth')
                    axles[axle] = part_name
                    continue
                variants = {}
                pending = {}
                try:
                    for compound in LABELS:
                        for offset in OFFSETS:
                            if compound == 'stock' and offset == 0:
                                continue
                            name, data, info = build(source, part, compound, offset, donors, means)
                            pending[name] = (data, info)
                            variants[compound + '/' + str(offset)] = name
                except ValueError as exc:
                    audit['unsupported'].append({'config': key, 'part': part_name, 'reason': str(exc)})
                    continue
                for name, (data, info) in pending.items():
                    if name in catalog['parts']:
                        raise ValueError('Refusing to overwrite a catalog part: ' + name)
                    catalog['parts'][name] = info
                    generated.setdefault(model, {})[name] = data
                axles[axle] = part_name
                audit['sources'][source_key] = {**source, 'variants': variants}
            audit['configs'][key] = axles
    if not seen:
        raise ValueError('No selected native probes')
    if not generated:
        raise ValueError('No supported native tyre source')
    # Merge only a new native namespace. Every pre-existing key must survive.
    if 'nativeTyres' in catalog:
        raise ValueError('Existing native tyre namespace requires an explicit migration')
    catalog['nativeTyres'] = {'configs': audit['configs'], 'sources': audit['sources'], 'pendingCalibration': True}
    for key in ('parts', 'stocks'):
        for name, value in original_catalog.get(key, {}).items():
            assert catalog[key][name] == value, 'Original catalog changed: ' + name
    destinations = [output / 'vehicles' / model / 'raceprep/rp_native_tyres.jbeam' for model in generated]
    destinations.extend([output / 'lua/ge/extensions/raceprep/upgrade-parts.json', output / 'native-tyres-audit.json'])
    if any(path.exists() for path in destinations):
        raise ValueError('Refusing to overwrite existing prototype output')
    for model, parts in generated.items():
        dest = output / 'vehicles' / model / 'raceprep/rp_native_tyres.jbeam'
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(json.dumps(parts, indent=2) + '\n')
    dest = output / 'lua/ge/extensions/raceprep/upgrade-parts.json'
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_text(json.dumps(catalog, indent=2) + '\n')
    (output / 'native-tyres-audit.json').write_text(json.dumps(audit, indent=2) + '\n')
    return audit


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--vehicles', type=Path, default=VEHICLES)
    parser.add_argument('--probes', type=Path, nargs='+', required=True)
    parser.add_argument('--models', nargs='+', required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--catalog', type=Path, default=ROOT / 'client/lua/ge/extensions/raceprep/upgrade-parts.json')
    parser.add_argument('--donors', type=Path, default=ROOT / 'tools/tyre_donors.json')
    args = parser.parse_args()
    audit = generate(args.vehicles, args.probes, set(args.models), args.output, args.catalog, args.donors)
    print(f"Native tyre prototype: {len(audit['configs'])} configs, {len(audit['sources'])} sources; {len(audit['unsupported'])} unsupported parts recorded")


if __name__ == '__main__':
    main()
