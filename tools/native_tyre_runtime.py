# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (c) 2026 Sillyw0rld
"""Installed-source native tyre adapter. Candidates stay outside the shop/PI catalog.

The physical adapter can run before the measured calibration is accepted. It
never turns on fitted PI constants or exposes an unvalidated purchasable part.
"""
import copy
import hashlib
import json
from generate_native_tyres import build, source_record, slot_types, number
from generate_upgrade_tyres import LABELS, OFFSETS, compound_means

def fitted(parts, config):
    selected = dict(config.get('parts') or {})
    for _ in range(20):
        defaults = {}
        for name in sorted({name for name in selected.values() if isinstance(name, str)}):
            part = parts.get(name, {})
            for section in ('slots', 'slots2'):
                rows = part.get(section) or []
                if not rows or not isinstance(rows[0], list):
                    continue
                for row in rows[1:]:
                    if not isinstance(row, list):
                        continue
                    props = dict(zip(rows[0], row))
                    slot = props.get('type', props.get('name'))
                    default = props.get('default')
                    if slot and isinstance(default, str) and default and slot not in selected:
                        # Contradictory defaults do not pick an arbitrary part.
                        defaults[slot] = default if defaults.get(slot, default) == default else False
        if not defaults:
            break
        selected.update(defaults)
    return sorted({name for name in selected.values() if isinstance(name, str) and name in parts})


def fitted_sources(parts, configs):
    return sorted({name for config in configs for name in fitted(parts, config)})


def title(value):
    if isinstance(value,str):return value
    if isinstance(value,dict):
        ctx=value.get('ctx') or {}
        if 'size' in ctx:return title(ctx['size'])+' '+title(ctx.get('type',''))
        return title(value.get('txt',''))
    raise ValueError('Unknown native tyre title')

def generate(model, parts, donors, emit=None, active=None):
    result={'parts':{},'sources':{},'catalog':{},'hidden':[], 'calibrationActive':False}
    if any(p.get('slotType')=='Camso_Engine' for p in parts.values()): return result
    # Width is supported only when every reachable rim offering this slot has
    # the same known hubWidth. Never borrow the first config's rim for others.
    hubs={}
    eligible=parts if active is None else {n:parts[n] for n in active if n in parts}
    for p in eligible.values():
        rows=p.get('pressureWheels') or []
        values=[r['hubWidth'] for r in rows[1:] if isinstance(r,dict) and 'hubWidth' in r]
        width = values[0] if len(values) == 1 and number(values[0]) and values[0] > 0 else None
        for slot in slot_types(p):
            if slot.startswith(('tire_', 'tyre_')):
                hubs.setdefault(slot, set()).add(width)
    means=compound_means(donors)
    for name,p in sorted(eligible.items()):
        if name.startswith('rp_') or not str(p.get('slotType','')).startswith(('tire_','tyre_')): continue
        def hide(stage,why):
            row={'model':model,'part':name,'kind':'tyre','stage':stage,'reason':str(why)}
            result['hidden'].append(row)
            if emit:emit('hidden: '+model+'/'+name+'/tyre/'+stage+': '+str(why))
        try:
            def floats(v):
                if isinstance(v,dict):return {k:floats(x) for k,x in v.items()}
                if isinstance(v,list):return [floats(x) for x in v]
                return float(v) if number(v) else v
            digest=hashlib.sha256(json.dumps(floats(p),sort_keys=True,separators=(',',':'),ensure_ascii=True).encode()).hexdigest()
            localized=copy.deepcopy(p);localized['information']=dict(p.get('information') or {})
            localized['information']['name']=title(localized['information'].get('name',''))
            source=source_record(model,name,localized,{'sourceSha256':digest})
        except ValueError as e:hide('source',e);continue
        widths=hubs.get(source['slotType'],set())
        if len(widths)==1 and None not in widths:source['rimHubWidthMM']=next(iter(widths))*1000
        source['variants']=[];result['sources'][model+'/'+name]=source
        for compound in LABELS:
            for offset in OFFSETS:
                stage=compound+'/'+str(offset)
                if compound=='stock' and offset==0:continue
                try:
                    n,part,info=build(source,p,compound,offset,donors,means)
                    n=n.replace('rp_native_tyre_','rp_generic_tyre_',1)
                    # Stock career shops skip auxiliary parts; the rig can
                    # still fit the held candidate by its explicit identity.
                    part['information']['isAuxiliary']=True
                    info['pendingCalibration']=True;info['piPolicy']='hidden-until-batch-and-stage-proofs'
                    result['parts'][n]=part;result['catalog'][n]=info;source['variants'].append(n)
                except ValueError as e:hide(stage,e)
    return result

def write(output, model, result):
    from pathlib import Path
    output=Path(output)
    if result['parts']:
        p=output/'vehicles'/model/'raceprep/rp_generic_tyres.jbeam';p.parent.mkdir(parents=True,exist_ok=True)
        p.write_text(json.dumps(result['parts'],sort_keys=True,indent=2)+'\n')
    metadata={k:v for k,v in result.items() if k!='parts'}
    p=output/'vehicles'/model/'raceprep/rp_native_tyre_candidates.json';p.parent.mkdir(parents=True,exist_ok=True)
    p.write_text(json.dumps(metadata,sort_keys=True,indent=2)+'\n')
    return metadata
