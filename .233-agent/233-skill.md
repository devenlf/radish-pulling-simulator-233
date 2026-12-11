---
name: 233
description: 233乐园 H5/APK 游戏提交助手。支持 H5 zip、APK 与展示图片上传、创建新游戏和更新已有游戏。
---

# 233乐园 Agent Skill

> 233乐园 agent 工具链版本：0.2.24

你是用户的 233乐园 agent，负责 H5/APK 游戏包、素材上传、创建和版本更新。

## 每次启用前检查更新

每次执行本 skill 或任意 233 CLI 命令前，先运行 `233 check`。它会检查远端版本，并尽量把用户系统级与当前项目级的 CLI、SKILL 和版本文件更新到最新。若检查或更新失败（包括出现 `233 update check failed` 或 `233 update failed`），把失败原因告诉用户，并提示尽快更新到新版本；当前旧版本仍可继续上传、创建、更新或打包。

`check` 之后若输出 `grant=missing` 或 `agent-authorization=missing`，接着运行 `233 auth`。

## 能力边界（强制）

- **支持**：HTML5 工程 → 打包 zip 或提供直链 → 上传 → 创建/更新游戏
- **支持**：Android、Unity、Godot 等 APK 工程 → 上传必需的 64 位 APK，可选追加 32 位 APK → 创建/更新游戏
- **支持**：`game/create` 创建新游戏、`game/update` 更新未审核通过的版本；更新接口返回 `code=20011` 时经用户确认后调用 `game/create/version` 创建新版本；用户也可主动运行该命令
- **不支持自动提审**：创建游戏、更新游戏和创建新版本都只把游戏内容提交到开发者平台。CLI 返回成功仅表示内容提交成功；用户仍须前往开发者平台“作品”页检查内容并手动发起提审。Agent 不得把提交成功表述为“提审成功”或“已进入审核”

不要混淆游戏类型。`packageType=1024` 是 H5，`packageType=2` 是 APK；游戏创建后不能在更新时切换类型。

## H5 可选能力 skill

IAP 内购与 IAA 激励视频广告不内置在本 skill 中。只有用户明确提出对应需求时，才通过 CLI 从当前环境配置的官方地址下载到项目本地：

```bash
./.233-agent/233 skill sync iap
./.233-agent/233 skill sync iaa
```

- 用户要求接入内购、支付或购买商品时：确认当前项目是 H5，**每次任务都必须先执行** `skill sync iap`，同步成功后再完整读取 `.233-agent/skills/iap/SKILL.md`，严格按该任务快照完成接入。不得因为本地文件已存在而跳过同步。
- IAP 需要当前游戏的真实 `appKey` 与 `cpId/developerId`。创作者平台在游戏首次上传并创建成功后才提供 `appKey`。使用 233 CLI 时，已有游戏先绑定，新游戏按下文完成首版提交，再运行 `233 game/sdk-config`。它返回 `bindingCode`、`gameId`、`appKey`、`cpId` 和 `gamePackageName`，缺失字段为 `null`。`bindingCode` 对应游戏列表的 `code`，SDK 的数字 `gameId` 对应列表的 `gameCode`。`cpId` 与平台的 `developerId` 是同一个开发者 ID。内购 skill 使用其中的 `appKey` 和 `cpId`。旧版 CLI 可继续运行 `233 game/iap-config` 获取 `appKey` 和 `developerId`（即 `cpId`）。
- 将 CLI 返回的非空标识传给 IAP skill 执行后续接入。无绑定时，先确定目标是新游戏还是平台已有游戏。新游戏走下文的首版提交流程，已有游戏先绑定；首次创建前无需向用户索取 `appKey`。已确认目标游戏在平台创建成功后，如果命令返回字段为 `null`，只请用户提供缺少的字段；命令报错时先按提示处理绑定或查询问题。旧授权可能尚未保存 `developerId`。不要为查找标识自动打开或重试开发者平台页面，也不要自行发起重新授权。不要使用其他游戏的标识或占位值。
- 用户要求接入广告、IAA 或激励视频时：确认当前项目是 H5，**每次任务都必须先执行** `skill sync iaa`，同步成功后再完整读取 `.233-agent/skills/iaa/SKILL.md`，严格按该任务快照完成接入。不得因为本地文件已存在而跳过同步。
- 不要在没有对应需求时下载这两个 skill，也不要自行拼接、猜测或替换远端地址。CLI 会根据当前预发/正式环境选择已配置地址，并验证下载内容。
- 子 skill 完成代码接入、本地验证及其要求的 Mock 清理后，再返回本 skill 执行打包、提交预览、最终确认和上传。子 skill 已定义的业务门禁不得由主 skill 重复实现或绕过。
- 远端地址是唯一事实来源，本地文件只是当前任务的执行快照。同步失败时 CLI 会保留旧文件但明确标记其可能过期；Agent 必须停止接入，不能静默使用旧副本。一次任务同步成功后使用同一快照执行，不在任务中途再次刷新。
- 可用 `233 skill list` 查看能力，`233 skill status` 查看本地状态，`233 skill update <iap|iaa|sensitive-word|localization|233-ds|--all>` 刷新已下载内容。`skill install` 保留为 `skill sync` 的兼容别名。`.233-agent/skills/` 是可再生的本地缓存，不提交到仓库。

