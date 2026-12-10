// 拔萝卜 233 版对原版脚本的文本补丁（原版目录只读，打包时由 tools/pack-lua.mjs 应用）。
// 编辑写法（pack-lua 逐条校验，原版改动后对不上就中止打包，避免补丁悄悄失效）：
//   [原文, 替换]                     原文在目标文件里必须恰好出现一次
//   { from, through, replace }       从 from 起到 through 止（含）整段替换；两端各自必须恰好出现一次
//   { file, remove: true }           该脚本不打进包（游戏里已无引用）
//
// 1. 不向 TapTap/GameAlgo 发任何请求：去掉包内的上报地址与凭据。原版 Monitoring 的上报端换成百度统计
//    （runtime/lua-patches/baidu-analytics.mjs → runtime/shim/baidu_monitor.lua），所以 enabled 保持 true。
// 2. 排行榜改为本机“战绩”（233 没有排行榜接口；用户要求改成自己的成绩记录 + 称号墙，设计稿 docs/design/战绩与称号墙.md）：
//    - 入口：主页标题栏、暂停菜单、HUD 顶栏原“排行榜”按钮原位置、原样式改名“战绩”（id open_records / pause_records /
//      hud_records），打开 Views 的 records 页（runtime/shim/records/view.lua：我的成绩 + 称号墙）。
//      暂停菜单 9 个按钮（不支持广告时 8 个）两列排，个数为奇数时最后一个占满整行。主页标题下方显示佩戴的称号。
//    - 数据与称号：runtime/shim/records/records.lua（存档 carrot_records_v1_*.json，与模式存档分开）、titles.lua（61 个）。
//      main.lua 启动时 Records.install(game) 包装原版类方法只计数；每帧 Records.tick；退出时落盘。
//    - 原排行榜页 ProgressView.ranks（含昵称输入/保存昵称/刷新）整段删除；main.lua 的 openLeaderboard/refreshLeaderboard/
//      renameRank、榜单对象创建、每 60 秒同步、退出时关闭全部删除；Game/Leaderboard.lua 不再打包。
//    - 文字：“两种玩法独立存档、独立排行”“昵称、最高成绩…保留”“奖励不增加排行榜出售数量”等改写。
//    - 因此游戏里没有玩家文字输入（敏感词能力记为 not-needed），也不发任何云端/排行榜请求。
// 4. ¥4.9 永久免广告卡（233 内购，本地发货；宿主 assets/scripts/platform/Iap.ts，Lua runtime/shim/adfree.lua、adfree_ui.lua）：
//    丰收福利页（爆爽 / 经典）和设置页最上面各一张卡片；开卡后宿主直接回“完整观看”，激励视频入口点一下直接领取，
//    原版档位 / 冷却 / 次数规则不变；“观看激励视频”类文案绘制时换成“免广告”。
// 3. 激励视频（对照 .233-agent/skills/iaa/SKILL.md）：
//    - 宿主确认支持（isAdSupport code 0 且 data 1）时才显示入口；不支持时隐藏主页/暂停/HUD 的“丰收福利/福利”
//      与升级页看广告行，免费流程不受影响。
//    - 播放按钮写明“观看激励视频”和看完得到什么（金币数/档位、60 秒狂热、补给名、背包免费扩容）。
//      主页/暂停/HUD 的“丰收福利/福利”只是打开福利页，福利页上的按钮与说明在播放前可见。
//    - 去掉原版 Lua 侧 180 秒广告超时（deadline），以宿主 Ads.ts 的结果为准（showAd 后 120 秒无回调判失败，
//      已开始播放后上限 10 分钟），避免真实广告（30 秒以上 + 尾页、点进落地页）晚到的 completed 被丢弃。
//    - 失败提示按宿主结果区分：dismissed（关闭/跳过）→“激励视频未看完”；failed/unavailable/请求没发出 →“暂不可用”。
//    - 播放期间静音（main.lua 音频更新传 0 音量），结束后恢复；暂停沿用原版（watch*/watchFrenzy/watchSupply 置 paused）。
//    入口与原版 placement 对照：
//      boom_boost      爆爽 · 丰收福利“观看激励视频 · 领 N 金币 + 档位”   RewardAds:watch()
//      classic_coins   经典 · 升级页“观看激励视频 · 领 N 金币”            RewardAds:watchUpgrade() → watch()
//      boom_boost      爆爽 · 升级页“观看激励视频 · 领 N 金币/免费扩容”   RewardAds:watchUpgrade()/watchInventory()
//      classic_coins   经典 · 升级页背包行“观看激励视频 · 免费扩容”       RewardAds:watchInventory()
//      classic_supply  经典 · 丰收福利“观看激励视频 · 开启60秒狂热”       RewardAds:watchFrenzy()
//      boom_supply     爆爽 · 丰收福利补给卡“观看激励视频 · 领取××补给”   RewardAds:watchSupply()
//    （原版 sale 页 prepareSale 在当前版本已无调用，不可达；文案也一并改写。）

