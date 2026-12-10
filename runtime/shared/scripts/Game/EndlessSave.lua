-- 无尽模式存档：独立文件（不碰经典 / 爆爽 / 教程存档），主档 + 备份，写后回读校验。
-- 记录：{version=1, best={level=, kings=}, run=EndlessRun 快照或 nil}。最高纪录在结算 / 放弃后保留。
-- io 可注入（无头测试用内存表）：{read=function(path) → string|nil, write=function(path,raw) → bool}
local Run=require('Game/EndlessRun')
local S={primary='carrots-endless-save.json',backup='carrots-endless-backup.json'}
S.__index=S

local function fileIO()
    return {
        read=function(path)
            if not fileSystem:FileExists(path) then return nil end
            local f=File(path,FILE_READ);if not f:IsOpen() then return nil end
            local raw=f:ReadString();f:Close();return raw
        end,
        write=function(path,raw)
            local f=File(path,FILE_WRITE);if not f:IsOpen() then return false end
            f:WriteString(raw);f:Close();return true
        end,
    }
end
function S.new(io,json)
    return setmetatable({io=io or fileIO(),json=json or cjson,record=nil,lastError=nil},S)
end
local function bestOf(t)
    local b=type(t)=='table' and t.best or nil
    local level=type(b)=='table' and type(b.level)=='number' and b.level>=0 and b.level<1e6 and math.floor(b.level) or 0
    local kings=type(b)=='table' and type(b.kings)=='number' and b.kings>=0 and b.kings<1e6 and math.floor(b.kings) or 0
    return {level=level,kings=kings}
end
function S:decode(raw)
    if type(raw)~='string' then return nil end
    local ok,t=pcall(self.json.decode,raw)
    if not ok or type(t)~='table' or t.version~=1 then return nil end
    local record={version=1,best=bestOf(t)}
    if t.run~=nil then
        local run=Run.fromSnapshot(t.run)
        if not run then return nil end
        record.run=run
    end
    return record
end
-- 读档：主档坏了读备份；都没有返回空记录
function S:load()
    local status='new'
    local record=self:decode(self.io.read(S.primary))
    if record then status='loaded'
    else
        record=self:decode(self.io.read(S.backup))
        if record then status='recovered' elseif self.io.read(S.primary) then status='corrupt' end
    end
    self.record=record or {version=1,best={level=0,kings=0}}
    return self.record,status
end
function S:get() return self.record or self:load() end
function S:run() return self:get().run end
function S:best() return self:get().best end
function S:encode(record)
    local t={version=1,best=record.best,run=record.run and record.run:snapshot() or nil}
    local ok,raw=pcall(self.json.encode,t)
    return ok and raw or nil
end
function S:save(run)
    local record=self:get()
    if run~=nil then record.run=run end
    local raw=self:encode(record)
    if not raw then self.lastError='存档编码失败';return false end
    local old=self.io.read(S.primary)
    if old and self:decode(old) and not self.io.write(S.backup,old) then self.lastError='备份写入失败';return false end
    if not self.io.write(S.primary,raw) or not self:decode(self.io.read(S.primary)) then self.lastError='存档写入失败';return false end
    self.lastError=nil;return true
end
-- 记最高关（已通过的关卡数）与打倒的萝卜王数
function S:recordBest(level,kings)
    local b=self:get().best
    local changed=false
    if level>b.level then b.level=level;changed=true end
    if (kings or 0)>b.kings then b.kings=kings;changed=true end
    return changed
end
-- 结算 / 放弃：清掉这一局，最高纪录保留
function S:clear()
    local record=self:get();record.run=nil
    return self:save()
end
return S
