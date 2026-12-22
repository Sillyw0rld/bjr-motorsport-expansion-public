-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
package.path='client/lua/?.lua;'..package.path
local R=require('ge/extensions/raceprep/rating')
local F=dofile('tests/fixtures/rating-golden-v6.lua')
local function deep(v) if type(v)~='table' then return v end local r={} for k,x in pairs(v) do r[k]=deep(x) end return r end
local C=deep(F.constants);C.v7=deep(C.v6);C.v7.native={lat=.8749,brake=1.0186}
local old=deep(C);C.v7.native.tyreResponse={compoundExponent=.5,widthExponent=.15}
local n=0
for _,f in ipairs(F.fixtures) do
 local st=deep(f.static);st.nativeTyreReference=deep(st.wheels)
 local a,b=assert(R.compute(st,old,f.drive)),assert(R.compute(st,C,f.drive))
 for _,key in ipairs({'pi','pi_speed','pi_technical'}) do assert(a[key]==b[key] and a.raw[key]==b.raw[key],'Automation drift: '..f.model) end
 n=n+1
end
assert(n==57,'expected full 57-car guard')
local st=deep(F.fixtures[1].static);local drive=F.fixtures[1].drive
st.nativeAero={cdA=.9,dfF200=0,dfR200=0};st.nativeTyreReference=deep(st.wheels)
local a,b=assert(R.compute(st,old,drive)),assert(R.compute(st,C,drive))
assert(a.pi==b.pi and a.pi_technical==b.pi_technical,'stock tyre anchor drift')
local noRef=deep(st);noRef.nativeTyreReference=nil
assert(R.compute(noRef,old,drive).pi==R.compute(noRef,C,drive).pi,'absent reference must preserve v7')
for _,w in ipairs(st.wheels) do w.noLoadCoef=w.noLoadCoef*1.3;w.tireWidth=w.tireWidth*1.15 end
local wideA,wideB=assert(R.compute(st,old,drive)),assert(R.compute(st,C,drive))
assert(wideB.pi<wideA.pi,'native response exponent not applied')
local A=require('ge/extensions/raceprep/nativeTyreResponse')
local auto={engineKind={kind='automation'},nativeAero=st.nativeAero,wheels=st.wheels}
assert(A.attach(auto,'auto',{},{}).nativeTyreReference==nil)
print('PASS: native-only compound/width response; stock/absent reference exact; '..n..' Automation cars exact')
