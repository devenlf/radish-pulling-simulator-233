-- 无尽模式的 HUD：沿用原版 MobileHUD（摇杆、拔取键、跳跃、冲刺、金币等），在挂点上替换 / 追加：
--   shortcuts   右上快捷键：下一关（过关后出现）、升级（打开整备面板；有待解锁神器时显示「神器 m:ss」）、暂停
--   toolList    底部工具栏：草叉 / 榴弹器 / 两把神器（按拥有情况）
--   make        萝卜王血条面板、命中数字
--   frame/tick  每帧 / 15 Hz 刷新（tick 在原版 HUD 文本刷新之后，覆盖关卡进度与目标文字）
-- 字体不含 emoji，文字里只用常规字符。
local UI=require('urhox-libs/UI')
local F=require('Game/FarmUI')
local C=require('Game/EndlessConfig')
local H={}
local function flow() return require('Game/EndlessFlow') end
H.labels={fork='草叉',launcher='榴弹器',tiller='旋耕',cyclone='飓风',railgun='电磁炮',bunny='兔子炮',thunder='钉耙',laser='激光犁',hands='徒手'}
H.icons={fork='fork',launcher='launcher',tiller='fork',cyclone='vacuum',railgun='launcher',bunny='carrot',thunder='fork',laser='totem',hands='hands'}
H.actions={tiller='翻耕',cyclone='吸拔',railgun='发射',bunny='发射',thunder='横扫',laser='照射'}

function H.shortcuts(v,header)
    local g=v.g;local u=F.unit()
    v.endlessNext=F.button('下一关',function() v:open('endless_panel') end,
        {id='endless_next',skin='green',width=(header.button+18)*u,height=44*u,fontSize=14*u,paddingHorizontal=0})
    v.endlessNext:SetVisible(g.d.s.endless and g.d.s.endless.cleared==true)
    -- 有宝箱开出、还没解锁的神器时这个按钮变成「神器 m:ss」，点开解锁弹窗（同海草塔 HUD 倒计时按钮）
    v.endlessUpgradeText='升级'
    v.upgradeButton=F.button('升级',function()
        local Flow=flow();local id=Flow.pendingWeapon(g)
        if not (id and Flow.offerDrop(g,id)) then v:open('endless_panel') end
    end,
        {id='open_upgrade',skin='cream',width=(header.button+18)*u,height=44*u,fontSize=14*u,paddingHorizontal=0})
    return {v.endlessNext,v.upgradeButton,
        F.button('Ⅱ',function() v:open('pause') end,{skin='cream',width=44*u,height=44*u,fontSize=18*u,paddingHorizontal=0})}
