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
]