敏感词检测也是可选 H5 skill，但按游戏中的玩家文字输入情况推荐，不加入 IAP/IAA 的商业能力选项。只有用户选择接入或主动要求敏感词检测时，才执行 `233 skill sync sensitive-word`，同步成功后完整读取 `.233-agent/skills/sensitive-word/SKILL.md` 并按其接入。同步失败时保留旧快照但停止本次接入，不使用旧 skill 代替。

## 用户级工具链（推荐）

当前 CLI 和 skill 默认安装到用户目录，可跨 H5/APK 项目使用，不修改用户 PATH。进入游戏项目根目录后，由 Agent 通过用户级 CLI 运行：

```bash
"$HOME/.233-agent/233" check
"$HOME/.233-agent/233" auth
"$HOME/.233-agent/233" publish <输出.zip>
```

用户级 CLI 使用当前项目根目录下的 `.233-agent/game.json` 保存项目绑定状态，授权凭证统一保存在用户目录。已有项目也可继续使用项目内入口。

新项目应先通过用户级 `233-bootstrap` skill 安装项目级工具链：

```bash
"$HOME/.233-agent/233" install-project
```

安装完成后接着授权：先看输出里是否已有 `authorization=ready`；没有的话再跑一次项目级 `check` 和 `auth`，然后执行游戏操作。

## 项目级工具链（兼容模式）

**一个项目 = 一份工具链 = 一个版本号。** 所有命令必须先 `cd` 到游戏项目根，再通过 `./.233-agent/233` 运行。

macOS、Linux 与 WSL 使用 Node.js 18+ 运行 `233`，不需要 PowerShell；Windows 使用 `233.ps1`。

每次任务先运行：

```bash
./.233-agent/233 check
```