export default [
  {
    file: 'Game/MonitoringConfig.lua',
    edits: [
      ['    baseUrl="https://game-algo-sdk.dictapis.cn",\n', '    baseUrl="",\n'],
      ['    gameKey="ga_live_48e5a72b779e490026b48a3073ec7b52a11c69b4fa88f7ee",\n', '    gameKey="",\n'],
    ],
  },
  // ---------------------------------------------------------------- 排行榜：整体移除
  { file: 'Game/Leaderboard.lua', remove: true },
  {
    file: 'main.lua',
    edits: [
      ["local Leaderboard=require('Game/Leaderboard')\n", "local Records=require('shim.records.records') -- 233：排行榜改为本机战绩与称号\n"],
      ['    if not self.saveFailed and self.boards and not self.d.s.sharedTutorial then self.boards[self.d.s.mode]:record(self.d) end\n', ''],
      { from: 'function game:openLeaderboard(mode,back)\n',
        through: '    self.rankNameError=err;self.boards.boom:changed();return ok\nend\n',
        replace: "function game:openRecords(back) -- 233：战绩页（我的成绩 + 称号墙）\n    self.views.recordsBack=back or 'main';self.views:open('records')\nend\n" },
      // 战绩：先包装原版类方法、读出战绩（主页第一次渲染就能显示佩戴的称号），再创建界面
      ['    game.views=Views.new(game)\n', '    Records.install(game) -- 233：本机战绩与称号（只计数，不改原版结果）\n    game.views=Views.new(game)\n'],
      { from: '    game.boards={}\n', through: 'nicknames=GetUserNickname}\n    end\n', replace: '' },
      { from: '    for _,board in pairs(game.boards) do board:update(dt) end\n',
        through: "            if board.pendingScore or (board.spec.id=='classic' and game.profile.data.namePending) then board:sync() end\n        end\n    end\n",
        replace: "    Records.tick(game,dt) -- 233：战绩计时、每秒判定称号、获得提示\n    require('shim.adfree_ui').update(game,dt) -- 233：免广告卡卡片跟随登录 / 支付状态\n" },
      ['    for _,board in pairs(game.boards or {}) do board:close() end\n', '    Records.save()\n'],
      // 激励视频播放期间静音（音乐与音效都为 0），结束后下一帧恢复
      ['    game.audio:update(game.d.s.settings,game.paused,dt)\n',
        '    game.audio:update(game.ads.busy and {sound=0,music=0} or game.d.s.settings,game.paused,dt) -- 233：激励视频播放中静音\n'],
    ],
  },
  {
    file: 'Game/ProgressView.lua',
    edits: [
      // 主页标题栏：原“排行榜”按钮原位置改名“战绩”；标题下方显示佩戴的称号
      ["F.button('排行榜',function() g:openLeaderboard(mode,'main') end,{id='open_leaderboard',skin='cream',height=44*u,fontSize=14*u}),\n        F.button('设置'",
        "F.button('战绩',function() g:openRecords('main') end,{id='open_records',skin='cream',height=44*u,fontSize=14*u}),\n        F.button('设置'"],
      ['children={header,F.row(choices),', "children={header,require('shim.records.view').chip(),F.row(choices),"],
      // 主页“丰收福利”：宿主支持激励视频才显示
      ["        RewardUI.button(v,'丰收福利',function() v.rewardBack='main';v:open('rewards') end,\n",
        "        g.ads:supported() and RewardUI.button(v,'丰收福利',function() v.rewardBack='main';v:open('rewards') end,\n"],
      ["ready=function() return RewardUI.available(v) end})})\n    local bottom=",
        "ready=function() return RewardUI.available(v) end}) or nil})\n    local bottom="],
      ["F.label('两种玩法独立存档、独立排行',12,", "F.label('两种玩法独立存档、互不影响',12,"],
      // ¥4.9 永久免广告卡（shim/adfree_ui.lua）：丰收福利页（爆爽 / 经典）最上面一张卡片
      ['    local content={v.rewardBalance}\n', "    local content={v.rewardBalance,require('shim.adfree_ui').card(v,'rewards')}\n"],
      ['    local content={v.rewardBalance,hero,', "    local content={v.rewardBalance,require('shim.adfree_ui').card(v,'rewards'),hero,"],
      ['昵称、最高成绩与已解锁广告奖励保留。', '战绩、称号与已解锁的福利奖励保留。'],
      // 排行榜页整段删除；页面刷新改为战绩页
      { from: 'function M.ranks(v)\n',
        through: "    return v:frame('收获排行榜',{},v.boardBack or 'main',{body=body,width=760,noCoins=true})\nend\n", replace: '' },
      { from: "    if v.page=='leaderboard' then\n", through: "    elseif v.page=='rewards' then\n",
        replace: "    if v.page=='records' then require('shim.records.view').update(v)\n    elseif v.page=='rewards' then\n" },
      // 福利页文案：写明观看激励视频与奖励
      ["or '完整看 1 次广告')", "or '完整观看 1 次激励视频')"],
      ["or '奖励不增加排行榜出售数量'))", "or '奖励不计入出售数量'))"],
      ["('看广告领 '..q.coins..' 金币'..(q.next and ' + '..q.next.name or ''))",
        "('观看激励视频 · 领 '..q.coins..' 金币'..(q.next and ' + '..q.next.name or ''))"],
      ['达到出售目标后，完整观看广告领取下一档。', '达到出售目标后，完整观看激励视频领取下一档。'],
      ["RewardUI.button(v,'看广告 · 开启60秒狂热',function()", "RewardUI.button(v,'观看激励视频 · 开启60秒狂热',function()"],
      ["or '看广告 · 开启60秒狂热')\n", "or '观看激励视频 · 开启60秒狂热')\n"],
      ["'  ·  完整观看领取奖励'", "'  ·  看完激励视频即可领取'"],
    ],
  },
  {
    file: 'Game/Views.lua',
    edits: [
      ['---@field rankInput TextField\n', ''],
      // 暂停菜单：原“排行榜”原位置改名“战绩”；不支持激励视频时去掉“丰收福利”；按钮个数为奇数时最后一个占满一行，不留空位
      ["        {'排行榜','cream',function() self.g:openLeaderboard(self.g.d.s.mode,'pause') end,'pause_rank'},\n",
        "        {'战绩','cream',function() self.g:openRecords('pause') end,'pause_records'},\n"],
      ['    local buttons={}\n    for _,a in ipairs(actions) do\n',
        '    if not self.g.ads:supported() then table.remove(actions,2) end\n    local buttons={}\n    for i,a in ipairs(actions) do\n'],
      ["            or button(a[1],a[3],{id=a[4],skin=a[2],width='48%',height=50*u})\n",
        "            or button(a[1],a[3],{id=a[4],skin=a[2],width=(i==#actions and #actions%2==1) and '100%' or '48%',height=50*u})\n"],
      // ¥4.9 永久免广告卡：设置页最上面一张卡片（暂停菜单 → 设置）
      ["    table.insert(content,1,card({label('辅助提示',20),label('简洁：首次展开后收起；关闭后仍保留操作按钮和重要反馈',12,{fontColor=F.muted,width='100%',whiteSpace='normal'}),row(hintButtons)}))\n",
        "    table.insert(content,1,card({label('辅助提示',20),label('简洁：首次展开后收起；关闭后仍保留操作按钮和重要反馈',12,{fontColor=F.muted,width='100%',whiteSpace='normal'}),row(hintButtons)}))\n    table.insert(content,1,require('shim.adfree_ui').card(self,'settings')) -- 233：¥4.9 永久免广告卡\n"],
      ["    elseif self.page=='leaderboard' then content=ProgressView.ranks(self)\n",
        "    elseif self.page=='records' then content=require('shim.records.view').page(self)\n"],
      // 233 强制左右安全区各约 50，常见 844 宽手机的可用宽度只剩约 744，原版 <780 会切到“窄版”升级页（去掉每行图标、按钮变窄）。
      // 原版在无刘海手机上是 844 宽的完整版；阈值降到 700，让 233 版在常见机型上与原版一样显示行图标。
      ["local slim=area.w<780", "local slim=area.w<700"],
    ],
  },
  {
    file: 'Game/MobileHUD.lua',
    edits: [
      // HUD 顶栏：原“排行榜”原位置改名“战绩”；“福利”只在宿主支持激励视频时显示
      { from: "        if not g.d.s.sharedTutorial then\n            shortcuts[#shortcuts+1]=F.button('排行榜',",
        through: "{id='hud_rewards',skin='cream',width=header.rewards*u,height=44*u,fontSize=13*u,paddingHorizontal=0})\n        end\n",
        replace: `        if not g.d.s.sharedTutorial then -- 233：排行榜改为战绩；不支持激励视频时不显示福利
            shortcuts[#shortcuts+1]=F.button('战绩',function() g:openRecords('hud') end,
                {id='hud_records',skin='cream',width=header.rank*u,height=44*u,fontSize=(header.tiny and 12 or 13)*u,paddingHorizontal=0})
            if g.ads:supported() then -- 金色奖励按钮：开局补给没领完时为“补给”（runtime/shared，Game/StartSupply.lua）
                shortcuts[#shortcuts+1]=require('Game/StartSupply').hudButton(v,header)
            end
        end
` },
    ],
  },
  {
    file: 'Game/SupplyHUD.lua',
    edits: [
      ["    v.supplyOfferClaim=RewardUI.button(v,'看广告领取补给',function()\n",
        "    v.supplyOfferClaim=RewardUI.button(v,'观看激励视频 · 领取'..bundle.name,function()\n"],
      ["    local g=v.g;local _,_,available=S.offer(g.d);local wait=g.ads:cooldownRemaining()\n    v.supplyOfferClaim:SetText(g.ads.busy and '广告加载中…' or wait>0 and (wait..'秒后可领取补给') or '看广告领取补给')\n",
        "    local g=v.g;local _,bundle,available=S.offer(g.d);local wait=g.ads:cooldownRemaining()\n    v.supplyOfferClaim:SetText(g.ads.busy and '广告加载中…' or wait>0 and (wait..'秒后可领取补给') or ('观看激励视频 · 领取'..(bundle and bundle.name or '补给')))\n"],
    ],
  },
  {
    file: 'Game/CoinRewardView.lua',
    edits: [
      ["{id='upgrade_ad_'..id,width=184*u,height=48*u,fontSize=14*u,", "{id='upgrade_ad_'..id,width=204*u,height=48*u,fontSize=14*u,"],
      ["or q.freeUpgrade and '看广告 · 免费升一档' or ('看广告领 '..q.coins..' 金币'))",
        "or q.freeUpgrade and '观看激励视频 · 免费扩容' or ('观看激励视频 · 领 '..q.coins..' 金币'))"],
      ["('看广告 · 再领 '..q.coins..' 金币')", "('观看激励视频 · 再领 '..q.coins..' 金币')"],
    ],
  },
  // ---------------------------------------------------------------- 激励视频
  {
    file: 'Game/RewardAds.lua',
    edits: [
      ["    self.busy=false;self.status='';self.job=nil;self.revision=0\nend\n",
        `    self.busy=false;self.status='';self.job=nil;self.revision=0
end
-- 233：不设 Lua 侧广告超时（共用的 Game/StartSupply.lua 也按这个取 deadline）
A.luaDeadline=math.huge
-- 233：宿主确认支持激励视频才展示/允许看广告。确认可能晚于启动，所以只缓存“支持”。
-- 没有引擎的纯 Lua 规则测试（tests/*.lua，sdk 为 nil）与运行时验收（testMode）视为支持，保持原版规则。
function A:supported()
    if self.adSupported or self.g.testMode or sdk==nil then return true end
    local ok,yes=pcall(function() return sdk:IsRewardVideoAdSupported()==true end)
    self.adSupported=ok and yes==true
    return self.adSupported
end
-- 233：未发奖时的提示按宿主结果区分（shim 透传 Ads.ts 的结果到 msg）：
-- 'dismissed'（关闭/跳过）＝没看完；'failed'/'unavailable'/'busy'、请求没发出去＝暂不可用。
function A.failText(result,tail)
    if type(result)=='table' and result.success==true then return '奖励条件已变化，'..tail end
    if type(result)=='table' and result.msg=='dismissed' then return '激励视频未看完，'..tail end
    return '激励视频暂不可用，'..tail
end
`],
      ['    q.enabled=not s.sharedTutorial and not self.busy and not quotaReached',
        '    q.supported=self:supported()\n    q.enabled=q.supported and not s.sharedTutorial and not self.busy and not quotaReached'],
      ["    q.reason=self.busy and '广告播放中，请稍候' or",
        "    q.reason=not q.supported and '当前环境暂不支持' or self.busy and '广告播放中，请稍候' or"],
      ['    q.visible=not d.s.sharedTutorial and d.s.zone>1 and b~=nil and cost~=nil',
        '    q.visible=q.supported and not d.s.sharedTutorial and d.s.zone>1 and b~=nil and cost~=nil'],
      ['    q.visible=not d.s.sharedTutorial and d.s.zone>1 and q.nextCapacity~=nil',
        '    q.visible=q.supported and not d.s.sharedTutorial and d.s.zone>1 and q.nextCapacity~=nil'],
      ["    q.visible=d.s.mode=='classic' and not d.s.sharedTutorial and d.s.zone>1",
        "    q.visible=q.supported and d.s.mode=='classic' and not d.s.sharedTutorial and d.s.zone>1"],
      ['    if self.busy or self:cooldownRemaining()>0 or not available or offer.serial~=serial then return false end',
        '    if not self:supported() or self.busy or self:cooldownRemaining()>0 or not available or offer.serial~=serial then return false end'],
      // 去掉 Lua 侧 180 秒超时：deadline 设为无穷大（finish 里的 now<deadline 恒真，update 不再判超时）
      ["    local job={deadline=self.now()+180,done=false,wasPaused=self.g.paused,domain=domain};self.job=job;self.busy=true\n    if self.g.cancelHarvest then self.g:cancelHarvest() end\n    self.g.paused=true;self.lastTier=nil;self.status='正在加载狂热广告…'",
        "    local job={deadline=math.huge,done=false,wasPaused=self.g.paused,domain=domain};self.job=job;self.busy=true -- 233：不设 Lua 超时\n    if self.g.cancelHarvest then self.g:cancelHarvest() end\n    self.g.paused=true;self.lastTier=nil;self.status='正在加载狂热广告…'"],
      ["    local job={deadline=self.now()+180,done=false};self.job=job;self.busy=true\n    self.lastTier=nil;self.status='正在请求扩容广告…'",
        "    local job={deadline=math.huge,done=false};self.job=job;self.busy=true -- 233：不设 Lua 超时\n    self.lastTier=nil;self.status='正在请求扩容广告…'"],
      ["    local job={deadline=self.now()+180,done=false,wasPaused=self.g.paused,domain=domain};self.job=job;self.busy=true\n    if self.g.cancelHarvest then self.g:cancelHarvest() end\n    self.g.paused=true\n",
        "    local job={deadline=math.huge,done=false,wasPaused=self.g.paused,domain=domain};self.job=job;self.busy=true -- 233：不设 Lua 超时\n    if self.g.cancelHarvest then self.g:cancelHarvest() end\n    self.g.paused=true\n"],
      ["    local job={deadline=self.now()+180,done=false};self.job=job;self.busy=true\n    self.g:cancelHarvest()",
        "    local job={deadline=math.huge,done=false};self.job=job;self.busy=true -- 233：不设 Lua 超时\n    self.g:cancelHarvest()"],
      ['    if self.job and self.now()>=self.job.deadline then self.job.finish({success=false}) end\n',
        '    -- 233：deadline 恒为 math.huge，这里不会触发；广告超时由宿主 Ads.ts 判定（无回调 120 秒、播放中上限 10 分钟）\n    if self.job and self.now()>=self.job.deadline then self.job.finish({success=false}) end\n'],
      // 未发奖提示：没看完 / 暂不可用
      ["            self.status='广告未完成，狂热未消耗，可稍后重试'\n",
        "            self.status=A.failText(result,'狂热未开启，可稍后重试')\n"],
      ["        else self.status='扩容未完成，请稍后重试' end\n",
        "        else self.status=A.failText(result,'背包未扩容，可稍后重试') end\n"],
      ["        else self.status='广告未完成或暂不可用，请稍后重试' end\n",
        "        else self.status=A.failText(result,'未发放金币，可稍后重试');if self.g.d==domain and self.g.views then self.g.views:toast(self.status) end end\n"],
      ["        else self.status='广告未完成或暂不可用，补给已保留' end\n",
        "        else self.status=A.failText(result,'补给已保留，可稍后领取') end\n"],
    ],
  },
]
