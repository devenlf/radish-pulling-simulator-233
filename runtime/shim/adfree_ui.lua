-- 233：¥4.9 永久免广告卡（拔萝卜）。卡片放在丰收福利页（爆爽 / 经典）最上面和设置页最上面，
-- 卡片里直接购买（FarmUI 原版卡片与按钮样式）。购买与状态见 shim/adfree.lua；开卡后所有激励视频入口
-- 点一下直接领取（宿主直接回“完整观看”），原版的档位、冷却、次数规则不变。
local UI = require('urhox-libs/UI')
local F = require('Game/FarmUI')
local AdFree = require('shim.adfree')

local M = {}

local function key(info)
    return tostring(info.status) .. tostring(info.owned) .. tostring(info.pending) .. tostring(info.recovery)
end

local function refreshCard(c, info)
    local text, enabled = AdFree.ButtonText(info)
    c.button:SetText(text)
    c.button:SetDisabled(not enabled)
    local text = c.message or (AdFree.Plain(info) and '' or AdFree.Status(info))
    c.status:SetText(text)
    c.status:SetVisible(text ~= '')
    c.status:SetFontColor(info.owned and F.green or F.muted)
end

--- 页面里的卡片；source：'rewards' / 'settings'
function M.card(v, source)
    local u = F.unit()
    v.adFreeCards = v.adFreeCards or {}
    local c = { source = source }
    c.status = F.label('', 12, { id = 'adfree-status-' .. source, fontColor = F.muted, width = '100%', whiteSpace = 'normal' })
    c.button = F.button('', function() M.buy(v, c) end, { id = 'adfree-buy-' .. source, width = 132 * u, height = 46 * u, fontSize = 16 * u })
    c.root = F.card({
        F.row({ F.icon('chest', 40), UI.Panel { flexGrow = 1, flexBasis = 0, minWidth = 0, gap = 3 * u, children = {
            F.row({ F.label(AdFree.NAME, 19), F.label(AdFree.PRICE, 19, { fontColor = F.orange }) }, { gap = 8 * u }),
            F.label('激励视频奖励点一下直接领取，无需等待播放；一次购买永久有效。', 12,
                { fontColor = F.muted, width = '100%', whiteSpace = 'normal' }) } }, c.button }),
        c.status,
    }, { id = 'adfree-card-' .. source, gap = 6 * u, borderColor = { 231, 169, 57, 255 }, borderWidth = 2 * u,
        backgroundGradient = { from = { 255, 250, 232, 255 }, to = { 255, 238, 196, 255 } } })
    v.adFreeCards[source] = c
    refreshCard(c, AdFree.Info())
    return c.root
end

function M.buy(v, c)
    local info = AdFree.Info()
    local _, enabled = AdFree.ButtonText(info)
    if not enabled then return end
    c.message = nil
    require('shim.analytics').IapSource(c.source) -- 百度统计：iap_flow 的入口（rewards / settings）
    AdFree.Buy(function(result)
        c.message = result.message ~= '' and result.message or nil
        if result.kind == 'success' or result.kind == 'owned' then
            v:toast('已开通' .. AdFree.NAME .. '，激励视频奖励点一下直接领取')
            if v.g and v.g.ads then v.g.ads.revision = (v.g.ads.revision or 0) + 1 end -- 让福利入口重新判定
            v:render()
            return
        end
        refreshCard(c, AdFree.Info())
    end)
    refreshCard(c, AdFree.Info())
end

-- 每帧（main.lua）：卡片在当前页时跟随 233 登录 / 支付状态刷新
local timer = 0
function M.update(g, dt)
    timer = timer + (dt or 0)
    if timer < 0.25 then return end
    timer = 0
    local v = g and g.views
    if not v or not v.adFreeCards then return end
    local info = AdFree.Info()
    local k = key(info)
    if k == v.adFreeKey then return end
    v.adFreeKey = k
    for _, c in pairs(v.adFreeCards) do pcall(refreshCard, c, info) end
end

return M
