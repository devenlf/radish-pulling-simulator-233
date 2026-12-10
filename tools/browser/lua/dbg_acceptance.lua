-- 仅测试包：原版 Tests/acceptance.lua 的确定化包装。
-- 第 130 帧原版断言“发射器产生炮弹”，但第 120 帧刚随机刷出的活萝卜可能正好在准星下（W:harvest 先打活萝卜、
-- 不发射）。这里只在那一帧把活萝卜目标屏蔽掉，并打印诊断，其余逐帧照原脚本执行，好继续验证移动/跳跃/二段跳。
require('Tests/acceptance')
local orig=CarrotAcceptanceUpdate
local f=0
function CarrotAcceptanceUpdate(e,d)
    f=f+1
    local g=CarrotGame;local w=g.world
    local saved
    if f==130 then
        local lt=w.livingGame:target()
        print('DBG130 livingTarget='..tostring(lt and lt.actor and lt.actor.state)..' (masked for this frame)')
        saved=w.livingGame.target;w.livingGame.target=function() return nil end
    end
    local ok,err=pcall(orig,e,d)
    if saved then w.livingGame.target=saved;print('DBG130 projectiles='..#w.projectiles) end
    if f==165 or f==175 or f==185 then
        local p=g.player.node.position
        print(string.format('DBG%d pos=%.3f %.3f %.3f onGround=%s jumps=%s',f,p.x,p.y,p.z,tostring(g.player.controller:OnGround()),tostring(g.player.jumps)))
    end
    if not ok then error(err,0) end
end
