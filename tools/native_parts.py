# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (c) 2026 Sillyw0rld
"""Native/mod part transformations. Input parts are read from the user's install.

No donor assets are bundled. Unsupported structures are hidden, never guessed.
The Lua twin is partsParity.lua; parity tests compare complete generated objects.
"""
import copy
import hashlib
import math
from generate_vanilla_body import STIFFNESS_KEYS

STAGES = {'sport': 1.15, 'race': 1.30}
BODY = {'street': .96, 'sport': .93, 'race': .85}


def number(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v)


def scaled(v, factor):
    if number(v) and v > 0:
        return round(v * factor, 8)
    if isinstance(v, str) and v.startswith('$'):
        expr = v[2:] if v.startswith('$=') else v
        if expr.strip():
            return '$=(' + expr + ')*' + str(factor)
    raise ValueError('unsupported numeric field')


def defaults(part, section):
    rows = part.get(section, [])
    if not isinstance(rows, list) or not rows or not isinstance(rows[0], list):
        raise ValueError('missing ' + section + ' header')
    return [r for r in rows[1:] if isinstance(r, dict)]


def build(model, source, original, kind, stage):
    """Return a clone and shop metadata, or a precise rejection. No IO."""
    slot = original.get('slotType')
    if not isinstance(slot, str) or not slot or slot == 'main' or slot.startswith('Camso'):
        raise ValueError('unsupported native slot')
    p = copy.deepcopy(original)
    fields = []
    factor = STAGES.get(stage)
    if kind == 'brake':
        if 'brake' not in slot.lower() or 'pad' in slot.lower():
            raise ValueError('not a brake slot')
        if stage not in STAGES:
            raise ValueError('unknown brake stage')
        for section in ('pressureWheels', 'wheels', 'rotators'):
            for i, row in enumerate(p.get(section, [])):
                if isinstance(row, dict) and 'brakeTorque' in row:
                    row['brakeTorque'] = scaled(row['brakeTorque'], factor)
                    fields.append(section + '/' + str(i + 1) + '/brakeTorque')
        if not fields:
            raise ValueError('no explicit brake torque')
        # Torque stage only. Existing pad selection and heat capacity stay real.
    elif kind == 'body':
        factor = BODY.get(stage)
        if not factor:
            raise ValueError('unknown body stage')
        # Scale only this source part's physical structure. No invented whole-car
        # weight reduction or per-model reach fraction. Preserve the source's
        # node groups/mounts and suspension frequencies by scaling its beams.
        rows = defaults(p, 'nodes')
        weights = [r for r in rows if 'nodeWeight' in r]
        if not weights or any(not number(r['nodeWeight']) or r['nodeWeight'] <= 0 for r in weights):
            raise ValueError('body node weights need compilation')
        if not p.get('beams') or not any(isinstance(r, dict) and 'beamSpring' in r for r in p['beams']):
            raise ValueError('body stiffness unavailable')
        # part-level multipliers also scale inline row options after compilation.
        fields = ['scalenodeWeight', *('scale'+key for key in STIFFNESS_KEYS)]
        for key in fields:
            current=p.get(key,1)
            p[key] = 0 if number(current) and current == 0 else scaled(current,factor)
    elif kind == 'aero':
        if stage not in STAGES or not any(w in slot.lower() for w in ('spoiler', 'wing', 'aero')):
            raise ValueError('not a standalone aero slot')
        for i, row in enumerate(p.get('triangles', [])):
            if isinstance(row, dict) and 'liftCoef' in row:
                if not number(row['liftCoef']) or not number(row.get('dragCoef')):
                    raise ValueError('aero coefficients need compilation')
                if row['liftCoef'] <= 0 or row['dragCoef'] < 0:
                    raise ValueError('aero sign or drag unsupported')
                row['liftCoef'] = round(row['liftCoef'] * factor, 8)
                row['dragCoef'] = round(row['dragCoef'] * factor, 8)
                fields.extend(['triangles/' + str(i + 1) + '/liftCoef',
                               'triangles/' + str(i + 1) + '/dragCoef'])
        if not fields:
            raise ValueError('no explicit aerodynamic surface')
    elif kind == 'engine':
        factor = {'sport': 1.03, 'race': 1.06}.get(stage)
        if not factor:
            raise ValueError('unknown engine stage')
        engines = [r[1] for r in p.get('powertrain', [])[1:]
                   if isinstance(r, list) and len(r) > 1 and r[0] == 'combustionEngine']
        if len(engines) != 1:
            raise ValueError('not a single combustion engine')
        e = p.get(engines[0], {})
        curve = e.get('torque', [])
        if len(curve) < 3 or any(not isinstance(r, list) or len(r) != 2 or
                               not all(number(v) for v in r) for r in curve[1:]):
            raise ValueError('engine torque needs compilation')
        peak = max(r[1] for r in curve[1:]) * factor
        # Never silently raise a donor's destruction threshold.
        if not number(e.get('maxTorqueRating')) or e['maxTorqueRating'] < peak:
            raise ValueError('engine torque limit unknown or exceeded')
        for i, row in enumerate(curve[1:], 2):
            row[1] = round(row[1] * factor, 8)
            fields.append(engines[0] + '/torque/' + str(i) + '/2')
    elif kind == 'induction':
        # Fitting boost without a compiled torque/cooling envelope is unsafe.
        raise ValueError('induction requires compiled torque and cooling proof')
    elif kind == 'tyre':
        raise ValueError('native tyre PI batch not accepted')
    else:
        raise ValueError('unknown part kind')
    token = hashlib.sha256((model + '\0' + source).encode()).hexdigest()[:16]
    name = 'rp_generic_' + token + '_' + kind + '_' + stage
    title = stage.title() + ' ' + kind + ' — ' + source
    info = dict(p.get('information') or {})
    if kind == 'engine':
        stock_title = info.get('name')
        stock_title = stock_title.strip() if isinstance(stock_title, str) else ''
        if stock_title == source:
            stock_title = ''
        title = stock_title + ' - ' + stage.title() if stock_title else stage.title() + ' engine'
    info['name'], info['value'] = title, {'body': 1200, 'engine': 900, 'aero': 600, 'brake': 350}[kind] * (2 if stage == 'race' else 1)
    p['information'] = info
    info = {'native': True, 'generic': True, 'model': model,
        'kind': kind, 'name': title, 'stockPart': source, 'slotType': slot,
        'stage': stage, 'factor': factor, 'fields': fields,
        'piPolicy': 'compiled-part-only', 'value': info['value']}
    if kind == 'engine':
        if stock_title:
            info['stockTitle'] = stock_title
        info.update(torqueLimit=e['maxTorqueRating'],engineName=engines[0])
    return name,p,info


