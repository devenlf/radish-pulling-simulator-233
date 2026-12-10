-- 无尽模式的页面（沿用原版 Views:frame 与 FarmUI 样式）：
--   endless_panel  整备面板（开始 / 下一关、免费券、工具补给、工具 / 神器 / 属性升级）
--   endless_fail   萝卜王逃走了（看视频拽回 / 金币拽回 / 结算）
--   endless_chest  打倒萝卜王（赏金、Boss 宝箱神器、看视频直升一级）
--   endless_result 本局结算
--   pause          无尽局的暂停页（替换原版暂停页）
--   menuRow        主页上的「无尽模式」一行
local UI=require('urhox-libs/UI')
local F=require('Game/FarmUI')
local C=require('Game/EndlessConfig')
local RewardUI=require('Game/RewardUI')
local M={}
local function flow() return require('Game/EndlessFlow') end
local function money(n) return string.format('%.0f',math.floor(n+.5)) end
local function muted(text,size) return F.label(text,size or 13,{fontColor=F.muted,width='100%',whiteSpace='normal',fontWeight='normal'}) end
local function grow(children,opts) local o={flexGrow=1,flexBasis=0,minWidth=0,gap=3*F.unit(),children=children};for k,x in pairs(opts or {}) do o[k]=x end;return UI.Panel(o) end

-- ---------------------------------------------------------------- 主页入口
function M.menuRow(v)
    local g=v.g;local u=F.unit();local Flow=flow()
    if not Flow.available(g) then return UI.Panel{height=0} end
    local info=Flow.info(g)
    local title=info.run and ('继续第 '..info.level..' 关') or '开始挑战'
    local best=info.best>0 and ('最高第 '..info.best..' 关 · 打倒萝卜王 '..info.kings..' 只') or '无限关卡 · 每 5 关萝卜王登场'
    local children={F.icon('carrot',28),grow({F.label('无尽模式 · 萝卜王来了',16),F.label(best,11,{fontColor=F.muted,maxLines=1})}),
        F.button(title,function() Flow.enter(g,false) end,{id='endless_enter',height=44*u,fontSize=15*u,paddingHorizontal=12*u})}
    if info.run then
        children[#children+1]=F.button('新开',function()
            v:confirm('重新开始无尽模式？','当前这一局（第 '..info.level..' 关）会结束，最高纪录保留。',function() Flow.enter(g,true) end,'main')
        end,{id='endless_new',skin='cream',height=44*u,width=60*u,fontSize=13*u,paddingHorizontal=0})
    end
    return F.row(children,{id='endless_menu_row',height=50*u,paddingHorizontal=10*u,backgroundColor={255,236,190,255},borderRadius=12*u,
        borderWidth=1.5*u,borderColor={255,190,80,255}})
end

-- ---------------------------------------------------------------- 整备面板
local function supplyCard(v)
    local g=v.g;local u=F.unit();local Flow=flow();local run=Flow.state.run
    local def=run:nextSupply();if not def then return nil end
    local buttons={}
    if def.coins then
        buttons[#buttons+1]=F.button('购买 · '..def.coins..' 金币',function() if Flow.buySupply(g) then v:render() end end,
            {id='endless_supply_buy',skin='green',height=46*u,fontSize=14*u,disabled=g.d.s.coins<def.coins})
    end
    if Flow.supported(g) then
        buttons[#buttons+1]=RewardUI.button(v,'观看激励视频 · 领取',function() Flow.watch(g,'supply') end,
            {id='endless_supply_ad',height=46*u,fontSize=14*u,disabled=not Flow.can(g,'supply'),priority=25,ready=function() return Flow.can(g,'supply') end})
    end
    local note=def.coins and '草叉之后的第二件工具，也能用金币买' or '神器：按住连续翻土，前方一条带状区域持续拔起'
    return F.card({F.row({F.icon(def.icon,40),grow({F.label('工具补给 · '..def.name,18),muted(note,12)}),
        F.row(buttons,{gap=8*u})})},{id='endless_supply',borderColor=F.orange,borderWidth=2*u})
end
local function itemRow(v,e)
    local g=v.g;local u=F.unit();local Flow=flow();local run=Flow.state.run;local item=e.item
    local lvText=item.kind=='weapon' and (e.owned and ('Lv'..e.lv..' / '..e.max) or '未获得') or ('等级 '..e.lv..' / '..e.max)
    local ticket=run.tickets>0
    local label=e.locked and '未解锁' or e.full and '已满级' or ticket and '用券升级' or ('升级 · '..e.price)
    local disabled=e.locked~=nil or e.full or (not ticket and g.d.s.coins<e.price)
    local details=grow({F.row({F.label(item.name,17),F.label(lvText,11,{fontColor=F.muted})}),
        F.label(e.locked or e.value,12,{fontColor=e.locked and F.muted or F.green,width='100%',whiteSpace='normal'})})
    return F.card({F.row({F.icon(item.icon or (item.id:match('^launcher') and 'launcher' or item.id:match('^fork') and 'fork' or 'jump'),34),details,
        F.button(label,function() if Flow.buy(g,item.id) then v:render() end end,
            {id='endless_buy_'..item.id,width=118*u,height=46*u,fontSize=14*u,skin=ticket and 'green' or 'orange',disabled=disabled})})},
        {id='endless_row_'..item.id,padding=10*u,opacity=e.locked and .72 or 1})
