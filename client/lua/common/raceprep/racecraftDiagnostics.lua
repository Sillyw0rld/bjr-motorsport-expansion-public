-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
-- Development observation only. Never computes or writes a control request.
local M={}
local enabled=false
local frame,time=0,0
local captured={}
local nodeSources=setmetatable({},{__mode="k"})
local function num(v)
 return type(v)=='number' and v==v and math.abs(v)<math.huge and v or nil
end
local function xyz(v)
 if not v then return nil end
 return {x=num(v.x),y=num(v.y),z=num(v.z)}
end
local function fields(t,keys)
 local out={}
 for _,key in ipairs(keys)do
  local v=t and t[key]
  if type(v)=='boolean' or type(v)=='string'then out[key]=v
  elseif num(v)then out[key]=v end
 end
 return out
end
function M.enable(on)
 on=on==true
 if enabled==on then return end
 enabled=on;frame,time=0,0;captured={};nodeSources=setmetatable({},{__mode="k"})
end
function M.enabled()return enabled end
function M.frame()return frame end
function M.record(kind,...)
 if not enabled then return end
 if kind=='frame'then
  local dt=...;frame=frame+1;time=time+(num(dt)or 0);return
 end
 local row={frame=frame,aiTime=time}
 if kind=='node' then
  local plan,i,node,possible,localSq,stop,mode,routeSpeed,profile=...
  local source
  if node.manSpeed then source='manual'
  elseif mode=='set' and routeSpeed then source='speed-set'
  elseif mode=='limit' and routeSpeed and routeSpeed<=possible then source='speed-limit'
  elseif mode=='legal' and node.roadSpeedLimit and node.roadSpeedLimit<=possible then source='road-limit'
  elseif stop then source='stop'
  elseif node.trafficSqVel and math.abs(node.trafficSqVel-possible^2)<1e-6 then source='node-traffic'
  elseif math.abs(localSq-possible^2)<1e-6 then
   source=profile=='ForwBack' and 'geometry-or-forward-profile' or 'curvature'
  else source='downstream-speed-envelope' end
  local nodes=nodeSources[plan] or {}
  nodes[i]=source;nodeSources[plan]=nodes
  return
 elseif kind=='profile' then
  local plan,geometry,final=...
  local nodes=nodeSources[plan] or {}
  nodes.geometry=num(geometry);nodes.final=num(final);nodes.frame=frame;nodeSources[plan]=nodes
  return
 elseif kind=='controller' then
  local plan,target,speed,err,coef,acc,raw,out,aggr,mode,routeSpeed,model,skipped=...
  row.nTSpd=num(target);row.nRawErr=num(target-speed);row.nPidErr=num(err)
  row.nModelGain=model and num(model.weight);row.nModelBias=model and num(model.bias);row.nModelSkipped=num(skipped)
  row.nPidOut=num(out);row.nAccCoef=num(coef);row.nAccTarget=num(acc)
  row.nThrottleTarget=num(raw);row.nAggr=num(aggr);row.nSpeedMode=mode;row.nRouteSpeed=num(routeSpeed)
  row.nAccOverride=num(plan.targetAcc)
  local nodes=nodeSources[plan] or {}
  row.nNode1=nodes[1];row.nNode2=nodes[2]
  row.nLim='unobserved'
  row.nGeometryTarget=nodes.geometry;row.nPlanAge=nodes.frame and frame-nodes.frame
  if nodes.final and nodes.final~=target then row.nLim='post-plan-override'
  elseif nodes.geometry and target<nodes.geometry and target==nodes.final then
   row.nLim='traffic-target'
  elseif nodes[1] and nodes[2] then
   local weight=math.max(0,plan.egoXnormOnSeg or 0)
   row.nLim=weight==0 and nodes[1] or weight==1 and nodes[2] or
    (nodes[1]==nodes[2] and nodes[1] or nodes[1]..'+'..nodes[2])
  end
  row.nProfileTarget=plan[1] and plan[2] and num(plan[1].speed) and num(plan[2].speed)
   and num(plan[1].speed+math.max(0,plan.egoXnormOnSeg or 0)*(plan[2].speed-plan[1].speed))
 elseif kind=='target'then
  local plan,length,ego,parameters,aggression=...
  row.planIdentity=plan and tostring(plan)
  row.position=xyz(plan and plan.targetPos);row.length=num(length)
  row.targetSegment=plan and num(plan.targetSeg)
  row.parameters=fields(parameters,{'turnForceCoef','lookAheadKv','staticFrictionCoefMult','throttleKp','driveStyle',
   'throttleTcs','oversteerThrottleControl','understeerThrottleControl','abBrakeControl','underSteerBrakeControl'})
  row.aggression=num(aggression);row.effectiveStaticFriction=ego and num(ego.staticFrictionCoef)
  row.planLength=plan and num(plan.planLen);row.planCount=plan and num(plan.planCount)
  row.nodes={}
  for i=1,math.min(6,plan and plan.planCount or 0)do
   local n=plan[i]
   row.nodes[#row.nodes+1]={index=i,pathIndex=n and num(n.pathidx),position=xyz(n and n.pos),
    curvature=n and num(n.curvature),length=n and num(n.length),speed=n and num(n.speed)}
  end
  local tail=plan and plan[plan.planCount or 0];row.planTail=xyz(tail and tail.pos)
  row.curvature=plan and plan[1] and num(plan[1].curvature)
  row.trafficMinProjSpeed=plan and num(plan.trafficMinProjSpeed)
  row.trafficClear=plan and plan.trafficMinProjSpeed==math.huge or false
  row.trafficTargetSpeed=plan and num(plan.trafficTargetSpeed)
 elseif kind=='plan'then
  local plan,minimum,planner=...
  row.planIdentity=plan and tostring(plan);row.planner=planner
  row.minimumLength=num(minimum)
  row.stage='before-native-plan-extension'
  row.length=plan and num(plan.planLen);row.count=plan and num(plan.planCount)
  local tail=plan and plan[plan.planCount or 0]
  row.tail=xyz(tail and tail.pos)
  row.trafficMinProjSpeed=plan and num(plan.trafficMinProjSpeed)
  row.trafficClear=plan and plan.trafficMinProjSpeed==math.huge or false
  row.trafficTargetSpeed=plan and num(plan.trafficTargetSpeed)
  local first=plan and plan[1]
  row.curvature=first and num(first.curvature)
 elseif kind=='pedals'then
  local tc,over,under,abs,brakeUnder,throttle,brake,plan,target,ego,parameters,aggression=...
  row.planIdentity=plan and tostring(plan)
  row.desiredTarget=xyz(target)
  if target and ego and ego.pos and num(target.x) and num(target.y) and num(target.z)
   and num(ego.pos.x) and num(ego.pos.y) and num(ego.pos.z)then
   row.desiredDistance=num(math.sqrt((target.x-ego.pos.x)^2+(target.y-ego.pos.y)^2+(target.z-ego.pos.z)^2))
  end
  row.aggression=num(aggression);row.effectiveStaticFriction=ego and num(ego.staticFrictionCoef)
  row.parameters=fields(parameters,{'turnForceCoef','lookAheadKv','staticFrictionCoefMult','driveStyle',
   'throttleTcs','oversteerThrottleControl','understeerThrottleControl','abBrakeControl','underSteerBrakeControl'})
  row.tc=num(tc);row.oversteer=num(over);row.understeer=num(under);row.abs=num(abs);row.brakeUnder=num(brakeUnder)
  row.combinedThrottle=num(throttle);row.combinedBrake=num(brake)
  row.stage='after-native-aid-flags-before-offroad-transform'
 else return end
 captured[kind]=row
