-- 无尽模式的流程：进出模式、建关、每帧逻辑（萝卜王 / 王子 / 过关 / 丰收光环 / 自动存档）、奖励、激励视频。
-- 状态放在 F.state（同一时间只有一局）；场景表现在 EndlessWorld，界面在 EndlessViews / EndlessHUD。
-- 挂点（runtime/shared/patches.mjs）：main.lua 的 save / applyRewards / interact / 每帧 update / 数字键，
-- World 的 build / harvest / harvestArea / blast，Views 的页面分发 / HUD 刷新 / 暂停页，ProgressView 主页入口。
local C=require('Game/EndlessConfig')
local Run=require('Game/EndlessRun')
local K=require('Game/EndlessKing')
local E=require('Game/EndlessDomain')
local Store=require('Game/EndlessSave')
local F={state=nil}

local function copy(v)
    if type(v)~='table' then return v end
    local o={};for k,x in pairs(v) do o[k]=copy(x) end;return o
end
local function memoryIO()
    local disk={}
    return {read=function(p) return disk[p] end,write=function(p,raw) disk[p]=raw;return true end}
end
function F.store(g)
    if not g.endlessStore then
        g.endlessStore=Store.new(g.testMode and memoryIO() or nil)
        local _,status=g.endlessStore:load()
        if status=='recovered' and g.views then g.views:toast('无尽模式已从备份恢复') end
    end
    return g.endlessStore
end
function F.active(g) return g.d and g.d.s.endless~=nil and F.state~=nil end
-- 埋点：无尽模式的里程碑（每台设备每个点一次；TapTap 走 GameAlgo，233 / 虎扑走百度统计 shim）
F.trackLevels={[1]=true,[3]=true,[5]=true,[10]=true,[15]=true,[20]=true,[25]=true,[30]=true,[40]=true,[50]=true}
function F.track(g,point)
    local m=g.monitor;if m and m.milestone then pcall(m.milestone,m,'global','无尽·'..point) end
end
function F.available(g) return g.profile and g.profile.data.tutorialDone and not g.d.s.sharedTutorial end
-- 主页入口信息
function F.info(g)
    local store=F.store(g);local run=store:run();local best=store:best()
    return {run=run,level=run and run.level,cleared=run and run.cleared,best=best.level,kings=best.kings}
end

-- ---------------------------------------------------------------- 进出
function F.enter(g,fresh)
    if g.ads and g.ads.busy then return false end
    if not F.available(g) then g.views:toast('先完成新手教程，再挑战无尽模式');return false end
    if F.active(g) then g.views:open('hud');return true end
    if g:save()==false then return false end
    local store=F.store(g);local run=store:run()
    if fresh or not run then run=Run.new(os.time());store:save(run) end
    F.state={run=run,store=store,returnMode=g.d.s.mode,settings=copy(g.d.s.settings)}
    g.started=true;F.track(g,'进入无尽模式')
    F.install(g,(not run.cleared) and run.stage or nil)
    if run.level==1 and not run.stage and not run.cleared then g.views:open('endless_panel')
    elseif run.cleared then g.views:open('endless_panel')
    else g.views:open('hud') end
    return true
