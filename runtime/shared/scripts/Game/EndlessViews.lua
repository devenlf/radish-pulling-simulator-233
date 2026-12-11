-- 无尽模式的页面（Views:frame + Game/Theme 样式；2026-12-11 界面改版）：
--   endless_panel  整备面板：左栏「下一关」卡（关卡类型、词缀、开始按钮、免费券），右栏分页（装备 / 神器 / 属性）
--   endless_drop   宝箱开出神器（5 分钟内看视频永久解锁 / 先放着）
--   endless_fail   萝卜王逃走了（看视频拽回 / 结算）
--   endless_chest  打倒萝卜王（赏金、免费券）
--   endless_result 本局结算
--   pause          无尽局的暂停页（替换原版暂停页）
--   menuRow        主页上的「无尽模式」一行
-- 视频位与烧草（大海捞针）无尽海草塔一致：工具补给、宝箱神器、每关免费券、拽回；没有金币拽回，
-- 金币买榴弹器只在视频不可用时出现。控件 id 保持不变（验收脚本按 id 找）。
local UI=require('urhox-libs/UI')
local F=require('Game/FarmUI')
local C=require('Game/EndlessConfig')
local RewardUI=require('Game/RewardUI')
local M={}
local function flow() return require('Game/EndlessFlow') end
local function money(n) return string.format('%.0f',math.floor(n+.5)) end
local function muted(text,size,opts)
    local o={fontColor=F.muted,width='100%',whiteSpace='normal',fontWeight='normal'}
    for k,x in pairs(opts or {}) do o[k]=x end
    return F.label(text,size or 13,o)
end
local function grow(children,opts) local o={flexGrow=1,flexBasis=0,minWidth=0,gap=3*F.unit(),children=children};for k,x in pairs(opts or {}) do o[k]=x end;return UI.Panel(o) end
local function clock(sec) sec=math.max(0,math.floor(sec));return string.format('%d:%02d',math.floor(sec/60),sec%60) end
M.clock=clock
local function viewport() return require('Game/MobileHUD').viewport(true) end
local function compact() return viewport().w<640 end
local function tiny() return viewport().w<520 end -- 568×320 这类小屏：卡片按钮放到文字下面
-- 奖励卡（工具补给 / 宝箱神器）：正常是一行，小屏把按钮放到下一行
local function rewardCard(head,buttons,id)
    local u=F.unit()
    if tiny() then
        for _,b in ipairs(buttons) do b:SetStyle({width='100%'}) end
        return F.card({head,F.row(buttons,{gap=6*u,width='100%'})},{id=id,gap=6*u,padding=8*u,borderColor={255,196,96,255},borderWidth=1.5*u,backgroundColor={255,248,232,255}})
    end
    head:AddChild(F.row(buttons,{gap=8*u,flexShrink=0}))
    return F.card({head},{id=id,borderColor={255,196,96,255},borderWidth=1.5*u,backgroundColor={255,248,232,255}})
end
local function wrapRow(children,opts)
    local o={flexDirection='row',flexWrap='wrap',gap=6*F.unit(),width='100%',children=children}
    for k,x in pairs(opts or {}) do o[k]=x end
    return UI.Panel(o)
end

