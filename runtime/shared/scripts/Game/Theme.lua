-- 全游戏界面主题（2026-12-11 界面改版，233 / 虎扑 / TapTap 共用）。
-- 挂法：shared/patches.mjs 第 6 节在原版文件末尾各加一行：
--   FarmUI.lua    → T.farm(F)    配色、卡片、按钮、金币胶囊、次要文字字重
--   Views.lua     → T.views(V)   页面外框（标题栏 / 关闭 / 金币）、提示条位置（页面里贴底，HUD 里在准星下方）
--   RewardUI.lua  → T.reward(E)  激励视频按钮配色；红点只留给当前最该点的那一个
-- 只改外观与摆放，不改任何按钮的 id、回调和页面流程（验收脚本按 id 找控件）。
local T={}
T.c={
    ink={34,52,40,255},          -- 正文 / 标题（深叶绿）
    muted={124,113,90,255},      -- 次要说明
    cream={255,250,236,255},     -- 深色底上的文字
    green={46,140,64,255},
    orange={240,118,18,255},
    line={234,221,192,255},      -- 卡片描边 / 分隔线
    panel={250,244,229,255},     -- 页面底色
    card={255,253,247,255},      -- 卡片底色（比页面亮一点，层次靠它）
    soft={246,236,214,255},      -- 次级块（标签页底、徽章底）
    gold={255,190,48,255},
    danger={214,70,52,255},
}
local function merge(base,extra) for k,v in pairs(extra or {}) do base[k]=v end;return base end

-- ---------------------------------------------------------------- FarmUI
function T.farm(F)
    local UI=require('urhox-libs/UI')
    local c=T.c
    F.ink=c.ink;F.muted=c.muted;F.cream=c.cream;F.green=c.green;F.orange=c.orange;F.line=c.line
    F.panel=c.panel;F.soft=c.soft;F.gold=c.gold;F.danger=c.danger;F.cardColor=c.card
    -- 次要说明（muted 色）默认常规字重；标题、数值仍是粗体
    local baseLabel=F.label
    function F.label(text,size,opts)
        local o=merge({},opts)
        if o.fontWeight==nil and o.fontColor==c.muted then o.fontWeight='normal' end
        return baseLabel(text,size,o)
    end
    function F.card(children,opts)
        return UI.Panel(merge({backgroundColor=c.card,borderRadius=F.px(16),padding=F.px(12),gap=F.px(8),children=children,
            borderWidth=F.px(1),borderColor=c.line,
            boxShadow={{x=0,y=F.px(2),blur=F.px(8),color={96,70,30,24}}}},opts))
    end
    -- 次级块：没有阴影的浅底圆角块（分组、徽章、标签页底）
    function F.well(children,opts)
        return UI.Panel(merge({backgroundColor=c.soft,borderRadius=F.px(14),padding=F.px(10),gap=F.px(8),children=children},opts))
    end
    local palettes={
        orange={{255,168,54,255},{244,112,16,255},{255,214,150,255},{190,82,10,255},c.cream},
        cream={{255,255,251,255},{245,238,221,255},{255,255,255,255},{214,196,158,255},c.ink},
        green={{108,194,86,255},{46,144,62,255},{198,238,172,255},{32,102,47,255},c.cream},
        glass={{28,44,34,190},{18,30,22,215},{255,255,255,64},{8,16,11,190},c.cream},
        gold={{255,216,84,255},{255,164,36,255},{255,241,192,255},{176,96,14,255},{88,46,10,255}},
        danger={{240,104,84,255},{206,62,48,255},{255,196,184,255},{140,36,28,255},c.cream},
    }
    function F.button(text,fn,opts)
        local style=opts and opts.skin or 'orange'
        local p=palettes[style] or palettes.orange
        local props={text=text,height=F.px(48),minWidth=F.px(44),paddingHorizontal=F.px(16),paddingVertical=0,
            borderRadius=F.px(14),backgroundColor=p[1],backgroundGradient={direction='to-bottom',from=p[1],to=p[2]},
            borderWidth=F.px(1.5),borderColor=p[3],textColor=p[5],fontWeight='bold',fontSize=F.px(17),
            disabledBackgroundColor={234,228,212,255},disabledBackgroundGradient={from={240,235,222,255},to={228,221,204,255}},
            disabledTextColor={156,147,126,255},
            boxShadow={{x=0,y=F.px(3),blur=0,color=p[4]},{x=0,y=F.px(1),blur=0,color=p[3],inset=true}},
            pressedBoxShadow={{x=0,y=F.px(1),blur=0,color=p[4]}},onClick=fn}
        for k,v in pairs(opts or {}) do if k~='skin' then props[k]=v end end
        props.fontSize=props.fontSize*.75
        return UI.Button(props)
    end
    function F.coin(amount)
        return F.card({F.row({F.icon('coin',26),F.label(amount,17,{id='coin_amount'})},{gap=F.px(6)})},
            {paddingHorizontal=F.px(12),paddingVertical=F.px(4),borderRadius=F.px(24),height=F.px(42),justifyContent='center'})
    end
    -- 圆形图标徽章（页面标题、卡片左侧）
    function F.badge(name,size,opts)
        size=size or 40
        return UI.Panel(merge({width=F.px(size),height=F.px(size),borderRadius=F.px(size/2),backgroundColor={255,234,196,255},
            borderWidth=F.px(1),borderColor={255,214,150,255},justifyContent='center',alignItems='center',flexShrink=0,
            pointerEvents='none',children={F.icon(name,size*.7)}},opts))
    end
    -- 小标签（词缀、特性、状态）
    function F.chip(text,opts)
        opts=opts or {}
        local tone=opts.tone or 'neutral'
        local tones={neutral={c.soft,c.ink},good={{226,244,214,255},{38,112,52,255}},bad={{255,229,214,255},{176,72,22,255}},
            gold={{255,240,196,255},{150,92,8,255}},dark={{30,46,36,200},c.cream}}
        local t=tones[tone] or tones.neutral
        local o=merge({},opts);o.tone=nil
        return UI.Panel(merge({flexDirection='row',alignItems='center',height=F.px(opts.height or 24),paddingHorizontal=F.px(9),
            borderRadius=F.px(12),backgroundColor=t[1],flexShrink=0,pointerEvents='none',
            children={F.label(text,opts.size or 12,{fontColor=t[2],maxLines=1})}},{id=o.id}))
    end
    -- 分组小标题
    function F.section(text,opts)
        return F.label(text,14,merge({fontColor=c.muted,fontWeight='bold',marginTop=F.px(2)},opts))
    end
