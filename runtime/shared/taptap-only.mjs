// 只用于 TapTap 版的改动：这些行在 233 版里已被 runtime/lua-patches/radish-233.mjs 整段改写
// （233 把“排行榜”改成“战绩”，并在宿主不支持激励视频时隐藏“福利”），233 那边在自己的补丁里调用同一个函数。
//
// HUD 顶栏“福利”改为金色奖励按钮（Game/StartSupply.hudButton）：开局补给没领完时显示“补给”并打开补给页，
// 领完后恢复为“福利”打开丰收福利页。
export default [
  // GameAlgo 上报的游戏版本（原版一直写着 1.0.13）：跟 TapTap Maker 提审版本走（233 上报走百度统计，不用这个字段）
  {
    file: 'Game/MonitoringConfig.lua',
    edits: [
      ['    appVersion="1.0.13",\n', '    appVersion="1.0.30",\n'],
    ],
  },
  {
    file: 'Game/MobileHUD.lua',
    edits: [
      ["            shortcuts[#shortcuts+1]=F.button('福利',function() g:openRewards('hud') end,\n                {id='hud_rewards',skin='cream',width=header.rewards*u,height=44*u,fontSize=13*u,paddingHorizontal=0})\n",
        "            shortcuts[#shortcuts+1]=require('Game/StartSupply').hudButton(v,header)\n"],
    ],
  },
]