-- ---------------------------------------------------------------- 主页入口
-- v.menuFit：主页在矮屏上的收小比例（ProgressView.menu 算好放在 v 上，只缩行高、按钮和间距，文字字号不变）
function M.menuRow(v)
    local g=v.g;local u=F.unit()*(v.menuFit or 1);local Flow=flow()
    if not Flow.available(g) then return UI.Panel{height=0} end
    local info=Flow.info(g)
    local title=info.run and ('继续第 '..info.level..' 关') or '开始挑战'
    local best=info.best>0 and ('最高第 '..info.best..' 关 · 打倒萝卜王 '..info.kings..' 只') or '无限关卡 · 每 5 关萝卜王登场'
    local children={F.badge('carrot',34),grow({F.label('无尽模式 · 萝卜王来了',16,{maxLines=1}),F.label(best,11,{fontColor=F.muted,maxLines=1})}),
        F.button(title,function() Flow.enter(g,false) end,{id='endless_enter',height=42*u,fontSize=15*u,paddingHorizontal=12*u})}
    if info.run then
        children[#children+1]=F.button('新开',function()
            v:confirm('重新开始无尽模式？','当前这一局（第 '..info.level..' 关）会结束，最高纪录保留。',function() Flow.enter(g,true) end,'main')
        end,{id='endless_new',skin='cream',height=42*u,width=60*u,fontSize=13*u,paddingHorizontal=0})
    end
    return F.row(children,{id='endless_menu_row',height=54*u,paddingHorizontal=10*u,backgroundColor={255,241,210,255},borderRadius=16*u,
        borderWidth=1.5*u,borderColor={255,196,96,255}})
end

