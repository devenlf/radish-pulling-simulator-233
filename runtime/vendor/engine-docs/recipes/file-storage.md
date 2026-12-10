# 本地文件存储（游戏存档）

> ⚠️ **客户端云端存档**请参考 [`clientCloud` API](client-cloud-score.md)，本文档仅涉及本地文件存储。

## 目录隔离

UrhoX 的文件 API 与标准 Urho3D 一致（`File`、`FileSystem` 用法不变），**核心区别是引擎自动提供项目+用户双重隔离**：

- **项目隔离**：项目 A 无法访问项目 B 的数据
- **用户隔离**：同一项目内，用户 A 的存档与用户 B 互不可见

隔离完全透明，脚本只需使用相对路径：

```lua
-- 直接写文件名，引擎自动存到当前项目、当前用户的专属目录下
local file = File("save.json", FILE_WRITE)
```

- `File()` / `File:Open()` 和 `fileSystem` 的路径方法（`FileExists`、`CreateDir`、`ScanDir`、`Delete`、`Rename`、`Copy` 等）都相对存档目录解析。绝对路径和含 `..` 的路径会被拒绝（`File()` 返回 `nil`，其他方法返回 `false` 或空表）。
- 存档目录里只有游戏自己写入的文件。读取随游戏发布的资源用 `cache:GetResource()` / `cache:GetFile()`，不要用 `File()`。

## 主要用途

### 游戏存档（JSON 推荐）

```lua
-- 保存
local file = File("save.json", FILE_WRITE)
if file:IsOpen() then
    file:WriteString(cjson.encode({ level = 5, score = 1200, inventory = {"sword", "shield"} }))
    file:Close()
end

-- 读取
if fileSystem:FileExists("save.json") then
    local file = File("save.json", FILE_READ)
    if file:IsOpen() then
        local ok, data = pcall(cjson.decode, file:ReadString())
        file:Close()
        if ok then
            print("Level:", data.level)
        end
    end
end
```

### 多存档槽位

```lua
fileSystem:CreateDir("saves")

-- 保存到槽位
local file = File("saves/slot" .. slotId .. ".json", FILE_WRITE)
if file:IsOpen() then
    file:WriteString(cjson.encode(saveData))
    file:Close()
end

-- 列出所有存档
local files = fileSystem:ScanDir("saves/", "*.json", SCAN_FILES, false)
for _, name in ipairs(files) do
    print("Found save:", name)
end
```

## 注意事项

| 事项 | 说明 |
|------|------|
| **Web（WASM）** | 浏览器支持 OPFS 时存档写入 OPFS 持久存储，刷新或重新打开页面后仍在；OPFS 不可用时退回内存文件系统，**刷新即丢失**。可用 `fileSystem:HasPersistentFS()` 判断（原生平台恒为 `true`）。玩家清除网站数据也会清空存档；需要跨设备或必须可靠保存的数据用 `clientCloud` |
| **服务端模式** | 服务端（Server 模式）**完全屏蔽**文件读写，所有操作返回 nil/false，同时在日志打一条 ERROR（如 `FileSystem:FileExists is not allowed`，不是崩溃）。存档逻辑只能放客户端；双端共用的模块先用 `IsServerMode()` 跳过文件操作 |

## 不可用的 API

以下标准 Lua/Urho3D API 已被沙箱移除：

| API | 替代方案 |
|-----|---------|
| `io` 库 | 使用 `File` |
| `loadfile()` / `dofile()` | 使用 `require` |
| `os.execute()` / `os.remove()` / `os.rename()` | 删除/改名用 `fileSystem:Delete()` / `fileSystem:Rename()`；`os.clock`/`os.time`/`os.date`/`os.difftime` 仍可用 |
| `NamedPipe` / `PackageFile` | — |
| `FileSystem:SystemCommand()` 等系统命令 | — |
| `FileSystem:GetProgramDir()` 等路径 getter | 返回空字符串 |
