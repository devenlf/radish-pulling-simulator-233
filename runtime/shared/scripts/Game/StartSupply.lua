-- Start supply: three sequential rewarded-video steps offered when a mode farm is
-- entered after the shared tutorial (classic and boom). Each completed video grants
-- exactly the shown step; progress belongs to the farm save, so a restart offers it
-- again. Steps that the farm already satisfies (tool owned, level maxed) count as done.
-- Shared by the TapTap Maker build and the 233 / Hupu port (same file in both).
local UI=require('urhox-libs/UI')
local F=require('Game/FarmUI')
local RewardUI=require('Game/RewardUI')
local HUD=require('Game/MobileHUD')
local S={}
S.steps={
    boom={
        {id='fork',kind='tool',tool='fork',name='草叉',icon='fork'},
        {id='vacuum',kind='tool',tool='vacuum',name='吸收器',icon='vacuum'},
        {id='launcher',kind='tool',tool='launcher',name='榴弹器',icon='launcher'},
    },
    classic={
        {id='bag',kind='levels',levels={'inventory'},name='背包扩容',icon='bag'},
        {id='hands',kind='levels',levels={'hand_power','hand_pull_count'},name='徒手强化',icon='hands'},
        {id='fork',kind='tool',tool='fork',name='草叉',icon='fork'},
    },
}
S.titles={boom='爆爽补给',classic='开局补给'}
-- Existing registered placements; the start supply adds no new ad slot.
S.placements={boom='boom_boost',classic='classic_coins'}
-- Acceptance runs keep their original flow unless a test opts in.
S.testEnabled=false

local function branches() return require('Game/Domain').branches end
local function modeOf(d) return d.s.mode=='boom' and 'boom' or 'classic' end
local function day(now) return os.date('!%Y%m%d',now+8*3600) end

