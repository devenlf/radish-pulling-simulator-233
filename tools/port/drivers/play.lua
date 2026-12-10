-- 无头驱动：开始教程 → 前进 → 采集 → 打开各页面 → 存档
local function print(...) local t = {} for i = 1, select('#', ...) do t[i] = tostring((select(i, ...))) end io.stderr:write(table.concat(t, '\t') .. '\n') end
return function(api, frame)
    local g = CarrotGame
    if not g then return end
    if frame == 5 then g:startPlay(); print("DRV start page=" .. tostring(g.views.page)) end
    if frame == 10 then g.views:open('hud'); g.player.moveY = 1 end
    if frame == 60 then
        g.player.moveY = 0
        print("DRV pos " .. tostring(g.player.node.position))
        local ok = g.world:harvest(true)
        print("DRV harvest " .. tostring(ok) .. " inv=" .. #g.d.s.inventory)
    end
    if frame == 70 then for _, p in ipairs({ 'upgrade', 'tools', 'map', 'settings', 'pause', 'main', 'rewards', 'hud' }) do
        local ok, err = pcall(function() g.views:open(p) end)
        print("DRV page " .. p .. " " .. tostring(ok) .. " " .. tostring(err))
    end end
    -- 233 版已去掉排行榜：不应再有 openLeaderboard / boards
    if frame == 80 then print("DRV no leaderboard " .. tostring(g.openLeaderboard == nil and g.boards == nil)) end
    if frame == 90 then print("DRV save " .. tostring(g:save())); print("DRV ads supported " .. tostring(g.ads:supported())) end
end
