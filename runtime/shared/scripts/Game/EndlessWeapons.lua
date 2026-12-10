-- 无尽模式的武器：两把神器（旋耕收割机、飓风吸收器）+ 徒手 / 草叉瞄准萝卜王时的近战。
--   harvest(w,tool,target)  World:harvest 里 target 算出之后调用；返回 true 表示这一下已处理
--   setTool(w)              World:setTool 末尾：神器的手持模型
--   update(w,dt)            每帧：神器滚筒转动、龙卷风移动与拔取
-- 神器按住连续生效：每 tick（0.1 秒）结算一次，World:harvest 的冷却控制节奏。拔出的萝卜直接飞进手里（入账）。
local C=require('Game/EndlessConfig')
local EW=require('Game/EndlessWorld')
local M={}

local function run() local e=require('Game/EndlessFlow').state;return e and e.run end
local function pullList(w,list,power,cap)
    local d=w.d;local p=w.player.node.position;local n=0
    for _,r in ipairs(list) do
        if n>=cap then break end
        if not r.kind then
            local state=d:state(r.zone,r.id)
            if state==1 then
                if d:pickup(r.zone,r.id) then w:animateRoot(r,'pickup',nil,nil,.06);n=n+1 end
            elseif state==0 then
                local fromY=w:rootY(r)
                if d:pull(r.zone,r.id,power,r.x,r.z) then
                    d.s.zones[r.zone].loose[tostring(r.id)].upright=false
                    d:pickup(r.zone,r.id);w:animateRoot(r,'pluckPickup',nil,nil,fromY)
                else w:animateRoot(r,'lift',nil,nil,fromY) end
                n=n+1
            end
        end
    end
    if n>0 then w.actionSerial=(w.actionSerial or 0)+1 end
    w.timer=1
    return n