end
function M.snapshot(wheels,devices,brakes,aids)
 if not enabled then return nil end
 local out={schema=1,frame=frame,aiTime=time,nativeSeen=captured.pedals~=nil,wheels={},devices={},
  phase=aids and aids.brakeLawPhase,reason=aids and aids.brakeLawReason,missing={}}
 for _,kind in ipairs({'target','plan','pedals','controller'})do
  local r=captured[kind]
  if r then
   -- Captures contain only own scalar/vector copies, never live native tables.
   local copy={};for k,v in pairs(r)do copy[k]=v end
   copy.ageFrames=frame-r.frame;out[kind]=copy
  else out.missing[#out.missing+1]='native-'..kind end
 end
 if out.pedals and out.pedals.planIdentity then
  out.targetMatchesAppliedPlan=out.target and out.target.planIdentity==out.pedals.planIdentity or false
  out.horizonMatchesAppliedPlan=out.plan and out.plan.planIdentity==out.pedals.planIdentity or false
 end
 for _,w in pairs(wheels or {})do
  local row=fields(w,{'name','lastSlip','lastSideSlip','downForceRaw','wheelSpeed','angularVelocity',
   'isPropulsed','isBroken','absActive','brakingTorque','propulsionTorque','radius'})
  local observation=brakes and brakes[w]
  if observation then
   row.assist=fields(observation,{'requested','guard','request','base','nativeTorque','addedTorque','outputTorque',
    'callbackTorque','callbackInput','outputGuard','deliveryMode'})
   row.assist.ageFrames=observation.frame and frame-observation.frame or nil
  else row.assist={guard='no-recorded-assist-callback'}end
  out.wheels[#out.wheels+1]=row
 end
 table.sort(out.wheels,function(a,b)return tostring(a.name)<tostring(b.name)end)
 for key,d in pairs(devices or {})do
  local row=fields(d,{'name','type','inputAV','outputAV1','outputAV2','outputTorque1','outputTorque2',
   'clutchRatio','lockCoef','gearRatio','gearIndex','isBroken','isDisabled'})
  row.key=tostring(key);out.devices[#out.devices+1]=row
 end
 table.sort(out.devices,function(a,b)return a.key<b.key end)
 return out
end
return M
