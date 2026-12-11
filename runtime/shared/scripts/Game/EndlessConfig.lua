-- 无尽模式「萝卜王来了」的全部数值（纯数据 + 纯函数，无引擎依赖）。
-- 设计稿：拔萝卜模拟器/资料/无尽模式-萝卜王-设计方案.md（v2，2026-12-10）。数值都是初值，调参只改这里。
-- 233 版与 TapTap 版共用（runtime/shared）。
local C={version=1}

local function round(p)
    if p>=100 then return math.floor(p/5+.5)*5 end
    return math.floor(p+.5)
end
C.round=round

-- ---------------------------------------------------------------- 关卡
C.maxCarrots=12000          -- ≈ 经典「梯田坡」规模，性能已验证
C.targetFraction=.7         -- 丰收关：拔出田里 70% 过关
C.speedBonus=.2             -- 速通奖励：本关金币 +20%
function C.carrots(level) return math.min(C.maxCarrots,math.floor(1500*1.12^(level-1)+.5)) end
function C.soil(level) return 3*(1+.06*(level-1)) end
-- 长萝卜（抗力 ×1.8）占比，越往后越多；短萝卜固定 30%
function C.longWeight(level) return level>=20 and 45 or level>=10 and 35 or 25 end
function C.price(level) return .2*(1+.05*(level-1)) end
function C.target(level) return math.ceil(C.carrots(level)*C.targetFraction) end
function C.isKing(level) return level%5==0 end
function C.parTime(level) return 60+.02*C.target(level) end
-- 中等配装的单体伤害（拔力/秒），只用来定萝卜王子的血量
function C.refDps(level)
    if level<5 then return 20 elseif level<10 then return 40 elseif level<15 then return 120 elseif level<20 then return 260 end
    return 420*1.3^((level-20)/5)
end

-- 确定性随机（只依赖整局种子和关卡号）
local function rng(seed)
    local s=math.floor(seed)%2147483647;if s<=0 then s=s+2147483646 end
    return function() s=(s*48271)%2147483647;return (s-1)/2147483646 end
end
C.rng=rng

