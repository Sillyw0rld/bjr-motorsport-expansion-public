-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
-- Default HUD apps (KTS tyre app): added once per layout,
-- never duplicated, never re-added after the player removes them.
package.path='client/lua/?.lua;'..package.path
local files={}
jsonReadFile=function(p) return files[p] end
jsonWriteFile=function(p,d) files[p]=d;return true end
deepcopy=function(t) local c={} for k,v in pairs(t) do c[k]=v end return c end
local kts=true
FS={fileExists=function(_,p) return kts and p=='/ui/modules/apps/tyrewearthermals/app.json' end}
local layouts,current,editing,redraws
local function reset(apps)
 layouts={['/settings/ui_apps/layouts/default/beammp.uilayout.json']={filename='/settings/ui_apps/layouts/default/beammp.uilayout.json',apps=apps or {}}}
 current=layouts['/settings/ui_apps/layouts/default/beammp.uilayout.json'];editing=false;redraws=0
end
ui_appLayouts={
 getCurrentLayout=function() return current end,
 isEditing=function() return editing end,
 addApp=function(f,name,placement) local l=layouts[f];if not l then return false end;l.apps[#l.apps+1]={appName=name,placement=placement};return true end,
 setCurrentLayout=function(f) redraws=redraws+1;current=layouts[f];return current end,
}
local function load() package.loaded['ge/extensions/raceprep/bjr/defaultApps']=nil;return require('ge/extensions/raceprep/bjr/defaultApps') end
local function names(l) local t={} for _,a in ipairs(l.apps) do t[#t+1]=a.appName end return table.concat(t,',') end

-- a fresh layout gets the KTS app, anchored to the screen edges, and is redrawn
reset();local D=load()
local added=D.update()
assert(#added==1 and names(current)=='tyreWearThermals' and redraws==1)
local tyre=current.apps[1].placement
assert(tyre.right=='223px' and tyre.bottom=='116px' and tyre.left=='' and tyre.top=='','KTS app anchored bottom-right')
for _,a in ipairs(D.APPS) do assert(a.appName~='vehicleRadar','BeamNG radar app not added (BJR:ME radar is the default)') end
assert(tyre~=D.APPS[1].placement,'placement copied, not shared')
-- once only: a removed app is not re-added, also after a restart (marker file)
current.apps={};assert(#D.update()==0 and #current.apps==0)
D.reset();assert(#load().update()==0 and #current.apps==0,'marker survives a reload')
-- the owner's layout already has both: nothing added, no redraw
files={};reset({{appName='tyreWearThermals',placement={left='152.06em'}},{appName='vehicleRadar'}})
D=load();assert(#D.update()==0 and #current.apps==2 and redraws==0 and current.apps[1].placement.left=='152.06em')
-- layout editor open: wait; no KTS installed: radar only
files={};reset();D=load();editing=true
assert(#D.update()==0 and #current.apps==0 and files[D.MARKER]==nil,'nothing while editing, not marked done')
editing=false;kts=false
assert(#D.update()==0 and names(current)=='' and files[D.MARKER]==nil,'KTS app only when KTS is installed')
kts=true;assert(#D.update()==1 and names(current)=='tyreWearThermals','KTS mounted later: its app is still added once')
assert(#D.update()==0)
-- no layout yet / no API: no-op
files={};current=nil;D=load();assert(#D.update()==0 and files[D.MARKER]==nil)
local saved=ui_appLayouts;ui_appLayouts=nil;assert(#load().update()==0);ui_appLayouts=saved
print('PASS: default HUD apps: KTS app once per layout, edge-anchored, no duplicates, respects removal/editor/KTS')