function S.list(d) return S.steps[modeOf(d)] end
function S.claimed(d)
    local n=tonumber(d.s.startSupplyStep) or 0
    return math.max(0,math.min(#S.list(d),math.floor(n)))
end
-- True when the step would grant nothing on this farm.
function S.satisfied(d,step)
    if step.kind=='tool' then return d.s.owned[step.tool]==true end
    local b=branches()
    for _,id in ipairs(step.levels) do
        if b[id] and b[id].values[(d.s.levels[id] or 1)+1] then return false end
    end
    return true
end
function S.next(d)
    for i,step in ipairs(S.list(d)) do
        if i>S.claimed(d) and not S.satisfied(d,step) then return step,i end
    end
    return nil
end
function S.state(d,i,step)
    if i<=S.claimed(d) then return 'done' end
    if S.satisfied(d,step) then return 'owned' end
    local _,n=S.next(d)
    return n==i and 'next' or 'locked'
end
-- One short line under each tile: what this step actually changes right now.
function S.detail(d,step)
    if step.kind=='tool' then return '直接装备' end
    local b=branches()
    if step.id=='bag' then
        local values=b.inventory.values;local lv=d.s.levels.inventory or 1
        return values[lv+1] and (values[lv]..' → '..values[lv+1]..' 格') or '已满级'
    end
    local parts={}
    for _,id in ipairs(step.levels) do
        local values=b[id].values;local lv=d.s.levels[id] or 1
        if values[lv+1] then parts[#parts+1]=(id=='hand_power' and '拔力 ' or '同拔 ')..values[lv]..'→'..values[lv+1] end
    end
    return #parts>0 and table.concat(parts,' · ') or '已满级'
end
function S.supported(g)
    local a=g.ads
    return a~=nil and (a.supported==nil or a:supported())
end
function S.quotaReached(g)
    local d=g.d;local mode=modeOf(d)
    local limit=require('Game/RewardAds').limits[mode]
    local q=g.ads.profile.data.ads[mode]
    return limit~=nil and q.day==day(g.ads.now()) and (q.today or 0)>=limit
end
function S.pending(g)
    local d=g.d
    if not d or d.s.sharedTutorial or (g.testMode and not S.testEnabled) then return false end
    if not S.supported(g) then return false end
    return S.next(d)~=nil
end
-- Page to show when play starts or resumes on a mode farm.
function S.entryPage(g) return S.pending(g) and 'start_supply' or 'hud' end

function S.grant(d,step)
    local s=d.s
    if step.kind=='tool' then
        s.owned[step.tool]=true;s.tool=step.tool
    else
        local b=branches()
        for _,id in ipairs(step.levels) do
            local lv=s.levels[id] or 1
            if b[id] and b[id].values[lv+1] then
                s.levels[id]=lv+1;s.freeLevels[id]=math.max(s.freeLevels[id] or 1,lv+1)
                if id=='inventory' then s.rewardInventoryLevel=lv+1 end
            end
        end
    end
    s.dirty=true
end
function S.watch(g)
    local a=g.ads;local d=g.d;local step,index=S.next(d)
    if not step or a.busy or not S.supported(g) or S.quotaReached(g) then return false end
    local mode=modeOf(d);local quota=a.profile.data.ads[mode]
    local job={deadline=a.now()+(a.luaDeadline or 180),done=false,wasPaused=g.paused,domain=d};a.job=job;a.busy=true
    if g.cancelHarvest then g:cancelHarvest() end
    g.paused=true;a.status='正在请求广告…';a.revision=a.revision+1
    local callbackFired=false
    local function finish(result)
        if job.done or a.job~=job then return end
        job.done=true;a.job=nil;a.busy=false
        local same=g.d==d
        if same then g.paused=job.wasPaused end
        local current=same and S.next(d)
        if type(result)=='table' and result.success==true and a.now()<job.deadline and current==step then
            S.grant(d,step)
            d.s.startSupplyStep=math.max(S.claimed(d),index)
            local now=a.now();local stamp=day(now)
            if quota.day~=stamp then quota.day=stamp;quota.today=0 end
            quota.today=(quota.today or 0)+1;quota.lastAt=now
            d.s.rewardQuota={day=quota.day,today=quota.today,lastAt=quota.lastAt}
            a.status=step.name..'已到手'
            local saved=g:save();local profileSaved=a.profile:save()
            if saved==false or not profileSaved then a.status=a.status..'（存档待重试）' end
            if g.world then g.world:setTool() end
            if g.monitor then pcall(g.monitor.rewardGranted,g.monitor,d,false,nil) end
            a:celebrate('gear',{title=step.kind=='tool' and '装备到手！' or '补给到手！',name=step.name,detail=index..' / '..#S.list(d)..' · '..S.titles[mode]})
            if g.views then
                if S.next(d) then g.views:render() else g.views:open('hud') end
            end
        else
            local fail=require('Game/RewardAds').failText
            a.status=fail and fail(result,'奖励未发放，可稍后再领') or '广告未完成或暂不可用，可稍后再领'
            if same and g.views then g.views:toast(a.status);g.views:render() end
        end
        a.revision=a.revision+1
    end
    job.finish=finish
    local ok,accepted=pcall(a.show,function(result) callbackFired=true;finish(result) end,S.placements[mode])
    if (not ok or accepted==false) and not callbackFired then finish({success=false}) end
    return true
end

local function claimText(g,step)
    if g.ads.busy then return '广告加载中…' end
    if S.quotaReached(g) then return '今日已领完，明天再来' end
    return '观看激励视频 · 领取'..step.name
end
function S.page(v)
    local g=v.g;local d=g.d;local u=F.unit();local area=HUD.viewport(true)
    local mode=modeOf(d);local list=S.list(d);local step=S.next(d)
    local width=math.min(560,area.w-32)
    local tiles={};local done=0
    for i,item in ipairs(list) do
        local state=S.state(d,i,item)
        if state=='done' or state=='owned' then done=done+1 end
        local chip=state=='done' and '✓ 已领取' or state=='owned' and '✓ 已拥有' or state=='next' and '可领取' or '待解锁'
        local chipColor=(state=='done' or state=='owned') and F.green or state=='next' and {214,104,0,255} or F.muted
        tiles[#tiles+1]=F.card({F.icon(item.icon,40),
            F.label(item.name,17,{textAlign='center'}),
            F.label(S.detail(d,item),11,{fontColor=F.muted,textAlign='center',maxLines=1}),
            F.label(chip,12,{fontColor=chipColor,textAlign='center'})},
            {id='start_supply_step_'..i,flexGrow=1,flexBasis=0,minWidth=0,alignItems='center',gap=4*u,padding=8*u,
                opacity=state=='locked' and .72 or 1,
                borderWidth=(state=='next' and 2.5 or 1)*u,borderColor=state=='next' and F.orange or F.line})
    end
    local header=F.row({F.icon('chest',28),F.label(S.titles[mode],22,{flexGrow=1,flexBasis=0}),
        F.label(done..' / '..#list,14,{id='start_supply_progress',fontColor=F.muted}),
        F.button('×',function() v:open('hud') end,{id='start_supply_close',skin='cream',width=42*u,height=42*u,fontSize=26*u,borderRadius=22*u,paddingHorizontal=0})})
    local claim
    if step then
        claim=RewardUI.button(v,claimText(g,step),function() S.watch(g) end,
            {id='start_supply_claim',height=50*u,fontSize=16*u,flexGrow=1,flexBasis=0,priority=30,
                disabled=g.ads.busy or S.quotaReached(g)})
        v.startSupplyClaim=claim;v.startSupplyClaimText=claimText(g,step)
    else v.startSupplyClaim=nil end
    local footer=F.row({claim or UI.Panel{flexGrow=1},
        F.button('开始',function() v:open('hud') end,{id='start_supply_play',skin='cream',width=96*u,height=50*u})},{gap=10*u})
    local panel=F.card({header,F.row(tiles,{gap=8*u,alignItems='stretch'}),footer},
        {id='start_supply_panel',width=width*u,padding=14*u,gap=12*u,borderWidth=2*u,borderColor={255,254,235,255},
            borderRadius=20*u,boxShadow={{x=0,y=10*u,blur=26*u,color={14,27,17,130}}}})
    return UI.Panel{width='100%',height='100%',backgroundColor={12,30,20,150},pointerEvents='auto',children={
        F.safe({UI.Panel{width='100%',height='100%',justifyContent='center',alignItems='center',pointerEvents='box-none',children={panel}}})}}
end
function S.update(v)
    local b=v.startSupplyClaim;if not b or v.page~='start_supply' then return end
    local step=S.next(v.g.d);if not step then return end
    local text=claimText(v.g,step)
    if v.startSupplyClaimText~=text then b:SetText(text);v.startSupplyClaimText=text end
    b:SetDisabled(v.g.ads.busy or S.quotaReached(v.g))
end
-- HUD shortcut: a gold reward button. "补给" opens the start supply while a step
-- remains; otherwise it is the original "福利" entry.
function S.hudButton(v,header)
    local g=v.g;local u=F.unit();local pending=S.pending(g)
    return RewardUI.button(v,pending and '补给' or '福利',function()
        if S.pending(g) then v:open('start_supply') else g:openRewards('hud') end
    end,{id='hud_rewards',width=header.rewards*u,height=44*u,fontSize=13*u,rewardIcon='chest',compactIcon=true,
        ready=function() return S.pending(g) or RewardUI.available(v) end,priority=pending and 25 or 10})
end
return S