end
function H.toolList(v,tr)
    local g=v.g;local u=F.unit();local list={}
    local slots=flow().slots(g);local per=math.max(4,#slots)
    for _,id in ipairs(slots) do
        local selected=g.d.s.tool==id
        local b=F.button('',function()
            g:cancelHarvest();g.d.s.tool=id;g.world:setTool();v:render()
        end,{id='endless_tool_'..id,skin=selected and 'orange' or 'glass',width=(tr.w-12)/per*u,height=tr.h*u,padding=0,borderRadius=10*u})
        b:AddChild(UI.Panel{position='absolute',left=0,top=0,width='100%',height='100%',pointerEvents='none',
            justifyContent='center',alignItems='center',children={F.icon(H.icons[id],25*tr.size),F.label(H.labels[id],10,{fontColor=F.cream})}})
        list[#list+1]=b
    end
    return list
end
function H.make(v,controls,area,u)
    -- 与原版 MobileHUD 的任务条同一位置（萝卜王 / 王子在场时用血条替换任务条，不再上下叠两层）
    local compact=area.w-area.headerRight*2<900
    local infoLeft=compact and 180 or math.max(264,(area.w-340)/2)
    local width=compact and math.max(200,area.w-376) or math.min(380,area.w-area.headerRight-332-infoLeft)
    local top=compact and 52 or 8
    -- 无尽田拔出直接入账，背包格子没有意义
    if v.bagCard then v.bagCard:SetVisible(false) end
    v.endlessKingName=F.label('',14,{fontColor=F.cream,flexGrow=1,flexBasis=0,maxLines=1})
    v.endlessKingTime=F.label('',20,{fontColor={255,218,123,255},maxLines=1})
    v.endlessKingHp=UI.ProgressBar{height=9*u,value=1,fillGradient={from={255,110,70,255},to={205,35,30,255}},backgroundColor={70,35,25,220}}
    v.endlessKingShell=UI.ProgressBar{height=5*u,value=1,fillColor={196,206,216,255},backgroundColor={70,70,70,140}}
    v.endlessKingHint=F.label('',11,{fontColor=F.cream,width='100%',textAlign='center',maxLines=1})
    v.endlessKingPanel=UI.Panel{id='endless_king',position='absolute',left=infoLeft*u,top=top*u,width=width*u,
        paddingHorizontal=8*u,paddingVertical=5*u,gap=3*u,borderRadius=12*u,borderWidth=u,borderColor={255,207,105,235},
        backgroundColor={46,24,16,228},visible=false,pointerEvents='none',
        children={F.row({v.endlessKingName,v.endlessKingTime},{gap=6*u}),v.endlessKingHp,v.endlessKingShell,v.endlessKingHint}}
    controls[#controls+1]=v.endlessKingPanel
    v.endlessHitLabel=F.label('',18,{fontColor={255,236,120,255},textAlign='left',maxLines=1})
    controls[#controls+1]=UI.Panel{position='absolute',left=(area.w/2+18)*u,top=(area.h/2-46)*u,width=140*u,height=26*u,
        pointerEvents='none',children={v.endlessHitLabel}}
    v.endlessHitLabel:SetVisible(false)
    v.endlessLastTime=nil
end
local headings={'前方','右前方','右侧','右后方','后方','左后方','左侧','左前方'}
function H.frame(v,a,dt)
    local e=flow().state;if not e or not v.endlessHitLabel then return end
    local h=e.lastHit
    if h and h.t>0 then
        h.t=h.t-dt
        v.endlessHitLabel:SetText('-'..math.floor(h.amount+.5)..(h.shell and ' 铁甲' or ''))
        v.endlessHitLabel:SetVisible(true)
    else v.endlessHitLabel:SetVisible(false) end
end
function H.tick(v,a)
    local g=v.g;local Flow=flow();local e=Flow.state;if not e or not v.endlessKingPanel then return end
    local d=g.d;local spec=e.spec;local x=d.s.endless;local run=e.run
    local sold,target=d:progress()
    v.bagLabel:SetText('直接入账')
    local boss=Flow.boss()
    local text
    if x.cleared then
        v.zoneLabel:SetText('第 '..spec.level..' 关 · 已通过');v.progress:SetValue(1)
        text='已过关 · 剩下的萝卜随便拔 · 点右上「下一关」'
    elseif spec.king then
        local k=e.king
        v.zoneLabel:SetText('第 '..spec.level..' 关 · 萝卜王关')
        v.progress:SetValue(k and (1-k:fraction()) or 0)
        if not k then
            local wait=math.max(0,math.ceil(C.kingDelay-x.elapsed))
            text=spec.king.name..' '..wait..' 秒后出场 · 先拔萝卜攒金币'
        else text='打倒'..k.name..'！别让它吃萝卜回血' end
    else
        local affix=C.affixNames(spec)
        v.zoneLabel:SetText('第 '..spec.level..' 关  '..sold..' / '..target);v.progress:SetValue(math.min(1,sold/target))
        text='拔出 '..math.floor(C.targetFraction*100)..'% 过关：'..sold..' / '..target..(affix~='' and ('  ·  '..affix) or '')
        if e.prince and e.prince:alive() then text='萝卜王子出没！打倒它有宝箱' end
    end
    if (e.stunT or 0)>0 then text='被炸晕了！'..math.ceil(e.stunT)..' 秒内拔不了萝卜' end
    v.taskLabel:SetText(text);v.captureGoalLabel:SetVisible(false)
    if v.endlessNext then v.endlessNext:SetVisible(x.cleared==true) end
    if v.upgradeButton then
        local pending=Flow.pendingWeapon(g)
        local label=pending and ('神器 '..require('Game/EndlessViews').clock(run:pendingLeft(pending,Flow.now(g))))
            or run.tickets>0 and ('升级 券×'..run.tickets) or '升级'
        if v.endlessUpgradeText~=label then v.endlessUpgradeText=label;v.upgradeButton:SetText(label) end
    end
    local show=boss~=nil and boss.state~='dead' and boss.state~='escaped'
    v.endlessKingPanel:SetVisible(show)
    if v.taskPanel then v.taskPanel:SetVisible(not show) end
    if show then
        v.endlessKingName:SetText(boss.name..'  '..math.ceil(boss.hp)..' / '..boss.maxHp)
        local t=math.ceil(boss.timeLeft)
        local timeText=boss.state=='dig' and '逃跑中！' or (t..' 秒')
        if v.endlessLastTime~=timeText then
            v.endlessKingTime:SetText(timeText);v.endlessLastTime=timeText
            v.endlessKingTime:SetStyle({fontColor=(boss.state=='dig' or t<=10) and {255,96,80,255} or {255,218,123,255}})
        end
        v.endlessKingHp:SetValue(boss:fraction())
        v.endlessKingShell:SetVisible(boss.shellMax>0);v.endlessKingShell:SetValue(boss:shellFraction())
        local hint
        if boss.state=='emerge' then hint='钻出来了！'
        elseif boss.state=='eat' then hint='它在吃萝卜！趁现在猛打（伤害 ×1.5）'
        elseif boss.state=='burrow' then hint='钻地中……看鼓起的土包'
        elseif boss.state=='dig' then hint='最后 2 秒！伤害减半，打死照样算赢'
        else
            local p=g.player.node.position;local dx,dz=boss.x-p.x,boss.z-p.z
            local heading=math.deg(math.atan(dx,dz))-g.player.yaw
            hint=headings[math.floor((heading+22.5)/45)%8+1]..' '..math.ceil(math.sqrt(dx*dx+dz*dz))..' 米'
            if boss.shell>0 then hint=hint..' · 铁甲：单下拔力 10 以上才打得动' end
            local decoys=Flow.decoysAlive and Flow.decoysAlive() or 0
            if decoys>0 then hint='分身 ×'..decoys..' 在帮它回血！打掉分身各 +'..C.clone.timeBonus..' 秒 · '..hint
            elseif boss.enraged and boss:enraged() then hint='狂暴中！跑得快、回血翻倍 · '..hint end
        end
        v.endlessKingHint:SetText(hint)
    end
    -- 准星对着萝卜王：拔取键显示「打王」
    local tool=d.s.tool
    if (tool=='hands' or tool=='fork') and require('Game/EndlessWorld').aimed(g.world,tool=='hands' and 3.6 or 5) then
        v.actionText:SetText('打王')
    elseif H.actions[tool] then
        v.actionText:SetText(H.actions[tool])
    end
end
return H
