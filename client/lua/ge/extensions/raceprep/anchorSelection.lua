-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
-- Choose a measured baseline reproducibly when a model has multiple configs.
-- Config identity takes priority; renamed saved setups use closest stock parts.
-- An ambiguous match stays unanchored instead of depending on pairs() order.
local M={}
-- The race shell changes physical mass and suspension. Only ignore its two
-- exact part paths when identifying the original trim, never when scoring it.
local ids={sbr='db526bfe0626',scintilla='1a67889e786b'}
function M.raceBody(model,parts)
 local id=ids[model]
 if not id or not parts then return end
 local root='/'..model..'_mod/'
 local holder='rp_native_'..id..'_holder'
 local shell='rp_body_'..id..'_race'
 local a,b=root..holder,root..'rp_body_'..id..'/'..shell
 if parts[a]==holder and parts[b]==shell then return a,b end
end
-- Factory high-downforce SBR parts on the Track trim. Match the entire
-- cooling-neutral VM fingerprint, including both splitter extensions.
function M.aeroSource(model,cool)
    if model=='sbr' and cool=='1817cb1f' then return 'track','hillclimb' end
end
-- Complete active-parts hashes observed on the two conversion pilots.
-- A preset with no savedFrom still needs the original trim's formula offset.
-- Keep the fitted hardware for the actual score and the tuning display.
function M.conversionSource(model,full)
    if model=='etk800' and full=='c11857d4' then return '846_310d_A' end
    if model=='bastion' and full=='81396ed9' then return 'sport_M' end
end
local function eligible(e,model)
    return e and e.model==model and type(e.formula)=='table' and e.source~='computed' and tonumber(e.pi)
end
local function weight(path)
    path=path:lower()
    return (path:find('engine',1,true) or path:find('transmission',1,true) or
        path:find('gearbox',1,true) or path:find('finaldrive',1,true)) and 8 or 1
end
local function stockParts(parts)
    local out={}
    for path,part in pairs(parts or {}) do
        if type(path)=='string' and type(part)=='string' and part~='' and not part:match('^rp_') then out[path]=part end
    end
    return out
end
local function similarity(a,b)
    local match,total=0,0
    for path,part in pairs(a) do
        local w=weight(path);total=total+w
        if b[path]==part then match=match+w end
    end
    for path in pairs(b) do if not a[path] then total=total+weight(path) end end
    return total>0 and match/total or 0
end
-- A generated part may rename both its slot path and a parent of another
-- part. Compare the complete normalized tree with a factory VM readback.
local indexes=setmetatable({},{__mode='k'})
local fingerprints=setmetatable({},{__mode='k'})
local function indexFactory(seed)
    if indexes[seed] then return indexes[seed] end
    local models={}
    for key,e in pairs(seed.entries or {}) do
        if e.factoryHardware and e.formula then
            local m=models[e.model] or {};models[e.model]=m
            for _,value in ipairs({e.factoryHardware,e.factoryCoolingNeutral}) do
                if m[value]==nil then m[value]=key elseif m[value]~=key then m[value]=false end
            end
        end
    end
    indexes[seed]=models
    return models
end
local function fingerprint(seed,model,parts,hash)
    if not hash or type(parts)~='table' then return end
    local old=fingerprints[parts]
    if old and old.seed==seed and old.model==model then return old.full,old.cool end
    local names=seed.nativePartSources or {}
    local holder,body=M.raceBody(model,parts)
    local full,cool={},{}
    for path,part in pairs(parts) do
        local normalized=path:gsub('[^/]+',names)
        local value=names[part] or part
        if path~=holder and path~=body and part~='rp_parity_'..model..'_internals' then
            full[normalized]=value
            if not normalized:find('/'..model..'_radiator/',1,true) then cool[normalized]=value end
        end
    end
    local f,c=hash(full),hash(cool)
    fingerprints[parts]={seed=seed,model=model,full=f,cool=c}
    return f,c
end
function M.factory(seed,model,config,parts,hash)
    if not seed.constants or not seed.constants.v7 or seed.nativeFormulaRevision~=seed.constants.rawRevision or not seed.nativeFormulaRevision then return end
    local m=indexFactory(seed)[model]
    if not m then return end
    local key=config and (seed.baselines or {})[model..'/'..config]
    local full,cool=fingerprint(seed,model,parts,hash)
    local conversion=M.conversionSource(model,full)
    local original=conversion or M.aeroSource(model,cool)
    if original then
        local source=(seed.baselines or {})[model..'/'..original]
        if source and seed.entries[source] then return seed.entries[source],source,conversion==nil end
    end
    if key then
        local e=seed.entries[key]
        if e and e.factoryHardware and e.formula then
            return e,key,full==e.factoryHardware or (cool~=nil and cool==e.factoryCoolingNeutral)
        end
    else
        key=m[full] or m[cool]
        if key then return seed.entries[key],key,true end
    end
end
function M.presentationBase(seed,model,config,parts,hash)
    local base,_,matches=M.factory(seed,model,config,parts,hash)
    if matches then return base end
end
function M.select(seed,model,config,parts,hash)
    local native,key=M.factory(seed,model,config,parts,hash)
    if native then return native,key,native.formula end
    local entries=seed.entries or {}
    local preferred=config and seed.baselines and seed.baselines[model..'/'..config]
    if preferred and eligible(entries[preferred],model) then return entries[preferred],preferred end
    local candidates={}
    for key,e in pairs(entries) do
        if eligible(e,model) then candidates[#candidates+1]={key=key,entry=e} end
    end
    table.sort(candidates,function(a,b) return a.key<b.key end)
    if #candidates==1 then return candidates[1].entry,candidates[1].key end
    local exact={}
    for _,c in ipairs(candidates) do if config and c.entry.config==config then exact[#exact+1]=c end end
    if #exact==1 then return exact[1].entry,exact[1].key end
    if #exact>1 then candidates=exact end
    local installed=stockParts(parts)
    local best,score,ambiguous=nil,0,false
    for _,c in ipairs(candidates) do
        local value=similarity(installed,stockParts(c.entry.parts))
        if value>score+1e-9 then best,score,ambiguous=c,value,false
        elseif value>0 and math.abs(value-score)<=1e-9 then ambiguous=true end
    end
    if best and not ambiguous then return best.entry,best.key end
end
return M
