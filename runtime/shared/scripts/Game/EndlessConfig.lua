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

-- ---------------------------------------------------------------- 萝卜王 / 王子
C.kings={
    {name='萝卜王',hp=600,time=40,traits={}},
    {name='铁甲萝卜王',hp=3000,time=45,traits={'shell'}},
    {name='钻地萝卜王',hp=7000,time=50,traits={'burrow'}},
    {name='分身萝卜王',hp=13000,time=55,traits={'shell','burrow'}},
    {name='狂暴萝卜王',hp=20000,time=60,traits={'shell','burrow'}},
}
C.traitNames={shell='铁甲',burrow='钻地'}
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
        spec.name='混合萝卜王';spec.hp=math.floor(C.kings[#C.kings].hp*1.3^(k-#C.kings)+.5);spec.time=60
        spec.traits={'shell','burrow'}
    end
    spec.radius=C.radius;spec.scale=3.2
    return spec
end
function C.prince(level)
    return {kind='prince',index=0,name='萝卜王子',hp=math.max(120,math.floor(C.refDps(level)*10+.5)),time=20,traits={},radius=.6,scale=2}
end
-- 单关描述（确定性：只依赖整局种子和关卡号）
local function rng(seed)
    local s=math.floor(seed)%2147483647;if s<=0 then s=s+2147483646 end
    return function() s=(s*48271)%2147483647;return (s-1)/2147483646 end
end
C.rng=rng
function C.level(level,seed)
    local r=rng((seed or 1)+level*7919)
    local spec={level=level,carrots=C.carrots(level),soil=C.soil(level),longWeight=C.longWeight(level),
        price=C.price(level),target=C.target(level),parTime=C.parTime(level),seed=math.floor(r()*2147483000)+1}
    if C.isKing(level) then spec.king=C.king(level)
    elseif level>=C.princeFrom and r()<C.princeChance(level) then spec.prince=C.prince(level) end
    return spec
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
    {id='power',kind='attr',group='属性',name='力大无穷',icon='hands',base=40,max=8,per=.12,desc='全部工具拔力 +12%'},
    {id='weak',kind='attr',group='属性',name='弱点洞察',icon='carrot',base=40,max=5,per=.1,desc='对萝卜王伤害 +10%'},
    {id='delay',kind='attr',group='属性',name='拖延战术',icon='gear',base=40,max=5,per=3,desc='萝卜王逃跑时间 +3 秒'},
    {id='rope',kind='attr',group='属性',name='绊脚绳',icon='jump',base=30,max=5,per=.08,desc='萝卜王移速 −8%'},
    {id='midas',kind='attr',group='属性',name='点石成金',icon='coin',base=30,max=5,per=.15,desc='每根萝卜金币 +15%'},
    {id='aura',kind='attr',group='属性',name='丰收光环',icon='carrot',base=50,max=5,desc='身边的萝卜自动被拔起'},
    {id='sprint',kind='branch',group='属性',name='冲刺速度',base=30},
    {id='double_jump',kind='branch',group='属性',name='二段跳冲击',base=60},
}
C.byId={};for _,item in ipairs(C.items) do C.byId[item.id]=item end
-- 工具补给（同烧草海草塔的火种补给）：草叉起步；看 1 次视频直接拿到旋耕收割机（没买过的榴弹器一起给）；
-- 视频不可用（宿主不支持 / 刚刚拉不起来）时才露出 240 金币买榴弹器过渡。
C.supply={
    {tier=2,tool='launcher',name='榴弹器',icon='launcher',coins=240},
    {tier=3,weapon='tiller',name='旋耕收割机',icon='fork'},
}
C.adDownSeconds=60          -- 视频当场拉不起来后，这么多秒内按「视频不可用」处理（同海草塔 AD_DOWN_SEC）
C.weaponOrder={'tiller','cyclone'}
-- 宝箱神器（同海草塔宝箱神装）：第 4 关起田间补给箱 / 萝卜王子宝箱可能开出，每关最多 1 把；
-- 没开出就累计保底；开出后保留 5 分钟，期间看视频永久解锁，过期回到掉落池。旋耕收割机只走工具补给。
C.drop={minLevel=4,base=.12,step=.15,offerSeconds=300,weapons={'cyclone'}}
function C.dropChance(dry) return math.min(1,C.drop.base+math.max(0,math.floor(dry))*C.drop.step) end
C.weapons={
    tiller={tick=.1,cap=48,power=function(lv) return 6+2*(lv-1) end,width=function(lv) return 1.6+.24*(lv-1) end,
        length=function(lv) return 2.4+.3*(lv-1) end,offset=1},
    cyclone={tick=.1,cap=48,range=6,power=function(lv) return 4.5+2.5*(lv-1) end,radius=function(lv) return 1.4+.2*(lv-1) end,
        tornadoFrom=3,tornadoEvery=6,tornadoTime=4,tornadoRadius=1.2,tornadoPower=6,tornadoTick=.2},
}
C.aura={tick=.5,radius=function(lv) return .9+.25*lv end,power=function(lv) return 1.5*lv end}
function C.itemPrice(item,count) return round(item.base*1.5^count) end
return C
