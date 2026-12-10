-- 仅测试包：Maker 验证器（--validate-test）的最小替身，供依赖全局 V 的原版验收脚本使用。
-- V.atFrame(n, fn) 在第 n 帧（游戏 Update 之后）调用；V.assert 失败即报错；V.finish 打印结束标记。
local V = { frame = 0, frames = {} }
_G.V = V
function V.atFrame(n, fn) V.frames[n] = V.frames[n] or {}; table.insert(V.frames[n], fn) end
function V.assert(ok, msg) if not ok then error('V.assert: ' .. tostring(msg), 2) end end
function V.finish() print('V_FINISH') end
return function(target)
    require('main')
    require('Tests/' .. target)
    local start = Start
    function Start()
        start()
        SubscribeToEvent('Update', '__VHarnessUpdate')
    end
    function __VHarnessUpdate(eventType, eventData)
        HandleUpdate(eventType, eventData)
        V.frame = V.frame + 1
        for _, fn in ipairs(V.frames[V.frame] or {}) do
            local ok, err = xpcall(fn, debug.traceback)
            if not ok then print('V_ERROR frame ' .. V.frame .. ': ' .. tostring(err)) end
        end
    end
end