end
-- 建当前关（stage：关卡存档，读档继续时传入）
function F.install(g,stage)
    local e=F.state;local run=e.run
    e.spec=run:spec();e.king=nil;e.prince=nil;e.failed=false;e.saveT=0;e.auraT=0
    e.decoys={};e.bombs={};e.stunT=0;e.goldT=0;e.goldSum=0
    local d=E.create(e.spec,run,e.settings)
    d.onCrate=function() F.crateOpened(g) end
    d.onGold=function(coins) e.goldSum=e.goldSum+coins;e.goldT=.6 end
    if stage and not d:restore(stage) then stage=nil end
    local x=d.s.endless
    if stage and type(stage.king)=='table' and e.spec.king then
        e.king=K.restore(e.spec.king,stage.king,F.bossOpts(d,'king'))
        for _,t in ipairs(type(stage.decoys)=='table' and stage.decoys or {}) do
            local k=K.restore(C.decoy(e.spec.king),t,F.bossOpts(d,'decoy'))
            if k:alive() then e.decoys[#e.decoys+1]=k end
        end
    end
    if stage and type(stage.prince)=='table' and e.spec.prince then e.prince=K.restore(e.spec.prince,stage.prince,F.bossOpts(d,'prince')) end
    if run.cleared then x.cleared=true end
    g:installDomain(d,'loaded')
    -- 无尽关不上报经典关卡监控（只是临时农场）
    d.monitoringData=nil;d.monitoringObserver=nil
    if e.king and (e.king.state=='escaped' or e.king.state=='dig') and not x.cleared then e.failed=true end
end
function F.exit(g)
    local e=F.state;if not e then return end
    if not e.finished then F.save(g) end
    local mode=e.returnMode or 'boom'
    F.state=nil
    local d,status=g:modeDomain(mode)
    g:installDomain(d,status);g.started=false
    g.views:open('main')
end
-- main.lua 的 game:save 在无尽局里改走这里（不写经典 / 爆爽存档）
function F.save(g)
    local e=F.state;if not e or not g.d.s.endless or e.finished then return true end
    local d=g.d;local run=e.run
    run.coins=d.s.coins
    if run.cleared then run.stage=nil
    else
        local stage=d:stage()
        stage.king=e.king and e.king:snapshot() or nil
        stage.prince=e.prince and e.prince:snapshot() or nil
        if e.decoys and #e.decoys>0 then
            stage.decoys={};for _,k in ipairs(e.decoys) do if k:alive() then stage.decoys[#stage.decoys+1]=k:snapshot() end end
        end
        run.stage=stage
    end
    local ok=e.store:save(run)
    g.saveFailed=not ok
    if not ok and g.views then g.views:toast('无尽模式存档失败：'..(e.store.lastError or '请稍后重试')) end
    return ok
end

-- ---------------------------------------------------------------- 萝卜王 / 王子
function F.bossOpts(d,kind)
    local run=F.state.run;local def=d.zoneDefs[2]
    local cols=math.ceil(math.sqrt(def.carrot_count*1.3));local w=cols*.38;local l=math.ceil(def.carrot_count/cols)*.38
    local opts={bounds={x0=-w/2+.6,x1=w/2-.6,z0=5.4,z1=5+l-.4},slow=C.byId.rope.per*run:attr('rope')+C.byId.gravity.per*run:attr('gravity'),
        damageMul=1+C.byId.weak.per*run:attr('weak')}
    if kind=='king' then opts.timeBonus=C.byId.delay.per*run:attr('delay')+C.byId.extend.per*run:attr('extend') end
    return opts
end
-- 田中央 / 玩家附近一块萝卜最密的地方
local function spawnPoint(g,opts)
    local b=opts.bounds;local p=g.player.node.position
    local x=math.max(b.x0,math.min(b.x1,p.x*.3));local z=math.max(b.z0,math.min(b.z1,(b.z0+b.z1)/2))
    return x,z
end
function F.spawn(g,kind)
    local e=F.state;local d=g.d
    local opts=F.bossOpts(d,kind);opts.x,opts.z=spawnPoint(g,opts)
    local boss=K.new(kind=='king' and e.spec.king or e.spec.prince,opts)
    if kind=='king' then e.king=boss;d.s.endless.kingSpawned=true
        g.views:toast(boss.name..'出现了！'..math.floor(boss.timeLeft)..' 秒内打倒它！')
    else e.prince=boss;d.s.endless.princeSpawned=true
        g.views:toast('萝卜王子钻出来了！'..math.floor(boss.timeLeft)..' 秒内打倒它有宝箱')
    end
    if g.world.endlessFx then g.world.endlessFx:spawned(boss) end
    return boss
end
-- 萝卜王的环境回调（吃萝卜、找萝卜）
function F.env(g)
    local w=g.world;local d=g.d;local p=g.player.node.position
    return {player={x=p.x,z=p.z},random=math.random,
        findFood=function(x,z,r)
            for _,c in ipairs(w:nearby(x,z,r)) do
                if not c.kind and d:state(c.zone,c.id)==0 then return c end
            end
        end,
        eat=function(c)
            if not d:consume(c.zone,c.id,'eaten') then return false end
            w.rootsDirty=true;w:soilFeedback(c.x,c.z,3);return true
        end,
        nearestFood=function(x,z,r)
            local list=w:nearby(x,z,r)
            for _,c in ipairs(list) do if not c.kind and d:state(c.zone,c.id)==0 then return c.x,c.z end end
        end}
end
local function money(n) return string.format('%.0f',n) end
function F.handle(g,boss,ev)
    local e=F.state;local v=g.views
    if ev.kind=='warn' then v:toast((boss.kind=='king' and '萝卜王' or '萝卜王子')..'还有 10 秒就要逃跑了！')
    elseif ev.kind=='dig' then v:toast('它要钻地逃跑了！最后 2 秒！')
    elseif ev.kind=='shell' then v:toast('铁甲碎了！')
    elseif ev.kind=='burrow' then v:toast('钻地了！看鼓起的土包')
    elseif ev.kind=='split' then F.splitKing(g,boss)
    elseif ev.kind=='summon' then
        for i=1,ev.count or 1 do F.spawnBomb(g,boss.x+math.sin(i*2.4)*1.6,boss.z+math.cos(i*2.4)*1.6) end
        v:toast('狂暴萝卜王召唤了爆炸萝卜！把它们引过去炸它')
    elseif ev.kind=='rage' then v:toast(boss.name..'狂暴了！跑得更快、回血翻倍')
    elseif ev.kind=='regrow' then
        if g.d.regrow and g.d:regrow(ev.x,ev.z,C.regrow.radius,C.regrow.count)>0 then g.world.rootsDirty=true end
    elseif ev.kind=='dead' and boss.kind=='decoy' then F.decoyDown(g,boss)
    elseif ev.kind=='dead' then
        if boss.kind=='king' then F.kingDown(g,boss) else F.princeDown(g,boss) end
    elseif ev.kind=='escaped' and boss.kind=='decoy' then
    elseif ev.kind=='escaped' then
        if boss.kind=='king' then
            F.clearDecoys(false)
            e.failed=true;g:save();v:open('endless_fail')
        else
            -- 王子跑了：卷走身边 3 米的萝卜
            local taken=0
            for _,c in ipairs(g.world:nearby(boss.x,boss.z,3)) do
                if not c.kind and g.d:consume(c.zone,c.id,'taken') then taken=taken+1 end
            end
            g.world.rootsDirty=true;e.prince=nil
            v:toast('萝卜王子跑了，还卷走了 '..taken..' 根萝卜')
        end
    end
end
-- 打倒萝卜王：赏金 + 1 张免费升级券（同海草塔 Boss 通关给免费升级；神器只从宝箱开出 / 工具补给领取）
function F.kingDown(g,boss)
    local e=F.state;local d=g.d;local run=e.run
    local bounty=d:fieldValue()*C.bossBounty
    local fast=boss.timeLeft>=boss.totalTime*.5
    if fast then bounty=bounty*(1+C.fastKillBonus) end
    d.s.coins=d.s.coins+bounty
    run.kingsKilled=run.kingsKilled+1;run.tickets=run.tickets+1
    e.chest={bounty=bounty,fast=fast,name=boss.name}
    F.track(g,'打倒'..boss.name)
    F.clearDecoys(true);e.bombs={}
    F.clear(g,'king')
    g.views:open('endless_chest')
end
function F.princeDown(g,boss)
    local e=F.state;local d=g.d;local run=e.run
    local bounty=d:fieldValue()*C.princeBounty;d.s.coins=d.s.coins+bounty;run.princes=run.princes+1
    local ticket=math.random()<C.princeTicketChance
    if ticket then run.tickets=run.tickets+1 end
    e.prince=nil
    -- 王子宝箱也算一个宝箱：第 4 关起可能开出神器
    local id=F.rollDrop(g)
    g:save()
    if id then
        g.views:toast('打倒萝卜王子！+'..money(bounty)..' 金币'..(ticket and ' · 另得 1 张免费升级券' or ''))
        F.offerDrop(g,id)
    else
        g.views:rewardEffect('gear',{title='打倒萝卜王子！',name='+'..money(bounty)..' 金币',detail=ticket and '另得 1 张免费升级券' or '宝箱里只有金币'})
    end
end

-- ---------------------------------------------------------------- 分身 / 爆炸萝卜 / 晕眩
function F.splitKing(g,king)
    local e=F.state;local d=g.d;e.decoys=e.decoys or {}
    for i=1,C.clone.count do
        local opts=F.bossOpts(d,'decoy')
        local a=king.heading+(i==1 and 2.1 or -2.1)
        opts.x=king.x+math.sin(a)*C.clone.spread;opts.z=king.z+math.cos(a)*C.clone.spread
        local k=K.new(C.decoy(king.spec),opts);k.heading=a
        e.decoys[#e.decoys+1]=k
        if g.world.endlessFx then g.world.endlessFx:spawned(k) end
    end
    g.views:toast(king.name..'分身了！戴王冠的才是真身；分身活着它会一直回血')
end
function F.decoyDown(g,k)
    local e=F.state;local king=e.king
    if king and king:alive() then
        king.timeLeft=king.timeLeft+C.clone.timeBonus;king.totalTime=king.totalTime+C.clone.timeBonus
        if king.timeLeft>10 then king.warned=false end
    end
    g.views:toast('打掉一个分身！逃跑时间 +'..C.clone.timeBonus..' 秒')
end
-- 王死了：分身一起炸掉（dead 动画）；王跑了：分身直接消失
function F.clearDecoys(pop)
    local e=F.state;if not e or not e.decoys then return end
    for _,k in ipairs(e.decoys) do if k:alive() then k.state=pop and 'dead' or 'escaped' end end
    e.decoys={}
end
function F.decoysAlive()
    local e=F.state;local n=0
    for _,k in ipairs(e and e.decoys or {}) do if k:alive() then n=n+1 end end
    return n
end
-- 爆炸萝卜（狂暴王召唤）：追玩家，贴脸或引信到点就炸；同时最多 C.bomb.max 个
function F.spawnBomb(g,x,z)
    local e=F.state;e.bombs=e.bombs or {}
    if #e.bombs>=C.bomb.max then return nil end
    local b={x=x,z=z,fuse=C.bomb.fuse,t=0}
    e.bombs[#e.bombs+1]=b
    return b
end
function F.explodeBomb(g,b)
    local w=g.world
    if w.blastFX then w.blastFX:explode(b.x,b.z,C.bomb.radius,'carrot') end
    -- 半径 3.5 / 拔力 12 = 爆炸萝卜：打王 ×3；炸到玩家的晕眩在 EndlessWorld.blast 里统一结算
    w.endlessOwnBomb=true;w:blast(b.x,b.z,C.bomb.radius,C.bomb.power);w.endlessOwnBomb=false
    b.done=true
end
function F.updateBombs(g,dt)
    local e=F.state;local list=e.bombs;if not list or #list==0 then return end
    local p=g.player.node.position
    for i=#list,1,-1 do
        local b=list[i];b.t=b.t+dt;b.fuse=b.fuse-dt
        local dx,dz=p.x-b.x,p.z-b.z;local dist=math.sqrt(dx*dx+dz*dz)
        if b.t>.6 and dist>.01 then local step=math.min(dist,C.bomb.speed*dt);b.x=b.x+dx/dist*step;b.z=b.z+dz/dist*step end
        if b.fuse<=0 or (b.t>.6 and dist<=C.bomb.trigger) then F.explodeBomb(g,b) end
        if b.done then table.remove(list,i) end
    end
end
-- 被炸晕：这段时间拔不了萝卜（移动照常）。狂暴王的爆炸萝卜、爆炸萝卜潮词缀里的原版爆炸萝卜都走这里。
function F.stunWorld(w,seconds)
    local e=F.state;if not e then return end
    e.stunT=math.max(e.stunT or 0,seconds)
    w.cooldown=math.max(w.cooldown or 0,seconds)
    w.message='被炸晕了！'..seconds..' 秒内拔不了萝卜'
end

-- ---------------------------------------------------------------- 宝箱神器（同海草塔宝箱神装）
function F.now(g)
    local a=g.ads;return math.floor(a and a.now and a.now() or os.time())
end
function F.rollDrop(g)
    local run=F.state.run
    return run:rollDrop(run.level,math.random(),math.random(),F.now(g))
end
-- 田间补给箱领取后（EndlessDomain:notify → onCrate）
function F.crateOpened(g)
    local e=F.state;if not e or not g.d.s.endless then return nil end
    local id=F.rollDrop(g)
    if id then g:save();F.offerDrop(g,id) end
    return id
end
-- 弹出「宝箱开出神器」：暂停本关（页面不是 hud 即暂停），关掉回原页面
function F.offerDrop(g,id)
    local e=F.state;if not e or not id or e.run:pendingLeft(id,F.now(g))<=0 then return false end
    if g.ads and g.ads.busy then return false end
    local page=g.views.page
    if page~='endless_drop' then e.dropBack=page=='endless_panel' and 'endless_panel' or 'hud' end
    e.dropId=id
    if g.cancelHarvest then g:cancelHarvest() end
    g.views:open('endless_drop')
    return true
end
function F.closeDrop(g)
    local e=F.state;if not e then return end
    if g.ads and g.ads.busy then return end
    e.dropId=nil
    g.views:open(e.dropBack or 'hud')
end
-- 最先过期的一把待解锁神器（HUD「神器」按钮）
function F.pendingWeapon(g)
    local e=F.state;if not e then return nil end
    return e.run:pendingList(F.now(g))[1]
end

-- ---------------------------------------------------------------- 过关
function F.clear(g,why)
    local e=F.state;local d=g.d;local run=e.run;local x=d.s.endless
    if x.cleared then return end
    x.cleared=true;run.cleared=true
    if F.trackLevels[run.level] then F.track(g,'通过第'..run.level..'关') end
    if why~='king' and x.elapsed<=e.spec.parTime then
        local bonus=x.earned*C.speedBonus;d.s.coins=d.s.coins+bonus;x.speedBonus=bonus
    end
    e.store:recordBest(run.level,run.kingsKilled)
    if g.world and g.world.endlessFx then g.world.endlessFx:showNext() end
    if why~='king' then
        g.views:rewardEffect('gear',{title='第 '..run.level..' 关通过！',name=x.speedBonus and ('速通 +'..money(x.speedBonus)..' 金币') or '可以去下一关了',
            detail='剩下的萝卜可以继续拔 · 点右上「下一关」整备'})
    end
    g:save()
end
function F.nextLevel(g)
    local e=F.state;if not e or not e.run.cleared then return end
    if g.ads and g.ads.busy then return end
    e.run.coins=g.d.s.coins;e.run:advance()
    F.install(g,nil)
    g:save();g.views:open('hud')
    local spec=e.spec
    g.views:toast(spec.king and ('第 '..spec.level..' 关 · '..spec.king.name..'关') or ('第 '..spec.level..' 关 · 拔出 '..spec.target..' 根过关'))
end
-- 开局 / 继续（整备面板的大按钮）
function F.play(g)
    local e=F.state;if not e then return end
    if e.run.cleared then F.nextLevel(g) else g.views:open('hud') end
end

-- ---------------------------------------------------------------- 每帧（未暂停时）
function F.update(g,dt)
    local e=F.state;if not e or not g.d.s.endless then return end
    local d=g.d;local x=d.s.endless;local spec=e.spec
    d:flush()
    if g.world.endlessFx then g.world.endlessFx:update(dt) end
    require('Game/EndlessWeapons').update(g.world,dt)
    x.elapsed=x.elapsed+dt;e.run.playTime=e.run.playTime+dt
    local sold=d.s.zones[2].sold
    if spec.king and not x.kingSpawned and not x.cleared and (x.elapsed>=C.kingDelay or sold>=spec.carrots*C.kingFraction) then F.spawn(g,'king') end
    if spec.prince and not x.princeSpawned and not x.cleared and sold>=spec.target*C.princeAt then F.spawn(g,'prince') end
    local env
    if e.king then e.king.decoysAlive=F.decoysAlive() end
    for _,kind in ipairs({'king','prince'}) do
        local boss=e[kind]
        if boss and not e.failed then
            if boss:alive() then env=env or F.env(g);boss:update(dt,env) end
            -- 挨打致死的事件在伤害结算时产生，那时王已经不 alive，也要处理
            for _,ev in ipairs(boss:pop()) do F.handle(g,boss,ev) end
        end
    end
    local decoys=e.decoys or {}
    for i=#decoys,1,-1 do
        local k=decoys[i]
        if k:alive() and not e.failed then env=env or F.env(g);k:update(dt,env) end
        for _,ev in ipairs(k:pop()) do F.handle(g,k,ev) end
        if not k:alive() and e.decoys==decoys then table.remove(decoys,i) end
    end
    F.updateBombs(g,dt)
    if (e.stunT or 0)>0 then e.stunT=math.max(0,e.stunT-dt) end
    if (e.goldT or 0)>0 then
        e.goldT=e.goldT-dt
        if e.goldT<=0 and e.goldSum>0 then g.world.message='金萝卜！+'..money(e.goldSum)..' 金币';e.goldSum=0 end
    end
    -- 爆炸萝卜潮：原版每 90 秒一个，词缀改成 30 秒
    if spec.bombs and g.world.explosiveTimer and g.world.explosiveTimer>C.affixFx.bombEvery then g.world.explosiveTimer=C.affixFx.bombEvery end
    if not spec.king and not x.cleared and sold>=spec.target then F.clear(g,'harvest') end
    -- 丰收光环：身边的萝卜自动被拔起
    local aura=e.run:attr('aura')
    if aura>0 then
        e.auraT=(e.auraT or 0)+dt
        if e.auraT>=C.aura.tick then
            e.auraT=0;local p=g.player.node.position
            g.world:blast(p.x,p.z,C.aura.radius(aura),C.aura.power(aura)*d:multiplier('pull_power'))
        end
    end
    e.saveT=(e.saveT or 0)+dt
    if e.saveT>=10 then e.saveT=0;g:save() end
end
-- 当前要显示的王（王优先）
function F.boss()
    local e=F.state;if not e then return nil end
    if e.king and e.king.state~='dead' then return e.king end
    if e.prince and e.prince:alive() then return e.prince end
end

-- ---------------------------------------------------------------- 互动、数字键
function F.interact(g,t)
    if t.kind=='endless_next' then g.views:open('endless_panel');return true end
    return false
end
function F.slots(g)
    local s=g.d.s;local list={'fork'}
    if s.owned.launcher then list[#list+1]='launcher' end
    for _,id in ipairs(C.weaponOrder) do if s.owned[id] then list[#list+1]=id end end
    return list
end
function F.slotTool(g,i) return F.slots(g)[i] or 'none' end

-- ---------------------------------------------------------------- 面板操作
function F.buy(g,id)
    local e=F.state;local d=g.d
    local ok,coins,info=e.run:buy(id,d.s.coins)
    if not ok then g.views:toast(info);return false end
    d.s.coins=coins;e.run:applyTo(d);g.world:setTool();g:save()
    g.views:toast((info.ticket and '用券升级：' or '升级：')..C.byId[id].name..' → Lv'..info.lv)
    return true
end
function F.buySupply(g)
    local e=F.state;local d=g.d
    local ok,coins,info=e.run:buySupply(d.s.coins)
    if not ok then g.views:toast(info);return false end
    d.s.coins=coins;F.equipSupply(g,info);return true
end
function F.equipSupply(g,def,title)
    local e=F.state;local d=g.d
    e.run:applyTo(d);d.s.tool=def.weapon or def.tool;g.world:setTool();g:save()
    g.views:rewardEffect('gear',{title=title or '装备到手！',name=def.name,detail='已拿在手上 · 底部工具栏可切换'})
end
-- 结算本局：记最高纪录、清掉这一局
function F.finish(g)
    local e=F.state;if not e then return end
    local run=e.run
    e.result={level=run.level,cleared=run.cleared and run.level or run.level-1,kings=run.kingsKilled,
        harvested=run.harvested+(g.d.s.endless.harvested or 0),seconds=run.playTime}
    e.store:recordBest(e.result.cleared,run.kingsKilled)
    e.store:clear();e.finished=true
    g.views:open('endless_result')
end
function F.restart(g)
    local e=F.state;if not e then return end
    local run=Run.new(os.time());e.run=run;e.finished=false;e.result=nil;e.store:save(run)
    F.install(g,nil);g.views:open('endless_panel')
end

-- ---------------------------------------------------------------- 激励视频（沿用原版 RewardAds 的播放与超时）
-- 四个视频位与烧草（大海捞针）无尽海草塔一一对应：工具补给 = 火种补给、神器解锁 = 宝箱神装、每关免费券、拽回 = 续时。
-- 广告位已在 GameAlgo 登记（MonitoringConfig.placements，2026-12-11），报表里与经典 / 爆爽分开统计。
-- 没有每日次数上限；同一时间只播一条；只有完整看完才发奖。233 / 虎扑开了免广告卡时宿主直接回“看完”。
F.PLACEMENTS={supply='endless_supply',weapon='endless_weapon',ticket='endless_ticket',revive='endless_revive'}
function F.supported(g)
    local a=g.ads;return a~=nil and (a.supported==nil or a:supported())
end
-- 视频刚刚当场拉不起来（无填充 / 宿主拒绝）：C.adDownSeconds 秒内按不可用处理，补给卡露出金币兜底
function F.adDown(g)
    local e=F.state;return e~=nil and (e.adDownUntil or 0)>F.now(g)
end
function F.videoUp(g) return F.supported(g) and not F.adDown(g) end
-- kind: supply（工具补给）/ weapon（宝箱神器解锁，arg=神器 id）/ ticket（每关 1 张免费券）/ revive（拽回萝卜王）
function F.can(g,kind,arg)
    local e=F.state;if not e or not F.videoUp(g) or g.ads.busy then return false end
    local run=e.run
    if kind=='supply' then return run:supplyGoal()~=nil end
    if kind=='weapon' then return arg~=nil and run:pendingLeft(arg,F.now(g))>0 end
    if kind=='ticket' then return run:canClaimTicket() end
    if kind=='revive' then return e.failed and run:canRevive() end
    return false
end
function F.grant(g,kind,arg)
    local e=F.state;local run=e.run;local d=g.d;local v=g.views
    if kind=='supply' then
        local def=run:grantSupply();if def then F.equipSupply(g,def);F.track(g,'领取旋耕收割机') end
    elseif kind=='weapon' then
        if run:unlockPending(arg,F.now(g)) then
            F.track(g,'解锁宝箱神器')
            local def=C.byId[arg]
            if v.page=='endless_drop' then e.dropId=nil;v:open(e.dropBack or 'hud') end
            F.equipSupply(g,{weapon=arg,name=def.name},'神器永久解锁！')
        end
    elseif kind=='ticket' then
        run:claimTicket();v:toast('获得 1 张免费升级券');g:save()
    elseif kind=='revive' then
        if run:revive() then
            F.track(g,'拽回萝卜王')
            local p=g.player.node.position
            e.king:revive(C.reviveSeconds,p.x+(math.random()-.5)*6,p.z+4+math.random()*3)
            e.failed=false;if g.world.endlessFx then g.world.endlessFx:spawned(e.king) end
            g:save();v:open('hud');v:toast('拽回来了！'..C.reviveSeconds..' 秒内打倒它！')
        end
    end
end
function F.watch(g,kind,arg)
    if not F.can(g,kind,arg) then return false end
    local a=g.ads;local d=g.d;local e=F.state
    local job={deadline=a.now()+(a.luaDeadline or 180),done=false,wasPaused=g.paused,domain=d};a.job=job;a.busy=true
    if g.cancelHarvest then g:cancelHarvest() end
    g.paused=true;a.status='正在请求激励视频…';a.revision=a.revision+1
    local fired,returned,started=false,false,a.now()
    local prevEnd=F.lastAdEnd
    local function finish(result)
        if job.done or a.job~=job then return end
        job.done=true;a.job=nil;a.busy=false;F.lastAdEnd=a.now()
        local same=g.d==d and F.state==e
        if same then g.paused=job.wasPaused end
        if type(result)=='table' and result.success==true and a.now()<job.deadline and same and F.can(g,kind,arg) then
            a.status='奖励已到手';F.grant(g,kind,arg)
            if g.monitor then pcall(g.monitor.rewardGranted,g.monitor,d,false,nil) end
        else
            -- 当场失败（宿主拒绝 / 没有填充，1 秒内就回来了）≠ 玩家中途关掉：按视频不可用处理一段时间（同海草塔）。
            -- 上一条视频刚结束几秒内又点（SDK 有约 3 秒防抖，回 busy）不算不可用，只提示稍等。
            local msg=type(result)=='table' and result.msg or nil
            local soon=prevEnd~=nil and started-prevEnd<4
            if same and msg~='dismissed' and msg~='busy' and not soon and (not returned or a.now()-started<=1) then e.adDownUntil=F.now(g)+C.adDownSeconds end
            local fail=require('Game/RewardAds').failText
            a.status=(msg=='busy' or soon) and '上一个视频刚结束，请稍等几秒再点' or fail and fail(result,'奖励未发放，可稍后再试') or '激励视频未完成或暂不可用，可稍后再试'
            if same and g.views then g.views:toast(a.status) end
        end
        a.revision=a.revision+1
        if same and g.views and g.views.page~='hud' then g.views:render() end
    end
    job.finish=finish
    local ok,accepted=pcall(a.show,function(result) fired=true;finish(result) end,F.PLACEMENTS[kind])
    returned=true
    if (not ok or accepted==false) and not fired then finish({success=false}) end
    return true
end
return F
