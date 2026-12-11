-- 无尽模式「萝卜王来了」纯逻辑（runtime/shared/scripts/Game/Endless*.lua，233 版与 TapTap 版共用）。
-- 由 tools/port/patched_specs.py 在 .cache/patched-src 下运行；也可在 Maker 工程根目录直接 lua5.4 运行。
-- 覆盖：关卡数值曲线、王关 / 王子、整备面板价格与免费券、工具补给（一次视频直达旋耕）、宝箱神器（保底 / 5 分钟 / 存档）、拽回限制、
-- 萝卜王的计时 / 吃萝卜回血 / 僵直加伤 / 铁甲 / 钻地无敌 / 钻地逃跑仍可打 / 拽回、
-- 无尽田拔出即入账、萝卜王吃掉不计进度、关卡存档往返、整局存档往返与篡改拒绝、备份恢复。
package.path='scripts/?.lua;'..package.path
local C=require('Game/EndlessConfig')
local Run=require('Game/EndlessRun')
local K=require('Game/EndlessKing')
local E=require('Game/EndlessDomain')
local Save=require('Game/EndlessSave')
local count=0
local function test(name,fn) fn();count=count+1;print('PASS '..name) end
local function near(a,b,eps) return math.abs(a-b)<=(eps or 1e-6) end

