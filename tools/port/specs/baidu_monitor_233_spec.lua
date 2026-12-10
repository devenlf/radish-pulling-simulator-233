-- 233 版百度统计（打补丁后的 Game/Monitoring.lua + runtime/shim/baidu_monitor.lua + shim/analytics.lua）。
-- 由 tools/port/patched_specs.py 在 .cache/patched-src 下运行；shim 从工程的 runtime/ 加载。
-- 覆盖：上报端换成百度统计、不再加载 GameAlgo；里程碑 / 模式进入 / 田地开始与结束 / 看广告请求与结果 / 存档异常
-- 的事件名、标签与整数值；testMode 不上报；宿主不可用时不报错。
package.path='scripts/?.lua;../../runtime/?.lua;'..package.path
local D=require('Game/Domain')
local M=require('Game/Monitoring')
local count=0
local function test(name,fn) fn();count=count+1;print('PASS '..name) end

local sent={}
local function hostStub()
    return {
        trackEvent=function(c,a,l,v) sent[#sent+1]=table.concat({c,a,l or '',v and tostring(v) or ''},'|') end,
        trackMilestone=function(k,p) sent[#sent+1]='milestone|'..p..'|'..k end,
        iapSource=function(s) sent[#sent+1]='iap_source|'..s end,
    }
end
__host=hostStub()
local function take() local out=sent;sent={};return out end
local function has(list,want) for _,x in ipairs(list) do if x==want then return true end end;return false end
local function show(list) return table.concat(list,'\n  ') end

test('config stays enabled without GameAlgo address/key; client is the Baidu reporter',function()
    local cfg=require('Game/MonitoringConfig')
    assert(cfg.enabled==true and cfg.baseUrl=='' and cfg.gameKey=='','MonitoringConfig: enabled, GameAlgo url/key cleared')
    assert(package.loaded['sdk.GameAlgo']==nil)
    local m=M.new({})
    assert(m.client==require('shim.baidu_monitor'),'Monitoring must use shim.baidu_monitor')
    assert(package.loaded['sdk.GameAlgo']==nil,'GameAlgo must never load')
    local t=M.new({testMode=true})
    assert(t.client==nil,'testMode (acceptance) does not report')
end)

test('tutorial: mode enter, first-time milestones, field start and win with integer seconds',function()
    take()
    local m=M.new({})
    local d=D.newTutorial();m:attach(d,'new')
    m:playing(d,2.4);m:playing(d,3.3)
    for id=1,10 do
        assert(d:pull(1,id,999));assert(d:pickup(1,id))
        if id%5==0 then assert(d:sell(false)==5) end
    end
    assert(d:upgrade('hand_hold'));assert(d:unlock(2))
    m:tutorialDone(d);m:tutorialDone(d)
    local got=take()
    for _,want in ipairs({'field|start|tutorial_f1|','mode|enter|tutorial|','milestone|开始新手教程|new_user',
        'milestone|首次拔出萝卜|new_user','milestone|首次拾取萝卜|new_user','milestone|首次出售萝卜|new_user',
        'milestone|首次购买升级|new_user','milestone|解锁按住拔取|new_user','milestone|完成教程并开启田门|new_user',
        'field|win|tutorial_f1|6'}) do
        assert(has(got,want),'missing '..want..'\n  '..show(got))
    end
    local wins=0;for _,x in ipairs(got) do if x:find('^field|win|') then wins=wins+1 end end
    assert(wins==1,'tutorial win reported once')
end)

test('classic: per-session mode enter, field start, quit on new game; legacy fields not invented',function()
    take()
    local m=M.new({})
    local c=D.afterTutorial('classic');m:attach(c,'new');m:playing(c,1.6);m:playing(c,1)
    m:abandon(c);m:abandon(c)
    local got=take()
    for _,want in ipairs({'field|start|classic_f2|','mode|enter|classic|','milestone|进入经典模式|global','milestone|进入经典模式|classic',
        'field|quit|classic_f2|3'}) do
        assert(has(got,want),'missing '..want..'\n  '..show(got))
    end
    local enters=0;for _,x in ipairs(got) do if x=='mode|enter|classic|' then enters=enters+1 end end
    assert(enters==1,'mode enter once per session')
    local old=D.afterTutorial('boom');m:attach(old,'loaded');m:playing(old,1)
    got=take()
    assert(not has(got,'field|start|boom_f2|'),'legacy (already unlocked) field must not fabricate a start\n  '..show(got))
    assert(has(got,'mode|enter|boom|'))
end)

test('rewarded ads: request, not started, and every outcome by reward slot',function()
    take()
    local m=M.new({})
    local cb
    local function shown(f) cb=f;return true end
    local function results(r) m:showReward(shown,function() end,'boom_supply');cb(r) end
    results({success=true,msg='embed success',extra=''})
    results({success=true,msg='embed success',extra='ad_free'})
    results({success=false,msg='dismissed'})
    results({success=false,msg='unavailable'})
    results({success=false,msg='busy'})
    results({success=false,msg='something odd'})
    local started=m:showReward(function() return false end,function() end,'classic_coins')
    assert(started==false,'showReward keeps the original return value')
    local got=take()
    local want={'ad_flow|request|boom_supply|','ad_flow|completed|boom_supply|','ad_flow|request|boom_supply|','ad_flow|free|boom_supply|',
        'ad_flow|request|boom_supply|','ad_flow|dismissed|boom_supply|','ad_flow|request|boom_supply|','ad_flow|unavailable|boom_supply|',
        'ad_flow|request|boom_supply|','ad_flow|busy|boom_supply|','ad_flow|request|boom_supply|','ad_flow|failed|boom_supply|',
        'ad_flow|request|classic_coins|','ad_flow|not_started|classic_coins|'}
    assert(#got==#want,'ad events\n  '..show(got))
    for i=1,#want do assert(got[i]==want[i],i..': '..tostring(got[i])..' ~= '..want[i]) end
    local d=D.afterTutorial('classic')
    m:rewardGranted(d,false,{name='背包扩容'})
    got=take()
    assert(has(got,'milestone|经典模式首次领取广告助力|global') and has(got,'milestone|首次领取广告助力|classic')
        and has(got,'milestone|背包扩容|boom_rewards'),show(got))
end)

test('save diagnostics map to fixed names; ad-track-id diagnostic is never raised',function()
    take()
    local m=M.new({})
    m:diagnostic('存档写入失败');m:diagnostic('存档写入失败');m:diagnostic('存档备份恢复');m:diagnostic('存档损坏重建')
    m:diagnostic('业务监控异常');m:diagnostic('其他')
    local got=take()
    assert(show(got)=='diagnostic|save_failed||\n  diagnostic|save_recovered||\n  diagnostic|save_rebuilt||\n  diagnostic|monitor_error||',show(got))
end)

test('no host (headless) or a throwing host never breaks the game',function()
    __host=nil
    local m=M.new({});local d=D.afterTutorial('boom');m:attach(d,'new');m:playing(d,1);m:abandon(d)
    __host=setmetatable({},{__index=function() return function() error('host down') end end})
    m=M.new({});d=D.afterTutorial('boom');m:attach(d,'new');m:playing(d,1);m:abandon(d)
    require('shim.analytics').IapSource('settings')
    __host=hostStub();take()
    require('shim.analytics').IapSource('rewards')
    assert(show(take())=='iap_source|rewards')
end)

print(count..' baidu monitor 233 scenarios passed')