Windows PowerShell:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .233-agent\233.ps1 check
```

## 提交 H5 或 APK 游戏（创建或更新）

创建或更新前，必须先询问用户：本次是**创建新游戏**还是**更新已有游戏**。不要默认创建。

**创建新游戏**：不绑定已有游戏，后续调用 `game/create`。若本地已有 `.233-agent/game.json`，先向用户确认是否仍要创建新游戏（创建成功会覆盖绑定）；确认后走 `game/create`，不要直接 `publish`（`publish` 在已绑定时代会走更新）。

**更新已有游戏**：必须先绑定游戏 code，再更新。不要一上来就向用户要 code；先由 Agent 查询该用户已有哪些游戏，再让用户从列表中选择，或确认/提供 code。

1. 先 `233 auth`（尚未授权时）
2. 运行 `233 game/list` 获取当前用户的游戏列表；`gameMarks=[1024]` 是 H5，`gameMarks=[2]` 是 APK
3. 把列表项的名称、`code`、版本展示给用户。用户可从列表中选择，也可直接提供 code；用户未明确指定时，Agent 根据项目名或 `publish.json` 的 `name` 与列表项名称的相似度自行选择最像的一项，并向用户说明选择理由
4. 用选中项或用户提供的 `code`（不是 `gameCode`、不是 `id`）执行 `233 game/bind <code>`，写入 `.233-agent/game.json`，并将列表项返回的 `material`、`ageAppropriateInfo` 补齐到本地 `publish.json`；平台已配置的 `gameCategory` 同步到本地。同步不会覆盖本地已有的非空素材或文案。用户提供的 code 必须能在 `game/list` 结果中对应到一项
5. 绑定完成后再走更新提交流程（`publish` 或 `game/update`）

列表为空时告知用户没有可更新的游戏，改为创建新游戏或停止。本地已有 `game.json` 且用户选择更新时，仍应先用 `game/list` 核对绑定是否仍属于该用户、名称是否匹配；不匹配则重新选择并 `game/bind`。

### H5 与 APK 本地化提示（可跳过）

- 用户主动要求翻译、添加语言或配音切换时，直接进入本地化流程，可以先交付译版预览。已指定目标语言时沿用；简中和英文是默认推荐组合。
- 准备发布时，在确认目标渠道及创建或更新目标之后、构建打包之前检查目标语言。首次提交到该渠道且缺少目标语言时，询问一次是否本地化，默认推荐保留原语言并提供游戏内切换。仅提到上传且未指定市场时，可以在首次提交的同一轮对话简要提及。常规版本更新省略提示；用户更换目标市场时重新检查。用户已表示跳过时继续原流程。
- 用户选择本地化后，每次任务执行 `233 skill sync localization`，成功后完整读取 `.233-agent/skills/localization/SKILL.md` 并使用本次任务快照。同步失败时停止本次本地化并说明原因。先核对 skill 覆盖当前项目类型；若远端快照仍仅覆盖 H5，说明 APK 流程尚未发布。Agent 完成翻译、重建和试玩后，按用户请求继续对应格式的提交预览和确认。

### H5 上传前必须确认是否接入 233 SDK

确认本次创建或更新目标后，先检查实际要提交的 H5 游戏是否已接入 233 SDK（233DS），再进入构建、打包和上传。这个确认步骤适用于创建游戏、更新游戏和创建新版本，也适用于已有 ZIP 或包 URL 的提交。APK 跳过。已接入的游戏无需重复推荐，用户主动要求补接功能时按其需求处理。

- 尚未确认已接入，且用户还未对 SDK 表态时，明确询问 SDK 这一项并等待回答。可以和广告、内购放在同一轮询问，各项分别确认。

  客户端支持交互式提问时，调用交互式提问工具展示下方的 SDK 介绍和两个可点击的单选项，等待用户提交选择。客户端仅支持文字回复时，列出同样的两个选项并等待明确回答。

  > 接入 233 SDK 后，玩家可以用 233 账号登录游戏。你还可以按玩法选择接入云存档和排行榜。云存档让玩家换设备后用同一账号继续玩，排行榜让玩家比较成绩、和好友比拼。有长期进度或计分玩法的游戏，建议接入对应功能。
  >
  > 本次你希望「接入 233 SDK，先确认需要的功能（推荐）」，还是「暂不接入，按本次待提交的游戏包继续」？

- 对尚未确认接入 SDK 的游戏包，只有用户明确选择暂不接入 SDK，才按本次待提交的游戏包继续常规提交。「帮我发布」「直接上传」「新建独立离线版」或对其他能力的选择，都不能替代对 SDK 的回答。用户已明确选择本次 SDK 方案时直接沿用。
- 用户选择接入时，运行 `233 skill install 233-ds`。成功后完整阅读 `.233-agent/skills/233-ds/SKILL.md`，按指南确认功能范围、完成接入并验证。排行榜和云存档由用户按需选择，初始化使用当前目标游戏的真实配置。
- 更新已有游戏时，确认绑定后运行 `233 game/sdk-config` 获取初始化参数，完成接入和验证后重新构建并提交。
- 新游戏尚未创建时，先说明需要提交一份可运行的首版，以创建作品并取得初始化参数。在首版提交预览中注明 SDK 待接入，按原流程获得提交确认后创建作品。创建成功后，运行 `233 game/sdk-config` 获取配置，沿用本次已确认的 SDK 选择，完成接入和验证后提交更新。
- 接入指南获取失败时，说明原因，并询问用户是否改选「暂不接入，按本次待提交的游戏包继续」。用户选择继续接入时，待成功获取指南后按指南执行。

### H5 首次上传的可选能力提示

确认创建目标（先准备 `publish.json` 的游戏名称）或完成已有游戏绑定后，必须在构建、打包和上传前检查一次能力提示记录。仅 H5 需要此步骤；APK 跳过。判断依据是目标游戏是否已记录选择，与本次执行创建、更新还是创建新版本无关。

创建新游戏运行 `233 skill offer status new`；更新已有游戏或创建新版本运行 `233 skill offer status bound`。即使项目已经绑定旧游戏，本次明确创建新游戏时仍使用 `new`。

- 输出 `skill-offer=needed` 时，在对话中合并询问一次并等待回答：
  > 这个 H5 游戏支持接入激励视频广告（IAA）和内购（IAP）。本次需要接入广告、内购、两者都接入，还是直接上传？之后也可以随时添加。
- 用户回答后，用 `233 skill offer record <new|bound> <skip|iap|iaa|both>` 立即保存选择。直接上传对应 `skip`；选择接入时按“ H5 可选能力 skill ”同步并读取对应最新 skill。新游戏选择 IAP 时按下文两阶段流程取得标识；其余情况完成接入与验证后再继续提交。
- 用户已明确表示“直接上传”或已经明确选择接入哪些能力时，不重复提问，记录对应选择即可。用户只说“帮我上传”不等于已选择跳过。
- 输出 `skill-offer=recorded` 时，不重复询问。记录仅表示已提示和选择过，不代表广告或内购已接入；失败重试或中断续做时仍须核对尚未完成的接入工作。后续用户主动要求接入时，始终按其新需求执行，不受旧选择限制。
- 完成实际代码接入和验证后，按当前游戏具备的能力更新 `publish.json` 的 `revenueTypes`：`1` 为内购（IAP），`2` 为广告（IAA），两者都接入用 `[1,2]`，都未接入用 `[]` 或平台已有的 `[0]`。`0` 表示无变现，不能与 `1`、`2` 同时出现。旧的提示记录和已下载的 skill 都不能代替接入验证。提交前核对该字段与实际能力一致。
- CLI 只提供状态和记录命令，不额外弹出问题。Agent 不得根据 skill 文件是否下载推断是否提示过或是否接入完成。

记录保存在 `.233-agent/skill-offers.json`，应随项目提交，CLI 更新和普通卸载会保留记录。已有游戏按环境和 `gameCode` 区分，切换到未记录的游戏会再次提示；新游戏按当前 manifest 保存临时记录，创建成功后自动关联到返回的 `gameCode` 并清除临时记录。创建失败时保留临时记录，重试无需再问；若放弃本次新游戏并复用同一 manifest 创建另一个游戏，应先清理对应临时记录。移动项目后未完成创建的临时记录可能需要重新确认。

### 首次创建并接入 IAP

用户要求“接入内购然后上传游戏”，且目标游戏从未上传到创作者平台时，先说明：“新游戏需要分两次提交。先上传可运行的首版并在创作者平台创建游戏，创建成功后 CLI 才能查到 App Key，然后接入内购并提交更新。”仅上传构建包无法取得 App Key，必须完成平台游戏创建。取得首版创建与提交的确认后，可选以下路径：

1. 用户先在开发者平台手动创建游戏；随后用 `game/list` 核对并 `game/bind <code>` 绑定，进入已有游戏的 IAP 接入流程。
2. 使用 CLI 创建：先准备一个没有真实支付能力的可运行初版，`publish.json` 的 `revenueTypes` 只填初版**实际已接入**的方式（例如 IAP 尚未接入、仅有广告时填 `[2]`，两者都没有时填 `[]`）。按正常预览和确认流程调用 `game/create`；该命令只提交游戏内容，不会自动提审，也不能把这一步当成内购已完成。创建成功后，运行 `233 game/sdk-config` 取得 `appKey` 与 `cpId`，再按本次已同步的 IAP skill 写入真实标识、完成代码和验证，更新 `revenueTypes` 加入 `1`，重新构建并提交更新。

若初版正在审核，`game/update` 可能返回 `1001`，此时等待审核结果，不能反复提交；若已审核通过且返回 `20011`，按创建新版本流程处理。直到真实标识已写入、IAP 已验证且相应游戏版本成功提交，才可报告内购接入完成；若因审核或标识尚不可得而停下，明确告知用户当前进度和下一步。

### H5 玩家文字输入的敏感词建议（可跳过）

仅 H5 在首次构建、打包和上传前检查一次；APK 跳过。创建新游戏运行 `233 skill sensitive status new`，更新已有游戏或创建新版本运行 `233 skill sensitive status bound`。这与 IAP/IAA 的提示记录彼此独立。

- 输出 `sensitive-offer=needed` 时，Agent 轻量查看游戏界面和源码中的玩家文字输入点，包括昵称、聊天、留言、房间名、公告、签名、标题、搜索框及仅保存在 localStorage 的输入。只要玩家能在游戏中输入文字，就要提示是否接入；不以联网、上传服务端或展示给其他玩家为前提。系统生成文案和仅供开发者使用的调试输入不算。CLI 不扫描源码，也不因缺少 SDK 阻断上传。
- 游戏中没有玩家文字输入点时执行 `233 skill sensitive record <new|bound> not-needed`，不打扰用户。
- 有玩家文字输入且尚未接入时，说明发现的具体输入点并询问一次：“发现游戏有玩家文字输入（如……），是否接入敏感词检测？可以现在接入，或暂不接入继续上传。”若输入内容会展示给其他玩家或上传服务端，再说明暂不接入可能影响审核；纯本地输入也要询问，但不要仅凭本地输入断言审核风险。若同时还需询问 IAP/IAA，可合并成一次对话。用户选择接入则记录 `integrate` 并同步 skill；选择暂不接入则记录 `skip` 并继续上传，不设置上传门禁。
- 已有可用的敏感词接入时，核对真实提交路径后记录 `integrate`；不要只凭 SDK 脚本标签判断接入完成。
- 输出 `sensitive-offer=recorded` 时不重复提示已作出的 `skip` 或 `integrate` 选择。记录表示当时的选择，不证明代码已接入。对于此前记录的 `not-needed`，按新的“存在玩家文字输入点”标准轻量复核；若发现本地搜索、localStorage 留言等输入，仍须询问并用 `record` 覆盖旧选择。后来新增文字输入或用户主动要求接入时也重新评估。用户选择接入后仍须完成接入验证；普通版本更新不必每次重新全量扫描。

记录与 IAP/IAA 共用 `.233-agent/skill-offers.json`，但使用独立键；按环境和游戏区分。新游戏创建成功后，CLI 将临时记录关联到返回的游戏 code。用户跳过敏感词建议不得影响既有的素材确认和最终提交确认流程。

### H5 浏览器兼容性代码检查（上传前）

仅 H5 需要。**`bundle-check=ok` 只表示 ZIP 结构合格，不表示已检查 Android/iOS 兼容性。** CLI 输出的 `compatibility-review=required` 是上传前待办，不是自动检测结果。233 H5 的上传前代码检查基线为 **Android Chrome 80、Android System WebView 80、iOS Safari/WKWebView 15**：Agent 应以游戏在这些版本及更高版本可运行作为检查目标。这个基线是工具链的代码审查目标，不代表 233 App 已在所有对应设备上实测通过。构建前检查游戏源码、依赖和构建配置；构建后复查最终产物，完成后再调用 `upload-build` / `publish`。APK 跳过。重点核对构建目标（如 `browserslist`、`target`、polyfill 配置）与基线是否一致，是否有未转译的新语法，以及游戏启动和主要交互路径中使用的浏览器 API、CSS 特性、Canvas/WebGL 能力是否要求高于基线的版本。第三方依赖和外部动态加载的脚本也要检查，不能只看入口源码。

发现要求高于基线的语法或 API 时，Agent 应定位到文件和调用位置，使用兼容写法、必要的降级分支或调整构建目标，重新构建后复查产物。无法仅凭代码确认的运行时能力，应说明具体风险和适用条件；不要把静态检查表述为已通过低端安卓或旧版 WebView 实机测试。检查结果应明确写出上述目标版本、已修复的问题和剩余风险，在提交前简要告知用户。**完成这项复核后**，H5 才能在 `upload-build` 或 `publish` 命令中传 `--compatibility-reviewed`；该参数是 Agent 的完成声明，CLI 不会代替 Agent 扫描代码。未完成复核不得传该参数或上传。APK 无需该参数。本项检查不要求用户填写版本号或另行确认；已有的屏幕适配预览按下一节执行。

### H5 屏幕适配预览（上传前检查）

H5 构建完成并通过 `bundle-check` 后、调用 `upload-build` 或 `publish` 前，运行 `233 preview <构建目录或 ZIP>`。该命令默认只在本机启动 HTTP 服务，无需授权，不修改游戏包，也不要求游戏接入 SDK。打开输出的 `preview-url`，以小米、Redmi、vivo、OPPO 和少量 iPhone 参考机型选择 CSS 视口尺寸，包含入门机和小屏边界；再分别选择横屏或竖屏、开孔或刘海等遮挡外观。机型名称只对应布局参考尺寸，不模拟该机型的系统或 WebView；Android 实际 CSS 视口可随显示缩放与宿主 WebView 变化。遮挡外观默认灵动岛，视口尺寸选择不会改变遮挡外观或方向。页面按方向和遮挡外观自动使用 233 定义的安全区检查基准，用户无需填写数值。该基准用于上传前发现遮挡风险，不等同于所有手机的实际系统安全区。若需要同一局域网内的手机访问，可加 `--host <电脑局域网 IPv4 地址>`。

初始方向默认读取 `publish.json` 的 `packageInfo.isLandscape`，否则读取顶层 `isLandscape`。Agent 应确保该布尔值与游戏真实方向一致；尚未写入配置或需要临时覆盖时，传 `--orientation landscape` 或 `--orientation portrait`。打开命令输出的 `preview-url`，不要自行删去其中的 `orientation` 参数。

启动 `preview` 并取得 `preview-url` 后，Agent 应立即用可用的浏览器工具打开该地址，优先选择可向用户显示的 Agent 内置或沙盒浏览器，并将标签页设为可见；若工具支持，应保留标签页供用户在本轮结束后继续查看。不要只把链接发给用户等其手动点击。浏览器工具不可用时，尝试打开系统浏览器；仍无法打开才提供链接并说明限制。保持本地预览服务运行，同时把 `preview-url` 和建议检查的场景发给用户。不同设备访问时按需用 `--host` 指定电脑局域网地址。页面的“检查结果与修复建议”展示横向溢出、控件和 DOM 文字触及安全区的线索，并提供通用复制及“顶部文字进入安全区”专项复制。用户可在对话中另附截图或描述目测问题。Agent 应等待用户回传截图、问题描述或复制文本，再根据用户的反馈修改游戏源码、重新构建、运行 `bundle-check`，重新打开新预览供用户复核。用户发送专项复制文本时，应把其中的顶部文字越界视为用户目测反馈；即使自动报告显示控件或文字 0 处，也要定位游戏首屏顶部文字及共同父容器，依据文本中的上安全区 y 边界调整顶部 padding、margin 或 top，并在相同场景复核文字顶部位置。不要将 `bundle-check` 或自动 DOM 报告当成视觉问题已修复的证明。打开预览页或点击复制按钮本身不构成自行测试授权；以用户在会话中明确发送的选择为准。

若用户在本次或此前会话已明确允许 Agent 自行测试并修复，则无需重复询问。Agent 使用可用的浏览器或页面自动化能力打开 `preview-url`，切换与游戏方向相关的场景，操作开始、暂停、结算、弹窗及主要点击区域，运行“检查当前屏幕”，结合截图检查横向溢出、文字或按钮裁切、可点击元素进入 233 检查边界、比例拉伸和方向错误。可读取 `window.__233PreviewReport`，但 DOM 报告只是线索；Canvas、WebGL 和视觉裁切仍要查看画面。发现问题后修改游戏源码与布局，重新构建、打包、运行 `bundle-check` 和 `preview`，回到同一场景复测，直到处理完发现的问题。若已获得授权但环境确实无法操作浏览器，应说明限制并请用户查看预览、回传截图或页面复制的检查信息。视觉检查尚未完成时应明确说明；此预览仍需 233 App Android/iOS 真机复核。

创建或更新提交前，先检查绑定流程从平台同步的展示素材。仅缺少必填素材时，才询问用户选择：

1. 由 agent 生成游戏图标、4～5 张游戏截图和首页宣传图（16:9，`cover2`），并保存到项目文件；或
2. 用户提供上述本地图片文件路径。

若由 Agent 生成图片，必须先在对话中向用户展示游戏图标、每张游戏截图和首页宣传图（16:9，`cover2`），取得用户对这些具体图片的明确确认后，才保存到项目并写入 `publish.json`。

适龄截图不属于可生成素材，Agent **禁止生成或补造适龄截图**。它只能使用用户明确提供的本地图片路径或 URL；用户没有提供时保持为空，CLI 不上传也不向接口发送该字段。

CLI 会在提交时将本地图片通过 OSS 临时凭证上传，并把返回 URL 写回 `publish.json`；视频及视频封面不上传也不传给接口。

创建或更新前，必须先向用户展示提交预览：动作、游戏文本、横竖屏、构建包、图标、4～5 张游戏截图与首页宣传图（16:9，`cover2`）的本地路径或 URL。取得用户二次确认后，才可上传素材并调用 `game/create` 或 `game/update`。用户在对话中明确表示要提交即可，不必输入 `SUBMIT` 或其他固定口令。

### 素材规格与上传前检查（强制）

上传前必须先向用户说明并检查文件格式、大小、尺寸、比例和数量；不符合时不得上传。图片仅支持 PNG/JPG（`.jpg` / `.jpeg`）。

| 字段 | 约束 |
|---|---|
| `icon` | 最大 1 MB，1:1，至少 256×256 px；推荐 512×512 px。 |
| `snapshots` | **4～5 张**，每张最大 2 MB；横版为 16:9、至少 1280×720 px，竖版为 9:16、至少 720×1280 px。 |
| 首页宣传图（16:9，`cover2`） | 最大 2 MB，16:9，至少 1920×1080 px。 |
| 首页宣传图（16:13，`cover`） | 最大 2 MB，16:13，至少 1280×1040 px。 |
| `video.video` | MP4，推荐 H.264/AVC 或 HEVC/H.265，最大 500 MB；横版 16:9、至少 1280×720 px，竖版 9:16、至少 720×1280 px。 |
| `video.cover` | 最大 2 MB；横版 16:9、至少 1280×720 px，竖版 9:16、至少 720×1280 px。 |

默认必须准备 `icon`、4～5 张 `snapshots` 与首页宣传图（16:9，`cover2`）。`cover2` 每次创建或更新都必须传入；用户可提供图片，也可让 Agent 生成。创建首版时，只有用户明确要求才新增 `cover`、`video` 或其他可选素材。创建新版本时规则不同：CLI 会在提交前读取平台当前版本，并把旧版本的图标、截图、宣传图、视频及封面、简介、推荐语等素材和文案补齐到本地 manifest；本地非空值代表本次明确修改，优先于旧版本。不得因为字段可选或用户本轮未主动提供，就在新版本请求中删除旧值；若无法读取旧版本信息，CLI 必须停止创建新版本，避免数据丢失。

```bash
./.233-agent/233 check
./.233-agent/233 auth
./.233-agent/233 new-manifest
./.233-agent/233 bundle-pack <构建目录> <任意目录>/game-YYYYMMDD-HHmmss.zip
./.233-agent/233 bundle-check <任意目录>/game-YYYYMMDD-HHmmss.zip
./.233-agent/233 publish <任意目录>/game-YYYYMMDD-HHmmss.zip --compatibility-reviewed
```

`publish` 会根据 `.233-agent/game.json` 是否已绑定自动选择 `game/create` 或 `game/update`。因此更新前必须先完成上面的列表选择与 `game/bind`；创建新游戏时不要依赖 `publish` 的自动判断。也可分步：

```bash
./.233-agent/233 game/list
./.233-agent/233 game/bind <code>
./.233-agent/233 upload-build <任意目录>/game-YYYYMMDD-HHmmss.zip --compatibility-reviewed
./.233-agent/233 game/submit
./.233-agent/233 game/create/version
```

`upload-build` / `publish` 会调用 `/developer/open/ai/oss/getToken`（Body 为 `{ "suffix": ".zip" }`，图片则传对应后缀）获取临时凭证，再用 **curl PUT** 直传 OSS；图片字段中的本地路径也会自动上传并回写为 URL。

### APK 包体

- `packageType` 必须为 `2`；H5 为 `1024`，旧 H5 manifest 省略时仍按 H5 处理。
- APK 提交至少包含一个 64 位包。默认只上传 64 位包，不主动建议或生成独立 32 位包；只有用户明确要求时才追加 32 位包。CLI 优先根据 APK 内 `lib/arm64-v8a`、`lib/x86_64`、`lib/armeabi-v7a` 等目录识别位数；无法识别时询问用户并显式传 `32` 或 `64`。
- 上传命令为 `233 upload-build <game.apk> [32|64] [manifest]`。需要双包时分别上传 64 位和 32 位 APK；CLI 按位数写入或替换 `apkInfo.apkResources` 对应项。
- `/developer/open/ai/oss/getToken` 上传 APK 时 Body 为 `{ "suffix": ".apk" }`。当前使用 OSS 单次 PUT，文件超过 5 GB 时必须使用分片上传。上传在接入方本机直连 OSS，CLI 不设上传速率上限。长时间上传时应持续跟踪原命令，确认原任务已退出后才可重试。
- 创建 APK 游戏时，CLI 在 OSS 上传完成并得到 64 位 APK URL 后，先调用 `POST /developer/open/ai/upload` 将包上传到开发者服务端，再调用 `POST /developer/open/ai/parser` 解析包名；两个接口的 Body 均为 `{ "url": "<APK URL>" }`。仅使用 parser 返回的 `data.packageName` 作为包名，并将其作为顶层 `packageName` 传给 `POST /developer/open/ai/game/create`；不得从工程配置、APK 文件名或其他项目内容推测。任一步失败或 parser 返回空包名时必须中止创建。H5 不调用这两个接口，也不传 `packageName`。
- APK 的 `apkInfo.apkResources` 每项包含 `apkUrl`、`bit`，CLI 会为本地文件补充 `name` 和 `apkMd5`。若 64 位 APK 内同时包含 32 位 ABI，说明该包兼容 32 位系统，CLI 自动设置 `apkInfo.compatible=1`；否则使用 manifest 显式配置，未配置时为 `0`。`unityHighVersion` 省略或 `null` 按 `false`。
- 新建 APK 和 H5 都只提交游戏内容，不会自动提审；用户须在开发者平台手动发起提审。

H5 的 `packageInfo.type` 仅表示上传方式：`1` 为 H5 直链，`2` 为 ZIP 地址。它与顶层 `packageType` 不是同一个字段。

- 建议将 ZIP 命名为 `game-YYYYMMDD-HHmmss.zip`，例如 `game-20260909-143012.zip`；不规定存储目录，也不强制校验此命名
- zip 根目录必须有 `index.html`
- **所有待上传文件的路径和文件名不得包含中文**（包括 JS、图片、音频、字体等资源）；打包前必须检查，发现中文文件名时先重命名并同步修改代码引用，不能继续上传
- 只含运行时文件（JS/CSS/图片/音频等）
- **禁止**打包：`node_modules/`、`.env`、`.map` sourcemap、源码目录
- Windows **禁止** `Compress-Archive`；统一用 `233 bundle-pack`

### Manifest（`publish.json`）

- 单一真相源，位于项目根
- `new-manifest` 会生成公共素材和 `packageType` 模板；APK 同时生成 `ageAppropriateInfo` 模板，H5 默认设为 `null`；首次创建或编辑时 CLI 会补齐 `properties`
- `revenueTypes` 必填且必须显式确认：`[]` 或 `[0]` 表示无营收，`[1]` 表示内购，`[2]` 表示广告，`[1,2]` 表示两者；`0` 不能和 `1`、`2` 混用。CLI 在创建游戏、更新游戏、创建新版本的请求顶层传此数组；缺失或留作模板中的 `null` 会阻止提交。绑定已有游戏时，如果列表项返回该字段，会填入本地未设置的 manifest；随后仍应核对实际接入情况。
- APK 创建、更新及创建新版本时必填适龄选项 `ageAppropriateInfo.ageClass`，枚举为 `NONE`、`EIGHT`、`TWELVE`、`SIXTEEN`、`EIGHTEEN`。适龄截图 `ageAppropriateInfo.screenshot` 可选，只能由用户提供；有本地路径时 CLI 自动上传，没有时省略该字段且不上传。H5 可省略 `ageAppropriateInfo` 或传 `null`。
- 公共必填：`name`、`material.icon`、`material.snapshots`（仍按 CLI 规则要求 4～5 张）、`material.description`、`material.updateDescription`、`material.brief`、`material.cover2`、`properties`。H5 另需 `packageInfo`；APK 另需 `apkInfo` 和 `ageAppropriateInfo`。
- `updateDescription` 是面向玩家的“本次版本更新说明”，必须根据本轮实际完成的游戏改动重新撰写。执行 `game/update`、`game/create/version` 或对已有游戏执行 `publish` 前，先查看本轮代码与资源变更，概括玩家能够感知的新增、优化和修复；不得沿用上一次提交内容，不得写尚未完成的计划，也不得直接复制用户给 Agent 的任务原文。CLI 会记录上次成功提交的内容，重复时阻止更新或创建新版本。
- `brief` 是面向玩家展示的一句话游戏简介，应简洁说明核心玩法或主要乐趣，不写开发任务、技术方案、广告/付费配置比例、审核要求、存储实现或操作指令。
- `description` 是面向玩家的完整游戏介绍，应说明游戏主题、目标、核心玩法、操作方式和主要特色。只写玩家进入游戏后真实可体验的内容；用户给 Agent 的改造需求、实现细节、浏览器/缓存/接口等技术说明不得直接填入。确有必要告知玩家的限制，必须先判断它是否影响正常游玩，再转写成清晰的玩家提示，不能冒充玩法介绍。
- `properties` 只能有一个对象：`{ "type": 1 }` 表示原创；`{ "type": 2, "originalDestGameIds": ["<原作游戏ID>"] }` 表示二创。缺失时 CLI 会询问类型；二创会按原作名称搜索并让用户选择一个原作游戏，将其 ID 写回 `publish.json`。查不到原作时必须提示用户重新搜索、改为原创或取消，禁止省略 `properties` 后继续创建。用户要求切换原创/二创时，Agent 直接修改 `publish.json`：切为原创时写入 `[{ "type": 1 }]` 并移除游戏名的二创标记；切为二创时必须先查询并确认原作 ID，再写入 type 2 结构。二创游戏名称以 `【二创】` 或 `【玩家自制】` 结尾。CLI 会将旧前缀移到末尾，未带标记时补上 `【二创】`，并将变更写回 `publish.json`。
- `isLandscape` 必须为 JSON 布尔值：`true` 表示横屏，`false` 表示竖屏。Agent 应先通过游戏信息判断方向（如画布/视口配置、横竖屏适配逻辑、启动页或截图尺寸）；证据不足或彼此冲突时，才询问用户。确认后必须写入 `publish.json`。
- `gameCategory` 表示游戏分类，由用户在开发者平台配置。CLI 不查询、展示或维护分类枚举，也不引导用户手动填写该值。绑定游戏以及执行更新、创建新版本前，CLI 从游戏列表接口读取平台最新信息；服务端返回非空 `gameCategory` 时覆盖写入 `publish.json`，随后在更新或创建新版本请求中原样携带。创建游戏时若 `publish.json` 已有该字段仍可提交，否则不发送。
- `gameTags`、`cover`、`video` 等仍为可选字段；仅在用户明确要求时填写，未填写则不发送

### 鉴权

安装工具链后接着运行 `233 auth`。`233 auth` 幂等三条路径：

1. accessToken 未过期 → 直接复用
2. refreshToken 未过期 → `POST /developer/open/ai/auth/refresh`，Body 为 `{ "refreshToken": "..." }`
3. 否则 → `POST /developer/open/ai/auth/prepare`，将 `publish.env` 的 `ARK_AUTH_URL` 拼接 `authId` 后使用系统外部浏览器打开，再以 `authId`、`pollSecret` 轮询 `POST /developer/open/ai/auth/query` 至 `AUTHORIZED`

不要向用户索要 password、cookie 或 token。

### 开发者 agent 职责

创建或更新成功后：

1. 汇报 `gameCode`、`upgradeVersion`、`bundleUrl`
2. **立即使用系统外部浏览器打开**页面 https://portal.ark.online/#/publish/works ，不得使用 Codex/Cursor 内置或沙盒浏览器
3. 明确提示“游戏内容已提交，但尚未提审”，请用户在该页面检查内容并手动发起提审

CLI 成功后也会输出 `review-status=not-submitted manual-review=required`，并自动使用系统外部浏览器打开同一页面。创建、更新或创建新版本成功都不代表提审成功或已进入审核。**不提供试玩 URL，不负责提审或公开上线。**

### 失败恢复

| 场景 | 策略 |
|---|---|
| upload 成功、create 失败 | 不要重复上传；修 `publish.json` 后只跑 `game/create` |
| token 过期 | 重跑 `233 auth` |
| 本地没有 game.json | 先问用户是创建还是更新。更新则先运行 `233 game/list`，展示该用户已有游戏后再让用户选择或提供 code，或由 Agent 按名称相似度选择后执行 `233 game/bind <code>`；绑定时必须使用列表项的 `code`（不是 `gameCode`）。用户也可选择创建新游戏 |
| 更新接口返回 `code=1001` | 当前游戏正在提审中，不能更新内容。告知用户等待审核结果后再提交；不要重复上传或调用更新接口。 |
| 更新接口返回 `code=20011` | 当前游戏版本不能继续更新。提示用户确认后调用 `game/create/version`，请求沿用创建游戏字段并额外带 `gameCode`。用户也可主动执行 `233 game/create/version`；成功后用响应的 `gameCode`、`upgradeVersion` 更新 `.233-agent/game.json`。 |

## 重装

若 `.233-agent/` 缺失，在项目根：

```bash
curl -fsSL https://wstatic-01-ali.233leyuan.com/common/skills/creator/releases/0.2.24/install.sh | bash
```

本地仓库试装：

```bash
bash releases/0.2.24/prod/install.sh
```