def classify(part):
    slot = str(part.get('slotType', '')).lower()
    if slot in ('', 'main') or slot.startswith('camso'):
        return None
    if any(w in slot for w in ('tire_', 'tyre_')):
        return 'tyre'
    if 'brake' in slot and 'pad' not in slot:
        return 'brake'
    if any(w in slot for w in ('spoiler', 'wing', 'aero')):
        return 'aero'
    if part.get('nodes') and part.get('beams') and any(w in slot for w in ('body', 'frame', 'chassis')):
        return 'body'
    if any(isinstance(r, list) and r and r[0] == 'combustionEngine' for r in part.get('powertrain', [])[1:]):
        return 'engine'
    if any(w in slot for w in ('turbo', 'supercharger')):
        return 'induction'
    return None


def generate(model, parts, emit=None, candidate=False):
    result = {'parts': {}, 'catalog': {}, 'hidden': []}
    # Automation is an explicit fleet boundary, even a mixed/native export.
    if any(p.get('slotType') == 'Camso_Engine' for p in parts.values()):
        return result
    for source, original in sorted(parts.items()):
        if source.startswith('rp_'):
            continue
        kind = classify(original)
        if not kind:
            continue
        for stage in (BODY if kind == 'body' else STAGES):
            try:
                name, part, info = build(model, source, original, kind, stage)
                if kind == 'aero' and not candidate:
                    raise ValueError('native aero force probe unavailable')
                result['parts'][name], result['catalog'][name] = part, info
            except ValueError as e:
                row = {'model': model, 'part': source, 'kind': kind, 'stage': stage, 'reason': str(e)}
                result['hidden'].append(row)
                if emit:
                    emit('hidden: ' + model + '/' + source + '/' + kind + '/' + stage + ': ' + str(e))
    return result
