-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
local root='./'
local store=dofile(root..'server/RacePrep/RatingStore.lua')
local identity=dofile(root..'server/RacePrep/RatingIdentity.lua')
local rating=dofile(root..'client/lua/ge/extensions/raceprep/rating.lua')
local p={model='car',config='default',parts={['/main']='car',['/main/engine']='engine'},pi=550,pi_speed=580,pi_technical=520}
local e,key=store.validate(p,identity);assert(e and e.class=='B')
assert(identity.hash({b='two',a='one'})==identity.hash({a='one',b='two'}))
assert(identity.hash({a='one'})~=identity.hash({a='two'}))
local entries={[key]={pi=497,source='measured'}}
local accepted,changed=store.accept(entries,p,identity);assert(accepted==key and not changed and entries[key].pi==497)
entries[key].source='estimated from sibling';store.accept(entries,p,identity);assert(entries[key].source=='estimated from sibling')
local unknown={};accepted,changed=store.accept(unknown,p,identity);assert(changed and unknown[key].source=='computed')
for _,n in ipairs({99,2501,550.5,math.huge,-math.huge}) do local q={};for k,v in pairs(p) do q[k]=v end;q.pi=n;assert(not store.validate(q,identity)) end
do local q={};for k,v in pairs(p) do q[k]=v end;q.pi=1100;local hi=assert(store.validate(q,identity));assert(hi.raw.pi==1100 and hi.pi==store.curve(1100) and hi.class=='P') end
local q={};for k,v in pairs(p) do q[k]=v end;q.pi=0/0;assert(not store.validate(q,identity))
q.pi=550;q.parts={};assert(not store.validate(q,identity));q.parts={a='x\n'};assert(not store.validate(q,identity))
-- Trims go by their .pc name; mod authors put engine sizes and gearboxes in it.
for _,name in ipairs({'default','Race setup','13s_M','2.0 Sport (M)','Covet Cup Car (10)','1.8 Base FWD (A)','kc6x-360_A',('a'):rep(128)}) do
 q={};for k,v in pairs(p) do q[k]=v end;q.config=name
 local entry,where=store.validate(q,identity)
 assert(entry and entry.config==name and where=='car/'..name..'/'..identity.hash(p.parts),'trim refused: '..name)
end
for _,name in ipairs({'','.','..','../default','a/b','a\\b','2..0','.hidden','default.','x\ny','a"b','a%b',('a'):rep(129)}) do
 q={};for k,v in pairs(p) do q[k]=v end;q.config=name
 local entry,why=store.validate(q,identity);assert(not entry and why=='Invalid config','trim accepted: '..name)
end
q={};for k,v in pairs(p) do q[k]=v end;q.config=nil;assert(not store.validate(q,identity))
q.config='default';for _,name in ipairs({'2.0','car (1)','a/b','a b',('a'):rep(129)}) do q.model=name;local entry,why=store.validate(q,identity);assert(not entry and why=='Invalid model','model accepted: '..name) end
local all=store.classes(nil,nil);for _,c in ipairs(rating.classes) do assert(all[c]) end
local onlyB={};for _,c in ipairs(rating.classes) do onlyB[c]=c=='B' end
local checked=store.classes(onlyB,all);assert(checked.B and not checked.C)
assert(rating.violation({allowedClasses=checked},{class='C',pi=497})=='Class C is not allowed')
assert(not rating.violation({allowedClasses=checked},{class='B',pi=550}))
assert(rating.violation({piMin=501,piMax=600},{class='C',pi=497}))
assert(not rating.violation({piMin=501,piMax=600},{class='B',pi=550}))
assert(rating.violation({piMin=501,piMax=600},nil))
assert(not rating.violation({allowedClasses=all,piMin=false,piMax=false},nil))
assert(store.bound(false,600)==false and store.bound(500.6,false)==501 and store.bound(math.huge,false)==false)
print('PASS: rating identity, protected measured/sibling entries, unknown reports, invalid data, class rules, PI ranges and pending ratings')
