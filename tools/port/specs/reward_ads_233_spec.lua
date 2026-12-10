-- 233 版激励视频规则（打补丁后的 Game/RewardAds.lua）。由 tools/port/patched_specs.py 在 .cache/patched-src 下运行。
-- 覆盖：去掉 Lua 侧超时后迟到的完整观看照常发奖；没看完/暂不可用的提示；完成只发一次；
-- 发奖立即写档；45 秒冷却写在存档里，“刷新”（重建 Profile/RewardAds）后仍然生效。
package.path='scripts/?.lua;'..package.path
local D=require('Game/Domain')
local Ads=require('Game/RewardAds')
local Profile=require('Game/Profile')
local S=require('Game/Supplies')
local count=0
local function test(name,fn) fn();count=count+1;print('PASS '..name) end
local function copy(v)
    if type(v)~='table' then return v end
    local o={};for k,x in pairs(v) do o[k]=copy(x) end;return o
end
local function fixture(mode,disk)
    local x={now=2000000000,requests=0,saves=0,disk=disk or {}}
    x.p=Profile.new({load=function() return copy(x.disk.profile) end,
        save=function(_,data) x.disk.profile=copy(data);x.saves=x.saves+1;return true end})
    x.p.data.tutorialDone=true
    x.d=x.disk.domain and D.new(copy(x.disk.domain)) or D.afterTutorial(mode or 'boom')
    x.g={d=x.d,paused=false,save=function() x.disk.domain=copy(x.d.s);x.saves=x.saves+1;return true end,cancelHarvest=function() end,
        player={node={position={x=0,z=6}}},
        world={setTool=function() end,blast=function() end,supplies={wave=function() end},nearby=function() return {{id=1}} end}}
    x.show=function(cb) x.requests=x.requests+1;x.cb=cb;return true end
    x.a=Ads.new(x.g,x.p,x.show,function() return x.now end)
    return x
end

test('completed arriving 10 minutes later still pays exactly once (no Lua-side timeout)',function()
    local x=fixture('boom');local c0=x.d.s.coins
    assert(x.a:watch() and x.a.busy and x.g.paused)
    x.now=x.now+600;x.a:update()
    assert(x.a.busy,'Lua must keep waiting for the host result')
    x.cb{success=true};x.cb{success=true}
    assert(not x.a.busy and not x.g.paused and x.d.s.coins>c0 and x.p.data.ads.boom.count==1,'late completed pays once')
    assert(x.disk.profile.ads.boom.count==1 and x.disk.domain.coins==x.d.s.coins,'reward persisted immediately')
end)
test('dismissed says not finished, failed/unavailable say unavailable, none pay',function()
    local x=fixture('boom');local c0=x.d.s.coins
    assert(x.a:watch());x.cb{success=false,msg='dismissed'}
    assert(x.a.status:find('激励视频未看完',1,true) and x.d.s.coins==c0 and not x.a.busy)
    for _,msg in ipairs({'failed','unavailable','busy'}) do
        assert(x.a:watch());x.cb{success=false,msg=msg}
        assert(x.a.status:find('激励视频暂不可用',1,true) and x.d.s.coins==c0,msg)
    end
    x.a.show=function() return false end
    assert(x.a:watch() and not x.a.busy and x.a.status:find('暂不可用',1,true) and x.d.s.coins==c0)
    assert(x.p.data.ads.boom.count==0)
end)
test('classic frenzy, free inventory and boom supply also accept a late completion',function()
    local x=fixture('classic')
    assert(x.a:watchFrenzy());x.now=x.now+300;x.a:update();assert(x.a.busy)
    x.cb{success=true};assert(S.classicRemaining(x.d)==60 and not x.a.busy)
    local level=x.d.s.levels.inventory
    assert(x.a:watchInventory());x.now=x.now+300;x.a:update();x.cb{success=true}
    assert(x.d.s.levels.inventory==level+1)
    local y=fixture('boom');y.d.s.supplies.delivery={elapsed=0,serial=1,phase='button',toast=0}
    assert(y.a:watchSupply(1));y.now=y.now+300;y.a:update();assert(y.a.busy)
    y.cb{success=false,msg='dismissed'};assert(y.d.s.supplies.delivery.phase=='button' and y.a.status:find('未看完',1,true))
    y.now=y.now+60;assert(y.a:watchSupply(1));y.cb{success=true};assert(y.d.s.supplies.delivery.phase=='waiting')
end)
test('boom 45-second cooldown survives a reload',function()
    local x=fixture('boom')
    assert(x.a:watch());x.cb{success=true}
    local coins=x.d.s.coins
    -- “刷新”：从写下的存档重建 Profile / Domain / RewardAds，时间只过了 10 秒
    local y=fixture('boom',x.disk);y.now=x.now+10;y.p:reconcile(y.d.s)
    assert(y.d.s.coins==coins and y.p.data.ads.boom.count==1,'reward neither lost nor repeated after reload')
    assert(y.a:cooldownRemaining()>=34 and not y.a:offer().enabled,'cooldown still active after reload')
    assert(y.a:watch()==false and y.requests==0,'cannot start another ad during cooldown')
    y.now=x.now+46;assert(y.a:cooldownRemaining()==0 and y.a:offer().wait==0,'cooldown ends after 45 seconds')
end)
print(count..' reward ad 233 scenarios passed')