end
-- 旋耕收割机：身前一条带状区域
local function tiller(w,lv)
    local def=C.weapons.tiller;local d=w.d
    local power=def.power(lv)*d:multiplier('pull_power');local width,length=def.width(lv)*d:multiplier('area_size'),def.length(lv)
    local p=w.player.node.position;local yaw=math.rad(w.player.yaw)
    local cx,cz=p.x+math.sin(yaw)*(def.offset+length/2),p.z+math.cos(yaw)*(def.offset+length/2)
    w.supplies:blast(cx,cz,width/2,1)
    local list={}
    for _,r in ipairs(w:nearby(cx,cz,math.sqrt((width/2)^2+(length/2)^2))) do
        local dx,dz=r.x-cx,r.z-cz
        local across=dx*math.cos(yaw)-dz*math.sin(yaw);local along=dx*math.sin(yaw)+dz*math.cos(yaw)
        if math.abs(across)<=width/2 and math.abs(along)<=length/2 then list[#list+1]=r end
    end
    pullList(w,list,power,def.cap)
    for _,b in ipairs(EW.bosses()) do
        local dx,dz=b.x-cx,b.z-cz
        local across=dx*math.cos(yaw)-dz*math.sin(yaw);local along=dx*math.sin(yaw)+dz*math.cos(yaw)
        if math.abs(across)<=width/2+b.radius and math.abs(along)<=length/2+b.radius then EW.hit(w,b,power,power,'tiller') end
    end
    if math.random()<.5 then w:soilFeedback(cx+(math.random()-.5)*width,cz+(math.random()-.5)*length,2) end
    w.cooldown=def.tick/d:multiplier('harvest_rate')
end
-- 飓风吸收器：准星附近一圈（最远 6 米）；Lv3 起每 6 秒放出一股龙卷风
local function cyclone(w,lv,dt)
    local def=C.weapons.cyclone;local d=w.d
    local power=def.power(lv)*d:multiplier('pull_power');local radius=def.radius(lv)*d:multiplier('area_size')
    local x,z,dist=w:aim();local p=w.player.node.position
    if dist>def.range then
        local yaw=math.rad(w.player.yaw);x,z=p.x+math.sin(yaw)*def.range,p.z+math.cos(yaw)*def.range
    end
    w.supplies:blast(x,z,radius,1)
    pullList(w,w:nearby(x,z,radius),power,def.cap)
    for _,b in ipairs(EW.bosses()) do if b:within(x,z,radius) then EW.hit(w,b,power,power,'cyclone') end end
    if math.random()<.6 then w:soilFeedback(x+(math.random()-.5)*radius,z+(math.random()-.5)*radius,2) end
    w.cooldown=def.tick/d:multiplier('harvest_rate')
    if lv>=def.tornadoFrom then
        w.endlessTornadoT=(w.endlessTornadoT or 0)
        if w.endlessTornadoT<=0 then
            w.endlessTornadoT=def.tornadoEvery
            local yaw=math.rad(w.player.yaw)
            w.endlessTornadoes=w.endlessTornadoes or {}
            local node=w.root:CreateChild('Tornado');node.position=Vector3(x,0,z)
            local cone=node:CreateChild('Funnel');cone.position=Vector3(0,1.3,0);cone.scale=Vector3(1.6,2.6,1.6);cone.rotation=Quaternion(180,0,0)
            local m=cone:CreateComponent('StaticModel');m.model=cache:GetResource('Model','Models/Cone.mdl');m.material=w.green;m.castShadows=false
            w.endlessTornadoes[#w.endlessTornadoes+1]={x=x,z=z,vx=math.sin(yaw)*1.6,vz=math.cos(yaw)*1.6,t=def.tornadoTime,tick=0,node=node,spin=cone}
            w.message='龙卷风！'
        end
    end
end
function M.harvest(w,tool,target)
    local r=run();if not r then return false end
    local d=w.d
    if tool=='tiller' or tool=='cyclone' then
        local lv=r.weapons[tool] or 1
        if tool=='tiller' then tiller(w,lv) else cyclone(w,lv) end
        w.firing=.15
        return true
    end
    if tool~='hands' and tool~='fork' then return false end
    local boss=EW.aimed(w,tool=='hands' and 3.6 or 5)
    if not boss then return false end
    if tool=='hands' then
        local power=d:value('hand_power')*d:multiplier('hand_power')*d:multiplier('pull_power')
        EW.hit(w,boss,power,power,'hands')
        w.cooldown=1/(d:value('hand_rate')*d:multiplier('harvest_rate'));w.swing=.38;w:harvestSound('tug',.05)
        return true
    end
    -- 草叉：对着萝卜王的脚下翻土（翻土这一下由 harvestArea 的挂点结算到萝卜王身上）
    w.cooldown=1/(d:value('fork_rate')*d:multiplier('harvest_rate'))
    w.forkDig={x=boss.x,z=boss.z,yaw=w.player.yaw,t=0,duration=math.min(.62,w.cooldown*.9),struck=false,
        startTip=w.toolNode:LocalToWorld(w.forkTip),startRotation=w.toolNode.worldRotation}
    return true
end
function M.setTool(w)
    local tool=w.d.s.tool
    if tool~='tiller' and tool~='cyclone' or w.carrying then return end
    w.toolNode:RemoveAllChildren()
    if tool=='cyclone' then
        local held=w:asset('M06_vacuum',w.toolNode,Vector3.ZERO,.62)
        if held then held:GetComponent('StaticModel').castShadows=false end
        w.endlessSpinner=EW.shape(w.toolNode,'Cylinder',Vector3(0,.05,.45),Vector3(.32,.05,.32),w.highlight)
        w.toolNode.position=Vector3(.38,-.44,.75);w.toolNode.rotation=Quaternion(5,155,0)
    else
        local held=w:asset('M05_fork',w.toolNode,Vector3.ZERO,.62)
        if held then
            held:GetComponent('StaticModel').castShadows=false
            held.rotation=Quaternion(0,0,180);held.position=Vector3(0,.82,0)
        end
        local axle=w.toolNode:CreateChild('TillerAxle');axle.position=Vector3(0,-.02,0);axle.rotation=Quaternion(0,0,90)
        w.endlessSpinner=EW.shape(axle,'Cylinder',Vector3.ZERO,Vector3(.42,.18,.42),w.orange)
        w.toolNode.position=Vector3(.38,-.44,.75);w.toolNode.rotation=Quaternion(55,-30,-8)
    end
end
function M.update(w,dt)
    w.firing=math.max(0,(w.firing or 0)-dt)
    if w.endlessSpinner and w.firing>0 then
        local s=w.endlessSpinner;s.rotation=s.rotation*Quaternion(0,dt*900,0)
    end
    if w.endlessTornadoT then w.endlessTornadoT=math.max(0,w.endlessTornadoT-dt) end
    local list=w.endlessTornadoes;if not list then return end
    local def=C.weapons.cyclone;local d=w.d
    for i=#list,1,-1 do
        local t=list[i];t.t=t.t-dt;t.x=t.x+t.vx*dt;t.z=t.z+t.vz*dt;t.tick=t.tick-dt
        t.node.position=Vector3(t.x,0,t.z);t.spin.rotation=t.spin.rotation*Quaternion(0,dt*600,0)
        if t.tick<=0 then
            t.tick=def.tornadoTick
            local power=def.tornadoPower*d:multiplier('pull_power')
            pullList(w,w:nearby(t.x,t.z,def.tornadoRadius),power,24)
            for _,b in ipairs(EW.bosses()) do if b:within(t.x,t.z,def.tornadoRadius) then EW.hit(w,b,power,power,'tornado') end end
        end
        if t.t<=0 then t.node:Remove();table.remove(list,i) end
    end
end
return M
