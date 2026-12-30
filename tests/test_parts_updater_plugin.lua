-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
-- PartsUpdater.lua: background run at startup, then reloadmods typed in tmux or the admin told
local U=dofile('server/RacePrep/PartsUpdater.lua')
local function make(env,os_)
  local o={path='Resources/Server/RacePrep',osName=os_ or 'Linux',t=0,cmds={},logs={},warns={},files={},env=env or {}}
  o.exists=function(p) return p:find('parts_updater.py',1,true)~=nil end
  o.read=function(p) return o.files[p] end
  o.remove=function(p) o.removed=(o.removed or 0)+1;o.files[p]=nil end
  o.execute=function(c) o.cmds[#o.cmds+1]=c end
  o.getenv=function(k) return o.env[k] end
  o.now=function() return o.t end
  o.log=function(m) o.logs[#o.logs+1]=m end
  o.logWarn=function(m) o.warns[#o.warns+1]=m end
  return o
end
local R='Resources/Server/RacePrep/updater/tools/last-run.json'
-- tmux (sandboxed service): runs in the background, then types reloadmods itself
local o=make({TMUX='/run/beammp/tmux.sock,123,0',TMUX_PANE='%0'})
assert(U.start(o) and o.cmds[1]:find('python3 %-I') and o.cmds[1]:find('&$'),'background python3 run on Linux')
assert(U.poll()==false,'waits for the result')
o.files[R]={status='updated',newCars={'car_a','car_b'},seconds=60,finishedAt=0}
assert(U.poll()==true and U.delivered=='auto')
assert(o.cmds[2]=='tmux -S "/run/beammp/tmux.sock" send-keys -t "%0" reloadmods Enter',o.cmds[2])
-- plain console: tells the admin
o=make();U.start(o);o.files[R]={status='updated',newCars={'car_a'},finishedAt=0}
assert(U.poll() and U.delivered=='manual' and #o.cmds==1 and o.warns[1]:find('reloadmods'))
-- Windows: start /B python, never tmux
o=make({TMUX='x,1,0',TMUX_PANE='%0'},'Windows');U.start(o)
assert(o.cmds[1]:find('^start "" /B python %-I'));o.files[R]={status='updated',newCars={'c'},finishedAt=0};U.poll()
assert(#o.cmds==1 and U.delivered=='manual','no tmux on Windows')
-- up to date / failure / no result
o=make();U.start(o);o.files[R]={status='up-to-date',newCars={},finishedAt=0};assert(U.poll() and #o.cmds==1 and o.logs[2]:find('every car'))
o=make();U.start(o);o.files[R]={status='failed',error='boom',finishedAt=0};assert(U.poll() and o.warns[1]:find('boom') and o.warns[1]:find('previous parts'))
o=make();U.start(o);o.t=601;assert(U.poll() and o.warns[1]:find('10 minutes'))
-- not bundled: nothing runs
o=make();o.exists=function() return false end;assert(U.start(o)==false and #o.cmds==0)
-- the previous start's result is ignored and never deleted (BeamMP file monitor)
o=make();o.t=1000;o.files[R]={status='up-to-date',newCars={},finishedAt=500};U.start(o)
assert(not o.removed,'result file not deleted');assert(U.poll()==false,'stale result ignored')
o.files[R]={status='up-to-date',newCars={},finishedAt=1000};assert(U.poll()==true)
-- Public release (2026-10-22): the launcher builds parts before the start and
-- holds the session lock; started without it, the compiled generator runs in
-- the background (never Python), then reloadmods as above
local function public(lock,exe) return function(p)
  return p:find('preflight-required.json',1,true)~=nil or (lock and p:find('server-session.lock',1,true)~=nil) or (exe and p:find('bjrme-generator',1,true)~=nil) end end
o=make();o.exists=public(true,true)
assert(U.start(o)==false and #o.cmds==0 and o.logs[1]:find('start%-bjrme%-server'),'launcher already built the parts')
local P='Resources/Server/RacePrep/updater/last-run.json'
o=make({TMUX='/run/beammp/tmux.sock,123,0',TMUX_PANE='%0'});o.exists=public(false,true)
assert(U.start(o) and o.cmds[1]:find('^"%./bjrme%-generator/bjrme%-generator" %-%-beammp %. %-%-result') and o.cmds[1]:find('&$') and not o.cmds[1]:find('python'),o.cmds[1])
assert(o.logs[1]:find('without start%-bjrme%-server'))
o.files[P]={status='updated',newCars={'car_a'},seconds=12,finishedAt=0}
assert(U.poll()==true and U.delivered=='auto' and o.cmds[2]:find('reloadmods'),'new cars delivered with reloadmods')
o=make(nil,'Windows');o.exists=public(false,true)
assert(U.start(o) and o.cmds[1]:find('^start "" /B "bjrme%-generator\\bjrme%-generator%.exe"'),o.cmds[1])
o=make();o.exists=public(false,false)
assert(U.start(o)==false and #o.cmds==0 and o.warns[1]:find('start%-bjrme%-server'),'no generator: told to use the launcher')
o=make();o.exists=public(false,true);U.start(o)
o.files[P]={status='failed',error='A release update is pending/running; stop BeamMP and use start-bjrme-server before generating',finishedAt=0}
assert(U.poll() and o.warns[1]:find('update is pending') and o.warns[1]:find('last%-run%.log'),'a staged update says to use the launcher')
-- installed with BeamJoy's `bj plugin install` (2026-12-29): the generator is
-- inside the plugin's own folder, one per system
local G='Resources/Server/RacePrep/generator/'
local function own(name) return function(p) return p:find('preflight-required.json',1,true)~=nil or p==G..name end end
o=make();o.exists=own('linux/bjrme-generator')
assert(U.start(o) and o.cmds[1]:find('^"%./Resources/Server/RacePrep/generator/linux/bjrme%-generator" %-%-beammp %. %-%-result') and o.cmds[1]:find('&$'),o.cmds[1])
assert(o.logs[1]:find('checking for new cars') and not o.logs[1]:find('start%-bjrme%-server'),'no mention of a launcher this install does not have')
o.files[P]={status='updated',newCars={},seconds=60,finishedAt=0}
assert(U.poll() and o.logs[2]=='Upgrade parts are ready' and o.warns[1]:find('reloadmods'),'parts built by the previous start are delivered too')
o=make(nil,'Windows');o.exists=own('windows/bjrme-generator.exe')
assert(U.start(o) and o.cmds[1]:find('"Resources\\Server\\RacePrep\\generator\\windows\\bjrme%-generator%.exe"'),o.cmds[1])
o=make(nil,'Windows');o.exists=own('linux/bjrme-generator')
assert(U.start(o)==false and #o.cmds==0,'never the other system\'s generator')
assert(select(2,U.generator('x',function() return true end,false))==false,'the full download\'s generator comes first')
assert(U.generator('/srv/RacePrep',function(p) return p:find('^/srv')~=nil end,false)=='/srv/RacePrep/generator/linux/bjrme-generator','absolute paths stay absolute')
-- a generator left behind by another version never builds parts (2026-12-29: a
-- 2.39.2 download's generator rebuilt every car on a 2.50.0 server)
local H,ROOTM,OWNM='Resources/Server/RacePrep/host.json','bjrme-release.json','Resources/Server/RacePrep/plugin-release.json'
o=make();o.exists=public(false,true);o.files[H]={version='2.50.0.1876'};o.files[ROOTM]={version='2.39.2.14'}
o.exists=function(p) return public(false,true)(p) and not p:find('/generator/',1,true) end
assert(U.start(o)==false and #o.cmds==0 and o.warns[1]:find('2.39.2.14',1,true) and o.warns[1]:find('not used'),'an old generator is refused and named')
o.files[ROOTM]={version='v2.50.0.1876'}
assert(U.start(o) and #o.cmds==1,'the same version runs')
-- `bj plugin install` over an old full download: the plugin's own copy runs
o=make();o.exists=public(false,true);o.files[H]={version='2.50.0.20'};o.files[ROOTM]={version='2.39.2.14'};o.files[OWNM]={version='2.50.0.20'}
assert(U.start(o) and o.cmds[1]:find('/generator/linux/',1,true),o.cmds[1])
o.files[OWNM]={version='2.42.0.18'};o.cmds={}
assert(U.start(o)==false and #o.cmds==0,'both left over: neither runs')
-- the old download's launcher started the server: say so
o=make();o.exists=public(true,true);o.files[H]={version='2.50.0.20'};o.files[ROOTM]={version='2.39.2.14'};o.files[OWNM]={version='2.50.0.20'}
assert(U.start(o)==false and #o.cmds==0 and o.warns[1]:find('directly'),'old launcher named')
print('PASS: parts updater runs in the background at startup (Python on developer installs, the compiled generator on public installs started without the launcher); reloadmods via tmux, else the admin is told; failures keep the server running')