end

-- ---------------------------------------------------------------- Views：页面外框、提示条
function T.views(V)
    local UI=require('urhox-libs/UI');local F=require('Game/FarmUI');local HUD=require('Game/MobileHUD')
    local c=T.c
    local function money(n) return (string.format('%.2f',n):gsub('0+$',''):gsub('%.$','')) end
    function V:frame(title,content,back,opts)
        opts=opts or {};local u=F.unit();local area=HUD.viewport(true)
        local w=math.min(opts.width or 960,area.w-24);local h=math.min(opts.height or 600,area.h-16)
        local titleBox=UI.Panel{flexGrow=1,flexBasis=0,minWidth=0,gap=u,children={F.label(title,22,{maxLines=1})}}
        if opts.subtitle then titleBox:AddChild(F.label(opts.subtitle,12,{fontColor=c.muted,maxLines=1})) end
        local balance=opts.noCoins and UI.Panel{width=0} or F.coin(money(self.g.d.s.coins))
        self.frameCoinLabel=balance:FindById('coin_amount') --[[@as Label?]]
        local close=F.button('×',function() self:open(back or 'hud') end,{id='close_panel',skin='cream',width=42*u,height=42*u,
            fontSize=26*u,borderRadius=21*u,paddingHorizontal=0})
        if opts.noClose then close:SetVisible(false) end
        local header=F.row({F.badge(opts.icon or 'carrot',40),titleBox,balance,close},
            {height=64*u,paddingHorizontal=16*u,gap=10*u,borderBottomWidth=u,borderBottomColor=c.line})
        local body=opts.body or self:scroll(self.page,content,{padding=16*u,gap=12*u})
        local panel=UI.Panel{id='modal_panel',width=w*u,height=h*u,gap=0,backgroundColor=c.panel,
            borderWidth=1.5*u,borderColor={255,255,250,230},borderRadius=22*u,overflow='hidden',
            boxShadow={{x=0,y=12*u,blur=32*u,color={10,22,14,120}}},children={header,body}}
        self.modalPanel=panel
        return UI.Panel{width='100%',height='100%',backgroundColor={10,20,14,165},pointerEvents='auto',children={
            F.safe({UI.Panel{width='100%',height='100%',justifyContent='center',alignItems='center',pointerEvents='box-none',children={panel}}})}}
    end
    -- 提示条：页面里贴在屏幕底部（不压内容），HUD 里在准星下方（不压顶部的关卡 / 萝卜王信息）
    local function place(v,force)
        local p=v.toastPanel;if not p then return end
        local u=F.unit();local a=HUD.viewport()
        local hud=v.page=='hud';local guiding=v.g.tutorial and v.g.tutorial:active()
        local width=math.min(460,a.w*.64)
        local top=hud and (a.y+a.h*(guiding and .64 or .585)) or (a.y+a.h-58)
        if force then
            p:SetStyle({left=(a.x+(a.w-width)/2)*u,top=top*u,width=width*u,backgroundColor={22,34,26,236},borderRadius=20*u,
                paddingHorizontal=16*u,paddingVertical=9*u,borderWidth=u,borderColor={255,255,255,46},
                boxShadow={{x=0,y=4*u,blur=12*u,color={0,0,0,70}}}})
        else p:SetStyle({top=top*u}) end
    end
    local render=V.render
    function V:render() render(self);place(self,true) end
    -- 从 HUD 打开页面时，几帧前在 HUD 里弹的提示（萝卜王出现了、钻地了……）不带进页面，免得压住页面底部的按钮；
    -- 同一帧里先提示再开页面的（比如打倒王子的赏金）照常显示
    local toast=V.toast
    function V:toast(text) toast(self,text);self.toastFrame=self.frameNo or 0 end
    local open=V.open
    function V:open(page)
        if page~='hud' and self.page=='hud' and (self.frameNo or 0)-(self.toastFrame or -99)>2 then self.toastTime=0 end
        open(self,page)
    end
    local update=V.update
    function V:update(dt)
        self.frameNo=(self.frameNo or 0)+1
        update(self,dt)
        -- 原版在 HUD 每次 15 Hz 刷新时把提示条放回 27% 高度；刷新的那一帧再摆回来
        if self.page=='hud' and self.hudTimer==0 then place(self,false) end
    end
end

-- ---------------------------------------------------------------- RewardUI：激励视频按钮
function T.reward(E)
    local update=E.update
    function E.update(v,dt)
        update(v,dt)
        -- 原版每个能点的视频按钮都挂红点，一屏好几个很乱：只留优先级最高的那一个
        local best
        for _,r in ipairs(v.rewardButtons or {}) do
            if r.active and (not best or r.priority>best.priority) then best=r end
        end
        for _,r in ipairs(v.rewardButtons or {}) do
            if r~=best and r.dot:IsVisible() then r.dot:SetVisible(false) end
        end
    end
end
return T
