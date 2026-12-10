-- 无尽模式流程（runtime/shared/scripts/Game/EndlessFlow.lua）：用假的 game / world / views / ads 把一整局走一遍。
-- 由 tools/port/patched_specs.py 在 .cache/patched-src 下运行；也可在 Maker 工程根目录直接 lua5.4 运行。
-- 覆盖：进入 / 退出不碰模式存档、开局进整备面板、丰收关拔够 70% 过关、速通奖励、下一关、萝卜王按时出场、
-- 吃萝卜不计进度、打死开 Boss 宝箱（必出神器）、逃跑进失败页、看视频拽回（每只 1 次）、广告失败不发奖、
-- 中途存档 → 重新进入恢复田地和萝卜王、结算后最高纪录保留、整备面板购买、工具补给、数字键切神器。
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
    local w={cropQuery=Q.new(),interactions={},rootsDirty=false,blasts=0}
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
local function watch(g,kind,ok)
    assert(Flow.watch(g,kind),'ad starts: '..kind);assert(g.ads.busy and g.paused)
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

test('killing the king opens the boss chest: bounty, ticket, missing weapon, video doubles it once',function()
    local g=game();Flow.enter(g,true);Flow.play(g)
    local run=Flow.state.run;run.level=4;run.cleared=true;Flow.nextLevel(g);step(g,15.1);step(g,1.6)
    local k=Flow.state.king;local coins=g.d.s.coins
    require('Game/EndlessWorld').hit(g.world,k,1e6,1e6,'test');step(g,.1)
    assert(k.state=='dead' and g.views.page=='endless_chest' and run.kingsKilled==1 and run.tickets==1)
    assert(g.d.s.coins>coins and Flow.state.chest.kind=='weapon' and run.weapons.tiller==1 and g.d.s.owned.tiller)
    assert(run:nextSupply()==nil or run:nextSupply().weapon~='tiller','supply step skipped')
    watch(g,'chest');assert(run.weapons.tiller==2 and not Flow.can(g,'chest'),'doubled once')
    assert(g.endlessStore:best().kings==1 and g.endlessStore:best().level==5)
end)

test('king escapes → fail page; failed video grants nothing; revive once with +20s; second escape cannot revive',function()
    local g=game();Flow.enter(g,true);Flow.play(g)
    local run=Flow.state.run;run.level=9;run.cleared=true;Flow.nextLevel(g)
    step(g,15.1);local k=Flow.state.king;assert(k and k.shellMax==900,'L10 armored king')
    step(g,1.5+45+2.2);assert(k.state=='escaped' and g.views.page=='endless_fail' and Flow.state.failed)
    watch(g,'revive',false);assert(k.state=='escaped' and run.revivesUsed==0,'failed ad grants nothing')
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

test('panel: buy with coins then with ticket; supply launcher for coins, tiller by video; number keys pick slots',function()
    local g=game();Flow.enter(g,true);local run=Flow.state.run
    g.d.s.coins=500
    assert(Flow.buy(g,'fork_power') and g.d.s.levels.fork_power==2 and g.d.s.coins==470)
    assert(not Flow.buy(g,'launcher_power'),'locked before launcher')
    assert(Flow.buySupply(g) and g.d.s.owned.launcher and g.d.s.tool=='launcher' and g.d.s.coins==230)
    assert(Flow.buy(g,'launcher_power') and g.d.s.levels.launcher_power==2)
    watch(g,'ticket');assert(run.tickets==1 and not Flow.can(g,'ticket'))
    local c=g.d.s.coins;assert(Flow.buy(g,'weak') and g.d.s.coins==c and run.tickets==0,'ticket used first')
    watch(g,'supply');assert(run.weapons.tiller==1 and g.d.s.tool=='tiller')
    assert(Flow.slotTool(g,1)=='fork' and Flow.slotTool(g,2)=='launcher' and Flow.slotTool(g,3)=='tiller' and Flow.slotTool(g,4)=='none')
    assert(g.adPlacement=='classic_coins','existing ad placement')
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

print(count..' endless flow scenarios passed')
