// 233 版与 TapTap 版共用的原版脚本改动（2026-12-07，用户要求：样式调整 + 开局三步补给，233 / 虎扑 / TapTap 一起改）。
//   - 233 打包：tools/pack-lua.mjs 在 runtime/lua-patches/*.mjs（233 专用）之后应用本文件，并把 runtime/shared/scripts/ 下的
//     新脚本打进包（Game/StartSupply.lua）。
//   - TapTap 版：tools/taptap-export.mjs 把本文件 + taptap-only.mjs 应用到原版脚本，生成待 Maker 提交的改版目录。
// 锚点在原版和 233 补丁后的脚本里都必须恰好出现一次（233 补丁没有改过这些行）。
//
// 1. 工具栏位置：原版可用宽度 < 740 就把工具栏抬到底排上方（屏幕中下部，挡住脚下的萝卜）。233 左右各留 50 后，
//    常见 2.2 比例手机（约 784 宽）只剩约 684，于是工具栏浮在画面中间。改为按实际空隙判断：冲刺与跳跃之间放得下
//    （先试原尺寸，再试最小 188 宽）就放底排正中；只有更窄（< 628）才沿用原版的抬高位置。玩家保存过的布局不变。
// 2. 开局三步补给（Game/StartSupply.lua）：教程完成后开始 / 继续 / 重开经典或爆爽时先弹补给页，三步各看一次激励视频，
//    按顺序领取，领完不再弹；教程中不弹；宿主不支持激励视频时不弹。爆爽：草叉 → 吸收器 → 榴弹器（直接装备）；
//    经典：背包扩容一档 → 徒手强化（拔出力、同时拔出各 +1 级）→ 草叉。奖励到账动画新增 gear 类型。
// 3. 榴弹器 / 爆炸萝卜 / 丰收冲击的爆炸特效 + 榴弹器发射表现 + 充能进度（2026-12-07，用户选“冷却可视化”方案；
//    Game/BlastFX.lua，只做表现不改数值）。新音效 audio/blast_boom.wav、blast_launch.wav 在 runtime/shared/assets/
//    （tools/sfx/blast-sfx.py 合成）。World 里所有调用都先判断 self.blastFX，纯 Lua 规则测试里的假 World 不受影响。
// 4. 无尽模式「萝卜王来了」（2026-12-10，用户要求：关卡萝卜更多、每 5 关萝卜王限时打死否则逃跑；武器与整备照搬大海捞针
//    无尽海草塔）。逻辑全部在新脚本 Game/Endless*.lua（设计稿 拔萝卜模拟器/资料/无尽模式-萝卜王-设计方案.md），这里只放一行挂点：
//    main.lua：game:save 改走无尽存档、无尽农场不发经典奖励、互动「下一关」路牌、每帧逻辑、数字键切神器、Tab 打开整备面板；
//    World：build 末尾换互动与萝卜王表现、不建图腾 / 泉水 / 宝箱 / 田间出售站、setTool 神器模型、harvest 神器与打王、
//           harvestArea / blast 结算萝卜王伤害；Views：页面分发、HUD 刷新、暂停页、神器的拔取键文字；
//    MobileHUD：右上快捷键、工具栏、萝卜王血条；ProgressView：主页「无尽模式」一行。
//    所有挂点都先判断 d.s.endless（只有无尽农场有），经典 / 爆爽 / 教程的行为不变。
// 7. 移动端主页 + 出售站（2026-12-11，用户：移动端主页按钮太大、页面显示不全；出售萝卜走进出售站直接卖，出售处大一点）。
//    主页：矮屏（可用高度 < 420，或整页放不下）时把最底一行的「新游戏」并进存档行，按钮 / 行高 / 间距按可用高度收小
//          （矮屏最多 0.9 倍、最小 0.7 倍），文字字号不变；高屏不变。
//    出售：人在已启用出售站附近（入口 5 米、田间 5.5 米，比原来点按钮的 4.5 米大；每块田的出生点 (0,3) 离入口出售点 5.2 米，
//          仍在范围外，刚拾取的萝卜不会一出生就被卖掉）、背包有萝卜或搬着箱子就自动出售，
//          两次之间至少隔 1 秒；互动按钮照常能卖（同一个 game:sellAt）。入口出售站模型放大 1.35 倍。教程文案改成「走过去自动出售」。
export default [
  {
    file: 'Game/ControlLayout.lua',
    edits: [
      ['function L.defaultCenter(id,w,h)\n',
        `-- Toolbar shares the bottom row between sprint and jump whenever it fits (first at
-- full size, then at the 188 px minimum). Only narrower screens lift it above that row.
function L.toolsDefault(w)
    local left,right=182+28+8,w-184-30-8
    for _,size in ipairs({1,188/L.spec.tools.w}) do
        if right-left>=math.max(188,L.spec.tools.w*size) then return (left+right)/2,size end
    end
    return nil
end
function L.defaultCenter(id,w,h)
`],
      ["    if id=='tools' then return w*.5,h-(w<740 and 116 or 40) end\n",
        "    if id=='tools' then local cx=L.toolsDefault(w);if cx then return cx,h-40 end;return w*.5,h-116 end\n"],
      ['    local size=clamp(saved.size or 1,.75,1.5)\n',
        "    local size=saved.size\n    if size==nil and id=='tools' then local _,fit=L.toolsDefault(w);size=fit end\n    size=clamp(size or 1,.75,1.5)\n"],
    ],
  },
  {
    file: 'Game/RewardUI.lua',
    edits: [
      ["    elseif fx.kind=='frenzy' then\n",
        `    elseif fx.kind=='gear' then
        w.title:SetText(d.title or '装备到手！')
        w.amount:SetText(d.name or '')
        w.detail:SetText(d.detail or '')
    elseif fx.kind=='frenzy' then
`],
    ],
  },
  {
    file: 'Game/Views.lua',
    edits: [
      ["    elseif self.page=='rewards' then content=ProgressView.rewards(self)\n",
        "    elseif self.page=='rewards' then content=ProgressView.rewards(self)\n    elseif self.page=='start_supply' then content=require('Game/StartSupply').page(self)\n"],
      ["    if self.page~='hud' then CoinRewardView.update(self);ProgressView.update(self);TutorialView.update(self,a);RewardUI.update(self,dt);return end\n",
        "    if self.page~='hud' then CoinRewardView.update(self);ProgressView.update(self);require('Game/StartSupply').update(self);TutorialView.update(self,a);RewardUI.update(self,dt);return end\n"],
    ],
  },
  // ---------------------------------------------------------------- 3. 榴弹器爆炸特效、发射表现、充能进度（Game/BlastFX.lua）
  {
    file: 'Game/World.lua',
    edits: [
      ['    self.supplies=SupplyWorld.new(self)\n',
        "    self.supplies=SupplyWorld.new(self)\n    self.blastFX=require('Game/BlastFX').new(self)\n"],
      // 发射一轮：冷却设好后记下充能总时长
      ["        self.cooldown=1/(d:value('launcher_rate')*d:multiplier('harvest_rate'));return\n",
        "        self.cooldown=1/(d:value('launcher_rate')*d:multiplier('harvest_rate'))\n        if self.blastFX then self.blastFX:launch() end\n        return\n"],
      // 打断爆炸萝卜
      ['            self:blast(self.explosive.x,self.explosive.z,3.5,12);self.explosive.node:Remove();self.explosive=nil\n',
        "            if self.blastFX then self.blastFX:explode(self.explosive.x,self.explosive.z,3.5,'carrot') end\n            self:blast(self.explosive.x,self.explosive.z,3.5,12);self.explosive.node:Remove();self.explosive=nil\n"],
      // 榴弹落地（半径与结算同一个值）+ 每帧更新特效（放在 updateFeedback 之后，后坐叠加在手持位置上）
      ["            if q.y<=.05 then self:blast(q.x,q.z,self.d:value('launcher_radius')*self.d:multiplier('area_size'),self.d:value('launcher_power')*self.d:multiplier('pull_power'));q.node:Remove();table.remove(self.projectiles,i) end\n        end\n    end\n",
        "            if q.y<=.05 then\n                local radius=self.d:value('launcher_radius')*self.d:multiplier('area_size')\n                if self.blastFX then self.blastFX:explode(q.x,q.z,radius,'shell') end\n                self:blast(q.x,q.z,radius,self.d:value('launcher_power')*self.d:multiplier('pull_power'));q.node:Remove();table.remove(self.projectiles,i)\n            end\n        end\n    end\n    if self.blastFX then self.blastFX:update(dt) end\n"],
      // 爆炸萝卜自己炸开
      ['            self:blast(e.x,e.z,3.5,12)\n',
        "            if self.blastFX then self.blastFX:explode(e.x,e.z,3.5,'carrot') end\n            self:blast(e.x,e.z,3.5,12)\n"],
    ],
  },
  {
    file: 'Game/SupplyWorld.lua',
    edits: [
      ["    if kind=='pulse' then w:blast(r.x,r.z,5.2,99) end\n",
        "    if kind=='pulse' then if w.blastFX then w.blastFX:explode(r.x,r.z,5.2,'pulse') end;w:blast(r.x,r.z,5.2,99) end\n"],
    ],
  },
  {
    file: 'Game/RewardAds.lua',
    edits: [
      ['            if bundle.pulse then w:blast(p.x,p.z,5.2,99) end\n',
        "            if bundle.pulse then if w.blastFX then w.blastFX:explode(p.x,p.z,5.2,'pulse') end;w:blast(p.x,p.z,5.2,99) end\n"],
    ],
  },
  {
    file: 'Game/MobileHUD.lua',
    edits: [
      ['    v.harvestButton=harvest;v.harvestFace=face\n',
        "    v.harvestButton=harvest;v.harvestFace=face\n    v.blastRing=nil;v.blastBar=nil\n    if not editing then require('Game/BlastFX').ringMake(v,face,u) end\n"],
      ["        for _,widget in ipairs(require('Game/GateGuide').make(v)) do controls[#controls+1]=widget end\n",
        "        children[#children+1]=require('Game/BlastFX').chargeBar(v,u)\n        for _,widget in ipairs(require('Game/GateGuide').make(v)) do controls[#controls+1]=widget end\n"],
    ],
  },
  {
    file: 'Game/Views.lua',
    edits: [
      ["    require('Game/LivingHUD').update(self,a)\n",
        "    require('Game/LivingHUD').update(self,a)\n    require('Game/BlastFX').hud(self)\n"],
      ['    self.actionText:SetText(text);self.actionLabel:SetText(actionHint)\n',
        "    self.actionText:SetText(text);self.actionLabel:SetText(require('Game/BlastFX').actionHint(self,actionHint))\n"],
    ],
  },
  {
    file: 'main.lua',
    edits: [
      ["    else self.views:open('hud') end\nend\nfunction game:applyRewards()\n",
        "    else self.views:open(require('Game/StartSupply').entryPage(self)) end\nend\nfunction game:applyRewards()\n"],
      ["    else self.views:open('hud') end\n    if self:save()~=false and self.monitor then self.monitor:abandon(previous) end\n",
        "    else self.views:open(require('Game/StartSupply').entryPage(self)) end\n    if self:save()~=false and self.monitor then self.monitor:abandon(previous) end\n"],
    ],
  },
  // ---------------------------------------------------------------- 4. 无尽模式（Game/Endless*.lua）
  {
    file: 'main.lua',
    edits: [
      ['function game:save()\n',
        "function game:save()\n    if self.d and self.d.s.endless then return require('Game/EndlessFlow').save(self) end -- 无尽模式：独立存档\n"],
      ['    if self.d.s.sharedTutorial then return end\n    local s=self.d.s;local a=self.profile.data.ads[s.mode]\n',
        '    if self.d.s.sharedTutorial or self.d.s.endless then return end\n    local s=self.d.s;local a=self.profile.data.ads[s.mode]\n'],
      ['    local t=self.world:interaction();if not t then return end\n',
        "    local t=self.world:interaction();if not t then return end\n    if self.d.s.endless and require('Game/EndlessFlow').interact(self,t) then return end\n"],
      ['        if not game.paused then game.world:update(dt,game.harvesting) end\n',
        "        if not game.paused then game.world:update(dt,game.harvesting) end\n        if not game.paused and game.d.s.endless then require('Game/EndlessFlow').update(game,dt) end\n"],
      ['                local tool=Domain.config.tools[i].id\n',
        "                local tool=game.d.s.endless and require('Game/EndlessFlow').slotTool(game,i) or Domain.config.tools[i].id\n"],
      ["                if game.d.s.owned[tool] then game.d.s.tool=tool;game.world:setTool();game.views:render() else game.views:open('tools') end\n",
        "                if game.d.s.owned[tool] then game.d.s.tool=tool;game.world:setTool();game.views:render() elseif not game.d.s.endless then game.views:open('tools') end\n"],
      ["    if not game.ads.busy and input:GetKeyPress(KEY_TAB) and (not game.paused or game.views.page=='upgrade') then game.views:open(game.paused and 'hud' or 'upgrade') end\n",
        "    if not game.ads.busy and input:GetKeyPress(KEY_TAB) and (not game.paused or game.views.page=='upgrade' or game.views.page=='endless_panel') then game.views:open(game.paused and 'hud' or (game.d.s.endless and 'endless_panel' or 'upgrade')) end\n"],
    ],
  },
  {
    file: 'Game/World.lua',
    edits: [
      ["    if zi>1 then\n        self:asset('M11_totem'",
        "    if zi>1 and not self.d.s.endless then\n        self:asset('M11_totem'"],
      ['    self.timer=1\n    self:refreshRoots()\nend\n',
        "    self.timer=1\n    if self.d.s.endless then require('Game/EndlessWorld').build(self) end\n    self:refreshRoots()\nend\n"],
      ["    self.toolNode.rotation=tool=='hands' and Quaternion(35,-25,75) or tool=='fork' and Quaternion(55,-30,-8) or Quaternion(5,155,0)\nend\n",
        "    self.toolNode.rotation=tool=='hands' and Quaternion(35,-25,75) or tool=='fork' and Quaternion(55,-30,-8) or Quaternion(5,155,0)\n    if self.d.s.endless then require('Game/EndlessWeapons').setTool(self) end\nend\n"],
      ["    local target=self:target()\n    if target and target.kind=='living' then self.livingGame:hit(target.actor);return true end\n",
        "    local target=self:target()\n    if self.d.s.endless and require('Game/EndlessWeapons').harvest(self,tool,target) then return true end\n    if target and target.kind=='living' then self.livingGame:hit(target.actor);return true end\n"],
      ["    if tool~='hands' then self.supplies:blast(x,z,radius,1) end\n",
        "    if self.d.s.endless then require('Game/EndlessWorld').area(self,tool,x,z,radius,yaw) end\n    if tool~='hands' then self.supplies:blast(x,z,radius,1) end\n"],
      ['function W:blast(x,z,radius,power)\n    self.supplies:blast(x,z,radius,power)\n',
        "function W:blast(x,z,radius,power)\n    self.supplies:blast(x,z,radius,power)\n    if self.d.s.endless then require('Game/EndlessWorld').blast(self,x,z,radius,power) end\n"],
    ],
  },
  {
    file: 'Game/Views.lua',
    edits: [
      ["    elseif self.page=='start_supply' then content=require('Game/StartSupply').page(self)\n",
        "    elseif self.page=='start_supply' then content=require('Game/StartSupply').page(self)\n    elseif self.page:sub(1,8)=='endless_' then content=require('Game/EndlessViews').page(self)\n"],
      // 单独一行插在非 HUD 页提前返回之前（不改上面开局补给已改过的那一行，保证 taptap-export 可重复执行）
      ["    self.toastLabel:SetText(self.toastTime>0 and (self.toastText or '') or (self.page=='hud' and self.g.world.message or ''))\n",
        "    self.toastLabel:SetText(self.toastTime>0 and (self.toastText or '') or (self.page=='hud' and self.g.world.message or ''))\n    if self.page~='hud' and self.g.d.s.endless then require('Game/EndlessViews').update(self) end\n"],
      ["    require('Game/BlastFX').hud(self)\n",
        "    require('Game/BlastFX').hud(self)\n    if self.g.d.s.endless then require('Game/EndlessHUD').frame(self,a,dt) end\n"],
      ['    TutorialView.update(self,a,guiding and TutorialRuntime.copy(g,root,target) or nil)\nend\n',
        "    TutorialView.update(self,a,guiding and TutorialRuntime.copy(g,root,target) or nil)\n    if s.endless then require('Game/EndlessHUD').tick(self,a) end\nend\n"],
      ['function V:pause()\n',
        "function V:pause()\n    if self.g.d.s.endless then return require('Game/EndlessViews').pause(self) end\n"],
      ["local text=({hands='拔取',fork='翻土',vacuum='吸取',launcher='发射'})[s.tool]",
        "local text=({hands='拔取',fork='翻土',vacuum='吸取',launcher='发射'})[s.tool] or '开动'"],
    ],
  },
  {
    file: 'Game/MobileHUD.lua',
    edits: [
      ["        controls[#controls+1]=F.row(shortcuts,{id='hud_shortcuts',",
        "        if g.d.s.endless then shortcuts=require('Game/EndlessHUD').shortcuts(v,header) end\n        controls[#controls+1]=F.row(shortcuts,{id='hud_shortcuts',"],
      ["    place('tools',F.row(toolList,{gap=4*u,pointerEvents='box-none'}))\n",
        "    if g.d.s.endless and not editing then toolList=require('Game/EndlessHUD').toolList(v,tr) end\n    place('tools',F.row(toolList,{gap=4*u,pointerEvents='box-none'}))\n"],
      ["    children[#children+1]=UI.Panel{position='absolute',left=area.x*u,top=area.y*u,width=area.w*u,height=area.h*u,pointerEvents='box-none',children=controls}\n",
        "    if g.d.s.endless and not editing then require('Game/EndlessHUD').make(v,controls,area,u) end\n    children[#children+1]=UI.Panel{position='absolute',left=area.x*u,top=area.y*u,width=area.w*u,height=area.h*u,pointerEvents='box-none',children=controls}\n"],
    ],
  },
  {
    file: 'Game/ProgressView.lua',
    edits: [
      ['saved,actions,bottom}}', "saved,actions,require('Game/EndlessViews').menuRow(v),bottom}}"],
    ],
  },
  // ---------------------------------------------------------------- 5. 无尽模式的 4 个视频广告位（2026-12-11 在 GameAlgo 登记）
  // 与烧草（大海捞针）海草塔的 4 个视频位一一对应；EndlessFlow.PLACEMENTS 按入口传 key。TapTap 报表按 ID 分开统计，
  // 233 的百度统计 shim 按这张表反查名字（radish-233.mjs 只改了地址和密钥两行，不碰这里）。
  {
    file: 'Game/MonitoringConfig.lua',
    edits: [
      ['        boom_supply="gap_c4deaf9308444c5fa5520196d2e90926",\n',
        '        boom_supply="gap_c4deaf9308444c5fa5520196d2e90926",\n' +
        '        endless_supply="gap_a815066a480e46c7a7f37a62bcead1c8", -- 萝卜王·工具补给\n' +
        '        endless_weapon="gap_6babbf7851564f8aaa7fb51891731d55", -- 萝卜王·神器解锁\n' +
        '        endless_ticket="gap_2b70b21667f14264a50efb983a59e3b4", -- 萝卜王·免费升级\n' +
        '        endless_revive="gap_c1b342a766454a9f84566d87c276e454", -- 萝卜王·拽回\n'],
    ],
  },
  // ---------------------------------------------------------------- 6. 全游戏界面改版（2026-12-11，用户：界面太乱太丑，整个游戏一起优化）
  // 外观全部在新脚本 Game/Theme.lua；这里只在原版文件末尾各加一行挂上去（不动任何页面里的行，233 补丁照常对得上）。
  {
    file: 'Game/FarmUI.lua',
    edits: [
      ['end\nreturn F\n', "end\nrequire('Game/Theme').farm(F) -- 界面主题：配色、卡片、按钮、金币胶囊\nreturn F\n"],
    ],
  },
  {
    file: 'Game/Views.lua',
    edits: [
      ['end\nreturn V\n', "end\nrequire('Game/Theme').views(V) -- 界面主题：页面外框、提示条位置\nreturn V\n"],
    ],
  },
  {
    file: 'Game/RewardUI.lua',
    edits: [
      ['end\nreturn E\n', "end\nrequire('Game/Theme').reward(E) -- 界面主题：激励视频按钮只留一个红点\nreturn E\n"],
    ],
  },
  // ---------------------------------------------------------------- 7. 移动端主页 + 走进出售站自动出售（2026-12-11）
  {
    file: 'Game/ProgressView.lua',
    edits: [
      ["    local mode=s.mode;local area=require('Game/MobileHUD').viewport(true)\n",
        "    local mode=s.mode;local area=require('Game/MobileHUD').viewport(true)\n" +
        "    -- 矮屏（手机横屏）放不下整页（2026-12-11，用户：移动端主页按钮太大、显示不全）：最底一行「新游戏」并进存档行，\n" +
        "    -- 按钮、行高、间距按可用高度收小（矮屏最多 0.9 倍，最小 0.7 倍），文字字号不变（无尽那一行从 v.menuFit 读同一比例）。\n" +
        "    -- 298 / 342 = 并行后 / 原版各行设计高度之和（含行距），\n" +
        "    -- 48 = 不随比例变的部分（玩法说明一行字、233 的称号标签 28 + 行距、余量）。\n" +
        "    local unit=u;local spare=area.h-16-48\n" +
        "    local merge=area.h<420 or spare<342;local fit=merge and math.max(.7,math.min(area.h<420 and .9 or 1,spare/298)) or 1\n" +
        "    u=u*fit;v.menuFit=fit\n"],
      ["    local panel=UI.Panel{width=math.min(740,area.w-32)*u,maxHeight=(area.h-16)*u,gap=6*u,padding=8*u,\n",
        "    if merge then -- 「新游戏」挪到存档行末尾，最底一行隐藏（「两种玩法独立存档」那句说明不显示）\n" +
        "        local list=bottom:GetChildren();local newGame=list[#list]\n" +
        "        bottom:RemoveChild(newGame);newGame:SetStyle({height=32*u,paddingHorizontal=12*u});saved:AddChild(newGame);bottom:SetVisible(false)\n" +
        "    end\n" +
        "    local panel=UI.Panel{width=math.min(740,area.w-32)*unit,maxHeight=(area.h-16)*unit,gap=6*u,padding=8*u,\n"],
    ],
  },
  {
    file: 'main.lua',
    edits: [
      // 互动按钮的出售段抽成 game:sellAt，自动出售也走它（金币、飞萝卜动画、收据、存档、试用奖励都和点按钮一样）
      ['        local soldItems=d.s.inventory\n' +
        '        local n,coins=d:sell(false)\n' +
        '        if d:carriedBox() then\n' +
        '            local boxCount,boxCoins=d:sellCarriedBox();n=n+boxCount;coins=coins+boxCoins;self.world:setTool()\n' +
        '        end\n' +
        "        if n==0 then v:toast('背包是空的，先去采集萝卜');return end\n" +
        '        self.world:animateSale(soldItems,t);self.ads:grantTrial();self:save()\n' +
        '        self.ads:clearSale()\n' +
        '        v.saleReceipt={count=n,coins=coins,remaining=1.5}\n',
        "        if not self:sellAt(t) then v:toast('背包是空的，先去采集萝卜') end\n"],
      ['function game:interact(allowLiving)\n',
        '-- 出售（2026-12-11）：互动按钮和「走进出售区自动出售」共用；背包 + 搬着的箱子一起卖，没东西可卖返回 false\n' +
        'function game:sellAt(t)\n' +
        '    local d=self.d;local v=self.views\n' +
        '    local soldItems=d.s.inventory\n' +
        '    local n,coins=d:sell(false)\n' +
        '    if d:carriedBox() then\n' +
        '        local boxCount,boxCoins=d:sellCarriedBox();n=n+boxCount;coins=coins+boxCoins;self.world:setTool()\n' +
        '    end\n' +
        '    if n==0 then return false end\n' +
        '    self.world:animateSale(soldItems,t);self.ads:grantTrial();self:save()\n' +
        '    self.ads:clearSale()\n' +
        '    v.saleReceipt={count=n,coins=coins,remaining=1.5}\n' +
        '    return true\n' +
        'end\n' +
        '-- 走进出售区自动出售（2026-12-11，用户：走进出售站直接卖，出售处大一点）：人在已启用出售站的自动出售范围内\n' +
        '-- （入口 5 米、田间 5.5 米，比点按钮的 4.5 米大；出生点 (0,3) 离入口出售点 5.2 米，保持在范围外），背包有萝卜或搬着箱子\n' +
        '-- 就卖；两次至少隔 1 秒（站在里面边拾边卖时\n' +
        '-- 不连发动画和存档）。只在 HUD 里、没暂停时卖；无尽模式没有出售站，不受影响。\n' +
        'game.autoSellRadius={sell=5,station=5.5}\n' +
        'function game:autoSell(dt)\n' +
        '    self.autoSellWait=math.max(0,(self.autoSellWait or 0)-dt)\n' +
        '    local d=self.d;local s=d.s\n' +
        "    if self.autoSellWait>0 or self.paused or self.views.page~='hud' or (#s.inventory==0 and not d:carriedBox()) then return end\n" +
        '    local p=self.player.node.position\n' +
        '    for _,t in ipairs(self.world.interactions or {}) do\n' +
        "        local active=t.kind=='sell' or (t.kind=='station' and s.zones[s.zone].stations[tostring(t.slot)])\n" +
        '        if active and (t.x-p.x)^2+(t.z-p.z)^2<=self.autoSellRadius[t.kind]^2 then\n' +
        '            if self:sellAt(t) then self.autoSellWait=1 end\n' +
        '            return\n' +
        '        end\n' +
        '    end\n' +
        'end\n' +
        'function game:interact(allowLiving)\n'],
      ["        if not game.paused and game.d.s.endless then require('Game/EndlessFlow').update(game,dt) end\n",
        "        if not game.paused and game.d.s.endless then require('Game/EndlessFlow').update(game,dt) end\n" +
        '        if not game.paused then game:autoSell(dt) end\n'],
    ],
  },
  {
    file: 'Game/World.lua',
    edits: [
      ["    self.station=self:asset('M10_station',nil,Vector3(-5,0,0))\n",
        "    self.station=self:asset('M10_station',nil,Vector3(-5,0,0),1.35) -- 出售站放大 1.35 倍（2026-12-11，用户：出售处大一点）\n"],
    ],
  },
  {
    file: 'Game/Views.lua',
    edits: [
      ["'背包是空的，采集后回来出售'", "'背包是空的 · 带着萝卜走过来自动出售'"],
    ],
  },
  {
    file: 'Game/Tutorial.lua',
    edits: [
      ["'走近出售站，不必瞄准它。出现绿色出售按钮后点击，背包里的萝卜就会换成金币。'",
        "'带着萝卜走到出售站旁边就会自动出售，不用瞄准也不用点按钮，背包里的萝卜直接换成金币。'"],
      ["if o.atSale then tip='已到达 · 点击绿色出售按钮';focus='interact' end",
        "if o.atSale then tip='已到达 · 自动出售中';focus='' end"],
      ["tip=o.atSale and '点击绿色出售按钮' or (o.saleDirection or '走近田地入口左侧的出售站')\n                focus=o.atSale and 'interact' or 'joystick'\n",
        "tip=o.atSale and '已到达 · 自动出售中' or (o.saleDirection or '走到田地入口左侧的出售站，自动出售')\n                focus=o.atSale and '' or 'joystick'\n"],
      ["detail='点击出售，继续攒进度' end;tip=o.atSale and '点击绿色出售按钮' or (o.saleDirection or '出售站在田地入口左侧');focus=o.atSale and 'interact' or 'joystick' end",
        "detail='走进出售站自动出售，继续攒进度' end;tip=o.atSale and '已到达 · 自动出售中' or (o.saleDirection or '出售站在田地入口左侧');focus=o.atSale and '' or 'joystick' end"],
    ],
  },
]
