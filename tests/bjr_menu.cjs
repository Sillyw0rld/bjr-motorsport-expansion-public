// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (c) 2026 Sillyw0rld
const assert = require('node:assert/strict');
const source = require('node:fs').readFileSync('client/ui/modModules/raceprepBJR/raceprepBJR.js','utf8');
const components = {}, events = {};
const mod = {service(){}, directive(){}, run(){}, component(name,c){components[name]=c;}};
const root = {$on(name,fn){events[name]=fn;}, $evalAsync(fn){fn();}};
Function('angular','document','window',source.replace('export default mod;',''))(
  {module:()=>mod}, {addEventListener(){}}, {});
const ui = new components.bjRacePrep.controller(root,{},{},()=>{});

// Fuel's one-way object binding must settle even before the first reading.
ui.open = true;
assert.equal(ui.strategy(),ui.strategy());
ui.state.strategy = {lapsRemaining:5};
assert.equal(ui.strategy(),ui.state.strategy);
ui.open = false;
assert.equal(ui.strategy(),ui.strategy());
ui.driving.strategy = {lapsRemaining:4};
assert.equal(ui.strategy(),ui.driving.strategy);

const history = rivals=>events.RacePrepBJRHistory(null,{rivals});
const update = items=>events.RacePrepBJRChallenges(null,{items});
const first = {id:'first',class:'B',rows:[{name:'Alex',runID:'1',model:'bx',competitor:'a'}]};
// An empty Lua table can arrive as an object, including on the first run.
update([{id:'empty',rows:{}}]);
assert.deepEqual(ui.rivalRows(),[]);
assert.deepEqual(ui.rivalCars(),[]);

// A filtered-out challenge may still exist in history. Never race that board
// through the new page. A same-board refresh should keep the selected target.
const second = {id:'second',class:'A',rows:[]};
history([first]);
update([first]);
ui.selectChallenge(first);
ui.rivalTarget=first.rows[0];
update([first,second]);
assert.equal(ui.rivalSelected(),first.rows[0]);
update([second]);
assert.equal(ui.rivalGroup().id,'second');
assert.equal(ui.rivalTarget,null);
update([]);
assert.equal(ui.rivalGroup(),undefined);
ui.selectChallenge(first); // the Rivals view can still open a history entry
assert.equal(ui.rivalGroup().id,'first');

// Digest work must not grow by another full scan per row. Both feeds
// replace their arrays and can supply a fresh board with the same id.
const other = {...first.rows[0],model:'covet',runID:'2'};
update([{...first,rows:[...first.rows,other]}]);
ui.selectChallenge(first);
const rows=ui.rivalRows();
assert.deepEqual(rows,first.rows);
assert.equal(ui.rivalRows(),rows);
ui.rivalTarget=other;
assert.equal(ui.rivalSelected(),undefined);
ui.rivalCar='covet';
assert.equal(ui.rivalSelected(),other);
ui.rivalClass='A';
assert.equal(ui.rivalGroup(),undefined);
ui.rivalClass='';
ui.rivalCar='';
update([{...first,rows:[other]}]);
assert.equal(ui.rivalSelected(),other);
update([]);
ui.selectChallenge(first);
assert.equal(ui.rivalRows()[0],first.rows[0]);
history([{...first,rows:[other]}]);
assert.equal(ui.rivalRows()[0],other);

// A legacy small-window request cannot hide BJR race history.
ui.history.items=[{runID:'latest'},{runID:'older'}];
ui.historySelection='older';
ui.full=false;
assert.equal(ui.result().runID,'older');
ui.state.frontend='ascension';
assert.equal(ui.result().runID,'latest');
ui.state.frontend=undefined;

// Factory-only / Any are strings. A second Boolean editor must never see them.
assert.deepEqual(ui.ruleObjectsIn('upgrades'),['slickCompounds']);
assert.deepEqual(ui.ruleObjectsIn('eligibility'),['allowedClasses']);
assert.deepEqual(ui.ruleObjectsIn('tuning'),['diffModes']);
assert.deepEqual(ui.ruleOptions.parts,['drivetrain','suspension','tyres']);