-- ---------------------------------------------------------------- 萝卜王 / 王子
-- 血量按数值模拟定（tools/port/sim/endless_balance.lua，2026-12-11）：看视频的中等配装第 5 关约用 20% 逃跑时间、
-- 第 10–25 关约 45–65%，第 45–55 关撞墙；不看视频（只有草叉）能过第 5 关，第 10 关过不去
C.kings={
    {name='萝卜王',hp=2000,time=40,traits={}},
    {name='铁甲萝卜王',hp=9500,time=45,traits={'shell'}},
    {name='钻地萝卜王',hp=11000,time=50,traits={'burrow'}},
    {name='分身萝卜王',hp=23000,time=55,traits={'clone'}},
    {name='狂暴萝卜王',hp=34000,time=60,traits={'berserk'}},
}
C.mixGrowth=1.25            -- 第 30 关起每只王血量 ×1.25
C.traitNames={shell='铁甲',burrow='钻地',clone='分身',berserk='狂暴',regrow='疯长'}
C.traitHints={
    shell='铁甲：单下拔力 10 以上才打得动',
    burrow='钻地：每 10 秒换位置，看鼓起的土包',
    clone='分身：半血分成 3 个，戴王冠的是真身',
    berserk='狂暴：召唤爆炸萝卜追你，可引去炸它',
    regrow='疯长：走过的地方会长回萝卜',
}
-- 分身：血量到 50% 分出 2 个假身（各 8% 血、不会逃跑）；打死一个逃跑时间 +5 秒；假身活着时真身每秒回 1%
C.clone={at=.5,count=2,hp=.08,timeBonus=5,heal=.01,spread=2.2}
-- 狂暴：每 12 秒召唤 2 个爆炸萝卜追玩家；血量 < 30% 狂暴（移速 ×1.6、回血 ×2）
C.berserk={every=12,count=2,at=.3,speedMul=1.6,healMul=2}
-- 爆炸萝卜（狂暴王召唤 / 爆炸萝卜潮词缀）：追玩家，贴脸或引信到点就炸；半径 3.5、拔力 12 = 原版爆炸萝卜（打王 ×3）
C.bomb={speed=2.6,fuse=6,trigger=1.1,radius=3.5,power=12,stun=1.5,max=6}
-- 混合王的「萝卜疯长」：每秒在身边 1.6 米内长回 3 根
C.regrow={every=1,radius=1.6,count=3}
C.mixPool={'shell','burrow','clone','berserk'}
C.kingDelay=15              -- 王关开局 15 秒后出场
C.kingFraction=.15          -- 或者进度到 15%（先到为准）
C.princeFrom=3
C.princeAt=.4               -- 进度到 40% 时可能钻出萝卜王子
function C.princeChance(level) return level>=10 and .5 or .3 end
C.reviveSeconds=20
C.reviveLimit=5
C.bossBounty=.5             -- 打赢萝卜王：整块田萝卜价值的 50%
C.fastKillBonus=.3          -- 剩余时间 ≥ 一半：赏金再 +30%
C.princeBounty=.15
C.princeTicketChance=.3
C.eat={interval=2,radius=2,heal=.01,stagger=.6,staggerMul=1.5}
C.move={roam=.9,flee=1.6,fleeTime=1,fleeDamage=.04,seek=6}
C.shell={threshold=10,weak=.2,fraction=.3}
C.burrow={interval=10,duration=1.5,hop=8,feast=5}
C.escapeDig=2;C.digMul=.5
C.emerge=1.5
C.radius=.95                -- 萝卜王身体半径（米），王子 .6
function C.king(level)
    local k=math.max(1,math.floor(level/5))
    local base=C.kings[math.min(k,#C.kings)]
    local spec={kind='king',index=k,name=base.name,hp=base.hp,time=base.time,traits={}}
    for i,t in ipairs(base.traits) do spec.traits[i]=t end
    if k>#C.kings then
        -- 第 30 关起：4 种特性里随机 2 个（第 50 关起 3 个）+ 萝卜疯长；同一关卡号永远是同一组合
        spec.name='混合萝卜王';spec.hp=math.floor(C.kings[#C.kings].hp*C.mixGrowth^(k-#C.kings)+.5);spec.time=60
        local r=rng(level*131+7);local pool={}
        for i,t in ipairs(C.mixPool) do pool[i]=t end
        local n=level>=50 and 3 or 2;spec.traits={}
        for _=1,n do spec.traits[#spec.traits+1]=table.remove(pool,math.floor(r()*#pool)+1) end
        table.sort(spec.traits);spec.traits[#spec.traits+1]='regrow'
    end
    spec.radius=C.radius;spec.scale=3.2
    return spec
end
-- 王子血量 = 下一只萝卜王的 10%
function C.prince(level)
    local next=C.king(math.max(5,math.ceil(level/5)*5))
    return {kind='prince',index=0,name='萝卜王子',hp=math.max(150,math.floor(next.hp*.1+.5)),time=20,traits={},radius=.6,scale=2}
end
-- 分身的假身（没有王冠、不会逃跑、打死给真身 +5 秒）
function C.decoy(king)
    return {kind='decoy',index=king.index,name='分身',hp=math.max(1,math.floor(king.hp*C.clone.hp+.5)),time=1e6,traits={},
        radius=king.radius,scale=king.scale,decoy=true}
end

-- ---------------------------------------------------------------- 丰收关词缀（第 6 关起每关 1 个，第 15 关起 2 个）
C.affixFrom=6;C.affixTwoFrom=15
C.affixes={
    {id='hard',name='板结硬土',good=false,desc='土壤抗力 ×1.5'},
    {id='long',name='长萝卜田',good=false,desc='长萝卜占 60%，难拔，每根金币 ×2'},
    {id='bombs',name='爆炸萝卜潮',good=false,desc='爆炸萝卜每 30 秒来一个，炸到会晕 1.5 秒'},
    {id='stones',name='石头田',good=false,desc='田里混 10% 石头，拔不动；爆炸能炸碎（给少量金币）'},
    {id='gold',name='金萝卜田',good=true,desc='5% 是金萝卜（头顶有金光），每根金币 ×10'},
    {id='prince',name='王子出没',good=true,desc='本关必出萝卜王子'},
}
C.affixById={};for _,a in ipairs(C.affixes) do C.affixById[a.id]=a end
C.affixFx={hardSoil=1.5,longWeight=60,longPay=2,bombEvery=30,stoneFraction=.1,stonePay=1,goldFraction=.05,goldPay=10}
function C.affixCount(level) return level>=C.affixTwoFrom and 2 or level>=C.affixFrom and 1 or 0 end

-- 单关描述（确定性：只依赖整局种子和关卡号）
function C.level(level,seed)
    local r=rng((seed or 1)+level*7919)
    local spec={level=level,carrots=C.carrots(level),soil=C.soil(level),longWeight=C.longWeight(level),
        price=C.price(level),target=C.target(level),parTime=C.parTime(level),seed=math.floor(r()*2147483000)+1,affixes={}}
    if C.isKing(level) then spec.king=C.king(level)
    elseif level>=C.princeFrom and r()<C.princeChance(level) then spec.prince=C.prince(level) end
    if not spec.king then
        local pool={}
        for i,a in ipairs(C.affixes) do pool[i]=a.id end
        for _=1,C.affixCount(level) do spec.affixes[#spec.affixes+1]=table.remove(pool,math.floor(r()*#pool)+1) end
        table.sort(spec.affixes,function(a,b)
            local ga,gb=C.affixById[a].good,C.affixById[b].good
            if ga~=gb then return gb end -- 坏词缀在前
            return a<b
        end)
        local x=C.affixFx
        for _,id in ipairs(spec.affixes) do
            if id~='prince' then spec[id]=true end
            if id=='hard' then spec.soil=spec.soil*x.hardSoil
            elseif id=='long' then spec.longWeight=x.longWeight
            elseif id=='prince' and not spec.prince then spec.prince=C.prince(level) end
        end
        if spec.stones then
            -- 石头不算进目标：目标 = 能拔的萝卜 × 70%
            spec.target=math.ceil((spec.carrots-C.stoneCount(spec))*C.targetFraction)
        end
    end
    return spec
end
-- 石头 / 金萝卜：按关卡种子哈希，固定是哪些格子（读档不变）
-- 32 位整数混合哈希（Lehmer 一乘一模对连续格子号相关性太强，有的种子只出 1% 金萝卜）
local function hash(id,seed,stream)
    local h=(id*0x9E3779B1+(seed%2147483647)*0x85EBCA77+stream*0xC2B2AE3D)&0xffffffff
    h=((h~(h>>15))*0x2C1B3C6D)&0xffffffff
    h=((h~(h>>16))*0x45d9f3b)&0xffffffff
    h=((h~(h>>16))*0x45d9f3b)&0xffffffff
    return (h~(h>>16))%10000
end
-- 每格一个哈希值 v∈[0,10000)：石头占 [0,1000)，金萝卜占 [1000,1500)，两段不重叠
function C.isStone(spec,id) return spec.stones==true and id>1 and hash(id,spec.seed,1)<C.affixFx.stoneFraction*10000 end
function C.isGold(spec,id)
    if spec.gold~=true then return false end
    local v=hash(id,spec.seed,1);local lo=C.affixFx.stoneFraction*10000
    return v>=lo and v<lo+C.affixFx.goldFraction*10000
end
local stoneMemo={}
function C.stoneCount(spec)
    if not spec.stones then return 0 end
    local key=spec.seed..':'..spec.carrots
    if not stoneMemo[key] then
        local n=0;for id=1,spec.carrots do if C.isStone(spec,id) then n=n+1 end end
        stoneMemo[key]=n
    end
    return stoneMemo[key]
end
function C.affixNames(spec)
    local out={}
    for _,id in ipairs(spec.affixes or {}) do out[#out+1]=C.affixById[id].name end
    return table.concat(out,' · ')
end

-- ---------------------------------------------------------------- 整备面板
-- kind: branch=萝卜原有升级项（等级写进 s.levels）；attr=无尽属性；weapon=神器（Lv1–6）
C.items={
    {id='fork_power',kind='branch',group='工具',name='草叉 · 拔力',base=30},
    {id='fork_rate',kind='branch',group='工具',name='草叉 · 频率',base=30},
    {id='fork_width',kind='branch',group='工具',name='草叉 · 宽度',base=30},
    {id='fork_length',kind='branch',group='工具',name='草叉 · 长度',base=30},
    {id='launcher_power',kind='branch',group='工具',name='榴弹器 · 拔力',base=60,need='launcher'},
    {id='launcher_rate',kind='branch',group='工具',name='榴弹器 · 射速',base=60,need='launcher'},
    {id='launcher_radius',kind='branch',group='工具',name='榴弹器 · 半径',base=60,need='launcher'},
    {id='launcher_burst',kind='branch',group='工具',name='榴弹器 · 连发',base=80,need='launcher'},
    {id='tiller',kind='weapon',group='神器',name='旋耕收割机',icon='fork',base=150,max=6,
        desc='按住连续翻土，前方一条带状区域持续拔起'},
    {id='cyclone',kind='weapon',group='神器',name='飓风吸收器',icon='vacuum',base=150,max=6,
        desc='按住吸拔准星附近；Lv3 起掀起龙卷风'},
    {id='railgun',kind='weapon',group='神器',name='电磁萝卜炮',icon='launcher',base=150,max=6,
        desc='电磁弹吸附地面蓄能后大爆炸；单发拔力最高，破铁甲最好用'},
    {id='bunny',kind='weapon',group='神器',name='兔子大炮',icon='carrot',base=150,max=6,
        desc='发射兔子落地刨出一圈；落点自动偏向萝卜王，兔子会追着王咬'},
    {id='thunder',kind='weapon',group='神器',name='雷霆钉耙',icon='fork',base=150,max=6,
        desc='近身横扫 + 电弧在萝卜间链跳，会跳到分身上；Lv3 起引天雷'},
    {id='laser',kind='weapon',group='神器',name='激光犁',icon='totem',base=150,max=6,
        desc='光束在地上留标记，过一会儿引爆；标记粘在王身上，钻地也跟着走'},
    {id='power',kind='attr',group='属性',name='力大无穷',icon='hands',base=40,max=8,per=.12,desc='全部工具拔力 +12%'},
    {id='weak',kind='attr',group='属性',name='弱点洞察',icon='carrot',base=40,max=5,per=.1,desc='对萝卜王伤害 +10%'},
    {id='delay',kind='attr',group='属性',name='拖延战术',icon='gear',base=40,max=5,per=3,desc='萝卜王逃跑时间 +3 秒'},
    {id='rope',kind='attr',group='属性',name='绊脚绳',icon='jump',base=30,max=5,per=.08,desc='萝卜王移速 −8%'},
    {id='midas',kind='attr',group='属性',name='点石成金',icon='coin',base=30,max=5,per=.15,desc='每根萝卜金币 +15%'},
    {id='aura',kind='attr',group='属性',name='丰收光环',icon='carrot',base=50,max=5,desc='身边的萝卜自动被拔起'},
    {id='sprint',kind='branch',group='属性',name='冲刺速度',base=30},
    {id='double_jump',kind='branch',group='属性',name='二段跳冲击',base=60},
    {id='overload',kind='attr',group='属性',name='无限突破 · 拔力过载',icon='hands',base=400,max=999,per=.08,from=16,desc='全部拔力 +8%（不封顶）'},
    {id='extend',kind='attr',group='属性',name='无限突破 · 时光延展',icon='gear',base=400,max=15,per=2,from=16,desc='萝卜王逃跑时间 +2 秒'},
    {id='gravity',kind='attr',group='属性',name='无限突破 · 重力迟滞',icon='jump',base=400,max=5,per=.12,from=16,desc='萝卜王移速 −12%（和绊脚绳合计最多 −60%）'},
}
C.byId={};for _,item in ipairs(C.items) do C.byId[item.id]=item end
-- 工具补给（同烧草海草塔的火种补给）：草叉起步；看 1 次视频直接拿到旋耕收割机（没买过的榴弹器一起给）；
-- 视频不可用（宿主不支持 / 刚刚拉不起来）时才露出 240 金币买榴弹器过渡。
C.supply={
    {tier=2,tool='launcher',name='榴弹器',icon='launcher',coins=240},
    {tier=3,weapon='tiller',name='旋耕收割机',icon='fork'},
}
C.adDownSeconds=60          -- 视频当场拉不起来后，这么多秒内按「视频不可用」处理（同海草塔 AD_DOWN_SEC）
C.weaponOrder={'tiller','cyclone','railgun','bunny','thunder','laser'}
-- 宝箱神器（同海草塔宝箱神装）：第 4 关起田间补给箱 / 萝卜王子宝箱可能开出，每关最多 1 把；
-- 没开出就累计保底；开出后保留 5 分钟，期间看视频永久解锁，过期回到掉落池。旋耕收割机只走工具补给。
C.drop={minLevel=4,base=.12,step=.15,offerSeconds=300,weapons={'cyclone','railgun','bunny','thunder','laser'}}
function C.dropChance(dry) return math.min(1,C.drop.base+math.max(0,math.floor(dry))*C.drop.step) end
-- 数值参照海草塔 rogue_cards 六把神装的节奏 / 半径 / 射程曲线，拔力换算到萝卜的抗力（3–12）与萝卜王血量。初值，待真机调。
local function at(list) return function(lv) return list[math.max(1,math.min(#list,lv))] end end
C.weapons={
    tiller={tick=.1,cap=48,power=function(lv) return 6+2.4*(lv-1) end,width=function(lv) return 1.6+.24*(lv-1) end,
        length=function(lv) return 2.4+.3*(lv-1) end,offset=1},
    cyclone={tick=.1,cap=48,range=6,power=function(lv) return 4.5+2.5*(lv-1) end,radius=function(lv) return 1.4+.2*(lv-1) end,
        tornadoFrom=3,tornadoEvery=6,tornadoTime=4,tornadoRadius=1.2,tornadoPower=6,tornadoTick=.2},
    -- 电磁萝卜炮：每发间隔 1.45→0.84 秒，打到准星处吸附 0.5 秒后爆炸；Lv3 起两道副爆，Lv6 再追加两次轰炸
    railgun={cap=60,range=14,delay=.5,speed=30,cadence=at({1.45,1.28,1.16,1.04,.94,.84}),radius=at({1.65,1.82,2.01,2.18,2.38,2.57}),
        power=function(lv) return 45+11*(lv-1) end,subFrom=3,subMul=.35,subRadius=.6,splitAt=6,splitMul=.5},
    -- 兔子大炮：每发间隔 1.15→0.82 秒、每发 1/2/3 只；落地刨一圈，之后 2.5 秒追咬 5 米内的王
    bunny={cap=40,range=20,flight=.6,cadence=at({1.15,.97,.97,.97,.82,.82}),count=at({1,1,2,2,2,2}),radius=at({1.5,1.5,1.5,1.5,1.875,1.875}),
        power=function(lv) return 14+3*(lv-1) end,bite=function(lv) return 3+.4*(lv-1) end,biteTick=.25,chase=2,seek=5,snap=6,hop=3.2},
    -- 雷霆钉耙：近身扇形横扫（100°）；电弧从命中点链跳 1→4 次（先跳王 / 分身）；Lv3 起每 4 挥引天雷，Lv6 每 3 挥两道
    thunder={cap=30,angle=100,cadence=at({.34,.3,.3,.3,.26,.26}),reach=at({2.8,3.1,3.1,3.6,3.6,4.4}),chains=at({1,2,2,2,4,4}),
        power=function(lv) return 14+3*(lv-1) end,chainMul=.7,chainRange=4,boltFrom=3,boltEvery=at({4,4,4,4,4,3}),boltCount=at({1,1,1,1,1,2}),
        boltRadius=1.4,boltPower=function(lv) return 20+6*(lv-1) end},
    -- 激光犁：按住每 0.25 秒在光束末端落一个标记，延迟 2.4→1.4 秒引爆；标记打在王身上就粘着走（钻地也跟着）
    laser={cap=24,tick=.25,range=at({10,11.5,11.5,14,15.5,17}),delay=at({2.4,2.2,2,1.8,1.6,1.4}),max=at({8,8,8,12,12,16}),
        radius=at({.9,1.06,1.06,1.06,1.06,1.06}),burstMul=1.4,burstFrom=3,beams=at({1,1,1,1,1,3}),spread=6,
        power=function(lv) return 12+4*(lv-1) end},
}
C.aura={tick=.5,radius=function(lv) return .9+.25*lv end,power=function(lv) return 1.5*lv end}
function C.itemPrice(item,count) return round(item.base*1.5^count) end
return C