end
function M.panel(v)
    local g=v.g;local u=F.unit();local Flow=flow();local e=Flow.state;local run=e.run;local spec=e.spec
    local content={}
    local nextLevel=run.cleared and run.level+1 or run.level
    local nextSpec=C.level(nextLevel,run.seed)
    local kind=nextSpec.king and ('萝卜王关 · '..nextSpec.king.name..'（'..nextSpec.king.time..' 秒内打倒）') or ('丰收关 · 拔出 '..nextSpec.target..' 根')
    local fresh=run.level==1 and not run.cleared and (g.d.s.endless.elapsed or 0)<1
    local playText=run.cleared and ('进入第 '..nextLevel..' 关') or fresh and '开始第 1 关' or ('继续第 '..run.level..' 关')
    local best=e.store:best()
    local status={F.label(run.cleared and ('第 '..run.level..' 关已通过') or ('第 '..run.level..' 关'),20),
        muted('下一关：第 '..nextLevel..' 关 · '..kind,13),
        muted('最高第 '..best.level..' 关 · 打倒萝卜王 '..run.kingsKilled..' 只 · 免费券 ×'..run.tickets,12)}
    local actions={F.button(playText,function() Flow.play(g) end,{id='endless_play',height=50*u,fontSize=18*u,flexGrow=1,flexBasis=0})}
    if Flow.supported(g) then
        actions[#actions+1]=RewardUI.button(v,run:canClaimTicket() and '观看激励视频 · 领 1 张免费券' or '本关免费券已领',
            function() Flow.watch(g,'ticket') end,{id='endless_ticket_ad',height=50*u,fontSize=14*u,flexGrow=1,flexBasis=0,
                disabled=not Flow.can(g,'ticket'),priority=20,ready=function() return Flow.can(g,'ticket') end})
    end
    content[#content+1]=F.card({grow(status),F.row(actions,{gap=10*u})},{id='endless_status'})
    local supply=supplyCard(v);if supply then content[#content+1]=supply end
    local group
    for _,entry in ipairs(run:panel()) do
        if entry.item.group~=group then
            group=entry.item.group
            content[#content+1]=F.label(group=='神器' and '神器（宝箱或工具补给获得，每级 ×1.5）' or group=='工具' and '工具强化' or '属性',15,{fontColor=F.ink,marginTop=4*u})
        end
        content[#content+1]=itemRow(v,entry)
    end
    content[#content+1]=muted('每一项单独计价，同一项每升一级贵 50%。有免费券时先用券。萝卜拔出来直接按本关价格入账。',12)
    return v:frame('无尽模式 · 整备',content,'hud',{icon='gear',width=860})
end

-- ---------------------------------------------------------------- 萝卜王逃走了
function M.fail(v)
    local g=v.g;local u=F.unit();local Flow=flow();local e=Flow.state;local run=e.run;local k=e.king
    local content={muted('第 '..run.level..' 关 · '..(k and k.name or '萝卜王')..'还剩 '..math.ceil((k and k:fraction() or 0)*100)..'% 血，钻进地里跑掉了。',16)}
    if run:canRevive() then
        if Flow.supported(g) then
            content[#content+1]=RewardUI.button(v,'观看激励视频 · 把它拽回来（+'..C.reviveSeconds..' 秒，本局还剩 '..run:revivesLeft()..' 次）',
                function() Flow.watch(g,'revive') end,{id='endless_revive_ad',height=54*u,fontSize=15*u,width='100%',priority=30,
                    disabled=not Flow.can(g,'revive'),ready=function() return Flow.can(g,'revive') end})
        else
            local price=Flow.revivePrice(g)
            content[#content+1]=F.button('花 '..price..' 金币把它拽回来（+'..C.reviveSeconds..' 秒）',function() Flow.reviveWithCoins(g) end,
                {id='endless_revive_coins',height=54*u,fontSize=15*u,width='100%',disabled=g.d.s.coins<price})
        end
    else
        content[#content+1]=muted(run:revivesLeft()>0 and '这只萝卜王已经拽回过一次了。' or '本局 '..C.reviveLimit..' 次拽回已用完。',14)
    end
    content[#content+1]=F.button('结算本局',function() Flow.finish(g) end,{id='endless_finish',skin='cream',height=50*u,width='100%'})
    return v:frame('萝卜王逃走了！',content,'endless_fail',{icon='carrot',width=600,height=380})
end

-- ---------------------------------------------------------------- 打倒萝卜王
function M.chest(v)
    local g=v.g;local u=F.unit();local Flow=flow();local e=Flow.state;local c=e.chest or {kind='coins',bounty=0};local run=e.run
    local content={F.label('赏金 +'..money(c.bounty or 0)..' 金币'..(c.fast and '（速杀 +30%）' or ''),20,{fontColor=F.orange}),
        muted('另得 1 张免费升级券。',13)}
    if c.kind=='weapon' or c.kind=='upgrade' then
        local item=C.byId[c.id]
        content[#content+1]=F.card({F.row({F.icon(item.icon,44),grow({F.label('Boss 宝箱：'..item.name..' Lv'..run.weapons[c.id],19),muted(item.desc,12)})})},
            {borderColor=F.orange,borderWidth=2*u})
        if Flow.supported(g) and c.kind=='weapon' then
            content[#content+1]=RewardUI.button(v,c.doubled and '已直升' or '观看激励视频 · 直升 Lv'..(run.weapons[c.id]+1),
                function() Flow.watch(g,'chest') end,{id='endless_chest_ad',height=50*u,width='100%',fontSize=15*u,priority=25,
                    disabled=not Flow.can(g,'chest'),ready=function() return Flow.can(g,'chest') end})
        end
    else
        content[#content+1]=muted('神器都已满级，宝箱折成额外金币。',13)
    end
    content[#content+1]=F.button('收下，去整备',function() v:open('endless_panel') end,{id='endless_chest_ok',height=50*u,width='100%',skin='green'})
    return v:frame('打倒'..(c.name or '萝卜王')..'！',content,'endless_panel',{icon='chest',width=600,height=420})
end

-- ---------------------------------------------------------------- 结算
function M.result(v)
    local g=v.g;local u=F.unit();local Flow=flow();local e=Flow.state;local r=e.result or {cleared=0,kings=0,harvested=0,seconds=0}
    local best=e.store:best()
    local rows={
        F.label('止步第 '..(r.level or r.cleared+1)..' 关',24,{fontColor=F.orange}),
        muted('通过 '..r.cleared..' 关 · 打倒萝卜王 '..r.kings..' 只 · 用时 '..math.floor(r.seconds/60)..' 分钟',15),
        muted('最高纪录：第 '..best.level..' 关 · 打倒萝卜王 '..best.kings..' 只',13),
        F.row({F.button('再来一局',function() Flow.restart(g) end,{id='endless_again',flexGrow=1,flexBasis=0,height=50*u}),
            F.button('返回主页',function() Flow.exit(g) end,{id='endless_home',skin='cream',flexGrow=1,flexBasis=0,height=50*u})},{gap=10*u})}
    return v:frame('本局结束',rows,'endless_result',{icon='carrot',width=560,height=340,noCoins=true})
end

-- ---------------------------------------------------------------- 暂停
function M.pause(v)
    local g=v.g;local u=F.unit();local Flow=flow()
    local actions={
        {'继续','orange',function() v:open('hud') end},
        {'整备面板','green',function() v:open('endless_panel') end},
        {'操作布局','green',function() v:editLayout() end},
        {'设置','cream',function() v:open('settings') end},
        {'结算本局','cream',function() v:confirm('结算这一局？','记录最高关卡后结束本局，下次从第 1 关开始。',function() Flow.finish(g) end,'pause') end},
        {'保存并回主页','cream',function() Flow.exit(g) end},
    }
    local buttons={}
    for _,a in ipairs(actions) do buttons[#buttons+1]=F.button(a[1],a[3],{skin=a[2],width='48%',height=50*u}) end
    local run=Flow.state.run
    return v:frame('无尽模式 · 暂停',{
        muted((g.saveFailed and '存档写入失败，可点「保存并回主页」重试。' or '进度已保存。')..'第 '..run.level..' 关 · 打倒萝卜王 '..run.kingsKilled..' 只',14),
        F.row(buttons,{flexWrap='wrap',gap=12*u})},nil,{width=620,height=340,icon='carrot',noCoins=true})
end

function M.page(v)
    local p=v.page
    if not flow().state then return v:menu() end
    if p=='endless_panel' then return M.panel(v)
    elseif p=='endless_fail' then return M.fail(v)
    elseif p=='endless_chest' then return M.chest(v)
    elseif p=='endless_result' then return M.result(v) end
end
-- 非 HUD 页面每帧：广告按钮状态跟着 busy 变化
function M.update(v)
    if not v.page or v.page:sub(1,8)~='endless_' then return end
    local busy=v.g.ads and v.g.ads.busy
    if v.endlessBusy~=busy then v.endlessBusy=busy;if not busy then v:render() end end
end
return M