// Both games have Challenges, but only the career panel scrolls internally.
ui.tab='challenges';
assert.equal(ui.isCareerPane(),false);
ui.state.frontend='ascension';
assert.equal(ui.isCareerPane(),true);

// Select the active car's class once. A later refresh must respect the player.
ui.state={serverBridgeReady:true,car:{rating:{class:'S'}}};
const sends=[];
ui.send=(action,payload)=>sends.push([action,payload]);
ui.loadChallenges();
assert.equal(sends.at(-1)[1].class,'S');
const firstQuery=sends.at(-1)[1];
ui.challengeFilter={class:'A',page:2,type:'bestLap',preset:'stock'};
ui.loadChallenges();
const nextQuery=sends.at(-1)[1];
assert.equal(firstQuery.class,'S');
assert.notEqual(nextQuery.request,firstQuery.request);
assert.equal(ui.challengeStatus,'loading');
events.RacePrepBJRChallenges(null,{...firstQuery,items:[first]});
assert.equal(ui.challengeStatus,'loading');
events.RacePrepBJRChallenges(null,{...nextQuery,items:[second]});
events.RacePrepBJRChallenges(null,{...firstQuery,items:[first]});
assert.equal(ui.rivalGroup().id,second.id);
assert.equal(ui.challengeStatus,'ready');
ui.state.serverBridgeReady=false;
ui.loadChallenges();
assert.equal(ui.challengeStatus,'offline');
assert.equal(sends.length,2);

ui.state={session:{state:'GRID',id:'session-7'}};
events.BJMainActivitiesSection(null,'hunter');
assert.equal(sends.length,2);
events.BJMainActivitiesSection(null,'races');
assert.deepEqual(sends.pop(),['lobby',{id:'session-7'}]);
events.RacePrepBJRNativeLobby(null,'session-7');
assert.deepEqual(sends.pop(),['lobby',{id:'session-7'}]);

// Body kits and a compatible mod's source-specific body stages can coexist.
// On a native car the real fitted tyre slots replace generic width controls.
ui.group='body';
const nativeTyre={group:'tyres',title:'Front tyres',slot:'tyre_F',axle:'front',nativeTyre:true};
const panel={group:'body',title:'Chassis',slot:'body',options:[{genericKind:'body'}]};
ui.state={parts:[nativeTyre,panel],bodyStages:[{id:'race'}],tyreControls:[{axle:'front'}]};
assert.deepEqual(ui.shopTypes().map(t=>t.id),['body','part:body']);
ui.group='tyres';
assert.deepEqual(ui.shopTypes().map(t=>t.id),['part:tyre_F']);
ui.state.parts=[{...nativeTyre,nativeTyre:false}];
assert.deepEqual(ui.shopTypes().map(t=>t.id),['front:compound','front:width']);

// A saved label needs a positive server reply. Repeated messages still show.
ui.open=true;ui.tab='settings';
events.RacePrepBJRSaveStatus(null,'Not saved: permissions changed.');
assert.equal(ui.saveNotice.ok,false);
assert.equal(ui.saveNotice.text,'Not saved: permissions changed.');
events.RacePrepBJRSaveStatus(null,'Rules saved for this race.');
assert.equal(ui.saveNotice.ok,true);
ui.saveNotice=null;
events.RacePrepBJRSaveStatus(null,'Rules saved for this race.');
assert.equal(ui.saveNotice.ok,true);
events.RacePrepBJRSaveStatus(null,'Lobby opened: Sprint.');
assert.equal(ui.saveNotice.text,'Rules saved for this race.');

// Reuse a driver's grade within a snapshot, including the empty Lua table.
let reads=0;
ui.state.control={driverStats:[{get playerID(){reads++;return 1;},safetyGrade:'A',safetyRaces:8}]};
for(let i=0;i<20;i++)assert.equal(ui.driverGrade('1'),'A');
assert.equal(reads,1);
ui.state.control.driverStats=[{playerID:'1',safetyGrade:'B',safetyRaces:1}];
assert.equal(ui.driverGrade(1),'B?');
ui.state.control.driverStats={};
assert.equal(ui.driverGrade(1),'—');