-- 极简 JSON 替身（只给存档测试用）：序列化成 Lua 表构造式
local function ser(v)
    local t=type(v)
    if t=='table' then
        local parts={}
        for k,x in pairs(v) do parts[#parts+1]='['..ser(k)..']='..ser(x) end
        return '{'..table.concat(parts,',')..'}'
    elseif t=='string' then return string.format('%q',v)
    elseif t=='number' then return string.format('%.17g',v)
    else return tostring(v) end
end
local json={encode=function(v) return ser(v) end,decode=function(raw)
    local f=load('return '..raw,'json','t',{});if not f then error('bad json') end;return f()
end}
local function memIO()
    local disk={}
    return {read=function(p) return disk[p] end,write=function(p,raw) disk[p]=raw;return true end,disk=disk}
end

test('level curve: more carrots each level, capped at 12000; king every 5; prince from L3',function()
    assert(C.carrots(1)==1500 and C.carrots(5)==2360 and C.carrots(10)==4160 and C.carrots(20)==12000 and C.carrots(40)==12000)
    for l=1,19 do assert(C.carrots(l+1)>C.carrots(l),'grows '..l) end
    assert(C.target(1)==1050 and near(C.soil(10),4.62))
    assert(C.isKing(5) and C.isKing(10) and not C.isKing(4))
    local s5=C.level(5,123);assert(s5.king and s5.king.name=='萝卜王' and s5.king.hp==2000 and s5.king.time==40 and not s5.prince)
    local s10=C.level(10,123);assert(s10.king.name=='铁甲萝卜王' and s10.king.traits[1]=='shell')
    assert(C.level(15,1).king.traits[1]=='burrow')
    local k6=C.king(30);assert(k6.name=='混合萝卜王' and k6.hp==42500)
    assert(not C.level(1,9).prince and not C.level(2,9).prince,'no prince before L3')
    local princes=0
    for seed=1,400 do if C.level(3,seed).prince then princes=princes+1 end end
    assert(princes>80 and princes<160,'~30% princes at L3: '..princes)
    assert(C.level(7,42).seed==C.level(7,42).seed and C.level(7,42).seed~=C.level(7,43).seed,'deterministic per seed')
    assert(C.prince(3).hp==200 and C.prince(8).hp==950 and C.prince(12).hp==1100 and C.prince(16).hp==2300)
end)

test('panel prices: each item ×1.5 per level, weapons 150/225/340/505/760; tickets first',function()
    local r=Run.new(7)
    local e=r:entry('fork_power');assert(e.price==30 and e.lv==0 and e.max==4)
    local ok,coins=r:buy('fork_power',100);assert(ok and coins==70 and r.levels.fork_power==2)
    assert(r:entry('fork_power').price==45)
    assert(r:entry('launcher_power').locked,'launcher rows locked until supply')
    local bad,left,why=r:buy('launcher_power',999);assert(not bad and left==999 and why:find('榴弹器'))
    assert(r:entry('tiller').locked and not r:entry('tiller').owned)
    r:grantWeapon('tiller')
    local prices={}
    for _=1,5 do local x=r:entry('tiller');prices[#prices+1]=x.price;assert(r:buy('tiller',1e6)) end
    assert(table.concat(prices,',')=='150,225,340,505,760','got '..table.concat(prices,','))
    assert(r:entry('tiller').full and r.weapons.tiller==6)
    r.tickets=1;local ok2,c2,info=r:buy('power',0);assert(ok2 and c2==0 and info.ticket and r.tickets==0 and r:attr('power')==1)
    local no=r:buy('power',10);assert(not no,'not enough coins')
end)

test('supply (= 海草塔火种补给): one video from any step gives the tiller (+launcher); coins only buy the launcher',function()
    -- 第 1 步就看视频：旋耕 + 榴弹器一起给，补给领完
    local r=Run.new(3)
    assert(r:nextSupply().tool=='launcher' and r:supplyGoal().weapon=='tiller')
    local def=r:grantSupply();assert(def.weapon=='tiller' and r.weapons.tiller==1 and r.owned.launcher)
    assert(r:supplyGoal()==nil and r:nextSupply()==nil and r.supplyTier==#C.supply+1 and r:grantSupply()==nil)
    -- 先花金币买榴弹器（视频不可用时的兜底），之后再看视频拿旋耕
    local r2=Run.new(4)
    local ok,coins=r2:buySupply(239);assert(not ok and coins==239)
    ok,coins=r2:buySupply(300);assert(ok and coins==60 and r2.owned.launcher and r2.supplyTier==2 and r2:supplyGoal().weapon=='tiller')
    local no,_,why=r2:buySupply(1e6);assert(not no and why:find('视频'))
    assert(r2:grantSupply().weapon=='tiller' and r2.supplyTier==#C.supply+1)
    -- 存档往返后补给步数仍合法（1.0.27 视频领旋耕后会写成 4，读不回来）
    assert(Run.fromSnapshot(r2:snapshot()).supplyTier==#C.supply+1)
    local legacy=r2:snapshot();legacy.supplyTier=#C.supply+2
    local fixed=Run.fromSnapshot(legacy);assert(fixed and fixed.supplyTier==#C.supply+1 and fixed.weapons.tiller==1,'1.0.27 save with tier 4 loads')
    local bad=r2:snapshot();bad.supplyTier=#C.supply+3;assert(Run.fromSnapshot(bad)==nil)
    -- 1.0.27 的 Boss 宝箱先送了旋耕：读档时补给视为领完
    local old=Run.new(5):snapshot();old.weapons={tiller=2};old.supplyTier=1
    local o=Run.fromSnapshot(old);assert(o.supplyTier==#C.supply+1 and o.owned.launcher)
    local d={s={levels={},owned={hands=true,fork=true},tool='launcher'}}
    r:applyTo(d);assert(d.s.owned.launcher and d.s.owned.tiller and not d.s.owned.cyclone and d.s.tool=='launcher')
end)

test('chest weapons (= 海草塔宝箱神装): from L4, pity grows, one per level, 5-minute offer, video unlocks',function()
    local r=Run.new(8);local t=1000
    assert(r:entry('cyclone').locked:find('第 4 关'),'cyclone row explains where it comes from')
    assert(r:rollDrop(3,0,0,t)==nil and r.godDry==0,'no drop before L4, no pity either')
    assert(r:rollDrop(4,.5,0,t)==nil and r.godDry==1,'12% miss → pity 1')
    assert(near(C.dropChance(1),.27) and near(C.dropChance(10),1))
    assert(r:rollDrop(4,.2,0,t)=='cyclone' and r.godDry==0 and r.godLevel==4,'27% hit')
    assert(r:pendingLeft('cyclone',t)==300 and r:entry('cyclone').pending and r:entry('cyclone').locked:find('看视频'))
    assert(r:rollDrop(4,0,0,t)==nil,'already pending / one per level')
    assert(r:pendingLeft('cyclone',t+299)==1 and #r:pendingList(t+299)==1)
    -- 过期回到掉落池，之后的关卡还能再开出
    assert(#r:pendingList(t+300)==0 and r:unlockPending('cyclone',t+300)==false and r.pending.cyclone==nil)
    assert(r:rollDrop(5,0,0,t+400)=='cyclone')
    -- 存档往返：剩余时间保留；伪造的远期最多 5 分钟；过期的丢掉
    local snap=r:snapshot();local back=Run.fromSnapshot(snap,t+460)
    assert(back.pending.cyclone==t+700 and back.godLevel==5 and back.godDry==0)
    snap.pending.cyclone=t+99999;assert(Run.fromSnapshot(snap,t+460).pending.cyclone==t+760,'forged deadline capped')
    assert(Run.fromSnapshot(snap,t+1e6).pending.cyclone==nil,'expired offer dropped on load')
    local tampered=r:snapshot();tampered.pending={tiller=t+10};assert(Run.fromSnapshot(tampered,t)==nil,'tiller is never a chest weapon')
    -- 看完视频：永久解锁 Lv1，不再进掉落池
    assert(r:unlockPending('cyclone',t+410) and r.weapons.cyclone==1 and r.pending.cyclone==nil)
    local pool=r:dropPool();assert(#pool==4 and pool[1]=='railgun' and not r:entry('cyclone').locked,'cyclone leaves the pool')
    assert(r:rollDrop(9,0,.99,t+500)=='laser' and r:rollDrop(9,0,0,t+500)==nil,'one per level')
    -- 1.0.27 的存档没有这些字段
    local legacy=Run.new(2):snapshot();legacy.pending=nil;legacy.godDry=nil;legacy.godLevel=nil
    local l=Run.fromSnapshot(legacy);assert(l and l.godDry==0 and l.godLevel==0 and next(l.pending)==nil)
end)

test('无限突破: locked before L16; overload +8% pull power per level (no cap); gravity caps at 5; prices ×1.5',function()
    local r=Run.new(5);assert(r:entry('overload').locked:find('16'))
    r.level=16;local e=r:entry('overload');assert(not e.locked and e.price==400 and r:entry('extend').price==400)
    for _=1,12 do assert(r:buy('overload',1e12)) end
    assert(r:attr('overload')==12 and not r:entry('overload').full and r:entry('overload').price==C.itemPrice(C.byId.overload,12))
    local d=E.create(C.level(16,r.seed),r);assert(near(d:multiplier('pull_power'),1+.08*12),'overload multiplies pull power')
    for _=1,5 do assert(r:buy('gravity',1e12)) end;assert(r:entry('gravity').full and not r:buy('gravity',1e12))
    local back=Run.fromSnapshot(r:snapshot());assert(back:attr('overload')==12 and back:attr('gravity')==5,'saved')
end)

test('free ticket once per level by video; revive once per king, five per run',function()
    local r=Run.new(1)
    assert(r:claimTicket() and not r:claimTicket() and r.tickets==1)
    r:advance();assert(r:claimTicket() and r.tickets==2)
    for i=1,5 do r.level=i*5;assert(r:canRevive());assert(r:revive());assert(not r:canRevive(),'once per king') end
    r.level=30;assert(not r:canRevive() and r:revivesLeft()==0)
end)

local function env(food)
    food=food or {}
    return {player={x=0,z=0},random=function() return .5 end,
        findFood=function(x,z,r)
            for _,f in ipairs(food) do if not f.eaten and (f.x-x)^2+(f.z-z)^2<=r*r then return f end end
        end,
        eat=function(f) if f.eaten then return false end;f.eaten=true;return true end,
        nearestFood=function(x,z,r)
            local best,bd
            for _,f in ipairs(food) do
                local d2=(f.x-x)^2+(f.z-z)^2
                if not f.eaten and d2<=r*r and (not bd or d2<bd) then best,bd=f,d2 end
            end
            if best then return best.x,best.z end
        end}
end
local function run(k,e,seconds,step)
    step=step or .05
    for _=1,math.floor(seconds/step+.5) do k:update(step,e) end
end

test('king: emerges, counts down, digs for 2s (still hittable at half damage), then escapes',function()
    local k=K.new(C.king(5),{x=0,z=10,bounds={x0=-8,x1=8,z0=5,z1=20}})
    assert(k.state=='emerge' and k:damage(50)==0,'no damage while just emerging')
    run(k,env(),1.5);assert(k.state=='roam' and near(k.timeLeft,40))
    run(k,env(),30.2);assert(k.timeLeft<10);local ev=k:pop();local warned=false
    for _,e in ipairs(ev) do if e.kind=='warn' then warned=true end end;assert(warned,'10s warning')
    run(k,env(),9.9);assert(k.state=='dig')
    assert(near(k:damage(100),50),'half damage while digging')
    run(k,env(),2);assert(k.state=='escaped' and not k:alive())
    assert(k:revive(20,2,12) and k.state=='emerge' and k.timeLeft==20 and k.hp==C.king(5).hp-50,'revive keeps remaining hp')
end)

test('king: eats a nearby carrot every 2s for +1% hp, staggers and takes ×1.5 damage meanwhile',function()
    local food={{x=0,z=10.5},{x=.5,z=10},{x=0,z=18}}
    local k=K.new(C.king(5),{x=0,z=10});local e=env(food);run(k,e,1.5)
    k.hp=300
    run(k,e,2.05);assert(k.state=='eat' and food[1].eaten and near(k.hp,300+k.maxHp*.01),'ate one, healed 1%')
    assert(near(k:damage(10),15),'stagger bonus')
    run(k,e,.7);assert(k.state=='roam')
    run(k,e,2);assert(food[2].eaten and not food[3].eaten,'waits beside food, eats within 2 m only')
    assert(math.abs(k.z-10)<1.5,'did not wander off while waiting')
end)

test('king: shell absorbs weak hits at 20%, strong hits break it, then hp drops; flees after a burst',function()
    local k=K.new(C.king(10),{x=0,z=10});run(k,env(),1.5)
    local hp0=C.king(10).hp;local sh=math.floor(hp0*C.shell.fraction+.5)
    assert(k.shellMax==sh and k.shell==sh)
    k:damage(5);assert(near(k.shell,sh-1) and k.hp==hp0,'weak hit 20% to shell')
    for _=1,math.ceil(sh/100) do k:damage(100) end;assert(near(k.shell,0) and k.hp<hp0,'shell broken by strong hits')
    local before=k.hp;k.fleeT=0;k.recent=0;local big=hp0*.05;k:damage(big);assert(near(before-k.hp,big) and k.fleeT>0,'flees after taking 4% quickly')
    local ev=k:pop();local shell=false;for _,e in ipairs(ev) do if e.kind=='shell' then shell=true end end;assert(shell)
end)

test('king: burrower is invulnerable underground, resurfaces within the field and feasts',function()
    local food={};for i=1,12 do food[i]={x=-6+i*.1,z=6} end
    local k=K.new(C.king(15),{x=0,z=10,bounds={x0=-6,x1=6,z0=5,z1=15}});run(k,env(food),1.5)
    run(k,env(food),10.2);assert(k.state=='burrow' and k:damage(999)==0,'invulnerable while burrowing')
    assert(k.toX>=-6 and k.toX<=6 and k.toZ>=5 and k.toZ<=15)
    run(k,env(food),1.5);assert(k.state=='roam' and math.abs(k.x-k.toX)<1 and math.abs(k.z-k.toZ)<1)
end)

local function kinds(k) local out={};for _,e in ipairs(k:pop()) do out[e.kind]=e end;return out end

test('kings 4–5 and mixed: clone at L20, berserk at L25, L30+ picks 2 (L50+ 3) of 4 traits + regrow, deterministic',function()
    assert(C.king(20).traits[1]=='clone' and #C.king(20).traits==1)
    assert(C.king(25).traits[1]=='berserk' and #C.king(25).traits==1)
    for l=30,45,5 do
        local t=C.king(l).traits;assert(#t==3 and t[3]=='regrow' and t[1]~=t[2],'L'..l..' two traits + regrow')
        assert(table.concat(t,',')==table.concat(C.king(l).traits,','),'same level, same mix')
    end
    assert(#C.king(50).traits==4 and C.king(50).traits[4]=='regrow')
    local seen={};for l=30,200,5 do for _,t in ipairs(C.king(l).traits) do seen[t]=true end end
    assert(seen.shell and seen.burrow and seen.clone and seen.berserk,'every trait shows up in mixes')
    assert(C.traitNames.clone and C.traitHints.berserk)
end)

test('clone king: splits once at 50% (decoys 8% hp, no crown, never escape); decoys alive → true king heals 1%/s',function()
    local k=K.new(C.king(20),{x=0,z=10});run(k,env(),1.5)
    k:damage(k.maxHp*.49);assert(not k.split)
    k:damage(k.maxHp*.02);local ev=kinds(k);assert(k.split and ev.split,'split at 50%')
    k:damage(100);assert(not kinds(k).split,'splits only once')
    local d=K.new(C.decoy(C.king(20)),{x=2,z=10});assert(d.kind=='decoy' and d.maxHp==math.floor(C.king(20).hp*C.clone.hp+.5) and d.spec.decoy)
    run(d,env(),100);assert(d:alive() and d.state~='dig','decoys never count down or escape')
    local hp=k.hp;k.decoysAlive=2;run(k,env(),1);assert(near(k.hp-hp,k.maxHp*.01,1),'+1%/s while decoys live')
    k.decoysAlive=0;hp=k.hp;run(k,env(),1);assert(near(k.hp,hp),'no heal without decoys')
end)

test('berserk king: summons 2 bombs every 12s; below 30% rages once (speed ×1.6, healing ×2)',function()
    local k=K.new(C.king(25),{x=0,z=10});run(k,env(),1.5)
    run(k,env(),11.9);assert(not kinds(k).summon)
    run(k,env(),.2);local ev=kinds(k);assert(ev.summon and ev.summon.count==2,'summon at 12s')
    assert(not k:enraged());k:damage(k.maxHp*.71);assert(k:enraged() and kinds(k).rage,'rage under 30%')
    k:damage(10);assert(not kinds(k).rage,'rage event once')
    local food={{x=0,z=10.4}};local e=env(food);k.x,k.z=0,10;local hp=k.hp;k.eatT=0;k.fleeT=0;k:update(.05,e);assert(near(k.hp-hp,k.maxHp*.02),'eat heals 2% while raging')
    local x0=k.x;k.state='roam';k.fleeT=0;k.heading=math.pi/2;k.tx=nil;k.seekT=9;k:update(1,env());assert(near(k.x-x0,.9*1.6,.05),'×1.6 speed')
end)

test('mixed king regrows: emits regrow every second while roaming',function()
    local k=K.new(C.king(30),{x=0,z=10});run(k,env(),1.5)
    run(k,env(),1.05);assert(kinds(k).regrow,'regrow tick')
end)

test('affixes: none before L6, one from L6, two from L15, never on king levels; effects applied to the level spec',function()
    for seed=1,40 do
        assert(#C.level(5,seed).affixes==0 and #C.level(3,seed).affixes==0)
        assert(#C.level(6,seed).affixes==1 and #C.level(14,seed).affixes==1)
        assert(#C.level(16,seed).affixes==2 and #C.level(20,seed).affixes==0)
        local a=C.level(16,seed).affixes;assert(a[1]~=a[2])
    end
    local found={}
    for seed=1,300 do
        local s=C.level(7,seed);local id=s.affixes[1];found[id]=true
        if id=='hard' then assert(near(s.soil,C.soil(7)*1.5)) end
        if id=='long' then assert(s.longWeight==60) end
        if id=='prince' then assert(type(s.prince)=='table' and s.prince.kind=='prince','prince guaranteed (a real prince spec)') end
        if id=='stones' then assert(s.target<C.target(7),'stones excluded from the target') end
    end
    for _,a in ipairs(C.affixes) do assert(found[a.id],'affix appears: '..a.id) end
    assert(C.affixNames({affixes={'hard','gold'}})=='板结硬土 · 金萝卜田')
end)

test('affix field: stones block cells and break by blasts (≥8 power) for coins; gold ×10; long ×2',function()
    local r=Run.new(11);local spec=C.level(7,r.seed)
    spec.stones=true;spec.gold=true;spec.long=true;spec.affixes={'stones','gold','long'}
    local d=E.create(spec,r)
    assert(#d.stoneList>100 and #d.goldList>30,'about 10% stones and 5% gold')
    local s=d.stoneList[5];assert(d:state(2,s.id)==3 and not d:pull(2,s.id,999),'stone cannot be pulled')
    assert(d:breakStones(s.x,s.z,.3,3)==0,'weak blast does nothing')
    local coins=d.s.coins;assert(d:breakStones(s.x,s.z,.3,12)>=1 and d.broken[s.id] and d.s.coins>coins)
    local st=d:stage();assert(not st.states[tostring(s.id)],'stones not written into the stage')
    local d2=E.create(spec,r);assert(d2:restore(st) and d2.broken[s.id],'broken stones survive reload')
    local g=d.goldList[3];coins=d.s.coins;assert(d:pull(2,g.id,999));d:flush()
    assert(near(d.s.coins-coins,d:unitPrice()*10),'gold ×10')
    local longId;for id=1,spec.carrots do if not d.stoneSet[id] and not d.goldSet[id] and select(2,d:carrotTrait(2,id))==3 then longId=id;break end end
    coins=d.s.coins;assert(d:pull(2,longId,999));d:flush();assert(near(d.s.coins-coins,d:unitPrice()*2),'long ×2')
    assert(d:remaining()==spec.carrots-#d.stoneList-2)
end)

test('regrow: brings back eaten / sold cells around a point, never stones or loose carrots',function()
    local r=Run.new(3);local spec=C.level(30,r.seed);local d=E.create(spec,r)
    local x,z=d:position(2,560) -- 第 4 行中间（每行 125 格）
    for id=540,580 do d:consume(2,id,'eaten') end
    local n=d:regrow(x,z,1.6,3);assert(n==3,'regrew '..n)
    local back=0;for id=540,580 do if d:state(2,id)==0 then back=back+1 end end;assert(back==3)
    assert(d:regrow(x,z,1.6,100)>3)
end)

test('king: damage multiplier, explosive ×3, death event, ray hit on the body only',function()
    local k=K.new(C.king(5),{x=0,z=10,damageMul=1.5});run(k,env(),1.5)
    assert(near(k:damage(10),15) and near(k:damage(10,nil,'explosive'),45))
    assert(k:rayHit(0,1.6,5,0,0,1,6,0),'looking straight at it from 5 m')
    assert(not k:rayHit(0,1.6,5,1,0,0,6,0),'looking sideways misses')
    assert(not k:rayHit(0,1.6,0,0,0,1,6,0),'too far')
    k:damage(10000);assert(k.state=='dead' and k:damage(5)==0)
end)

test('endless field: pulled carrots are credited at the endless price, eaten ones never count',function()
    local r=Run.new(11);r.coins=5
    local spec=C.level(1,r.seed)
    local d=E.create(spec,r,{sensitivity=3,hints='off'})
    assert(d.s.zone==2 and d.zoneDefs[2].carrot_count==1500 and d.s.settings.sensitivity==3 and d.s.coins==5)
    assert(d.s.tool=='fork' and d.s.owned.fork and d.s.endless.level==1)
    local x,z=d:position(2,1);assert(math.abs(x)<10 and z>=4.5,'0.38 m grid starting at z=5')
    local id=1;while d:resistance(2,id)>3 do id=id+1 end
    assert(d:pull(2,id,3) and d:state(2,id)==1)
    assert(d:flush()==1 and d:state(2,id)==3 and d.s.zones[2].sold==1)
    assert(near(d.s.coins,5+.2),'0.2 coins per carrot at L1')
    assert(d:consume(2,id+1,'eaten') and d.s.zones[2].sold==1 and d.s.endless.eaten==1)
    assert(not d:pull(2,id+1,99),'eaten carrot is gone')
    -- 抗力：关卡越高越硬
    local hard=E.create(C.level(20,r.seed),r);assert(hard:resistance(2,1)>=d:resistance(2,1))
    -- 长萝卜比例随关卡变化（第 20 关 45%）
    local long=0;for i=1,2000 do if select(2,hard:carrotTrait(2,i))==3 then long=long+1 end end
    assert(long>800 and long<1000,'long carrots ~45%: '..long)
end)

test('endless field: stage snapshot restores pulled carrots, damage, coins and progress',function()
    local r=Run.new(5);local spec=C.level(3,r.seed)
    local d=E.create(spec,r)
    for id=1,40 do d:pull(2,id,99) end;d:flush()
    d:pull(2,50,1)
    local stage=d:stage()
    local d2=E.create(spec,r);assert(d2:restore(stage))
    assert(d2.s.zones[2].sold==40 and d2:state(2,10)==3 and d2:state(2,45)==0 and near(d2.s.coins,d.s.coins))
    assert((d2.s.zones[2].damage['50'] or 0)==1)
    assert(not E.create(C.level(4,r.seed),r):restore(stage),'other level refuses')
end)

test('save: run round-trip, best kept after clear, tampering rejected, backup recovers',function()
    local io=memIO();local s=Save.new(io,json)
    local rec,status=s:load();assert(status=='new' and rec.run==nil and rec.best.level==0)
    local r=Run.new(99);r.level=7;r.coins=321.5;r.levels.fork_power=3;r.attrs.weak=2;r.weapons.tiller=2;r.owned.launcher=true
    r.stage={level=7,coins=1}
    assert(s:save(r))
    local s2=Save.new(io,json);local rec2=s2:load()
    assert(rec2.run.level==7 and rec2.run.coins==321.5 and rec2.run.levels.fork_power==3 and rec2.run:attr('weak')==2)
    assert(rec2.run.weapons.tiller==2 and rec2.run.owned.launcher and rec2.run.stage.level==7)
    assert(s2:recordBest(6,1) and not s2:recordBest(3,0));assert(s2:clear())
    local s3=Save.new(io,json);local rec3=s3:load();assert(rec3.run==nil and rec3.best.level==6 and rec3.best.kings==1)
    -- 篡改：神器等级超上限 → 主档拒收，读备份（上一代：结算前那份）
    r.weapons.tiller=99;io.disk[Save.primary]=json.encode({version=1,best={level=1,kings=0},run=r:snapshot()})
    local s4=Save.new(io,json);local rec4,status4=s4:load();assert(status4=='recovered' and rec4.run and rec4.run.level==7)
    assert(Run.fromSnapshot({version=1,seed=1,level=0})==nil,'level 0 rejected')
end)

print(count..' endless scenarios passed')
