local policy=dofile('client/lua/ge/extensions/raceprep/brakeDucts.lua')
serialize=function(values) return string.format('{%s,%s}',values[1],values[2]) end

local catalog={parts={
    factory_raceprep={kind='brake',level='race'},
    factory_sport={kind='brake',level='sport'},
}}
local function car(part,configured)
    return {vdata={activeParts={brakes=part},variables={
        ['$WheelCoolingDuctFront']={default=13,val=13},
        ['$WheelCoolingDuctRear']={default=13,val=13},
    }},config={vars=configured or {}}}
end
local sent
local function mailbox(name,value) sent={name=name,value=value} end

local stock=car('factory')
assert(policy.send(stock,catalog,mailbox))
assert(sent.name=='tyreWearMailboxDuct')
local front,rear=sent.value:match('{([^,]+),([^}]+)}')
assert(tonumber(front)==13 and tonumber(rear)==13)
assert(((tonumber(front)-1)/12)>0 and ((tonumber(rear)-1)/12)>0,
    'stock duct default must give positive KTS cooling')

local race=car('factory_raceprep',{['$WheelCoolingDuctFront']=7,['$WheelCoolingDuctRear']=9})
assert(policy.visible(race.vdata,catalog),'Race brakes expose duct controls')
assert(policy.send(race,catalog,mailbox))
front,rear=sent.value:match('{([^,]+),([^}]+)}')
assert(tonumber(front)==7 and tonumber(rear)==9,'saved player settings win')

local sport=car('factory_sport')
sent=nil
assert(not policy.visible(sport.vdata,catalog),'Sport brakes hide duct controls')
local vals,kind=policy.mailboxValues(sport,catalog)
assert(vals==nil and kind=='sport',
 'Sport car gets no mailbox write, got '..tostring(kind))
assert(not policy.send(sport,catalog,mailbox),'Sport brakes do not write duct settings')
assert(sent==nil)

print('PASS: stock cooling defaults positive, Race ducts preserve player values, Sport ducts untouched')