-- ---------------------------------------------------------------- 整备面板
local TABS={{id='gear',name='装备'},{id='weapon',name='神器'},{id='attr',name='属性'}}
local function itemTab(item) return item.kind=='weapon' and 'weapon' or item.group=='工具' and 'gear' or 'attr' end
-- 「下一关」卡：关卡号、类型、词缀、目标
local function levelCard(v)
    local g=v.g;local u=F.unit();local Flow=flow();local e=Flow.state;local run=e.run
    local nextLevel=run.cleared and run.level+1 or run.level
    local s=C.level(nextLevel,run.seed)
    local chips={}
    if s.king then
        chips[#chips+1]=F.chip(s.king.name,{tone='bad'})
        for _,t in ipairs(s.king.traits) do chips[#chips+1]=F.chip(C.traitNames[t] or t,{tone='neutral'}) end
    else
        chips[#chips+1]=F.chip('丰收关',{tone='good'})
        for _,id in ipairs(s.affixes) do local a=C.affixById[id];chips[#chips+1]=F.chip(a.name,{tone=a.good and 'gold' or 'bad'}) end
    end
    local goal=s.king and (s.king.time..' 秒内打倒，否则它会逃跑') or ('拔出 '..s.target..' 根过关（田里 '..s.carrots..' 根）')
    local lines={F.label(run.cleared and '下一关' or '本关',12,{fontColor=F.muted}),
        F.label('第 '..nextLevel..' 关',compact() and 21 or 26),wrapRow(chips),muted(goal,compact() and 11 or 12)}
    for _,id in ipairs(s.affixes) do lines[#lines+1]=muted('· '..C.affixById[id].desc,11) end
    if s.king then for _,t in ipairs(s.king.traits) do if C.traitHints[t] then lines[#lines+1]=muted('· '..C.traitHints[t],11) end end end
    return F.card(lines,{gap=4*u,padding=12*u})
end
-- 左栏：下一关、开始、免费券
local function leftColumn(v,width)
    local g=v.g;local u=F.unit();local Flow=flow();local e=Flow.state;local run=e.run
    local nextLevel=run.cleared and run.level+1 or run.level
    local fresh=run.level==1 and not run.cleared and (g.d.s.endless.elapsed or 0)<1
    local playText=run.cleared and ('进入第 '..nextLevel..' 关') or fresh and '开始第 1 关' or ('继续第 '..run.level..' 关')
    local small=compact()
    local children={levelCard(v),
        F.button(playText,function() Flow.play(g) end,{id='endless_play',height=(small and 44 or 52)*u,fontSize=(small and 16 or 19)*u,width='100%',paddingHorizontal=4*u})}
    local ticketRow={F.chip('免费券 ×'..run.tickets,{tone=run.tickets>0 and 'gold' or 'neutral',height=30,size=13})}
    if Flow.supported(g) then
        ticketRow[#ticketRow+1]=RewardUI.button(v,run:canClaimTicket() and '领 1 张' or '本关已领',
            function() Flow.watch(g,'ticket') end,{id='endless_ticket_ad',height=40*u,fontSize=14*u,flexGrow=small and 0 or 1,flexBasis=small and 'auto' or 0,
                width=small and '100%' or nil,compactIcon=small,disabled=not Flow.can(g,'ticket'),priority=20,ready=function() return Flow.can(g,'ticket') end})
    end
    children[#children+1]=F.row(ticketRow,{gap=8*u,width='100%',flexDirection=small and 'column' or 'row',alignItems=small and 'flex-start' or 'center'})
    children[#children+1]=muted(run.tickets>0 and '有券时升级先用券，不花金币' or '每关可看 1 次视频领券；打倒萝卜王也送 1 张',11)
    return UI.Panel{width=width*u,height='100%',flexShrink=0,children={v:scroll('endless_left',children,{gap=10*u,showScrollbar=false})}}
end
-- 工具补给（同海草塔火种补给）：看 1 次视频直接拿旋耕收割机；视频不可用时才露出金币买榴弹器
local function supplyCard(v)
    local g=v.g;local u=F.unit();local Flow=flow();local run=Flow.state.run
    local goal=run:supplyGoal();if not goal then return nil end
    local step=run:nextSupply();local up=Flow.videoUp(g)
    local buttons={}
    if Flow.supported(g) then
        buttons[#buttons+1]=RewardUI.button(v,'免费领取',function() Flow.watch(g,'supply') end,
            {id='endless_supply_ad',height=44*u,fontSize=14*u,width=(compact() and 100 or 128)*u,compactIcon=compact(),disabled=not Flow.can(g,'supply'),priority=25,ready=function() return Flow.can(g,'supply') end})
    end
    if not up and step and step.coins then
        buttons[#buttons+1]=F.button(step.name..' · '..step.coins,function() if Flow.buySupply(g) then v:render() end end,
            {id='endless_supply_buy',skin='green',height=44*u,fontSize=14*u,disabled=g.d.s.coins<step.coins})
    end
    local note
    if up then note='看 1 次视频直接拿到'..(run.owned.launcher and '' or '（榴弹器一起给）')
    elseif step and step.coins then note='视频暂不可用：可先花 '..step.coins..' 金币买'..step.name..'过渡'
    else note='视频暂不可用，请稍后再试' end
    local head=F.row({F.badge(goal.icon,tiny() and 32 or 44),grow({F.row({F.label(goal.name,tiny() and 15 or 17,{flexShrink=0}),not tiny() and F.chip('工具补给',{tone='gold'}) or nil}),muted(note,12,{maxLines=2})},{overflow='hidden'})},{gap=10*u,width='100%'})
    return rewardCard(head,buttons,'endless_supply')
end
-- 宝箱开出、还没解锁的神器（倒计时在 M.update 里每秒刷新）
local function pendingCard(v,id)
    local g=v.g;local u=F.unit();local Flow=flow();local run=Flow.state.run;local item=C.byId[id]
    local left=F.label('',12,{fontColor={190,90,14,255},maxLines=1})
    v.endlessPendingLabels[#v.endlessPendingLabels+1]={label=left,id=id}
    left:SetText('宝箱开出 · 剩 '..clock(run:pendingLeft(id,Flow.now(g)))..' 内解锁')
    local buttons={}
    if Flow.supported(g) then
        buttons[#buttons+1]=RewardUI.button(v,'永久解锁',function() Flow.watch(g,'weapon',id) end,
            {id='endless_weapon_ad_'..id,height=44*u,fontSize=14*u,width=(compact() and 100 or 128)*u,compactIcon=compact(),priority=26,disabled=not Flow.can(g,'weapon',id),
                ready=function() return Flow.can(g,'weapon',id) end})
    end
    local head=F.row({F.badge(item.icon,tiny() and 32 or 44),grow({F.row({F.label(item.name,tiny() and 15 or 17,{flexShrink=0}),not tiny() and F.chip('宝箱神器',{tone='gold'}) or nil}),left,muted(item.desc,11,{maxLines=tiny() and 1 or 2})},{overflow='hidden'})},{gap=10*u,width='100%'})
    return rewardCard(head,buttons,'endless_pending_'..id)
end
-- 一项升级
local function itemRow(v,e)
    local g=v.g;local u=F.unit();local Flow=flow();local run=Flow.state.run;local item=e.item
    local ticket=run.tickets>0
    local owned=item.kind~='weapon' or e.owned
    local lvText=item.kind=='weapon' and (e.owned and ('Lv'..e.lv..(tiny() and '' or (' / '..e.max))) or '未获得') or (e.max>=999 and ('Lv'..e.lv) or (e.lv..'/'..e.max))
    local lvChip=F.chip(lvText,{tone=item.kind=='weapon' and e.owned and 'good' or 'neutral'})
    local label=e.locked and '未解锁' or e.full and '已满级' or ticket and '用券升级' or ('升级 '..e.price)
    local disabled=e.locked~=nil or e.full or (not ticket and g.d.s.coins<e.price)
    local desc=e.locked or e.value
    local icon=item.icon or (item.id:match('^launcher') and 'launcher' or item.id:match('^fork') and 'fork' or 'jump')
    local small=compact()
    return F.card({F.row({F.badge(icon,small and 30 or 38,{opacity=owned and 1 or .55}),
        grow({F.row({F.label(item.name,small and 14 or 16,{maxLines=1,flexShrink=1}),lvChip},{gap=6*u}),
            F.label(desc,small and 11 or 12,{fontColor=e.locked and F.muted or F.green,width='100%',whiteSpace='normal',maxLines=tiny() and 1 or 2,fontWeight='normal'})}),
        F.button(label,function() if Flow.buy(g,item.id) then v:render() end end,
            {id='endless_buy_'..item.id,width=(small and 86 or 112)*u,height=(small and 38 or 42)*u,fontSize=(small and 12 or 14)*u,paddingHorizontal=4*u,flexShrink=0,
                skin=ticket and not e.locked and not e.full and 'green' or 'orange',disabled=disabled})},
        {gap=(small and 7 or 10)*u})},{id='endless_row_'..item.id,padding=(small and 8 or 10)*u,opacity=e.locked and .8 or 1})
end
local function rightColumn(v)
    local g=v.g;local u=F.unit();local Flow=flow();local e=Flow.state;local run=e.run
    v.endlessPendingLabels={}
    local pending=run:pendingList(Flow.now(g));local supply=supplyCard(v)
    if not v.endlessTab then v.endlessTab=(#pending>0 or supply) and 'gear' or 'weapon' end
    local tabs={}
    for _,t in ipairs(TABS) do
        local badge=''
        if t.id=='gear' and (#pending>0 or supply) then badge=' ·'..(#pending+(supply and 1 or 0)) end
        tabs[#tabs+1]=F.button(t.name..badge,function() v.endlessTab=t.id;v:render() end,
            {id='endless_tab_'..t.id,skin=v.endlessTab==t.id and 'orange' or 'cream',height=(compact() and 34 or 38)*u,fontSize=(compact() and 13 or 14)*u,flexGrow=1,flexBasis=0,paddingHorizontal=0})
    end
    local list={}
    if v.endlessTab=='gear' then
        for _,id in ipairs(pending) do list[#list+1]=pendingCard(v,id) end
        if supply then list[#list+1]=supply end
    end
    for _,entry in ipairs(run:panel()) do
        if itemTab(entry.item)==v.endlessTab then list[#list+1]=itemRow(v,entry) end
    end
    if v.endlessTab=='weapon' then list[#list+1]=muted('旋耕收割机从「装备」页的工具补给领取；其余神器第 '..C.drop.minLevel..' 关起从田间补给箱、萝卜王子宝箱开出。每项单独计价，同一项每升一级贵 50%。',11) end
    return grow({F.well({F.row(tabs,{gap=6*u,width='100%'})},{padding=5*u,borderRadius=14*u}),
        v:scroll('endless_panel:'..v.endlessTab,list,{id='endless_list',gap=8*u,paddingRight=4*u})},{gap=8*u,height='100%'})
end
function M.panel(v)
    local g=v.g;local u=F.unit();local Flow=flow();local e=Flow.state;local run=e.run
    local best=e.store:best()
    local small=compact()
    local body=UI.Panel{flexDirection='row',flexGrow=1,flexBasis=0,minHeight=0,width='100%',padding=(small and 10 or 14)*u,gap=(small and 10 or 14)*u,
        children={leftColumn(v,small and 150 or 236),rightColumn(v)}}
    return v:frame('无尽模式 · 整备',nil,'hud',{icon='gear',width=900,height=560,body=body,
        subtitle='第 '..run.level..' 关'..(run.cleared and ' 已通过' or '')..' · 打倒萝卜王 '..run.kingsKilled..' 只 · 最高第 '..best.level..' 关'})
end

-- ---------------------------------------------------------------- 弹窗的公共外形
local function dialog(v,title,children,page,opts)
    local u=F.unit()
    opts=opts or {}
    local body
    if viewport().h<360 then body=v:scroll(v.page,children,{padding=12*u,gap=10*u})
    else body=UI.Panel{width='100%',flexGrow=1,flexBasis=0,minHeight=0,padding=18*u,gap=12*u,justifyContent='center',children=children} end
    return v:frame(title,nil,page,{icon=opts.icon or 'carrot',width=opts.width or 560,height=opts.height or 360,body=body,
        noCoins=opts.noCoins,noClose=opts.noClose,subtitle=opts.subtitle})
end
local function stat(label,value)
    local u=F.unit()
    return F.well({F.label(value,20,{textAlign='center',width='100%',maxLines=1}),F.label(label,11,{fontColor=F.muted,textAlign='center',width='100%'})},
        {flexGrow=1,flexBasis=0,gap=2*u,paddingVertical=8*u,alignItems='center'})
end

-- ---------------------------------------------------------------- 萝卜王逃走了
function M.fail(v)
    local g=v.g;local u=F.unit();local Flow=flow();local e=Flow.state;local run=e.run;local k=e.king
    local left=math.ceil((k and k:fraction() or 0)*100)
    local content={F.row({stat('它还剩的血',left..'%'),stat('本局还能拽回',run:revivesLeft()..' 次')},{gap=10*u}),
        muted('第 '..run.level..' 关 · '..(k and k.name or '萝卜王')..'钻进地里跑掉了。拽回来后它带着剩下的血回来，再给你 '..C.reviveSeconds..' 秒。',13)}
    if run:canRevive() then
        if Flow.supported(g) then
            content[#content+1]=RewardUI.button(v,'看视频把它拽回来（+'..C.reviveSeconds..' 秒）',
                function() Flow.watch(g,'revive') end,{id='endless_revive_ad',height=54*u,fontSize=16*u,width='100%',priority=30,
                    disabled=not Flow.can(g,'revive'),ready=function() return Flow.can(g,'revive') end})
            if Flow.adDown(g) then content[#content+1]=muted('视频暂不可用，可以稍后再试。',12,{textAlign='center'}) end
        else
            content[#content+1]=muted('当前环境不支持激励视频，无法拽回。',13,{textAlign='center'})
        end
    else
        content[#content+1]=muted(run:revivesLeft()>0 and '这只萝卜王已经拽回过一次了。' or '本局 '..C.reviveLimit..' 次拽回已用完。',13,{textAlign='center'})
    end
    content[#content+1]=F.button('结算本局',function() Flow.finish(g) end,{id='endless_finish',skin='cream',height=46*u,width='100%'})
    return dialog(v,'萝卜王逃走了！',content,'endless_fail',{icon='carrot',width=560,height=400,noClose=true})
end

-- ---------------------------------------------------------------- 打倒萝卜王（赏金 + 免费券，同海草塔 Boss 通关）
function M.chest(v)
    local g=v.g;local u=F.unit();local Flow=flow();local e=Flow.state;local c=e.chest or {bounty=0};local run=e.run
    local chips={F.chip('免费券 +1（现有 ×'..run.tickets..'）',{tone='gold',height=28,size=13})}
    if c.fast then table.insert(chips,1,F.chip('速杀 +30%',{tone='good',height=28,size=13})) end
    local content={F.label('+'..money(c.bounty or 0)..' 金币',32,{fontColor={214,120,10,255},textAlign='center',width='100%'}),
        F.row(chips,{gap=8*u,justifyContent='center',width='100%'}),
        muted('去整备面板用券升级；第 '..C.drop.minLevel..' 关起田间补给箱和萝卜王子宝箱还会开出神器。',12,{textAlign='center'}),
        F.button('收下，去整备',function() v:open('endless_panel') end,{id='endless_chest_ok',height=50*u,width='100%',skin='green'})}
    return dialog(v,'打倒'..(c.name or '萝卜王')..'！',content,'endless_panel',{icon='chest',width=520,height=360})
end

-- ---------------------------------------------------------------- 宝箱开出神器（同海草塔 rogue_drop）
function M.drop(v)
    local g=v.g;local u=F.unit();local Flow=flow();local e=Flow.state;local run=e.run;local id=e.dropId
    local item=id and C.byId[id]
    if not item then return M.panel(v) end
    v.endlessPendingLabels={}
    local left=F.label('',14,{fontColor={190,90,14,255},textAlign='center',width='100%'})
    v.endlessPendingLabels[1]={label=left,id=id,drop=true}
    left:SetText(clock(run:pendingLeft(id,Flow.now(g)))..' 内看视频永久解锁，过期会回到宝箱里')
    local content={F.card({F.row({F.badge(item.icon,60),grow({F.label(item.name,22),muted(item.desc,13)})},{gap=14*u})},
        {borderColor={255,196,96,255},borderWidth=1.5*u,backgroundColor={255,248,232,255}}),left}
    if Flow.supported(g) then
        content[#content+1]=RewardUI.button(v,'看视频 · 永久解锁',function() Flow.watch(g,'weapon',id) end,
            {id='endless_drop_ad',height=54*u,fontSize=17*u,width='100%',priority=30,disabled=not Flow.can(g,'weapon',id),
                ready=function() return Flow.can(g,'weapon',id) end})
        if Flow.adDown(g) then content[#content+1]=muted('视频暂不可用，可以稍后在整备面板里解锁。',12,{textAlign='center'}) end
    else
        content[#content+1]=muted('当前环境不支持激励视频。',13,{textAlign='center'})
    end
    content[#content+1]=F.button('先放着（整备面板里也能解锁）',function() Flow.closeDrop(g) end,
        {id='endless_drop_close',skin='cream',height=44*u,width='100%',fontSize=15*u})
    return dialog(v,'宝箱开出神器！',content,'endless_drop',{icon='chest',width=560,height=420,noClose=true})
end

-- ---------------------------------------------------------------- 结算
function M.result(v)
    local g=v.g;local u=F.unit();local Flow=flow();local e=Flow.state;local r=e.result or {cleared=0,kings=0,harvested=0,seconds=0}
    local best=e.store:best()
    local record=r.cleared>=best.level and r.cleared>0
    local rows={
        F.label('止步第 '..(r.level or r.cleared+1)..' 关',28,{fontColor={214,120,10,255},textAlign='center',width='100%'}),
        F.row({stat('通过关卡',tostring(r.cleared)),stat('打倒萝卜王',r.kings..' 只'),stat('用时',math.floor(r.seconds/60)..' 分钟')},{gap=8*u}),
        muted((record and '新纪录！' or '')..'最高纪录：第 '..best.level..' 关 · 打倒萝卜王 '..best.kings..' 只',12,{textAlign='center'}),
        F.row({F.button('再来一局',function() Flow.restart(g) end,{id='endless_again',flexGrow=1,flexBasis=0,height=50*u}),
            F.button('返回主页',function() Flow.exit(g) end,{id='endless_home',skin='cream',flexGrow=1,flexBasis=0,height=50*u})},{gap=10*u})}
    return dialog(v,'本局结束',rows,'endless_result',{icon='carrot',width=560,height=390,noCoins=true,noClose=true})
end

-- ---------------------------------------------------------------- 暂停
function M.pause(v)
    local g=v.g;local u=F.unit();local Flow=flow()
    local actions={
        {'继续','orange',function() v:open('hud') end,'endless_pause_resume'},
        {'整备面板','green',function() v:open('endless_panel') end,'endless_pause_panel'},
        {'操作布局','cream',function() v:editLayout() end},
        {'设置','cream',function() v:open('settings') end},
        {'结算本局','cream',function() v:confirm('结算这一局？','记录最高关卡后结束本局，下次从第 1 关开始。',function() Flow.finish(g) end,'pause') end},
        {'保存并回主页','cream',function() Flow.exit(g) end,'endless_pause_home'},
    }
    local buttons={}
    for _,a in ipairs(actions) do buttons[#buttons+1]=F.button(a[1],a[3],{id=a[4],skin=a[2],width='48%',height=48*u}) end
    local run=Flow.state.run
    local body={muted((g.saveFailed and '存档写入失败，可点「保存并回主页」重试。' or '进度已自动保存。'),13),
        UI.Panel{flexDirection='row',flexWrap='wrap',gap=10*u,width='100%',justifyContent='space-between',children=buttons}}
    return dialog(v,'无尽模式 · 暂停',body,'hud',{icon='carrot',width=600,height=360,noCoins=true,
        subtitle='第 '..run.level..' 关 · 打倒萝卜王 '..run.kingsKilled..' 只'})
end

function M.page(v)
    local p=v.page
    v.endlessPendingLabels={}
    if not flow().state then return v:menu() end
    if p=='endless_panel' then return M.panel(v)
    elseif p=='endless_fail' then return M.fail(v)
    elseif p=='endless_chest' then return M.chest(v)
    elseif p=='endless_drop' then return M.drop(v)
    elseif p=='endless_result' then return M.result(v) end
end
-- 非 HUD 页面每帧：广告按钮状态跟着 busy / 视频可用变化；待解锁神器倒计时每秒刷新，过期就重画
function M.update(v)
    if not v.page or v.page:sub(1,8)~='endless_' then return end
    local Flow=flow();local g=v.g;local busy=g.ads and g.ads.busy
    if v.endlessBusy~=busy then v.endlessBusy=busy;if not busy then v:render() end;return end
    local down=Flow.adDown(g)
    if (v.endlessDown or false)~=down then v.endlessDown=down;if not busy then v:render() end;return end
    local e=Flow.state;local labels=v.endlessPendingLabels
    if not e or not labels or #labels==0 then return end
    local t=Flow.now(g)
    if v.endlessClock==t then return end
    v.endlessClock=t
    for _,x in ipairs(labels) do
        local left=e.run:pendingLeft(x.id,t)
        if left<=0 then
            e.run:expirePending(t)
            if v.page=='endless_drop' then e.dropId=nil;v:toast(C.byId[x.id].name..'没有解锁，回到宝箱里了');v:open(e.dropBack or 'hud')
            elseif not busy then v:render() end
            return
        end
        x.label:SetText(x.drop and (clock(left)..' 内看视频永久解锁，过期会回到宝箱里') or ('宝箱开出 · 剩 '..clock(left)..' 内解锁'))
    end
end
return M
