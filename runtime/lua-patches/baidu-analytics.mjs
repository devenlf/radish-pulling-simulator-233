// 233：数据统计改用百度统计（233 没有 TapTap 的 GameAlgo）。
// 原版 Game/Monitoring.lua 原样保留（里程碑、田地开始/结束、广告结果、存档异常的调用时机与去重都不变），
// 只把它的上报端从 sdk.GameAlgo 换成 runtime/shim/baidu_monitor.lua（→ shim/analytics.lua → 宿主 Analytics.ts）。
// MonitoringConfig 保持 enabled=true（radish-233.mjs 只清空 GameAlgo 地址和密钥），所以 Init 会照常建立 client；
// 纯 Lua 规则测试与运行时验收（testMode）里原版本来就不上报。
// 另外 showReward 在拉起视频后多报一次“请求”（是否成功拉起），看哪个点位点得多、有多少没拉起来；
// 返回值、回调和原版完全一样。
export default [
  {
    file: 'Game/Monitoring.lua',
    edits: [
      ["        local client=require('sdk.GameAlgo')\n",
        "        local client=require('shim.baidu_monitor') -- 233：上报百度统计\n"],
      { from: 'function M:showReward(show,callback,placement)\n',
        through: '        callback(result)\n    end)\nend\n',
        replace: `function M:showReward(show,callback,placement)
    local reported=false
    local started=show(function(result)
        -- Only the real SDK callback reaches here. Synthetic failure/timeout does not.
        if not reported then reported=true;pcall(self.adClosed,self,placement,result) end
        callback(result)
    end)
    self:call('TrackAdRequest',placement,started==true) -- 233：百度统计记录看广告请求（是否成功拉起）
    return started
end
` },
    ],
  },
]
