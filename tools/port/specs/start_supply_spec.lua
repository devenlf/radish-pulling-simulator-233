-- 开局三步补给（runtime/shared/scripts/Game/StartSupply.lua，233 版与 TapTap 版共用）。
-- 由 tools/port/patched_specs.py 在 .cache/patched-src 下运行；UI 库只在页面函数里用，这里用空表顶替。
-- 覆盖：两种模式三步的实际奖励、按顺序、只发一次、失败不发、已有的工具跳过、教程 / 测试 / 不支持时不弹、
-- 重开农场再给一次、发奖立即写档、返还升级不会收回补给等级、存档校验仍通过。
package.path='scripts/?.lua;'..package.path
package.loaded['urhox-libs/UI']={}
local D=require('Game/Domain')
local Ads=require('Game/RewardAds')
local Profile=require('Game/Profile')
local S=require('Game/StartSupply')
-- 233 版：去掉 Lua 侧广告超时、失败提示区分“未看完 / 暂不可用”；TapTap 版保留原版 180 秒超时和统一提示
local is233=Ads.failText~=nil
local count=0
local function test(name,fn) fn();count=count+1;print('PASS '..name) end
local function copy(v)
    if type(v)~='table' then return v end
    local o={};for k,x in pairs(v) do o[k]=copy(x) end;return o
end
local function fixture(mode,disk)
    local x={now=2000000000,requests=0,saves=0,disk=disk or {},placements={}}
    x.p=Profile.new({load=function() return copy(x.disk.profile) end,
        save=function(_,data) x.disk.profile=copy(data);x.saves=x.saves+1;return true end})
    x.p.data.tutorialDone=true
    x.d=x.disk.domain and D.new(copy(x.disk.domain)) or D.afterTutorial(mode or 'boom')
    x.g={d=x.d,paused=false,save=function() x.disk.domain=copy(x.d.s);x.saves=x.saves+1;return true end,cancelHarvest=function() end,
        world={setTool=function() x.toolSet=(x.toolSet or 0)+1 end}}
    x.show=function(cb,placement) x.requests=x.requests+1;x.cb=cb;x.placements[#x.placements+1]=placement;return true end
    x.a=Ads.new(x.g,x.p,x.show,function() return x.now end)
    x.g.ads=x.a
    return x
end
local function claim(x)
    assert(S.watch(x.g),'watch starts');assert(x.a.busy and x.g.paused,'busy and paused while playing')
    x.cb{success=true};assert(not x.a.busy and not x.g.paused)
end

test('boom: fork, vacuum, launcher in order, each equipped, then no more popup',function()
    local x=fixture('boom')
    assert(S.pending(x.g) and S.entryPage(x.g)=='start_supply')
    assert(select(1,S.next(x.d)).id=='fork' and not x.d.s.owned.fork)
    claim(x);assert(x.d.s.owned.fork and x.d.s.tool=='fork' and x.d.s.startSupplyStep==1)
    assert(x.disk.domain.owned.fork and x.disk.domain.startSupplyStep==1,'reward persisted immediately')
    claim(x);assert(x.d.s.owned.vacuum and x.d.s.tool=='vacuum')
    claim(x);assert(x.d.s.owned.launcher and x.d.s.tool=='launcher' and x.d.s.startSupplyStep==3)
    assert(not S.pending(x.g) and S.entryPage(x.g)=='hud' and S.watch(x.g)==false and x.requests==3)
    assert(x.placements[1]=='boom_boost' and x.p.data.ads.boom.today==3,'existing boom placement and daily count')
    assert(x.p.data.ads.boom.count==0,'does not advance the permanent boom tiers')
    assert(D.validate(x.d),'save still validates')
end)
test('classic: backpack +1, hands power and pull count +1, then fork',function()
    local x=fixture('classic');local s=x.d.s
    local inv,pow,pull=s.levels.inventory,s.levels.hand_power,s.levels.hand_pull_count
    claim(x);assert(s.levels.inventory==inv+1 and s.freeLevels.inventory==inv+1)
    claim(x);assert(s.levels.hand_power==pow+1 and s.levels.hand_pull_count==pull+1 and s.levels.hand_rate==1)
    claim(x);assert(s.owned.fork and s.tool=='fork' and not S.pending(x.g))
    assert(x.placements[1]=='classic_coins')
    assert(D.validate(x.d))
    -- 谷仓返还升级只退花金币买的等级，补给给的是免费等级，不会被收回
    local ok=x.d:refund(true);assert(ok and s.levels.inventory==inv+1 and s.levels.hand_power==pow+1)
end)
test('not finished or unavailable: nothing granted, step kept, message shown',function()
    local x=fixture('boom')
    assert(S.watch(x.g));x.cb{success=false,msg='dismissed'}
    assert(not x.d.s.owned.fork and S.claimed(x.d)==0 and x.a.status:find(is233 and '未看完' or '广告未完成',1,true))
    x.a.show=function() return false end
    assert(S.watch(x.g) and not x.a.busy and not x.d.s.owned.fork and x.a.status:find('暂不可用',1,true))
end)
test('a completion pays once; late completions follow the platform timeout rule',function()
    local x=fixture('boom')
    assert(S.watch(x.g));x.now=x.now+600;x.a:update()
    if is233 then
        assert(x.a.busy,'no Lua-side timeout on 233')
        x.cb{success=true};x.cb{success=true}
        assert(x.d.s.owned.fork and not x.d.s.owned.vacuum and S.claimed(x.d)==1)
    else
        assert(not x.a.busy,'TapTap keeps the original 180 s timeout')
        x.cb{success=true};assert(not x.d.s.owned.fork and S.claimed(x.d)==0,'late completion after timeout pays nothing')
        assert(S.watch(x.g));x.cb{success=true};x.cb{success=true}
        assert(x.d.s.owned.fork and not x.d.s.owned.vacuum and S.claimed(x.d)==1,'pays once')
    end
end)
test('already owned tools are skipped and shown as owned',function()
    local x=fixture('boom');x.d.s.owned.fork=true;x.d.s.owned.vacuum=true
    local step,i=S.next(x.d);assert(step.id=='launcher' and i==3)
    assert(S.state(x.d,1,S.list(x.d)[1])=='owned' and S.state(x.d,3,step)=='next')
    claim(x);assert(not S.pending(x.g))
end)
test('no popup during the tutorial, in acceptance runs, or without ad support',function()
    local t=fixture('classic');t.d=D.newTutorial();t.g.d=t.d
    assert(not S.pending(t.g) and S.entryPage(t.g)=='hud')
    local x=fixture('boom');x.g.testMode=true;assert(not S.pending(x.g))
    S.testEnabled=true;assert(S.pending(x.g));S.testEnabled=false
    x.g.testMode=nil;x.a.supported=function() return false end
    assert(not S.pending(x.g) and S.watch(x.g)==false)
end)
test('a restarted farm offers the supply again; a reload keeps progress',function()
    local x=fixture('boom');claim(x)
    local y=fixture('boom',x.disk);assert(S.claimed(y.d)==1 and select(1,S.next(y.d)).id=='vacuum')
    local z=fixture('boom');assert(S.claimed(z.d)==0 and S.pending(z.g))
end)
test('boom daily limit is respected',function()
    local x=fixture('boom');local q=x.p.data.ads.boom
    q.day=os.date('!%Y%m%d',x.now+8*3600);q.today=30
    assert(S.quotaReached(x.g) and S.watch(x.g)==false and x.requests==0)
end)
print(count..' start supply scenarios passed')
