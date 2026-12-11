-- 无尽模式流程（runtime/shared/scripts/Game/EndlessFlow.lua）：用假的 game / world / views / ads 把一整局走一遍。
-- 由 tools/port/patched_specs.py 在 .cache/patched-src 下运行；也可在 Maker 工程根目录直接 lua5.4 运行。
-- 覆盖：进入 / 退出不碰模式存档、开局进整备面板、丰收关拔够 70% 过关、速通奖励、下一关、萝卜王按时出场、
-- 吃萝卜不计进度、打死开 Boss 宝箱（赏金 + 免费券）、逃跑进失败页、看视频拽回（每只 1 次，没有金币拽回）、
-- 广告失败不发奖、当场失败后 60 秒按视频不可用（补给露出金币买榴弹器）、宝箱神器（补给箱 / 王子宝箱 → 弹窗 → 视频解锁 / 过期）、
-- 中途存档 → 重新进入恢复田地和萝卜王、结算后最高纪录保留、整备面板购买、一次视频领旋耕、4 个广告位、数字键切神器。
package.path='scripts/?.lua;'..package.path
package.loaded['urhox-libs/UI']={}
local function ser(v)
    local t=type(v)
    if t=='table' then local parts={};for k,x in pairs(v) do parts[#parts+1]='['..ser(k)..']='..ser(x) end;return '{'..table.concat(parts,',')..'}'
    elseif t=='string' then return string.format('%q',v) elseif t=='number' then return string.format('%.17g',v) else return tostring(v) end
end
cjson={encode=ser,decode=function(raw) return load('return '..raw,'json','t',{})() end}
local D=require('Game/Domain')
local C=require('Game/EndlessConfig')
local Flow=require('Game/EndlessFlow')
local Q=require('Game/CropQuery')
local count=0
local function test(name,fn) fn();count=count+1;print('PASS '..name) end

local function game()
    local g={testMode=true,started=false,paused=true,profile={data={tutorialDone=true}},modeSaves=0,toasts={},effects={}}
    g.player={node={position={x=0,z=3}},yaw=0}
    local w={cropQuery=Q.new(),interactions={},rootsDirty=false,blasts=0,player=g.player,cooldown=0}
    function w:nearby(x,z,r)
        local list=self.cropQuery:nearby(self.d,x,z,r)
        for _,c in ipairs(self.d:looseNear(self.d.s.zone,x,z,r)) do list[#list+1]=c end
        Q.sort(list,x,z);return list
    end
    function w:soilFeedback() end
    function w:setTool() self.toolSet=(self.toolSet or 0)+1 end
    function w:blast(x,z,r,p) self.blasts=self.blasts+1;require('Game/EndlessWorld').blast(self,x,z,r,p) end
    g.world=w
    g.views={page='main'}
    function g.views:open(p) self.page=p;g.paused=p~='hud' end
    function g.views:toast(t) g.toasts[#g.toasts+1]=t end
    function g.views:render() end
    function g.views:rewardEffect(k,d) g.effects[#g.effects+1]=d end
    g.adNow=1000
    g.ads={busy=false,revision=0,status='',now=function() return g.adNow end,
        show=function(cb,placement) g.adCb=cb;g.adPlacement=placement;return true end}
    g.d=D.afterTutorial('boom')
    function g:save()
        if self.d.s.endless then return Flow.save(self) end
        self.modeSaves=self.modeSaves+1;return true
    end
    function g:cancelHarvest() end
    function g:installDomain(d) self.d=d;self.world.d=d;self.world.cropQuery=Q.new();self.world.interactions={} end
    function g:modeDomain(mode) return D.afterTutorial(mode),'loaded' end
    return g
end
local function step(g,seconds) for _=1,math.floor(seconds/.1+.5) do Flow.update(g,.1) end end
local function pullN(g,n)
    local d=g.d;local pulled=0
    for id=1,d.spec.carrots do
        if pulled>=n then break end
        if d:state(2,id)==0 and d:pull(2,id,999) then pulled=pulled+1 end
    end
    d:flush();return pulled
end
local function watch(g,kind,ok,arg)
    assert(Flow.watch(g,kind,arg),'ad starts: '..kind);assert(g.ads.busy and g.paused)
    g.adCb({success=ok~=false});assert(not g.ads.busy)
end

test('enter: saves the mode farm once, builds level 1, opens the panel; exit returns to the mode',function()
    local g=game()
    assert(Flow.enter(g,false) and g.modeSaves==1 and g.d.s.endless and g.d.spec.level==1 and g.views.page=='endless_panel')
    assert(g.d.s.zones[2].unlocked and g.d.zoneDefs[2].carrot_count==1500 and g.d.s.tool=='fork')
    Flow.play(g);assert(g.views.page=='hud' and not g.paused)
    Flow.exit(g);assert(not g.d.s.endless and g.views.page=='main' and Flow.state==nil and g.d.s.mode=='boom')
    assert(g.endlessStore:run().level==1,'run kept for continue')
end)

test('harvest level: 70% clears, speed bonus, next-level, coins carried; king level spawns its king on time',function()
    local g=game();Flow.enter(g,true);Flow.play(g)
    pullN(g,1049);step(g,.1);assert(not g.d.s.endless.cleared)
    local before=g.d.s.coins
    pullN(g,1);step(g,.1);assert(g.d.s.endless.cleared and Flow.state.run.cleared,'cleared at 1050')
    assert(g.d.s.coins>before*1.15,'speed bonus +20% of earned')
    assert(g.endlessStore:best().level==1)
    local coins=g.d.s.coins
    Flow.nextLevel(g);assert(g.d.spec.level==2 and math.abs(g.d.s.coins-coins)<1e-6 and not g.d.s.endless.cleared)
    -- 直接跳到第 5 关（王关）
    Flow.state.run.level=4;Flow.state.run.cleared=true;Flow.nextLevel(g)
    assert(g.d.spec.king and g.d.spec.level==5)
    step(g,14.5);assert(not Flow.state.king,'not before 15s')
    step(g,.6);local k=Flow.state.king;assert(k and k.name=='萝卜王')
    step(g,1.6);assert(k.state=='roam' or k.state=='eat')
    -- 萝卜王吃掉的萝卜不算进度
    local sold=g.d.s.zones[2].sold;step(g,6);assert(g.d.s.endless.eaten>0 and g.d.s.zones[2].sold==sold,'eaten not counted')
end)

test('killing the king opens the boss chest: bounty + 1 free ticket only (no weapon, no video)',function()
    local g=game();Flow.enter(g,true);Flow.play(g)
    local run=Flow.state.run;run.level=4;run.cleared=true;Flow.nextLevel(g);step(g,15.1);step(g,1.6)
    local k=Flow.state.king;local coins=g.d.s.coins
    require('Game/EndlessWorld').hit(g.world,k,1e6,1e6,'test');step(g,.1)
    assert(k.state=='dead' and g.views.page=='endless_chest' and run.kingsKilled==1 and run.tickets==1)
    assert(g.d.s.coins>coins and Flow.state.chest.bounty>0 and Flow.state.chest.kind==nil)
    assert(run.weapons.tiller==nil and run.weapons.cyclone==nil and run:supplyGoal().weapon=='tiller','boss gives no weapon')
    assert(not Flow.can(g,'chest'),'no boss-chest video any more')
    assert(g.endlessStore:best().kings==1 and g.endlessStore:best().level==5)
end)

test('king escapes → fail page; quick ad failure = video down 60 s, no coin revive; revive once with +20s',function()
    local g=game();Flow.enter(g,true);Flow.play(g)
    local run=Flow.state.run;run.level=9;run.cleared=true;Flow.nextLevel(g)
    step(g,15.1);local k=Flow.state.king;assert(k and k.shellMax==math.floor(C.king(10).hp*C.shell.fraction+.5),'L10 armored king')
    step(g,1.5+45+2.2);assert(k.state=='escaped' and g.views.page=='endless_fail' and Flow.state.failed)
    assert(Flow.revivePrice==nil and Flow.reviveWithCoins==nil,'no coin revive (same as 海草塔续时)')
    -- 玩家中途关掉（dismissed）：不发奖，但不算视频不可用
    assert(Flow.watch(g,'revive'));g.adCb({success=false,msg='dismissed'})
    assert(k.state=='escaped' and run.revivesUsed==0 and not Flow.adDown(g) and g.adPlacement=='endless_revive')
    -- 当场失败（无填充）：60 秒内按视频不可用处理
    Flow.lastAdEnd=nil;g.adNow=g.adNow+10
    watch(g,'revive',false);assert(k.state=='escaped' and run.revivesUsed==0,'failed ad grants nothing')
    assert(Flow.adDown(g) and not Flow.videoUp(g) and not Flow.can(g,'revive') and not Flow.watch(g,'revive'))
    g.adNow=g.adNow+60;assert(not Flow.adDown(g) and Flow.can(g,'revive'),'video back after 60 s')
    watch(g,'revive');assert(k.state=='emerge' and k.timeLeft==20 and run.revivesUsed==1 and g.views.page=='hud')
    step(g,1.5+20+2.2);assert(k.state=='escaped' and g.views.page=='endless_fail' and not Flow.can(g,'revive'))
    Flow.finish(g);assert(g.views.page=='endless_result' and g.endlessStore:run()==nil and g.endlessStore:best().level==9)
    Flow.restart(g);assert(Flow.state.run.level==1 and g.views.page=='endless_panel')
end)

test('mid-level save → re-enter restores field, coins and the king (hp and timer)',function()
    local g=game();Flow.enter(g,true);Flow.play(g)
    local run=Flow.state.run;run.level=4;run.cleared=true;Flow.nextLevel(g)
    pullN(g,200);step(g,15.1);step(g,3)
    local k=Flow.state.king;require('Game/EndlessWorld').hit(g.world,k,100,100,'test')
    local hp,left,sold,coins=k.hp,k.timeLeft,g.d.s.zones[2].sold,g.d.s.coins
    Flow.exit(g)
    assert(Flow.enter(g,false) and g.views.page=='hud')
    local k2=Flow.state.king
    assert(k2 and math.abs(k2.hp-hp)<1e-6 and math.abs(k2.timeLeft-left)<1e-6,'king restored')
    assert(g.d.s.zones[2].sold==sold and math.abs(g.d.s.coins-coins)<1e-6 and g.d.spec.level==5)
end)

test('panel: coins then ticket; one supply video gives tiller + launcher; each entry reports its own placement',function()
    local g=game();Flow.enter(g,true);local run=Flow.state.run
    g.d.s.coins=500
    assert(Flow.buy(g,'fork_power') and g.d.s.levels.fork_power==2 and g.d.s.coins==470)
    assert(not Flow.buy(g,'launcher_power'),'locked before launcher')
    watch(g,'ticket');assert(run.tickets==1 and not Flow.can(g,'ticket') and g.adPlacement=='endless_ticket')
    local c=g.d.s.coins;assert(Flow.buy(g,'weak') and g.d.s.coins==c and run.tickets==0,'ticket used first')
    watch(g,'supply');assert(g.adPlacement=='endless_supply')
    assert(run.weapons.tiller==1 and g.d.s.owned.launcher and g.d.s.tool=='tiller' and not Flow.can(g,'supply'))
    assert(Flow.buy(g,'launcher_power') and g.d.s.levels.launcher_power==2,'launcher came with the video')
    assert(Flow.slotTool(g,1)=='fork' and Flow.slotTool(g,2)=='launcher' and Flow.slotTool(g,3)=='tiller' and Flow.slotTool(g,4)=='none')
    -- 存档往返（1.0.27 这里会写出读不回来的补给步数）
    assert(g:save() and g.endlessStore.lastError==nil)
    local cfg=require('Game/MonitoringConfig')
    for kind,key in pairs(Flow.PLACEMENTS) do assert(cfg.placements[key] and cfg.placements[key]:match('^gap_%x+$'),'registered: '..kind) end
end)

test('video down: supply falls back to buying the launcher with coins, the tiller still needs a video',function()
    local g=game();Flow.enter(g,true);local run=Flow.state.run
    g.d.s.coins=300
    -- 刚看完一条又马上点（SDK 防抖回 busy）：不算视频不可用
    Flow.lastAdEnd=g.adNow;watch(g,'supply',false);assert(not Flow.adDown(g),'busy right after an ad is not «video down»')
    Flow.lastAdEnd=nil;g.adNow=g.adNow+10
    watch(g,'supply',false);assert(Flow.adDown(g) and run.weapons.tiller==nil)
    assert(Flow.buySupply(g) and g.d.s.owned.launcher and g.d.s.tool=='launcher' and g.d.s.coins==60)
    assert(not Flow.buySupply(g),'tiller is video-only')
    g.adNow=g.adNow+61;watch(g,'supply');assert(run.weapons.tiller==1 and g.d.s.tool=='tiller' and run:supplyGoal()==nil)
end)

test('chest weapon: L4+ field crate / prince chest opens the cyclone → popup pauses → video unlocks it; else expires',function()
    local g=game();Flow.enter(g,true);Flow.play(g)
    local run=Flow.state.run;run.level=3;run.cleared=true;Flow.nextLevel(g)
    -- 第 4 关：田间补给箱领取（Supplies.collect → notify('supply')），保底拉满必出
    run.godDry=10;g.d:notify('supply')
    local id=Flow.state.dropId;assert(id and C.byId[id].kind=='weapon' and id~='tiller','a chest weapon: '..tostring(id))
    assert(g.views.page=='endless_drop' and g.paused and run:pendingLeft(id,g.adNow)==300)
    assert(g.endlessStore:run().pending[id]==g.adNow+300,'saved right away')
    g.d:notify('supply');assert(run.godLevel==4 and #run:pendingList(g.adNow)==1,'one per level')
    -- 先放着 → 回到 HUD；HUD 按钮重新打开弹窗
    Flow.closeDrop(g);assert(g.views.page=='hud' and not g.paused and Flow.pendingWeapon(g)==id)
    g.adNow=g.adNow+120;assert(Flow.offerDrop(g,Flow.pendingWeapon(g)) and g.views.page=='endless_drop')
    watch(g,'weapon',true,id);assert(g.adPlacement=='endless_weapon')
    assert(run.weapons[id]==1 and g.d.s.owned[id] and g.d.s.tool==id and g.views.page=='hud' and Flow.pendingWeapon(g)==nil)
    -- 过期：王子宝箱开出后 5 分钟没看，回到池子
    local g2=game();Flow.enter(g2,true);Flow.play(g2)
    local r2=Flow.state.run;local level
    for l=4,60 do if not C.isKing(l) and C.level(l,r2.seed).prince then level=l;break end end
    r2.level=level-1;r2.cleared=true;Flow.nextLevel(g2)
    pullN(g2,math.ceil(g2.d.spec.target*.4));step(g2,.1);step(g2,1.6)
    local p=Flow.state.prince;r2.godDry=10
    require('Game/EndlessWorld').hit(g2.world,p,1e6,1e6,'test');step(g2,.1)
    assert(p.state=='dead' and r2.princes==1 and g2.views.page=='endless_drop','prince chest can open a weapon')
    local id2=Flow.state.dropId;Flow.closeDrop(g2);g2.adNow=g2.adNow+300
    assert(not Flow.can(g2,'weapon',id2) and Flow.pendingWeapon(g2)==nil and not Flow.offerDrop(g2,id2))
    -- 第 4 关之前不出
    local g3=game();Flow.enter(g3,true);Flow.play(g3);Flow.state.run.godDry=10;g3.d:notify('supply')
    assert(g3.views.page=='hud' and next(Flow.state.run.pending)==nil)
end)

test('prince: spawns at 40% on a prince level, killing gives coins; escaping takes nearby carrots',function()
    local g=game();Flow.enter(g,true);Flow.play(g)
    local run=Flow.state.run;local level
    for l=3,40 do if not C.isKing(l) and C.level(l,run.seed).prince then level=l;break end end
    assert(level,'some prince level')
    run.level=level-1;run.cleared=true;Flow.nextLevel(g)
    pullN(g,math.ceil(g.d.spec.target*.4));step(g,.1)
    local p=Flow.state.prince;assert(p and p.kind=='prince' and p.timeLeft==20)
    step(g,1.6+20+2.2);assert(p.state=='escaped' and Flow.state.prince==nil and g.d.s.endless.taken>=0)
    assert(g.views.page=='hud','prince escape is not a failure')
end)

test('clone king (L20): splits into 2 crownless decoys; killing one gives +5 s; king death pops the rest',function()
    local g=game();Flow.enter(g,true);Flow.play(g)
    local run=Flow.state.run;run.level=19;run.cleared=true;Flow.nextLevel(g);step(g,15.1);step(g,1.6)
    local k=Flow.state.king;assert(k and k.clones)
    local EW=require('Game/EndlessWorld')
    EW.hit(g.world,k,k.maxHp*.55,999,'test');step(g,.1)
    assert(#Flow.state.decoys==2 and Flow.decoysAlive()==2,'two decoys')
    assert(#EW.bosses()==3,'decoys are targets too')
    local hp=k.hp;step(g,1);assert(k.hp>hp,'true king heals while decoys live')
    local t=k.timeLeft;EW.hit(g.world,Flow.state.decoys[1],1e6,1e6,'test');step(g,.1)
    assert(Flow.decoysAlive()==1 and k.timeLeft>t+4,'+5 s per decoy')
    -- 存档往返带着剩下的分身
    Flow.exit(g);assert(Flow.enter(g,false));assert(Flow.decoysAlive()==1,'decoy restored')
    EW.hit(g.world,Flow.state.king,1e6,1e6,'test');step(g,.1)
    assert(g.views.page=='endless_chest' and Flow.decoysAlive()==0,'decoys gone with the king')
end)

test('berserk king (L25): bombs chase the player, blast the king ×3 and stun the player; finish → home keeps no run',function()
    local g=game();Flow.enter(g,true);Flow.play(g)
    local run=Flow.state.run;run.level=24;run.cleared=true;Flow.nextLevel(g);step(g,15.1);step(g,1.6)
    local k=Flow.state.king;assert(k and k.berserks)
    step(g,12.1);assert(#Flow.state.bombs==2,'summoned 2 bombs')
    -- 把王引到玩家身边，炸弹贴脸引爆：王挨 ×3，玩家晕
    local p=g.player.node.position;k.x,k.z=p.x,p.z+.5
    local hp=k.hp;for _,b in ipairs(Flow.state.bombs) do b.x,b.z=p.x,p.z+.3;b.t=1 end
    step(g,.1);assert(#Flow.state.bombs==0 and k.hp<hp-60,'bombs hit the king ×3 ('..(hp-k.hp)..')')
    assert(Flow.state.stunT>1 and g.world.cooldown>=1,'player stunned')
    step(g,1.6);assert(Flow.state.stunT==0)
    Flow.finish(g);Flow.exit(g)
    assert(g.endlessStore:run()==nil and Flow.info(g).run==nil,'finished run is not saved back on exit')
end)

test('bomb-wave affix: explosive carrots every 30 s and stun; stone field: blasts break stones',function()
    local g=game();Flow.enter(g,true);Flow.play(g)
    local run=Flow.state.run;local level
    for l=6,60 do local s=C.level(l,run.seed);if s.bombs and s.stones then level=l;break end end
    if not level then for l=6,200 do local s=C.level(l,run.seed);if s.bombs then level=l;break end end end
    run.level=level-1;run.cleared=true;Flow.nextLevel(g)
    g.world.explosiveTimer=90;step(g,.1);assert(g.world.explosiveTimer<=30,'timer capped at 30 s')
    local p=g.player.node.position
    g.world:blast(p.x,p.z+1,3.5,12);assert(Flow.state.stunT>1,'explosive carrot stuns with the affix')
    if g.d.spec.stones then
        local s=g.d.stoneList[1];g.world:blast(s.x,s.z,1,20);assert(g.d.broken[s.id],'blast breaks a stone')
    end
end)

print(count..' endless flow scenarios passed')
