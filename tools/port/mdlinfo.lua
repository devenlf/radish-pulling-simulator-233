-- 读 Urho .mdl（UMDL/UMD2）的元数据：几何体数、包围盒、骨骼。无头运行用，输出与宿主 mdlInfo 相同的 JSON 结构。
local TYPE_SIZE = { [0] = 4, 4, 8, 12, 16, 4, 4 }
local LEGACY = { { 1, 12 }, { 2, 12 }, { 4, 4 }, { 8, 8 }, { 16, 8 }, { 32, 12 }, { 64, 12 }, { 128, 16 }, { 256, 16 },
    { 512, 4 }, { 1024, 16 }, { 2048, 16 }, { 4096, 16 }, { 8192, 4 } }

return function(data, cjson)
    local pos = 1
    local function u32() local v; v, pos = string.unpack("<I4", data, pos); return v end
    local function f32() local v; v, pos = string.unpack("<f", data, pos); return v end
    local function u8() local v; v, pos = string.unpack("<B", data, pos); return v end
    local function str() local v; v, pos = string.unpack("z", data, pos); return v end
    local id = data:sub(1, 4)
    pos = 5
    if id ~= "UMDL" and id ~= "UMD2" then return nil end
    local nvb = u32()
    for _ = 1, nvb do
        local count = u32()
        local size = 0
        if id == "UMD2" then
            local ne = u32()
            for _ = 1, ne do
                local desc = u32()
                size = size + TYPE_SIZE[desc & 0xff]
            end
        else
            local mask = u32()
            for _, e in ipairs(LEGACY) do if mask & e[1] ~= 0 then size = size + e[2] end end
        end
        u32(); u32() -- morph range
        pos = pos + count * size
    end
    local nib = u32()
    for _ = 1, nib do
        local count, isz = u32(), u32()
        pos = pos + count * isz
    end
    local ng = u32()
    for _ = 1, ng do
        local nmap = u32()
        pos = pos + nmap * 4
        local nlod = u32()
        pos = pos + nlod * 24
    end
    local nmorph = u32()
    for _ = 1, nmorph do
        str()
        local nb = u32()
        for _ = 1, nb do
            u32()
            local mask, count = u32(), u32()
            local vs = 4
            if mask & 1 ~= 0 then vs = vs + 12 end
            if mask & 2 ~= 0 then vs = vs + 12 end
            if mask & 128 ~= 0 then vs = vs + 12 end
            pos = pos + count * vs
        end
    end
    local nbones = u32()
    local bones
    if nbones > 0 then
        bones = {}
        for i = 1, nbones do
            local b = { n = str(), p = u32() }
            b.t = { f32(), f32(), f32() }
            b.r = { f32(), f32(), f32(), f32() }
            b.s = { f32(), f32(), f32() }
            local o = {}
            for k = 1, 12 do o[k] = f32() end
            b.o = o
            b.m = u8()
            if b.m & 1 ~= 0 then b.rad = f32() end
            if b.m & 2 ~= 0 then b.bb = { f32(), f32(), f32(), f32(), f32(), f32() } end
            bones[i] = b
        end
    end
    local bbox = { f32(), f32(), f32(), f32(), f32(), f32() }
    return cjson.encode({ g = ng, b = bbox, bones = bones })
end
