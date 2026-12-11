-- 无尽模式数值模拟（M1「数值模拟」）：按关推进一整局，比较两类玩家打萝卜王的用时 / 逃跑时间。
--   A = 看视频的玩家：第 1 关领旋耕；每关领免费券；宝箱神器开出就解锁；王逃跑会拽回
--   B = 不看视频的玩家：只有草叉 / 金币买的榴弹器；券只来自打王
-- 用法（.cache/patched-src 或 Maker 工程根目录）：lua5.4 <本文件> [关数=40]
-- 模型假设（都写在下面的常数里，调参时一起看）：
--   萝卜密度 1/0.38² 根/m²；玩家边走边拔，收割时间占 70%；丰收关拔到 85% 再走；
--   打王有效输出 = 工具单体 DPS × 命中率（近身 / 带状 0.55，准星类 0.65，炮类 0.75）；
--   萝卜王吃萝卜：平均每秒回 0.25%（吃一根回 1%，约 4 秒一根）；分身阶段真身每秒回 1%，玩家先花时间清分身。
package.path='scripts/?.lua;'..package.path
local C=require('Game/EndlessConfig')
local Run=require('Game/EndlessRun')
local branches=require('Game/Domain').branches
local LEVELS=tonumber(arg and arg[1]) or 40
local DENSITY=1/(.38*.38);local HARVEST_UPTIME=.7;local CLEAR=.85
-- 走路上限：边走边拔，新萝卜进入作用区的速度 = 移动速度 × 作用宽度 × 密度（冲刺 70% 的时间）
local function speed(run) local b=branches.sprint;return .7*b.values[math.min(#b.values,run.levels.sprint or 1)]+.3*3.5 end
local function walkCap(run,width) return speed(run)*width*DENSITY end
local HEAL_PER_S=.0025

local function val(run,id) local b=branches[id];return b.values[math.min(#b.values,run.levels[id] or 1)] end
-- 一根萝卜平均要打几下（短 30% / 长 longWeight% / 其余普通，抗力 = ceil(土 × 长度系数)）
local function hits(spec,power)
    local tiers={{w=30,s=.55},{w=spec.longWeight,s=1.8},{w=100-30-spec.longWeight,s=1}}
    local n=0
    for _,t in ipairs(tiers) do n=n+t.w/100*math.ceil(math.max(1,math.ceil(spec.soil*t.s))/math.max(.01,power)) end
    return n
end
local function powerMul(run) return (1+C.byId.power.per*run:attr('power'))*(1+C.byId.overload.per*run:attr('overload')) end
-- 每种工具：收割速度（根/秒）与打王单体 DPS（拔力/秒，未乘命中率）
local function tools(run,spec)
    local out={};local pm=powerMul(run)
    do local p=val(run,'fork_power')*pm;local r=val(run,'fork_rate')
        local per=math.min(val(run,'fork_width')*val(run,'fork_length')*DENSITY,256)
        out.fork={harvest=math.min(per*r/hits(spec,p),walkCap(run,val(run,'fork_width'))),dps=p*r,uptime=.55} end
    if run.owned.launcher then
        local p=val(run,'launcher_power')*pm;local r=val(run,'launcher_rate')*val(run,'launcher_burst');local rad=val(run,'launcher_radius')
        out.launcher={harvest=math.min(math.pi*rad*rad*DENSITY,256)*r/hits(spec,p),dps=p*r,uptime=.75}
    end
    local W=C.weapons
    for id,lv in pairs(run.weapons) do
        local w=W[id];local o
        if id=='tiller' then local p=w.power(lv)*pm
            o={harvest=math.min(walkCap(run,w.width(lv)),w.cap/w.tick)/hits(spec,p),dps=p/w.tick,uptime=.55}
        elseif id=='cyclone' then local p=w.power(lv)*pm;local rad=w.radius(lv)
            o={harvest=math.min(walkCap(run,2*rad),w.cap/w.tick)/hits(spec,p),dps=p/w.tick,uptime=.65}
        elseif id=='railgun' then local p=w.power(lv)*pm;local rad=w.radius(lv);local n=1+(lv>=w.subFrom and 2/3 or 0)+(lv>=w.splitAt and 2 or 0)
            -- 副爆 / 分裂偏离落点，打王只算 30% 命中
            o={harvest=math.min(math.pi*rad*rad*DENSITY,w.cap)*n/w.cadence(lv)/hits(spec,p),
               dps=p*(1+(lv>=w.subFrom and w.subMul*2*.3 or 0)+(lv>=w.splitAt and w.splitMul*2*.3 or 0))/w.cadence(lv),uptime=.75}
        elseif id=='bunny' then local p=w.power(lv)*pm;local rad=w.radius(lv);local n=w.count(lv)
            -- 落地刨坑 + 追咬（每只追 2.5 秒，平均同时 ~2 只在咬）
            o={harvest=math.min(math.pi*rad*rad*DENSITY,w.cap)*n/w.cadence(lv)/hits(spec,p),
               dps=(p*n+w.bite(lv)*pm/w.biteTick*w.chase*n)/w.cadence(lv),uptime=.75}
        elseif id=='thunder' then local p=w.power(lv)*pm;local reach=w.reach(lv)
            local area=math.pi*reach*reach*w.angle/360
            -- 只有一只王时电弧跳去萝卜，不算打王
            o={harvest=math.min(math.min(area*DENSITY,w.cap)/w.cadence(lv),walkCap(run,reach*1.5))/hits(spec,p),
               dps=p/w.cadence(lv)+(lv>=w.boltFrom and w.boltPower(lv)*pm*w.boltCount(lv)/w.boltEvery(lv)/w.cadence(lv) or 0),uptime=.55}
        elseif id=='laser' then local p=w.power(lv)*pm;local rad=w.radius(lv)*(lv>=w.burstFrom and w.burstMul or 1)
            local rate=math.min(w.beams(lv)/w.tick,w.max(lv)/w.delay(lv))
            -- 打王只算主光束（侧光束偏 6°）
            o={harvest=math.min(math.pi*rad*rad*DENSITY,w.cap)*rate/hits(spec,p),dps=p*math.min(1/w.tick,w.max(lv)/w.delay(lv)/w.beams(lv)),uptime=.65}
        end
        out[id]=o
    end
    return out
end
local function best(t,key) local b,bk=0,nil;for k,o in pairs(t) do local v=o[key]*(key=='dps' and o.uptime or 1);if v>b then b,bk=v,k end end;return b,bk end

-- 买东西：按「每金币带来的提升」贪心；A 偏打王，B 只能升草叉 / 榴弹器 / 属性
local function shop(run,coins,spec,profile)
    for _=1,200 do
        local base=tools(run,spec);local h0=best(base,'harvest');local d0=best(base,'dps')
        local bestScore,bestId=0,nil
        for _,item in ipairs(C.items) do
            local e=run:entry(item.id)
            if not e.locked and not e.full and (run.tickets>0 or e.price<=coins) then
                local probe=Run.fromSnapshot(run:snapshot());probe:buy(item.id,1e12)
                local t=tools(probe,spec);local h=best(t,'harvest');local d=best(t,'dps')
                local gain=(d/math.max(d0,1)-1)*2+(h/math.max(h0,1)-1)
                if item.kind=='weapon' and base[item.id] and t[item.id] then
                    local own=(t[item.id].dps*t[item.id].uptime-base[item.id].dps*base[item.id].uptime)/math.max(d0,1)
                    gain=math.max(gain,own*1.5)
                end
                if item.id=='weak' then gain=gain+C.byId.weak.per*2 end
                if item.id=='delay' then gain=gain+.06 end
                if item.id=='midas' then gain=gain+C.byId.midas.per*.8 end
                local score=gain/(run.tickets>0 and 1 or e.price)
                if score>bestScore then bestScore,bestId=score,item.id end
            end
        end
        if not bestId then break end
        local ok,left=run:buy(bestId,coins);if not ok then break end;coins=left
    end
    return coins
end

local function simulate(profile)
    local run=Run.new(12345);local coins=0;local rows={};local revives=0;local dropDry=0
    if profile=='A' then run:grantSupply() end
    for level=1,LEVELS do
        run.level=level;local spec=C.level(level,run.seed)
        if profile=='A' then run.tickets=run.tickets+1 end
        -- 宝箱神器：3 个补给箱 + 王子，按保底概率；A 开出就解锁
        if profile=='A' and level>=C.drop.minLevel and not spec.king then
            for _=1,3+(spec.prince and 1 or 0) do
                local id=run:rollDrop(level,((dropDry*7919)%100)/100,.37,0)
                dropDry=dropDry+1
                if id then run:unlockPending(id,0);break end
            end
        end
        coins=shop(run,coins,spec,profile)
        local t=tools(run,spec);local harvest,htool=best(t,'harvest');local dps,dtool=best(t,'dps')
        local row={level=level,coins=coins,harvest=harvest,htool=htool,dps=dps*(1+C.byId.weak.per*run:attr('weak')),dtool=dtool}
        local midas=1+C.byId.midas.per*run:attr('midas')
        local gold=spec.gold and (1+C.affixFx.goldFraction*(C.affixFx.goldPay-1)) or 1
        local long=spec.long and (1+spec.longWeight/100*(C.affixFx.longPay-1)) or 1
        if spec.king then
            local k=spec.king;local hp=k.hp;local time=k.time+C.byId.delay.per*run:attr('delay')+C.byId.extend.per*run:attr('extend')
            local eff=row.dps
            -- 铁甲：单下拔力 < 10 只算 20%
            local single=(t[dtool] and (t[dtool].dps/(dtool=='fork' and val(run,'fork_rate') or 10)) or 0)
            if #k.traits>0 then for _,tr in ipairs(k.traits) do if tr=='shell' and single<C.shell.threshold then eff=eff*.35 end end end
            local heal=HEAL_PER_S
            local extra=0
            for _,tr in ipairs(k.traits) do
                if tr=='clone' then extra=extra+2*C.decoy(k).hp/eff;heal=heal+.01*0 end
                if tr=='berserk' then heal=heal*1.3 end
                if tr=='burrow' then eff=eff*.87 end
                if tr=='regrow' then heal=heal*1.4 end
            end
            -- 回血：hp(t) 下降速率 = eff - heal*hp_max；分身阶段（假身活着）真身每秒回 1%
            local net=eff-heal*hp
            local ttk=net>0 and (hp/net+extra+(extra>0 and extra*.01*hp/eff or 0)) or 1e9
            row.king=k.name;row.hp=hp;row.ttk=ttk;row.ratio=ttk/time
            local bounty=spec.carrots*spec.price*midas*C.bossBounty*(row.ratio<.5 and 1.3 or 1)
            if row.ratio>1 and profile=='A' and revives<C.reviveLimit and row.ratio<1+C.reviveSeconds/time then revives=revives+1;row.revived=true end
            if row.ratio>1 and not row.revived then row.dead=true;rows[#rows+1]=row;break end
            coins=coins+bounty;run.tickets=run.tickets+1;run.kingsKilled=run.kingsKilled+1
        else
            local n=spec.carrots*CLEAR;row.time=n/(harvest*HARVEST_UPTIME)
            local earn=n*spec.price*midas*gold*long;if row.time<=spec.parTime then earn=earn*(1+C.speedBonus) end
            if spec.prince then earn=earn+spec.carrots*spec.price*C.princeBounty end
            coins=coins+earn;row.earn=earn
        end
        rows[#rows+1]=row
    end
    return rows,run
end

do
    local run=Run.new(1);local spec=C.level(12,1)
    print('== 神器一览（第 12 关的田，无属性加成）：有效打王 DPS / 收割 根每秒')
    for _,id in ipairs(C.weaponOrder) do
        local parts={}
        for _,lv in ipairs({1,3,6}) do run.weapons={[id]=lv};local t=tools(run,spec)[id];parts[#parts+1]=('Lv%d %5.1f / %5.1f'):format(lv,t.dps*t.uptime,t.harvest) end
        print(('  %-8s %s'):format(id,table.concat(parts,'   ')))
    end
    run.weapons={};local t=tools(run,spec).fork;print(('  %-8s Lv1 %5.1f / %5.1f'):format('fork',t.dps*t.uptime,t.harvest))
end
for _,profile in ipairs({'A','B'}) do
    local rows,run=simulate(profile)
    print(('== 玩家 %s（%s）'):format(profile,profile=='A' and '看视频' or '不看视频'))
    for _,r in ipairs(rows) do
        if r.king or r.level%5==1 or r.level<=4 then
            print(('L%-3d 余%7.0f  收割 %6.1f根/s(%s)  打王DPS %7.1f(%s)  %s'):format(r.level,r.coins,r.harvest,r.htool or '-',r.dps,r.dtool or '-',
                r.king and ('%s 血%d 用时%.1fs = %.0f%%%s'):format(r.king,r.hp,math.min(r.ttk,999),r.ratio*100,r.dead and ' ✗逃跑' or r.revived and ' 拽回' or '')
                or ('丰收 %.0fs 赚 %.0f'):format(r.time or 0,r.earn or 0)))
        end
    end
    local w={};for id,lv in pairs(run.weapons) do w[#w+1]=id..'Lv'..lv end;table.sort(w)
    print('   神器：'..table.concat(w,' ')..'  属性：力'..run:attr('power')..' 弱'..run:attr('weak')..' 拖'..run:attr('delay')..' 金'..run:attr('midas'))
end
