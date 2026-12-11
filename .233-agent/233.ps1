$ErrorActionPreference = "Stop"

$SelfDir = Split-Path -Parent ([System.IO.Path]::GetFullPath($PSCommandPath))
$UserAuthDir = Join-Path $HOME '.233-agent'
$AuthDir = if ($env:ARK_AUTH_DIR) { [System.IO.Path]::GetFullPath($env:ARK_AUTH_DIR) } else { $UserAuthDir }
$ProjectStateDir = if ($env:ARK_PROJECT_STATE_DIR) { $env:ARK_PROJECT_STATE_DIR } else { '.233-agent' }
$Root = $ProjectStateDir
$EnvPath = Join-Path $Root "publish.env"
$TokenPath = Join-Path $AuthDir "token"
$RefreshPath = Join-Path $AuthDir "refresh-token"
$TokenMetaPath = Join-Path $AuthDir "token-meta.json"
$Manifest = if ($env:ARK_MANIFEST) { $env:ARK_MANIFEST } else { "publish.json" }
$ProjectFile = if ($env:ARK_PROJECT_FILE) { $env:ARK_PROJECT_FILE } else { Join-Path $ProjectStateDir "game.json" }
$Version = "0.2.24"
$RuntimeVersionFile = Join-Path $SelfDir "VERSION"
$DefaultBase = "https://developer-api.mgsapi.online"
$Base = $DefaultBase
$DefaultAgentBase = "https://wstatic-01-ali.233leyuan.com/common/skills/creator"
$AgentBase = $DefaultAgentBase
$AuthUrl = "https://portal.ark.online/#/ai-auth"
$WorksUrl = "https://portal.ark.online/#/publish/works"
$IapSkillUrl = "https://wstatic-01-ali.233leyuan.com/common/skills/iap/skill.md"
$IaaSkillUrl = "https://wstatic-01-ali.233leyuan.com/common/skills/iaa/skill.md"
$SensitiveWordSkillUrl = "https://wstatic-01-ali.233leyuan.com/common/skills/sensitive-word/skill.md"
$LocalizationSkillUrl = "https://wstatic-01-ali.233leyuan.com/common/skills/localization/skill.md"

if (Test-Path $EnvPath) {
  Get-Content $EnvPath | ForEach-Object {
    if ($_ -match "^ARK_BASE=(.*)$") { $script:Base = $Matches[1].Trim() }
    if ($_ -match "^ARK_AGENT_BASE=(.*)$") { $script:AgentBase = $Matches[1].Trim() }
    if ($_ -match "^ARK_AUTH_URL=(.*)$") { $script:AuthUrl = $Matches[1].Trim() }
    if ($_ -match "^ARK_WORKS_URL=(.*)$") { $script:WorksUrl = $Matches[1].Trim() }
    if ($_ -match "^ARK_IAP_SKILL_URL=(.*)$") { $script:IapSkillUrl = $Matches[1].Trim() }
    if ($_ -match "^ARK_IAA_SKILL_URL=(.*)$") { $script:IaaSkillUrl = $Matches[1].Trim() }
    if ($_ -match "^ARK_SENSITIVE_WORD_SKILL_URL=(.*)$") { $script:SensitiveWordSkillUrl = $Matches[1].Trim() }
    if ($_ -match "^ARK_LOCALIZATION_SKILL_URL=(.*)$") { $script:LocalizationSkillUrl = $Matches[1].Trim() }
  }
}

function Show-Usage {
  Write-Host "233 auth [--force]              Ensure agent authorization."
  Write-Host "233 check                       Check local 233 agent environment."
  Write-Host "233 update                      Update this local CLI and installed skill."
  Write-Host "233 uninstall [--purge]         Remove project toolchain/registrations."
  Write-Host "233 new-manifest                Write publish.json template if missing."
  Write-Host "233 bundle-pack <dir> <zip>     Create H5 bundle zip with '/' entry paths."
  Write-Host "233 bundle-check <zip>          Check H5 bundle zip before upload."
  Write-Host "233 preview <dir|zip> [--orientation auto|portrait|landscape] [--port 18088] [--host local-ip] Preview H5 screen fit locally."
  Write-Host "233 upload-build <zip|apk> [apk-bit] [--compatibility-reviewed] Upload an H5 ZIP or APK."
  Write-Host "233 game/create [manifest]      Create a new H5 or APK game."
  Write-Host "233 game/create/version [manifest] Create a new version of the bound game."
  Write-Host "233 publish [zip] [manifest] [--compatibility-reviewed] Upload optional zip and create game."
  Write-Host "233 status                      Show saved receipts."
  Write-Host "233 sync-project                Re-write project-level agent registrations."
  Write-Host "233 install-project             Install/update project-local CLI and skill."
  Write-Host "233 skill list                 List optional H5 integration skills."
  Write-Host "233 skill sync <iap|iaa|sensitive-word|localization|233-ds> Fetch the latest optional skill."
  Write-Host "233 skill install <iap|iaa|sensitive-word|localization|233-ds> Alias of skill sync."
  Write-Host "233 skill update <iap|iaa|sensitive-word|localization|233-ds|--all> Refresh installed skills."
  Write-Host "233 game/sdk-config           Show SDK initialization parameters for the bound H5 game (cpId = developerId)."
  Write-Host "233 game/iap-config           Show IAP identifiers after the H5 game is created and bound."
  Write-Host "233 skill status               Show installed optional skills."
  Write-Host "233 skill offer status <new|bound> Check if this game needs the capability offer."
  Write-Host "233 skill offer record <new|bound> <skip|iap|iaa|both> Save the user's choice."
  Write-Host "233 skill sensitive status <new|bound> Check the sensitive-word suggestion."
  Write-Host "233 skill sensitive record <new|bound> <not-needed|skip|integrate> Save the decision."
  Write-Host "233 version                     Show local CLI version."
  Write-Host ""
  Write-Host "Project-scoped toolchain: run from an H5 or Android/Unity game root."
  Write-Host 'Credentials stay per-user in $HOME/.233-agent/.'
}

function Get-StubBody {
  @(
    'This project has the 233 agent toolchain installed (H5 zip upload and game create).'
    ''
    '1. Read the full skill first: .233-agent/233-skill.md'
    '2. Run ./.233-agent/233 check at the start of each task'
    '3. After install, or if check prints grant=missing, run ./.233-agent/233 auth'
    ''
    'If files are missing, reinstall from the project root:'
    ''
    "curl -fsSL $AgentBase/releases/$Version/install.sh | bash"
  ) -join "`n"
}

function Write-StateGitignore {
  New-Item -ItemType Directory -Force -Path $Root | Out-Null
  Set-Content -Encoding UTF8 (Join-Path $Root '.gitignore') -Value @(
    '# 233 agent auto-managed ignore list'
    'AGENT_INSTALL.md'
    'publish.env'
    'last-*'
    'token'
    'refresh-token'
    'skills/'
  )
}

$AgentsBlockBegin = "<!-- BEGIN 233 (auto-managed) -->"
$AgentsBlockEnd = "<!-- END 233 -->"

function Remove-AgentsMdBlockByMarkers {
  param([string]$Begin, [string]$End)
  $Path = "AGENTS.md"
  if (!(Test-Path $Path)) { return $false }
  $Content = Get-Content $Path -Raw
  if ($Content -notlike "*$Begin*") { return $false }
  $Pattern = "(?ms)^$([regex]::Escape($Begin))\r?\n.*?^$([regex]::Escape($End))\r?\n?"
  $Content = [regex]::Replace($Content, $Pattern, "")
  Set-Content -Encoding UTF8 -Path $Path -Value $Content -NoNewline
  return $true
}

function Write-AgentsMdBlock {
  $Path = "AGENTS.md"
  if ((Test-Path $Path) -and ((Get-Content $Path -Raw) -like "*$AgentsBlockBegin*")) { return }
  $Prefix = if ((Test-Path $Path) -and (Get-Item $Path).Length -gt 0) { "`n" } else { "" }
  $Block = "$AgentsBlockBegin`n## 233 Agent Toolchain (project-scoped)`n`n$(Get-StubBody)`n$AgentsBlockEnd`n"
  Add-Content -Encoding UTF8 -Path $Path -Value "$Prefix$Block" -NoNewline
}

function Remove-AgentsMdBlock {
  if (Remove-AgentsMdBlockByMarkers $AgentsBlockBegin $AgentsBlockEnd) { Write-Host "removed=AGENTS.md 233 block" }
}

function Write-AgentInstallMd {
  Set-Content -Encoding UTF8 (Join-Path $Root 'AGENT_INSTALL.md') -Value @(
    '# 233 Agent Installed (project-scoped)'
    ''
    'Runtime (all inside this project):'
    ''
    '- CLI: ./.233-agent/233'
    '- Skill: ./.233-agent/233-skill.md'
    '- Env: ./.233-agent/publish.env'
    "- Installed version: $Version"
    ''
    'Credentials stay per-user in $HOME/.233-agent/ (token / refresh-token only).'
    ''
    'Next for upload tasks:'
    ''
    '    ./.233-agent/233 check'
    '    ./.233-agent/233 auth'
    '    ./.233-agent/233 publish path/to/web-build.zip'
    ''
    'Game identity lives in ./.233-agent/game.json (committed with the project).'
  )
}

function Sync-ProjectRegistrations {
  $Registrations = New-Object System.Collections.Generic.List[string]
  Write-StateGitignore
  Write-AgentInstallMd
  Write-AgentsMdBlock
  $Registrations.Add("AGENTS.md: 233 block")

  if (Test-Path ".cursor") {
    $CursorRuleRoot = ".cursor/rules"
    New-Item -ItemType Directory -Force -Path $CursorRuleRoot | Out-Null
    $CursorRulePath = Join-Path $CursorRuleRoot "233.mdc"
    "---`ndescription: 233 agent skill`nalwaysApply: false`n---`n`n$(Get-StubBody)`n" | Set-Content -Encoding UTF8 $CursorRulePath -NoNewline
    $Registrations.Add("Cursor: .cursor/rules/233.mdc")
  }

  if (Test-Path ".claude") {
    $ClaudeSkillRoot = ".claude/skills/233"
    New-Item -ItemType Directory -Force -Path $ClaudeSkillRoot | Out-Null
    "---`nname: 233`ndescription: 233 H5 game upload and create toolchain.`n---`n`n$(Get-StubBody)`n" | Set-Content -Encoding UTF8 (Join-Path $ClaudeSkillRoot "SKILL.md") -NoNewline
    $Registrations.Add("Claude Code: .claude/skills/233/SKILL.md")
  }

  if (Test-Path ".clinerules") {
    $ClineRuleRoot = ".clinerules"
    New-Item -ItemType Directory -Force -Path $ClineRuleRoot | Out-Null
    $ClineRulePath = Join-Path $ClineRuleRoot "233.md"
    "# 233 Agent Toolchain`n`n$(Get-StubBody)`n" | Set-Content -Encoding UTF8 $ClineRulePath -NoNewline
    $Registrations.Add("Cline: .clinerules/233.md")
  }

  if (Test-Path ".roo") {
    $RooRuleRoot = ".roo/rules"
    New-Item -ItemType Directory -Force -Path $RooRuleRoot | Out-Null
    $RooRulePath = Join-Path $RooRuleRoot "233.md"
    "# 233 Agent Toolchain`n`n$(Get-StubBody)`n" | Set-Content -Encoding UTF8 $RooRulePath -NoNewline
    $Registrations.Add("Roo Code: .roo/rules/233.md")
  }

  if (Test-Path ".windsurf") {
    $WindsurfRuleRoot = ".windsurf/rules"
    New-Item -ItemType Directory -Force -Path $WindsurfRuleRoot | Out-Null
    $WindsurfRulePath = Join-Path $WindsurfRuleRoot "233.md"
    "# 233 Agent Toolchain`n`n$(Get-StubBody)`n" | Set-Content -Encoding UTF8 $WindsurfRulePath -NoNewline
    $Registrations.Add("Windsurf: .windsurf/rules/233.md")
  }

  foreach ($Registration in $Registrations) { Write-Host "- $Registration" }
}

function Get-GameProjectType {
  if (Test-Path 'index.html') { return 'h5' }
  foreach ($Marker in @('build.gradle', 'build.gradle.kts', 'settings.gradle', 'settings.gradle.kts', 'gradlew', 'project.godot', 'ProjectSettings/ProjectVersion.txt')) {
    if (Test-Path $Marker) { return 'apk' }
  }
  if (Test-Path 'package.json') { return 'h5' }
  return ''
}

function Test-GameProjectRoot {
  if ([string]::IsNullOrWhiteSpace((Get-GameProjectType))) { throw 'Game project root not detected (expected H5, Android, Unity, or Godot project markers).' }
}

function Get-OptionalSkillCatalog {
  return @(
    @{ key = 'iap'; name = '233 H5 内购'; skillName = '233-h5-iap-integration'; url = $IapSkillUrl }
    @{ key = 'iaa'; name = '233 H5 激励视频广告'; skillName = '233-h5-iaa-integration'; url = $IaaSkillUrl }
    @{ key = 'sensitive-word'; name = 'H5 敏感词检测'; skillName = 'h5-sensitive-word-integration'; url = $SensitiveWordSkillUrl }
    @{ key = 'localization'; name = 'H5 / APK 游戏本地化'; skillName = 'localization'; url = $LocalizationSkillUrl }
    @{ key = '233-ds'; name = '233 H5 SDK'; skillName = '233-h5-sdk'; url = 'https://wstatic-01-ali.233leyuan.com/common/skills/233-ds/skill.md' }
  )
}

function Get-OptionalSkill {
  param([Parameter(Mandatory = $true)][string]$Key)
  $Skill = @(Get-OptionalSkillCatalog | Where-Object { $_.key -eq $Key.ToLowerInvariant() })
  if ($Skill.Count -ne 1) { throw "Unknown optional skill: $Key. Expected iap, iaa, sensitive-word, localization, or 233-ds." }
  return $Skill[0]
}

function Get-OptionalSkillPath {
  param([Parameter(Mandatory = $true)][string]$Key)
  return Join-Path (Join-Path (Join-Path (Get-Location).Path $Root) 'skills') (Join-Path $Key 'SKILL.md')
}

function Test-OptionalSkillDocument {
  param([Parameter(Mandatory = $true)][string]$Path, [Parameter(Mandatory = $true)][hashtable]$Skill)
  if (!(Test-Path -LiteralPath $Path -PathType Leaf) -or (Get-Item -LiteralPath $Path).Length -eq 0) { throw "Downloaded skill is empty: $($Skill.key)" }
  $Content = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8).TrimStart([char]0xFEFF)
  if ($Content -notmatch '(?s)^---\s*\r?\n.*?\r?\n---\s*\r?\n') { throw "Downloaded skill has no valid YAML frontmatter: $($Skill.key)" }
  $ExpectedName = [regex]::Escape([string]$Skill.skillName)
  if ($Content -notmatch "(?m)^name:\s*$ExpectedName\s*$") { throw "Downloaded skill name does not match $($Skill.skillName): $($Skill.key)" }
}

function Install-OptionalSkill {
  param([Parameter(Mandatory = $true)][string]$Key)
  $Skill = Get-OptionalSkill $Key
  if ($Skill.key -ne 'localization' -and (Get-GameProjectType) -ne 'h5') { throw 'Optional H5 skills are only available for H5 projects.' }
  if ([string]::IsNullOrWhiteSpace([string]$Skill.url)) { throw "Optional skill URL is not configured: $($Skill.key)" }
  $Destination = Get-OptionalSkillPath $Skill.key
  $Directory = Split-Path -Parent $Destination
  New-Item -ItemType Directory -Force -Path $Directory | Out-Null
  $Temporary = Join-Path $Directory ('.SKILL.md.' + [guid]::NewGuid().ToString('N') + '.tmp')
  try {
    Invoke-WebRequest -UseBasicParsing -Uri $Skill.url -OutFile $Temporary -ErrorAction Stop
    Test-OptionalSkillDocument $Temporary $Skill
    $Hasher = [System.Security.Cryptography.SHA256]::Create()
    try {
      $Hash = [BitConverter]::ToString($Hasher.ComputeHash([IO.File]::ReadAllBytes($Temporary))).Replace('-', '').ToLowerInvariant()
    } finally {
      $Hasher.Dispose()
    }
    Move-Item -Force -LiteralPath $Temporary -Destination $Destination
    $Metadata = [ordered]@{
      key = $Skill.key
      name = $Skill.skillName
      sourceUrl = $Skill.url
      sha256 = $Hash
      downloadedAt = [DateTimeOffset]::UtcNow.ToString('o')
    }
    $Metadata | ConvertTo-Json | Set-Content -Encoding UTF8 (Join-Path $Directory 'metadata.json')
    Write-Host "skill=$($Skill.key)"
    Write-Host "skill-source=$($Skill.url)"
    Write-Host "skill-path=$Destination"
    Write-Host 'skill-install=ok'
  } catch {
    $OldState = if (Test-Path -LiteralPath $Destination -PathType Leaf) { 'retained-but-may-be-stale' } else { 'not-installed' }
    throw "Skill sync failed for $($Skill.key); local snapshot=$OldState. Do not execute this skill until a fresh sync succeeds. Details: $($_.Exception.Message)"
  } finally {
    if (Test-Path -LiteralPath $Temporary) { Remove-Item -Force -LiteralPath $Temporary -ErrorAction SilentlyContinue }
  }
}

function Show-OptionalSkills {
  param([switch]$StatusOnly)
  foreach ($Skill in Get-OptionalSkillCatalog) {
    $Path = Get-OptionalSkillPath $Skill.key
    $State = if (Test-Path -LiteralPath $Path -PathType Leaf) { 'installed' } else { 'not-installed' }
    if ($StatusOnly) { Write-Host "skill=$($Skill.key) status=$State path=$Path" }
    else { Write-Host "$($Skill.key)`t$($Skill.name)`t$State" }
  }
}

function Invoke-OptionalSkillCommand {
  param([string[]]$Arguments)
  if ($Arguments.Count -gt 0 -and $Arguments[0] -eq 'offer') {
    Invoke-SkillOfferCommand @($Arguments | Select-Object -Skip 1)
    return
  }
  if ($Arguments.Count -gt 0 -and $Arguments[0] -eq 'sensitive') {
    Invoke-SensitiveOfferCommand @($Arguments | Select-Object -Skip 1)
    return
  }
  $Action = if ($Arguments.Count -gt 0) { $Arguments[0].ToLowerInvariant() } else { 'list' }
  switch ($Action) {
    'list' { Show-OptionalSkills }
    'status' { Show-OptionalSkills -StatusOnly }
    { $_ -in @('sync', 'install') } {
      if ($Arguments.Count -ne 2) { throw 'Usage: 233 skill sync <iap|iaa|sensitive-word|localization|233-ds>' }
      Install-OptionalSkill $Arguments[1]
    }
    'update' {
      if ($Arguments.Count -ne 2) { throw 'Usage: 233 skill update <iap|iaa|sensitive-word|localization|233-ds|--all>' }
      if ($Arguments[1] -eq '--all') {
        $Installed = @(Get-OptionalSkillCatalog | Where-Object { Test-Path -LiteralPath (Get-OptionalSkillPath $_.key) -PathType Leaf })
        if ($Installed.Count -eq 0) { Write-Host 'skill-update=no-installed-skills'; return }
        foreach ($Skill in $Installed) { Install-OptionalSkill $Skill.key }
      } else { Install-OptionalSkill $Arguments[1] }
    }
    default { throw 'Usage: 233 skill <list|sync|install|update|status|offer|sensitive>' }
  }
}

function Read-SkillOffers {
  $Path = Join-Path $Root 'skill-offers.json'
  $State = @{}
  if (Test-Path -LiteralPath $Path) {
    $Data = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
    foreach ($Property in $Data.PSObject.Properties) { $State[$Property.Name] = $Property.Value }
  }
  return $State
}

function Write-SkillOffers {
  param([hashtable]$State)
  New-Item -ItemType Directory -Force -Path $Root | Out-Null
  $State | ConvertTo-Json -Depth 8 | Set-Content -Encoding UTF8 (Join-Path $Root 'skill-offers.json')
}

function Get-SkillOfferKey {
  param([string]$Target)
  $EnvironmentKey = $Base.TrimEnd('/')
  if ($Target -eq 'bound') {
    $Code = Get-ProjectGameId
    if (!$Code) { throw 'Bind an existing game before checking its skill offer.' }
    return "$EnvironmentKey|game:$Code"
  }
  if ($Target -ne 'new') { throw 'Skill offer target must be new or bound.' }
  $Data = Get-ManifestObject $Manifest
  $Name = ([string]$Data.name).Trim()
  if (!$Name) { throw 'Set the new game name in publish.json before checking its skill offer.' }
  $Identity = [System.IO.Path]::GetFullPath($Manifest)
  $Hasher = [System.Security.Cryptography.SHA256]::Create()
  try { $Hash = ([BitConverter]::ToString($Hasher.ComputeHash([Text.Encoding]::UTF8.GetBytes($Identity)))).Replace('-', '').ToLowerInvariant() } finally { $Hasher.Dispose() }
  return "$EnvironmentKey|new:$Hash"
}

function Invoke-SkillOfferCommand {
  param([string[]]$Arguments)
  if ($Arguments.Count -lt 2 -or $Arguments[0] -notin @('status', 'record') -or ($Arguments[0] -eq 'status' -and $Arguments.Count -ne 2) -or ($Arguments[0] -eq 'record' -and $Arguments.Count -ne 3)) {
    throw 'Usage: 233 skill offer status <new|bound> | record <new|bound> <skip|iap|iaa|both>'
  }
  if ((Get-GameProjectType) -ne 'h5') {
    if ($Arguments[0] -eq 'status') { Write-Host 'skill-offer=not-applicable'; return }
    throw 'Optional skill offers are only available for H5 projects.'
  }
  $Key = Get-SkillOfferKey $Arguments[1]
  $State = Read-SkillOffers
  if ($Arguments[0] -eq 'record') {
    $Choice = $Arguments[2]
    if ($Choice -notin @('skip', 'iap', 'iaa', 'both')) { throw 'Skill offer choice must be skip, iap, iaa, or both.' }
    $State[$Key] = @{ choice = $Choice; recordedAt = [DateTimeOffset]::UtcNow.ToString('o') }
    Write-SkillOffers $State
  }
  $Status = if ($State.ContainsKey($Key)) { 'recorded' } else { 'needed' }
  Write-Host "skill-offer=$Status"
  Write-Host "skill-offer-target=$($Arguments[1])"
  if ($State.ContainsKey($Key)) { Write-Host "skill-offer-choice=$($State[$Key].choice)" }
  if ($State.ContainsKey($Key) -and $State[$Key].choice -in @('iap', 'both')) {
    if ($Arguments[1] -eq 'new') {
      Write-Host 'iap-appkey-next=create-game-first'
      Write-Host 'IAP needs this game''s App Key and cpId/developerId. Create the game first, then open the developer works page and copy its identifiers before completing IAP integration.'
    } else {
      Write-Host 'iap-appkey-next=copy-from-works'
      Write-Host 'Copy this game''s App Key and cpId/developerId from the developer works page before completing IAP integration.'
    }
  }
}

function Invoke-SensitiveOfferCommand {
  param([string[]]$Arguments)
  if ($Arguments.Count -lt 2 -or $Arguments[0] -notin @('status', 'record') -or ($Arguments[0] -eq 'status' -and $Arguments.Count -ne 2) -or ($Arguments[0] -eq 'record' -and $Arguments.Count -ne 3)) {
    throw 'Usage: 233 skill sensitive status <new|bound> | record <new|bound> <not-needed|skip|integrate>'
  }
  if ((Get-GameProjectType) -ne 'h5') {
    if ($Arguments[0] -eq 'status') { Write-Host 'sensitive-offer=not-applicable'; return }
    throw 'Sensitive-word offers are only available for H5 projects.'
  }
  $Target = $Arguments[1]
  $Key = "$(Get-SkillOfferKey $Target)|sensitive-word"
  $State = Read-SkillOffers
  if ($Arguments[0] -eq 'record') {
    $Choice = $Arguments[2]
    if ($Choice -notin @('not-needed', 'skip', 'integrate')) { throw 'Sensitive-word choice must be not-needed, skip, or integrate.' }
    $State[$Key] = @{ choice = $Choice; recordedAt = [DateTimeOffset]::UtcNow.ToString('o') }
    Write-SkillOffers $State
  }
  $Status = if ($State.ContainsKey($Key)) { 'recorded' } else { 'needed' }
  Write-Host "sensitive-offer=$Status"
  Write-Host "sensitive-offer-target=$Target"
  if ($State.ContainsKey($Key)) { Write-Host "sensitive-offer-choice=$($State[$Key].choice)" }
}

function Move-SkillOfferToGame {
  param([string]$GameCode)
  if (!(Test-Path -LiteralPath (Join-Path $Root 'skill-offers.json'))) { return }
  $Pending = Get-SkillOfferKey 'new'
  $State = Read-SkillOffers
  $Changed = $false
  foreach ($Suffix in @('', '|sensitive-word')) {
    if (!$State.ContainsKey("$Pending$Suffix")) { continue }
    $State["$($Base.TrimEnd('/'))|game:$GameCode$Suffix"] = $State["$Pending$Suffix"]
    $State.Remove("$Pending$Suffix")
    $Changed = $true
  }
  if ($Changed) { Write-SkillOffers $State }
}

function Require-ProjectContext {
  param([string[]]$OriginalArgs)
  try { Test-GameProjectRoot } catch { [Console]::Error.WriteLine($_.Exception.Message); exit 1 }
}

function Set-UnixExecutableIfNeeded {
  param([string]$Path)
  if ($env:OS -eq 'Windows_NT') { return }
  if (!(Test-Path -LiteralPath $Path)) { return }
  & chmod +x $Path
}

function Repair-Ps1Utf8Bom {
  param([string]$Path)
  if ([string]::IsNullOrWhiteSpace($Path) -or !(Test-Path -LiteralPath $Path) -or [IO.Path]::GetExtension($Path) -ne '.ps1') { return }
  $Bytes = [System.IO.File]::ReadAllBytes($Path)
  if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF) { return }
  $Repaired = New-Object byte[] ($Bytes.Length + 3)
  $Repaired[0] = 0xEF; $Repaired[1] = 0xBB; $Repaired[2] = 0xBF
  [System.Buffer]::BlockCopy($Bytes, 0, $Repaired, 3, $Bytes.Length)
  [System.IO.File]::WriteAllBytes($Path, $Repaired)
}

function Test-Ps1Syntax {
  param([string]$Path)
  $Tokens = $null
  $ParseErrors = $null
  $null = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$Tokens, [ref]$ParseErrors)
  if ($ParseErrors -and $ParseErrors.Count -gt 0) { return $ParseErrors[0] }
  return $null
}

function Ensure-RuntimePs1 {
  param([string]$Dest, [string]$OfficialUrl = '')
  Repair-Ps1Utf8Bom $Dest
  $ParseError = Test-Ps1Syntax $Dest
  if ($null -eq $ParseError) { return }
  if ($OfficialUrl) {
    Write-Host "Installed 233.ps1 failed PowerShell parse (line $($ParseError.Extent.StartLineNumber)): $($ParseError.Message)"
    Write-Host "Re-downloading official runtime from $OfficialUrl"
    Invoke-WebRequest -UseBasicParsing $OfficialUrl -OutFile $Dest
    Repair-Ps1Utf8Bom $Dest
    $ParseError = Test-Ps1Syntax $Dest
    if ($null -eq $ParseError) {
      Write-Host "runtime-ps1=recovered"
      return
    }
  }
  throw "233.ps1 is not valid PowerShell after encoding repair (line $($ParseError.Extent.StartLineNumber)): $($ParseError.Message)"
}

function Copy-OrFetchReleaseFile {
  param([string]$Name, [string]$Dest, [string]$ReleaseVersion = $Version)
  $Local = Join-Path $SelfDir $Name
  if (Test-Path $Local) {
    Copy-Item -Force $Local $Dest
    if ($Name -like '*.ps1') { Repair-Ps1Utf8Bom $Dest }
    if ($Name -eq '233') { Set-UnixExecutableIfNeeded $Dest }
    return
  }
  # Old installs kept the workflow skill as SKILL.md.
  if ($Name -eq '233-skill.md') {
    $OldLocal = Join-Path $SelfDir 'SKILL.md'
    if (Test-Path $OldLocal) {
      Copy-Item -Force $OldLocal $Dest
      return
    }
  }
  Invoke-WebRequest -UseBasicParsing "$AgentBase/releases/$ReleaseVersion/$Name" -OutFile $Dest
  if ($Name -like '*.ps1') { Repair-Ps1Utf8Bom $Dest }
  if ($Name -eq '233') { Set-UnixExecutableIfNeeded $Dest }
}

function Install-ProjectToolchain {
  Test-H5ProjectRoot
  $ProjectRoot = Join-Path (Get-Location).Path '.233-agent'
  New-Item -ItemType Directory -Force -Path $ProjectRoot | Out-Null
  foreach ($Name in @('233.ps1', '233', '233-skill.md', '233-preview.html')) {
    Copy-OrFetchReleaseFile $Name (Join-Path $ProjectRoot $Name)
  }
  Ensure-RuntimePs1 (Join-Path $ProjectRoot '233.ps1') "$AgentBase/releases/$Version/233.ps1"
  Remove-LeftoverSkillMd $ProjectRoot
  $Version | Set-Content -Encoding ASCII (Join-Path $ProjectRoot 'VERSION')
  @(
    'ARK_BASE=https://developer-api.mgsapi.online'
    "ARK_AGENT_BASE=$AgentBase"
    'ARK_AUTH_URL=https://portal.ark.online/#/ai-auth'
    'ARK_WORKS_URL=https://portal.ark.online/#/publish/works'
    "ARK_IAP_SKILL_URL=$IapSkillUrl"
    "ARK_IAA_SKILL_URL=$IaaSkillUrl"
    "ARK_SENSITIVE_WORD_SKILL_URL=$SensitiveWordSkillUrl"
    "ARK_LOCALIZATION_SKILL_URL=$LocalizationSkillUrl"
  ) | Set-Content -Encoding UTF8 (Join-Path $ProjectRoot 'publish.env')
  Set-Content -Encoding ASCII (Join-Path $ProjectRoot '233.cmd') -Value @('@echo off', 'powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0233.ps1" %*')
  $PowerShellExe = if (Get-Command pwsh -ErrorAction SilentlyContinue) { 'pwsh' } elseif (Get-Command powershell -ErrorAction SilentlyContinue) { 'powershell' } else { throw 'PowerShell is required to validate the installed project toolchain.' }
  $env:ARK_DISABLE_AUTO_UPDATE = '1'
  & $PowerShellExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $ProjectRoot '233.ps1') sync-project
  $SyncExit = $LASTEXITCODE
  Remove-Item Env:ARK_DISABLE_AUTO_UPDATE -ErrorAction SilentlyContinue
  if ($SyncExit -ne 0) { throw "Failed to register the project toolchain (exit code $SyncExit)." }

  # A new project has no local toolchain to check before installation. Validate
  # the copied runtime and fetch a newer remote release, if available, before
  # the agent is allowed to run any game command.
  & $PowerShellExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $ProjectRoot '233.ps1') check
  $CheckExit = $LASTEXITCODE
  if ($CheckExit -ne 0) { throw "Failed to check the installed project toolchain (exit code $CheckExit)." }
  Invoke-InstallAuthorization $PowerShellExe (Join-Path $ProjectRoot '233.ps1')
  Write-Host "project-toolchain=installed root=$ProjectRoot"
}

function Invoke-InstallAuthorization {
  param([string]$PowerShellExe, [string]$CliPath)
  Write-Host "Starting 233 auth (first-time authorization opens the system browser; wait until authorization=ready)..."
  & $PowerShellExe -NoProfile -ExecutionPolicy Bypass -File $CliPath auth
  $AuthExit = $LASTEXITCODE
  if ($AuthExit -ne 0) {
    Write-Host 'authorization=failed'
    throw "Failed to complete agent authorization (exit code $AuthExit). Re-run: $CliPath auth"
  }
}

function Get-RelativePathCompat {
  param([string]$BasePath, [string]$TargetPath)
  if ([System.IO.Path].GetMethods().Name -contains "GetRelativePath") {
    return [System.IO.Path]::GetRelativePath($BasePath, $TargetPath)
  }
  $BaseFull = [System.IO.Path]::GetFullPath($BasePath)
  if (!$BaseFull.EndsWith([System.IO.Path]::DirectorySeparatorChar.ToString())) {
    $BaseFull += [System.IO.Path]::DirectorySeparatorChar
  }
  $BaseUri = [System.Uri]::new($BaseFull)
  $TargetUri = [System.Uri]::new([System.IO.Path]::GetFullPath($TargetPath))
  return [System.Uri]::UnescapeDataString($BaseUri.MakeRelativeUri($TargetUri).ToString()).Replace('/', [System.IO.Path]::DirectorySeparatorChar)
}

function Assert-SafeZipEntryName {
  param([string]$Name)
  if (!$Name -or $Name.StartsWith("/") -or $Name.Contains("\") -or $Name.Contains(":") -or ($Name.Split("/") -contains "..")) {
    throw "Unsafe zip path: $Name (ZIP entries must use '/' and stay relative to the bundle root)"
  }
}

function Assert-NoChineseFileName {
  param([string]$Name)
  if ($Name -match '[\u3400-\u4DBF\u4E00-\u9FFF\uF900-\uFAFF]') {
    throw "Chinese filename is not allowed in 233 game bundles: $Name. Rename the file and update references before uploading."
  }
}

function New-BundleZip {
  param([string]$SourceDir, [string]$OutputZip)
  if (!$SourceDir -or !(Test-Path -PathType Container $SourceDir)) { throw "bundle source directory required" }
  if (!$OutputZip) { throw "bundle output zip required" }
  $SourceFull = [System.IO.Path]::GetFullPath((Resolve-Path $SourceDir).Path).TrimEnd('\', '/')
  $OutputFull = [System.IO.Path]::GetFullPath($OutputZip)
  if ($OutputFull.StartsWith($SourceFull + [System.IO.Path]::DirectorySeparatorChar, [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "bundle output zip must be outside the source directory"
  }
  Get-ChildItem -LiteralPath $SourceFull -Recurse -File | ForEach-Object {
    $EntryName = (Get-RelativePathCompat $SourceFull $_.FullName).Replace('\', '/')
    Assert-NoChineseFileName $EntryName
  }
  $OutputParent = Split-Path -Parent $OutputFull
  if ($OutputParent) { New-Item -ItemType Directory -Force -Path $OutputParent | Out-Null }
  if (Test-Path $OutputFull) { Remove-Item -Force $OutputFull }
  Add-Type -AssemblyName System.IO.Compression
  $FileStream = [System.IO.File]::Open($OutputFull, [System.IO.FileMode]::CreateNew)
  $Archive = New-Object System.IO.Compression.ZipArchive($FileStream, [System.IO.Compression.ZipArchiveMode]::Create, $false)
  try {
    Get-ChildItem -LiteralPath $SourceFull -Recurse -File | ForEach-Object {
      $EntryName = (Get-RelativePathCompat $SourceFull $_.FullName).Replace('\', '/')
      Assert-SafeZipEntryName $EntryName
      Assert-NoChineseFileName $EntryName
      $Entry = $Archive.CreateEntry($EntryName, [System.IO.Compression.CompressionLevel]::Optimal)
      $Input = [System.IO.File]::OpenRead($_.FullName)
      $Output = $Entry.Open()
      try { $Input.CopyTo($Output) } finally { $Output.Dispose(); $Input.Dispose() }
    }
  } finally {
    $Archive.Dispose()
    $FileStream.Dispose()
  }
  Write-Host "bundle-packed=$OutputFull"
}

function Test-BundleZip {
  param([string]$Zip, [bool]$ShowCompatibilityReminder = $true)
  if (!$Zip -or !(Test-Path $Zip)) { throw "zip file required" }
  $AllowedExt = @(".html", ".js", ".mjs", ".css", ".json", ".png", ".jpg", ".jpeg", ".webp", ".svg", ".ico", ".woff", ".woff2", ".ttf", ".otf", ".mp3", ".ogg", ".wav", ".m4a", ".mp4", ".webm", ".gif", ".bin", ".txt", ".md", ".xml", ".atlas", ".fnt")
  Add-Type -AssemblyName System.IO.Compression
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $Archive = [System.IO.Compression.ZipFile]::OpenRead((Resolve-Path $Zip))
  try {
    $HasIndex = $false
    $Forbidden = @()
    $BadExt = @()
    foreach ($Entry in $Archive.Entries) {
      Assert-SafeZipEntryName $Entry.FullName
      $Name = $Entry.FullName.TrimStart("./").TrimEnd("/")
      if (!$Name) { continue }
      Assert-NoChineseFileName $Name
      if ($Name -eq "index.html") { $HasIndex = $true }
      if ($Name -match '(^|/)(\.env|node_modules)(/|$)' -or $Name -match '\.map$') { $Forbidden += $Name }
      $Ext = [System.IO.Path]::GetExtension($Name).ToLowerInvariant()
      if ($AllowedExt -notcontains $Ext) { $BadExt += $Name }
    }
    if (!$HasIndex) { throw "Missing root index.html" }
    if ($Forbidden.Count -gt 0) { throw "Forbidden files: $($Forbidden -join ', ')" }
    if ($BadExt.Count -gt 0) { throw "File types not allowed for H5 bundle: $($BadExt -join ', ')" }
    Write-Host "bundle=ok"
    Write-Host "bundle-engine=h5"
    Write-Host "bundle-zip-bytes=$((Get-Item $Zip).Length)"
    if ($ShowCompatibilityReminder) {
      Write-Host 'bundle-check-scope=zip-structure-only'
      Write-Host 'compatibility-review=required'
      Write-Host 'compatibility-review-target=Android Chrome 80; Android System WebView 80; iOS Safari/WKWebView 15'
      Write-Host 'compatibility-review-note=bundle-check does not inspect browser compatibility; review source, dependencies, external scripts and final bundle before upload.'
    }
    Write-Host "screen-preview-next=233 preview $Zip"
  } finally {
    $Archive.Dispose()
  }
}

function Assert-H5CompatibilityReview {
  param([bool]$Reviewed)
  if (!$Reviewed) {
    Write-Host 'compatibility-review=required'
    Write-Host 'compatibility-review-target=Android Chrome 80; Android System WebView 80; iOS Safari/WKWebView 15'
    throw 'H5 upload blocked: Agent must review source, dependencies, external scripts and final bundle; report findings, fixes and static-review limits; then retry with --compatibility-reviewed. bundle-check=ok only validates ZIP structure.'
  }
  Write-Host 'compatibility-review=agent-confirmed'
}

function Write-DefaultManifest {
  if (Test-Path $Manifest) {
    Write-Host "$Manifest already exists"
    return
  }
  @{ name = "Your game"; packageType = $(if ((Get-GameProjectType) -eq 'apk') { 2 } else { 1024 }); revenueTypes = $null; icon = ""; snapshots = @(); cover2 = ""; description = ""; updateDescription = ""; brief = ""; ageAppropriateInfo = $(if ((Get-GameProjectType) -eq 'apk') { @{ ageClass = ""; screenshot = "" } } else { $null }); bundleUrl = ""; isLandscape = $null } |
    ConvertTo-Json -Depth 8 | Set-Content -Encoding UTF8 $Manifest
  Write-Host "Wrote $Manifest"
}

function Get-ProjectGameId {
  if (!(Test-Path $ProjectFile)) { return "" }
  try {
    $Data = Get-Content $ProjectFile -Raw | ConvertFrom-Json
    if ($Data.gameCode) { return [string]$Data.gameCode }
    if ($Data.gameId) { return [string]$Data.gameId }
  } catch {}
  return ""
}

function Get-ManifestTitle {
  param([string]$Path)
  if (!(Test-Path $Path)) { return "" }
  try {
    $Data = Get-Content $Path -Raw | ConvertFrom-Json
    if ($Data.name) { return [string]$Data.name }
    if ($Data.title) { return [string]$Data.title }
  } catch {}
  return ""
}

function Write-ProjectGame {
  param([string]$GameCode, [string]$Title = "", [string]$UpgradeVersion = "", [int64]$PackageType = 1024, [string]$LastUpdateDescription = "")
  if (!$GameCode) { return }
  $Parent = Split-Path -Parent $ProjectFile
  if ($Parent) { New-Item -ItemType Directory -Force -Path $Parent | Out-Null }
  @{
    provider = $(if ($PackageType -eq 2) { '233-apk' } else { '233-h5' })
    packageType = $PackageType
    gameCode = $GameCode
    title = $Title
    upgradeVersion = $UpgradeVersion
    lastUpdateDescription = $LastUpdateDescription
    updatedAt = [int64](([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()))
  } | ConvertTo-Json -Depth 8 | Set-Content -Encoding UTF8 $ProjectFile
  Write-Host "project-binding=$ProjectFile"
}

function Assert-FreshUpdateDescription {
  param([object]$ManifestData, [object]$Binding)
  $Current = ([string]$ManifestData.updateDescription).Trim()
  if ([string]::IsNullOrWhiteSpace($Current)) { throw 'manifest updateDescription is required and must describe the changes in this submission.' }
  $Previous = ([string]$Binding.lastUpdateDescription).Trim()
  if (![string]::IsNullOrWhiteSpace($Previous) -and $Current -eq $Previous) {
    throw 'manifest updateDescription is unchanged from the last submission. Rewrite it to describe the actual changes in this update or new version.'
  }
}

function Get-ApiData {
  param([object]$Response, [string]$Operation)
  if ($null -eq $Response) { throw "$Operation returned an empty response." }
  if ($null -eq $Response.code -or [int]$Response.code -ne 200) {
    $Message = if ($Response.message) { [string]$Response.message } else { "" }
    throw "$Operation failed: code=$($Response.code) $Message"
  }
  if ($null -eq $Response.data) { throw "$Operation returned no data." }
  return $Response.data
}

function Invoke-JsonPost {
  param([string]$Uri, [hashtable]$Headers = $null, [string]$Body = '{}')
  [byte[]]$BodyBytes = [System.Text.Encoding]::UTF8.GetBytes($Body)
  if (-not ('System.Net.Http.HttpClient' -as [type])) { Add-Type -AssemblyName System.Net.Http }
  $Client = [System.Net.Http.HttpClient]::new()
  $Request = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Post, $Uri)
  $Response = $null
  try {
    $Content = [System.Net.Http.ByteArrayContent]::new($BodyBytes)
    $Content.Headers.ContentType = [System.Net.Http.Headers.MediaTypeHeaderValue]::Parse('application/json; charset=utf-8')
    $Request.Content = $Content
    if ($null -ne $Headers) {
      foreach ($Header in $Headers.GetEnumerator()) {
        if (!$Request.Headers.TryAddWithoutValidation([string]$Header.Key, [string]$Header.Value)) {
          throw "Unable to set request header: $($Header.Key)"
        }
      }
    }
    $Response = $Client.SendAsync($Request).GetAwaiter().GetResult()
    [byte[]]$ResponseBytes = $Response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
    $ResponseText = [System.Text.Encoding]::UTF8.GetString($ResponseBytes)
    if (!$Response.IsSuccessStatusCode) { throw "HTTP $([int]$Response.StatusCode) $($Response.ReasonPhrase): $ResponseText" }
    try { return ($ResponseText | ConvertFrom-Json -ErrorAction Stop) } catch { throw "Invalid JSON response: $($_.Exception.Message)" }
  } finally {
    if ($null -ne $Response) { $Response.Dispose() }
    $Request.Dispose()
    $Client.Dispose()
  }
}


function Invoke-AiRequest {
  param([string]$Uri, [hashtable]$Headers, [string]$Body, [string]$Operation)
  for ($Attempt = 0; $Attempt -lt 2; $Attempt++) {
    $Response = Invoke-JsonPost -Uri $Uri -Headers $Headers -Body $Body
    if ($Response.code -eq 34100101 -and $Attempt -eq 0) {
      Refresh-Grant
      if ($Headers.ContainsKey('token')) { $Headers.token = Get-Token } else { $Headers.accessToken = Get-Token }
      continue
    }
    return $Response
  }
  throw "$Operation failed after token refresh retry."
}

function Get-ApkPackageName {
  param([Parameter(Mandatory = $true)][string]$ApkUrl)
  if ([string]::IsNullOrWhiteSpace($ApkUrl)) { throw 'APK parser requires a non-empty APK URL.' }
  $Response = Invoke-AiRequest "$Base/developer/open/ai/parser" @{ token = Get-Token } (@{ url = $ApkUrl } | ConvertTo-Json -Compress) 'APK parser'
  $Data = Get-ApiData $Response 'APK parser'
  $PackageName = [string]$Data.packageName
  if ([string]::IsNullOrWhiteSpace($PackageName)) { throw 'APK parser response missing packageName.' }
  $PackageName = $PackageName.Trim()
  Write-Host "apk-parser=ok packageName=$PackageName"
  return $PackageName
}

function Invoke-ApkDeveloperUpload {
  param([Parameter(Mandatory = $true)][string]$ApkUrl)
  if ([string]::IsNullOrWhiteSpace($ApkUrl)) { throw 'APK developer upload requires a non-empty APK URL.' }
  $Response = Invoke-AiRequest "$Base/developer/open/ai/upload" @{ token = Get-Token } (@{ url = $ApkUrl } | ConvertTo-Json -Compress) 'APK developer upload'
  if ($null -eq $Response -or $null -eq $Response.code -or [int]$Response.code -ne 200) {
    $Message = if ($null -ne $Response -and $Response.message) { [string]$Response.message } elseif ($null -ne $Response -and $Response.msg) { [string]$Response.msg } else { '' }
    throw "APK developer upload failed: code=$($Response.code) $Message"
  }
  Write-Host 'apk-developer-upload=ok'
}

function Get-ManifestObject {
  param([string]$File)
  if (!(Test-Path $File)) { throw "manifest not found: $File" }
  try { return (Get-Content $File -Raw | ConvertFrom-Json) } catch { throw "invalid manifest JSON: $File" }
}

function Get-OssFileSuffix {
  param([string]$Path)
  $Ext = [IO.Path]::GetExtension($Path)
  if ([string]::IsNullOrWhiteSpace($Ext)) { throw "oss/getToken requires suffix; file has no extension: $Path" }
  return $Ext.ToLowerInvariant()
}

function Get-OssAssetUrl {
  param([string]$Path)
  if (!(Test-Path -LiteralPath $Path -PathType Leaf)) { throw "image file not found: $Path" }
  $FullPath = (Resolve-Path -LiteralPath $Path).Path
  Assert-OssPutSize (Get-Item -LiteralPath $FullPath).Length
  $Creds = Get-OssUploadCredentials -Suffix (Get-OssFileSuffix $FullPath)
  Invoke-OssPutWithSts -File $FullPath -Creds $Creds
  $Url = [string]$Creds.url
  if ([string]::IsNullOrWhiteSpace($Url) -and $Creds.domain -and $Creds.key) {
    $Protocol = if ($Creds.protocol) { [string]$Creds.protocol } else { 'https://' }
    $Url = "$Protocol$($Creds.domain)/$(([string]$Creds.key).TrimStart('/'))"
  }
  if ([string]::IsNullOrWhiteSpace($Url)) { throw "OSS response missing public URL for image: $Path" }
  Write-Host "asset-upload=ok file=$([IO.Path]::GetFileName($FullPath))"
  return $Url
}

function Resolve-ImageValue {
  param([string]$Value, [string]$Label)
  if ([string]::IsNullOrWhiteSpace($Value)) { $Value = Read-Host "Path or URL for $Label" }
  if ([string]::IsNullOrWhiteSpace($Value)) { throw "$Label is required." }
  if ([Uri]::IsWellFormedUriString($Value, [UriKind]::Absolute)) { return $Value }
  return Get-OssAssetUrl $Value
}

function Get-OriginalGameCandidates {
  param([Parameter(Mandatory = $true)][string]$Keyword)
  $Headers = @{ accept = '*/*'; 'accept-language' = 'zh-CN,zh;q=0.9'; appversioncode = '4695002'; channelid = 'guanwang'; 'content-type' = 'application/json;charset=UTF-8'; iosandroid = 'a'; origin = 'https://portal.ark.online'; referer = 'https://portal.ark.online/' }
  try {
    $Response = Invoke-RestMethod -Method Post -Uri 'https://api.233lyly.com/rec/se/v2/pc_search' -Headers $Headers -Body (@{ keyword = $Keyword; page = 1; size = 20; correctQuery = $true; source = 1 } | ConvertTo-Json -Compress) -ErrorAction Stop
  } catch { throw "Unable to search the original game '$Keyword': $($_.Exception.Message)" }
  $Sections = @($Response)
  foreach ($Name in @('data', 'dataList', 'list')) { if ($null -ne $Response.PSObject.Properties[$Name]) { $Sections += @($Response.$Name) } }
  return @($Sections | Where-Object { $_.type -eq 'game' } | ForEach-Object { @($_.gameList) } | Where-Object { $null -ne $_ -and $null -ne $_.id })
}

function Normalize-DerivativeGameName {
  param([Parameter(Mandatory = $true)][object]$ManifestData)
  $Name = [string]$ManifestData.name
  if ([string]::IsNullOrWhiteSpace($Name)) { return $false }
  $Suffix = '【二创】'
  $Title = $Name
  if ($Name -match '^(【二创】|【玩家自制】)') {
    $Suffix = $Matches[0]
    $Title = $Name.Substring($Suffix.Length).TrimStart()
  }
  if ($Title -notmatch '(【二创】|【玩家自制】)\z') {
    $Title += $Suffix
  }
  if ($Title -ceq $Name) { return $false }
  $ManifestData | Add-Member -NotePropertyName name -NotePropertyValue $Title -Force
  return $true
}

function Ensure-GameProperties {
  param([Parameter(Mandatory = $true)][object]$ManifestData, [string]$File = $Manifest)
  $Properties = @($ManifestData.properties)
  if ($Properties.Count -eq 0) {
    do { $TypeText = Read-Host '创作类型：输入 1（原创）或 2（二创）' } while ($TypeText -notin @('1', '2'))
    $Property = [ordered]@{ type = [int]$TypeText }
    if ($Property.type -eq 2) {
      while ($true) {
        do { $OriginalName = (Read-Host '请输入二创对应原作游戏名称').Trim() } while ([string]::IsNullOrWhiteSpace($OriginalName))
        $Candidates = @(Get-OriginalGameCandidates -Keyword $OriginalName)
        if ($Candidates.Count -gt 0) { break }
        Write-Host "未找到原作游戏：$OriginalName"
        $Action = (Read-Host '输入 1 重新搜索，2 改为原创，3 取消').Trim()
        if ($Action -eq '2') { $Property = [ordered]@{ type = 1 }; break }
        if ($Action -eq '3') { throw "未找到原作游戏 '$OriginalName'，已取消设置；不会省略 properties 创建游戏。" }
      }
      if ($Property.type -eq 2) {
        Write-Host '请选择二创对应的原作游戏：'
        for ($Index = 0; $Index -lt $Candidates.Count; $Index++) { $Game = $Candidates[$Index]; Write-Host "[$($Index + 1)] $($Game.displayName) (id=$($Game.id), package=$($Game.packageName), rating=$($Game.rating))" }
        $SelectedIndex = 0
        do { $Choice = Read-Host '输入序号' } while (!([int]::TryParse($Choice, [ref]$SelectedIndex)) -or $SelectedIndex -lt 1 -or $SelectedIndex -gt $Candidates.Count)
        $Property.originalDestGameIds = @([string]$Candidates[$SelectedIndex - 1].id)
        $null = Normalize-DerivativeGameName $ManifestData
      }
    }
    $ManifestData | Add-Member -NotePropertyName properties -NotePropertyValue @($Property) -Force
    $ManifestData | ConvertTo-Json -Depth 10 | Set-Content -Encoding UTF8 $File
    Write-Host "properties=saved type=$($Property.type)"
    return
  }
  if ($Properties.Count -ne 1) { throw 'manifest properties must contain exactly one object.' }
  $Property = $Properties[0]
  if ($null -eq $Property -or $Property.type -notin @(1, 2, '1', '2')) { throw 'manifest properties[0].type is required and must be 1 (original) or 2 (derivative).' }
  $Property.type = [int]$Property.type
  if ($Property.type -eq 2) {
    $OriginalIds = @($Property.originalDestGameIds | Where-Object { ![string]::IsNullOrWhiteSpace([string]$_) })
    if ($OriginalIds.Count -ne 1) { throw 'manifest properties[0].originalDestGameIds must contain exactly one game ID for a derivative game.' }
    $Property.originalDestGameIds = @([string]$OriginalIds[0])
    if (Normalize-DerivativeGameName $ManifestData) {
      $ManifestData | ConvertTo-Json -Depth 10 | Set-Content -Encoding UTF8 $File
      Write-Host "name=saved value=$([string]$ManifestData.name)"
    }
  }
}

function Get-ApkAbis {
  param([string]$ApkPath)
  if (!(Test-Path -LiteralPath $ApkPath -PathType Leaf)) { return [pscustomobject]@{ Has64 = $false; Has32 = $false } }
  Add-Type -AssemblyName System.IO.Compression
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $Archive = [System.IO.Compression.ZipFile]::OpenRead((Resolve-Path -LiteralPath $ApkPath))
  try {
    $Names = @($Archive.Entries | ForEach-Object { $_.FullName })
    return [pscustomobject]@{
      Has64 = [bool]($Names | Where-Object { $_ -match '(^|/)lib/(arm64-v8a|x86_64)/' } | Select-Object -First 1)
      Has32 = [bool]($Names | Where-Object { $_ -match '(^|/)lib/(armeabi-v7a|armeabi|x86)/' } | Select-Object -First 1)
    }
  } finally { $Archive.Dispose() }
}

function Get-ApkBit {
  param([string]$ApkPath)
  $Abis = Get-ApkAbis $ApkPath
  if ($Abis.Has64) { return 64 }
  if ($Abis.Has32) { return 32 }
  return 0
}

function Get-RevenueTypes {
  param([object]$Value)
  if ($Value -isnot [array]) { throw 'manifest revenueTypes must be an array: [] or [0] (none), [1] (IAP), [2] (IAA), or [1,2] (both).' }
  $Values = @($Value)
  foreach ($Item in $Values) {
    if ($Item -isnot [int] -and $Item -isnot [long]) { throw 'manifest revenueTypes values must be integers 0 (none), 1 (IAP), or 2 (IAA).' }
    if ($Item -notin @(0, 1, 2)) { throw 'manifest revenueTypes values must be 0 (none), 1 (IAP), or 2 (IAA).' }
  }
  if (@($Values | Select-Object -Unique).Count -ne $Values.Count) { throw 'manifest revenueTypes must not contain duplicates.' }
  if ($Values -contains 0 -and $Values.Count -ne 1) { throw 'manifest revenueTypes 0 (none) cannot be combined with IAP or IAA.' }
  return ,$Values
}

function Get-GameRequest {
  param([object]$ManifestData, [string]$GameCode = "", [string]$UpgradeVersion = "", [string]$File = $Manifest, [int64]$ResolvedPackageType = 0)
  $PackageType = if ($ResolvedPackageType) { $ResolvedPackageType } elseif ($ManifestData.packageType) { [int64]$ManifestData.packageType } else { 1024 }
  if ($PackageType -notin @(2, 1024)) { throw 'manifest packageType must be 1024 (H5) or 2 (APK).' }
  $RevenueTypes = Get-RevenueTypes $ManifestData.revenueTypes
  if ($null -eq $ManifestData.snapshots -or @($ManifestData.snapshots).Count -eq 0) {
    $ManifestData | Add-Member -NotePropertyName snapshots -NotePropertyValue (@((Read-Host 'Path(s) for game screenshots, comma-separated') -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) -Force
  }
  foreach ($Field in @('name', 'icon', 'snapshots', 'description', 'updateDescription', 'brief', 'cover2')) {
    $Value = $ManifestData.$Field
    if ($Field -eq 'snapshots') { if ($null -eq $Value -or @($Value).Count -lt 4) { throw 'manifest requires 4 to 5 material.snapshots' } }
    elseif ([string]::IsNullOrWhiteSpace([string]$Value)) { throw "manifest missing required field: $Field" }
  }
  $Material = [ordered]@{
    icon = Resolve-ImageValue ([string]$ManifestData.icon) 'game icon'
    snapshots = @($ManifestData.snapshots | ForEach-Object { Resolve-ImageValue ([string]$_) 'game screenshot' })
    description = [string]$ManifestData.description
    updateDescription = [string]$ManifestData.updateDescription
    brief = [string]$ManifestData.brief
  }
  if ($Material.snapshots.Count -gt 5) { throw 'game screenshots must contain 4 to 5 images.' }
  $Material.cover2 = Resolve-ImageValue ([string]$ManifestData.cover2) '16:9 home cover'
  if (![string]::IsNullOrWhiteSpace([string]$ManifestData.cover)) {
    $Material.cover = Resolve-ImageValue ([string]$ManifestData.cover) '16:13 home cover'
  }
  if (![string]::IsNullOrWhiteSpace([string]$ManifestData.recommendation)) {
    $Material.recommendation = [string]$ManifestData.recommendation
  }
  if ($null -ne $ManifestData.video -and ![string]::IsNullOrWhiteSpace([string]$ManifestData.video.video)) {
    $Video = [ordered]@{ video = Resolve-ImageValue ([string]$ManifestData.video.video) 'game video' }
    if (![string]::IsNullOrWhiteSpace([string]$ManifestData.video.cover)) {
      $Video.cover = Resolve-ImageValue ([string]$ManifestData.video.cover) 'game video cover'
    }
    if ($null -ne $ManifestData.video.resourceHeight) { $Video.resourceHeight = [int]$ManifestData.video.resourceHeight }
    if ($null -ne $ManifestData.video.resourceWidth) { $Video.resourceWidth = [int]$ManifestData.video.resourceWidth }
    $Material.video = $Video
  }
  $HasAgeAppropriateInfo = $null -ne $ManifestData.ageAppropriateInfo
  if ($PackageType -eq 2 -and (!$HasAgeAppropriateInfo -or [string]::IsNullOrWhiteSpace([string]$ManifestData.ageAppropriateInfo.ageClass))) { throw 'manifest ageAppropriateInfo.ageClass is required for APK.' }
  $AgeAppropriateInfo = $null
  if ($HasAgeAppropriateInfo) {
    $AgeClass = [string]$ManifestData.ageAppropriateInfo.ageClass
    if ([string]::IsNullOrWhiteSpace($AgeClass)) { throw 'manifest ageAppropriateInfo.ageClass is required when ageAppropriateInfo is provided.' }
    if ($AgeClass -notin @('NONE', 'EIGHT', 'TWELVE', 'SIXTEEN', 'EIGHTEEN')) { throw 'manifest ageAppropriateInfo.ageClass must be NONE, EIGHT, TWELVE, SIXTEEN, or EIGHTEEN.' }
    $AgeAppropriateInfo = [ordered]@{ ageClass = $AgeClass }
    if (![string]::IsNullOrWhiteSpace([string]$ManifestData.ageAppropriateInfo.screenshot)) {
      $AgeAppropriateInfo.screenshot = Resolve-ImageValue ([string]$ManifestData.ageAppropriateInfo.screenshot) 'user-provided age-appropriate screenshot'
    }
  }
  $ManifestData | Add-Member -NotePropertyName icon -NotePropertyValue $Material.icon -Force
  $ManifestData | Add-Member -NotePropertyName snapshots -NotePropertyValue $Material.snapshots -Force
  if ($Material.cover) { $ManifestData | Add-Member -NotePropertyName cover -NotePropertyValue $Material.cover -Force }
  if ($Material.cover2) { $ManifestData | Add-Member -NotePropertyName cover2 -NotePropertyValue $Material.cover2 -Force }
  if ($Material.video) { $ManifestData | Add-Member -NotePropertyName video -NotePropertyValue $Material.video -Force }
  if ($HasAgeAppropriateInfo) { $ManifestData | Add-Member -NotePropertyName ageAppropriateInfo -NotePropertyValue $AgeAppropriateInfo -Force }
  $Request = [ordered]@{ name = [string]$ManifestData.name; material = $Material }
  $Request.revenueTypes = $RevenueTypes
  if ($HasAgeAppropriateInfo) { $Request.ageAppropriateInfo = $AgeAppropriateInfo }
  if ($null -ne $ManifestData.gameCategory) { $Request.gameCategory = [int]$ManifestData.gameCategory }
  if ($null -ne $ManifestData.gameTags) { $Request.gameTags = @($ManifestData.gameTags | ForEach-Object { [int]$_ }) }
  if ($PackageType -eq 2) {
    $Resources = @($ManifestData.apkInfo.apkResources)
    if ($Resources.Count -eq 0) { throw 'manifest apkInfo.apkResources requires at least one APK.' }
    $ResolvedResources = @()
    $DetectedCompatible = $false
    foreach ($Resource in $Resources) {
      $ApkValue = [string]$Resource.apkUrl
      if ([string]::IsNullOrWhiteSpace($ApkValue)) { throw 'apkInfo.apkResources[].apkUrl is required.' }
      $Abis = if (Test-Path -LiteralPath $ApkValue -PathType Leaf) { Get-ApkAbis $ApkValue } else { [pscustomobject]@{ Has64 = $false; Has32 = $false } }
      $Bit = if ($Resource.bit) { [int]$Resource.bit } else { if ($Abis.Has64) { 64 } elseif ($Abis.Has32) { 32 } else { 0 } }
      if ($Bit -notin @(32, 64)) { throw "Unable to detect APK bitness; set bit to 32 or 64 for: $ApkValue" }
      if ($Bit -eq 64 -and $Abis.Has32) { $DetectedCompatible = $true }
      $IsLocalApk = Test-Path -LiteralPath $ApkValue -PathType Leaf
      $ApkUrl = if ([Uri]::IsWellFormedUriString($ApkValue, [UriKind]::Absolute)) { $ApkValue } else { Get-OssAssetUrl $ApkValue }
      $Resolved = [ordered]@{ apkUrl = $ApkUrl; bit = $Bit }
      if (![string]::IsNullOrWhiteSpace([string]$Resource.name)) { $Resolved.name = [string]$Resource.name } elseif ($IsLocalApk) { $Resolved.name = [IO.Path]::GetFileName($ApkValue) }
      if (![string]::IsNullOrWhiteSpace([string]$Resource.apkMd5)) { $Resolved.apkMd5 = [string]$Resource.apkMd5 } elseif ($IsLocalApk) { $Resolved.apkMd5 = (Get-FileHash -LiteralPath $ApkValue -Algorithm MD5).Hash.ToLowerInvariant() }
      $ResolvedResources += $Resolved
    }
    if (!($ResolvedResources | Where-Object { $_.bit -eq 64 } | Select-Object -First 1)) { throw 'APK submission requires a 64-bit APK.' }
    $Compatible = if ($DetectedCompatible) { 1 } elseif ($null -ne $ManifestData.apkInfo.compatible) { [int]$ManifestData.apkInfo.compatible } else { 0 }
    if ($Compatible -notin @(0, 1)) { throw 'apkInfo.compatible must be 0 or 1.' }
    $ApkInfo = [ordered]@{ apkResources = $ResolvedResources; compatible = $Compatible; unityHighVersion = [bool]($ManifestData.apkInfo.unityHighVersion -eq $true) }
    $Request.apkInfo = $ApkInfo
    $ManifestData | Add-Member -NotePropertyName apkInfo -NotePropertyValue $ApkInfo -Force
  } else {
    $PackageInfo = $ManifestData.packageInfo
    $H5Type = if ($null -ne $PackageInfo -and $PackageInfo.type) { [int]$PackageInfo.type } else { 2 }
    if ($H5Type -notin @(1, 2)) { throw 'H5 packageInfo.type must be 1 (direct URL) or 2 (zip).' }
    $H5Url = if ($null -ne $PackageInfo -and $PackageInfo.url) { [string]$PackageInfo.url } else { [string]$ManifestData.bundleUrl }
    if ([string]::IsNullOrWhiteSpace($H5Url)) { throw 'H5 packageInfo.url or bundleUrl is required.' }
    $LandscapeValue = if ($null -ne $PackageInfo -and $PackageInfo.isLandscape -is [bool]) { $PackageInfo.isLandscape } else { $ManifestData.isLandscape }
    if ($LandscapeValue -isnot [bool]) { throw 'H5 isLandscape is required and must be true or false.' }
    $Request.packageInfo = [ordered]@{ type = $H5Type; url = $H5Url; isLandscape = [bool]$LandscapeValue }
  }
  $Request.properties = @($ManifestData.properties)
  if ($GameCode) { $Request.gameCode = $GameCode }
  if ($UpgradeVersion) { $Request.upgradeVersion = $UpgradeVersion }
  $ManifestData | ConvertTo-Json -Depth 10 | Set-Content -Encoding UTF8 $File
  return $Request
}

function Get-GameList {
  param([string]$LikeName = '', [int]$Offset = 1)
  Need-Token
  $Condition = if ($LikeName) { @{ likeName = $LikeName } } else { @{} }
  $Body = @{ pageSize = 100; offset = $Offset; condition = $Condition } | ConvertTo-Json -Depth 6 -Compress
  $Response = Invoke-AiRequest "$Base/developer/open/ai/game/list" @{ token = Get-Token } $Body 'Game list'
  return (Get-ApiData $Response 'Game list')
}

function Test-EmptyManifestValue {
  param([object]$Value)
  if ($null -eq $Value) { return $true }
  if ($Value -is [string]) { return [string]::IsNullOrWhiteSpace($Value) }
  if ($Value -is [System.Array]) { return $Value.Count -eq 0 }
  return $false
}

function Sync-GameMetadataToManifest {
  param([object]$Game, [int64]$PackageType, [string]$File = $Manifest)
  $Data = if (Test-Path $File) { Get-Content $File -Raw | ConvertFrom-Json } else { [pscustomobject]@{} }
  $Changed = @()
  $Data | Add-Member -NotePropertyName packageType -NotePropertyValue $PackageType -Force
  if ($null -eq $Data.revenueTypes -and $Game.revenueTypes -is [array]) {
    $Data | Add-Member -NotePropertyName revenueTypes -NotePropertyValue @($Game.revenueTypes) -Force
    $Changed += 'revenueTypes'
  }
  if (!(Test-EmptyManifestValue $Game.gameCategory)) {
    $Category = 0
    if (![int]::TryParse([string]$Game.gameCategory, [ref]$Category)) {
      throw "Game list item has invalid gameCategory: $($Game.gameCategory)"
    }
    if ($null -eq $Data.gameCategory -or [int]$Data.gameCategory -ne $Category) {
      $Data | Add-Member -NotePropertyName gameCategory -NotePropertyValue $Category -Force
      $Changed += 'gameCategory'
    }
  }
  if ((Test-EmptyManifestValue $Data.name) -and !(Test-EmptyManifestValue $Game.name)) {
    $Data | Add-Member -NotePropertyName name -NotePropertyValue ([string]$Game.name) -Force
    $Changed += 'name'
  }
  if ($null -ne $Game.material) {
    foreach ($Field in @('icon', 'snapshots', 'cover2', 'cover', 'description', 'updateDescription', 'brief', 'recommendation', 'video')) {
      $RemoteValue = $Game.material.$Field
      if ((Test-EmptyManifestValue $Data.$Field) -and !(Test-EmptyManifestValue $RemoteValue)) {
        $Data | Add-Member -NotePropertyName $Field -NotePropertyValue $RemoteValue -Force
        $Changed += $Field
      }
    }
  }
  if ($null -ne $Game.ageAppropriateInfo) {
    $Age = if ($null -ne $Data.ageAppropriateInfo) { $Data.ageAppropriateInfo } else { [pscustomobject]@{} }
    foreach ($Field in @('ageClass', 'screenshot')) {
      $RemoteValue = $Game.ageAppropriateInfo.$Field
      if ((Test-EmptyManifestValue $Age.$Field) -and !(Test-EmptyManifestValue $RemoteValue)) {
        $Age | Add-Member -NotePropertyName $Field -NotePropertyValue ([string]$RemoteValue) -Force
        $Changed += "ageAppropriateInfo.$Field"
      }
    }
    if (!(Test-EmptyManifestValue $Age.ageClass) -or !(Test-EmptyManifestValue $Age.screenshot)) {
      $Data | Add-Member -NotePropertyName ageAppropriateInfo -NotePropertyValue $Age -Force
    }
  }
  $Data | ConvertTo-Json -Depth 10 | Set-Content -Encoding UTF8 $File
  Write-Host "game-metadata-sync=ok fields=$($Changed -join ',')"
  return $Data
}

function Sync-BoundGameMetadataFromPlatform {
  param([string]$GameCode, [int64]$PackageType, [string]$File = $Manifest, [string]$Operation = 'update')
  $Page = Get-GameList
  $Game = @($Page.dataList | Where-Object { [string]$_.code -eq $GameCode } | Select-Object -First 1)[0]
  if ($null -eq $Game) {
    throw "Cannot $Operation safely: game $GameCode was not found in the platform game list, so the latest platform metadata cannot be synchronized."
  }
  $null = Sync-GameMetadataToManifest $Game $PackageType $File
  return Get-ManifestObject $File
}

function Sync-NewVersionMetadataFromPlatform {
  param([string]$GameCode, [int64]$PackageType, [string]$File = $Manifest)
  $Data = Sync-BoundGameMetadataFromPlatform $GameCode $PackageType $File 'create a new version'
  Write-Host "game-version-inheritance=ok gameCode=$GameCode"
  return $Data
}

function Bind-ExistingGame {
  param([string]$LikeName = '', [string]$GameCode = '')
  $Page = Get-GameList $LikeName
  $Games = @($Page.dataList)
  if ($Games.Count -eq 0) { return $false }
  Write-Host 'Existing games:'
  for ($i = 0; $i -lt $Games.Count; $i++) { Write-Host "[$($i + 1)] $($Games[$i].name) (id=$($Games[$i].id), code=$($Games[$i].code), version=$($Games[$i].version), marks=$(@($Games[$i].gameMarks) -join ','))" }
  Write-Host '[0] Create a new game'
  if ($GameCode) {
    $Choice = 0
    for ($j=0; $j -lt $Games.Count; $j++) { if ([string]$Games[$j].code -eq $GameCode) { $Choice = $j + 1; break } }
    if ($Choice -eq 0) { throw "Game code not found in game list: $GameCode" }
  } else { $Choice = Read-Host 'Select a game number to bind' }
  $Index = 0
  if (![int]::TryParse($Choice, [ref]$Index) -or $Index -lt 0 -or $Index -gt $Games.Count) { throw 'Invalid game selection.' }
  if ($Index -eq 0) { return $false }
  $Selected = $Games[$Index - 1]
  $SelectedGameCode = [string]$Selected.code
  if ([string]::IsNullOrWhiteSpace($SelectedGameCode)) { throw 'Game list item missing required code field.' }
  $UpgradeVersion = if ($Selected.version) { [string]$Selected.version } else { [string]$Selected.upgradeVersion }
  if (!$UpgradeVersion) { return $false }
  $Marks = @($Selected.gameMarks | ForEach-Object { [int64]$_ })
  $PackageType = if ($Marks -contains 2) { 2 } elseif ($Marks -contains 1024) { 1024 } else { throw "Game list item has no supported gameMarks: $($Marks -join ',')" }
  Write-ProjectGame $SelectedGameCode ([string]$Selected.name) $UpgradeVersion $PackageType ([string]$Selected.material.updateDescription)
  $null = Sync-GameMetadataToManifest $Selected $PackageType
  Write-Host "game-binding=ok gameId=$($Selected.id) gameCode=$SelectedGameCode packageType=$PackageType"
  return $true
}

function Save-Tokens {
  param([object]$Data, [string]$PreviousDeveloperId)
  foreach ($Field in @('accessToken', 'refreshToken', 'tokenType', 'expiresIn', 'refreshExpiresIn')) {
    if ([string]::IsNullOrWhiteSpace([string]$Data.$Field)) { throw "Token response missing required field: $Field" }
  }
  New-Item -ItemType Directory -Force -Path $AuthDir | Out-Null
  ([string]$Data.accessToken).Trim() | Set-Content -Encoding ASCII $TokenPath
  ([string]$Data.refreshToken).Trim() | Set-Content -Encoding ASCII $RefreshPath
  $Now = [DateTimeOffset]::UtcNow
  $DeveloperId = ([string]$Data.developerId).Trim()
  if (!$DeveloperId) { $DeveloperId = $PreviousDeveloperId }
  @{ developerId = $DeveloperId; accessTokenExpiresAt = $Now.AddSeconds([int64]$Data.expiresIn).ToUnixTimeMilliseconds(); refreshTokenExpiresAt = $Now.AddSeconds([int64]$Data.refreshExpiresIn).ToUnixTimeMilliseconds() } |
    ConvertTo-Json | Set-Content -Encoding UTF8 $TokenMetaPath
  Write-Host 'Agent authorization saved locally.'
}

function Test-AccessTokenFresh {
  if (!(Test-Path $TokenPath) -or !(Test-Path $TokenMetaPath)) { return $false }
  try { return ([int64](Get-Content $TokenMetaPath -Raw | ConvertFrom-Json).accessTokenExpiresAt -gt [DateTimeOffset]::UtcNow.AddSeconds(30).ToUnixTimeMilliseconds()) } catch { return $false }
}

function Test-RefreshTokenFresh {
  if (!(Test-Path $RefreshPath) -or !(Test-Path $TokenMetaPath)) { return $false }
  try { return ([int64](Get-Content $TokenMetaPath -Raw | ConvertFrom-Json).refreshTokenExpiresAt -gt [DateTimeOffset]::UtcNow.AddSeconds(30).ToUnixTimeMilliseconds()) } catch { return $false }
}

function Refresh-Grant {
  if (!(Test-RefreshTokenFresh)) { throw 'No valid saved refresh token.' }
  $Refresh = (Get-Content $RefreshPath -Raw).Trim()
  $Response = Invoke-JsonPost -Uri "$Base/developer/open/ai/auth/refresh" -Body (@{ refreshToken = $Refresh } | ConvertTo-Json -Compress)
  Save-Tokens (Get-ApiData $Response 'Token refresh') (Get-SavedDeveloperId)
  Write-Host 'Agent token refreshed automatically.'
}

function Get-AuthorizeUrl {
  param([string]$AuthId)
  if ([string]::IsNullOrWhiteSpace($AuthUrl) -or [string]::IsNullOrWhiteSpace($AuthId)) { throw 'Authorization URL or authId is missing.' }
  $Separator = if ($AuthUrl.Contains('?')) { '&' } else { '?' }
  return ($AuthUrl + $Separator + 'authId=' + [uri]::EscapeDataString($AuthId))
}

function Open-WorksPage {
  if ([string]::IsNullOrWhiteSpace($WorksUrl)) { return }
  Write-Host "works-url=$WorksUrl"
  Write-Host "Opening the developer works page in the system browser..."
  try { Open-ExternalBrowser $WorksUrl } catch {
    Write-Host "Open this URL in your browser:"
    Write-Host $WorksUrl
  }
}

function Show-ManualReviewNotice {
  Write-Host '游戏内容已成功提交到开发者平台，但尚未提审。'
  Write-Host '请前往开发者平台“作品”页检查本次提交内容，并由你手动发起提审。'
  Write-Host 'review-status=not-submitted manual-review=required'
}

function Open-ExternalBrowser {
  param([string]$Url)
  if ([string]::IsNullOrWhiteSpace($Url)) { return }
  if ($env:OS -eq 'Windows_NT') {
    & cmd.exe /c start "" "$Url"
  } elseif ($IsMacOS) {
    & open "$Url"
  } else {
    & xdg-open "$Url"
  }
}


function Auth-WithBrowser {
  $Prepared = Get-ApiData (Invoke-JsonPost -Uri "$Base/developer/open/ai/auth/prepare" -Body '{}') 'Authorization prepare'
  foreach ($Field in @('authId', 'pollSecret', 'expiresIn', 'interval')) {
    if ([string]::IsNullOrWhiteSpace([string]$Prepared.$Field)) { throw "Authorization prepare response missing required field: $Field" }
  }
  $AuthId = [string]$Prepared.authId
  $PollSecret = [string]$Prepared.pollSecret
  $AuthorizeUrl = Get-AuthorizeUrl $AuthId
  $Interval = [Math]::Max(1, [int]$Prepared.interval)
  $Expires = [int64]$Prepared.expiresIn

  Write-Host 'I need your 233 permission to upload games.'
  Write-Host "authorization-url=$AuthorizeUrl"
  Write-Host "Opening the browser authorization page in the system browser..."
  try { Open-ExternalBrowser $AuthorizeUrl } catch {
    Write-Host "Open this URL in your browser:"
    Write-Host $AuthorizeUrl
  }
  Write-Host "Log in and confirm agent authorization, then return here."

  $Elapsed = 0
  while ($Elapsed -lt $Expires) {
    Start-Sleep -Seconds $Interval
    $Elapsed += $Interval
    $Poll = Get-ApiData (Invoke-JsonPost -Uri "$Base/developer/open/ai/auth/query" -Body (@{ authId = $AuthId; pollSecret = $PollSecret } | ConvertTo-Json -Compress)) 'Authorization query'
    if ($Poll.status -eq 'AUTHORIZED') {
      Save-Tokens $Poll
      return
    }
    if ($Poll.status -eq 'EXPIRED') { throw 'Authorization expired. Run: 233 auth' }
    if ($Poll.status -ne 'PENDING') { throw "Authorization query returned unexpected status: $($Poll.status)" }
    Write-Host -NoNewline "."
  }
  Write-Host ""
  throw "Authorization timed out. Run: 233 auth"
}

function Ensure-Authorization {
  param([switch]$Force)
  if (!$Force -and (Test-AccessTokenFresh)) {
    Write-Host "authorization=ready"
    Write-Host "grant=present"
    return
  }
  if (!$Force -and (Test-RefreshTokenFresh)) {
    try {
      Refresh-Grant
      Write-Host "authorization=ready"
      Write-Host "grant=present"
      return
    } catch {
      Write-Host "Saved refresh token could not refresh; starting browser authorization."
    }
  }
  Auth-WithBrowser
  Write-Host "authorization=ready"
  Write-Host "grant=present"
}

function Need-Token {
  if (!(Test-AccessTokenFresh)) { Refresh-Grant }
  if (!(Test-AccessTokenFresh)) { throw 'No valid agent token. Run: 233 auth' }
}

function Get-SavedDeveloperId {
  try { return ([string](Get-Content $TokenMetaPath -Raw -ErrorAction Stop | ConvertFrom-Json).developerId).Trim() } catch { return '' }
}

function Get-GameConfig {
  param([switch]$Sdk)
  $GameCode = Get-ProjectGameId
  if (!$GameCode -and $Sdk) { throw 'Create the H5 game or bind it with 233 game/bind <code> before running 233 game/sdk-config.' }
  if (!$GameCode) { throw 'appKey is available only after the H5 game has been uploaded and created on the creator platform. For a new game, upload a playable first build and run 233 game/create, then run 233 game/iap-config, integrate IAP, and submit the updated build. For an existing game, run 233 game/bind <gameCode> first.' }
  $Offset = 1
  do {
    $Page = Get-GameList -Offset $Offset
    $Games = @($Page.dataList)
    $Game = $Games | Where-Object { [string]$_.code -ceq $GameCode } | Select-Object -First 1
    $Offset++
  } while (!$Game -and $Games.Count -eq 100)
  if (!$Game) { throw "Bound game was not found in the platform game list: $GameCode" }
  if (1024 -notin @($Game.gameMarks)) {
    if ($Sdk) { throw 'SDK configuration requires a bound H5 game.' }
    throw 'IAP configuration requires a bound H5 game.'
  }
  $AppKey = ([string]$Game.appKey).Trim()
  $DeveloperId = Get-SavedDeveloperId
  if ($Sdk) {
    $RawId = ([string]$Game.gameCode).Trim()
    $ParsedId = [long]0
    $GameId = if ($RawId -cmatch '^[0-9]+$' -and [long]::TryParse($RawId, [ref]$ParsedId) -and $ParsedId -gt 0 -and $ParsedId -le 9007199254740991) { $ParsedId }
    $PackageName = ([string]$Game.packageName).Trim()
    [ordered]@{
      bindingCode = $GameCode
      gameId = $GameId
      appKey = $(if ($AppKey) { $AppKey } else { $null })
      cpId = $(if ($DeveloperId) { $DeveloperId } else { $null })
      gamePackageName = $(if ($PackageName) { $PackageName } else { $null })
    } | ConvertTo-Json -Compress
    return
  }
  [ordered]@{
    gameCode = $GameCode
    appKey = $(if ($AppKey) { $AppKey } else { $null })
    developerId = $(if ($DeveloperId) { $DeveloperId } else { $null })
  } | ConvertTo-Json -Compress
}

function Get-Token { (Get-Content $TokenPath -Raw).Trim() }

function Unwrap-ApiData {
  param([object]$Resp)
  if ($null -eq $Resp) { throw "empty API response" }
  if ($null -ne $Resp.data -and $Resp.data -isnot [string]) { return $Resp.data }
  return $Resp
}

function Get-OssUploadCredentials {
  param([Parameter(Mandatory = $true)][string]$Suffix)
  $Normalized = $Suffix.Trim().ToLowerInvariant()
  if (-not $Normalized.StartsWith('.')) { $Normalized = ".$Normalized" }
  if ($Normalized -eq '.') { throw "oss/getToken requires suffix" }
  Need-Token
  $Headers = @{ token = Get-Token }
  $Body = (@{ suffix = $Normalized } | ConvertTo-Json -Compress)
  try {
    $Resp = Invoke-JsonPost -Uri "$Base/developer/open/ai/oss/getToken" -Headers $Headers -Body $Body
  } catch {
    throw "getToken failed: $($_.Exception.Message)"
  }
  if ($null -eq $Resp.code -or [int]$Resp.code -ne 200) {
    $Message = if ($Resp.msg) { $Resp.msg } elseif ($Resp.message) { $Resp.message } else { "" }
    throw "getToken failed: code=$($Resp.code) $Message"
  }
  $Data = Unwrap-ApiData $Resp
  foreach ($Field in @("accessKeyId", "accessKeySecret", "securityToken", "bucket", "key")) {
    if ([string]::IsNullOrWhiteSpace([string]$Data.$Field)) {
      throw "getToken response missing required field: $Field"
    }
  }
  return $Data
}

function Get-OssUploadEndpoint {
  param([object]$Creds)
  $Endpoint = [string]$Creds.endPointDomain
  if ([string]::IsNullOrWhiteSpace($Endpoint)) { $Endpoint = [string]$Creds.endpointDomain }
  if ([string]::IsNullOrWhiteSpace($Endpoint)) { throw "getToken response missing endPointDomain" }
  return $Endpoint.Trim().TrimStart('/')
}

function Get-OssPutUrl {
  param([object]$Creds)
  $Bucket = [string]$Creds.bucket
  $Key = ([string]$Creds.key).TrimStart('/')
  $Endpoint = Get-OssUploadEndpoint $Creds
  return "https://${Bucket}.${Endpoint}/${Key}"
}

function New-OssV1Authorization {
  param(
    [string]$Method,
    [string]$ContentType,
    [string]$Date,
    [string]$SecurityToken,
    [string]$Bucket,
    [string]$Key,
    [string]$AccessKeyId,
    [string]$AccessKeySecret
  )
  $CanonicalOssHeaders = "x-oss-security-token:$SecurityToken`n"
  $CanonicalResource = "/$Bucket/$Key"
  $StringToSign = "$Method`n`n$contentType`n$date`n$CanonicalOssHeaders$CanonicalResource"
  $Hmac = New-Object System.Security.Cryptography.HMACSHA1
  $Hmac.Key = [Text.Encoding]::UTF8.GetBytes($AccessKeySecret)
  $Signature = [Convert]::ToBase64String($Hmac.ComputeHash([Text.Encoding]::UTF8.GetBytes($StringToSign)))
  return "OSS ${AccessKeyId}:$Signature"
}

function Assert-OssPutSize {
  param([long]$Bytes)
  if ($Bytes -gt 5000000000) { throw 'File exceeds the OSS single-upload limit (5 GB). Multipart upload is required.' }
}

function Invoke-OssPutWithSts {
  param([string]$File, [object]$Creds)
  $Bytes = (Get-Item -LiteralPath $File).Length
  Assert-OssPutSize $Bytes
  $CurlCommand = if ($env:OS -eq 'Windows_NT') { 'curl.exe' } else { 'curl' }
  if (!(Get-Command $CurlCommand -ErrorAction SilentlyContinue)) { throw "$CurlCommand is required for OSS upload." }
  $Bucket = [string]$Creds.bucket
  $Key = ([string]$Creds.key).TrimStart('/')
  $PutUrl = Get-OssPutUrl $Creds
  $Date = [DateTime]::UtcNow.ToString('r')
  $ContentType = switch ([IO.Path]::GetExtension($File).ToLowerInvariant()) { '.png' {'image/png'} '.jpg' { 'image/jpeg'} '.jpeg' { 'image/jpeg'} '.webp' { 'image/webp'} '.gif' { 'image/gif'} '.mp4' { 'video/mp4'} '.apk' { 'application/vnd.android.package-archive' } '.zip' { 'application/zip' } default { 'application/octet-stream'} }
  $Auth = New-OssV1Authorization -Method 'PUT' -ContentType $ContentType -Date $Date `
    -SecurityToken ([string]$Creds.securityToken) -Bucket $Bucket -Key $Key `
    -AccessKeyId ([string]$Creds.accessKeyId) -AccessKeySecret ([string]$Creds.accessKeySecret)
  Write-Host "oss-upload=bucket/$Bucket key=$Key"
  Write-Host "oss-put-url=$PutUrl"
  # Windows curl (Schannel) often fails OSS TLS with CERT_E_REVOCATION_FAILURE;
  # --ssl-no-revoke skips CRL/OCSP while still verifying the certificate chain.
  $CurlArgs = @('-f', '-X', 'PUT', '-T', $File)
  if ([IO.Path]::GetExtension($File) -ne '.apk') { $CurlArgs = @('-sS') + $CurlArgs }
  if ($env:OS -eq 'Windows_NT') { $CurlArgs = @('--ssl-no-revoke') + $CurlArgs }
  $CurlArgs += @(
    '-H', "Date: $Date"
    '-H', "Content-Type: $ContentType"
    '-H', "x-oss-security-token: $($Creds.securityToken)"
    '-H', "Authorization: $Auth"
    $PutUrl
  )
  $Timer = [Diagnostics.Stopwatch]::StartNew()
  & $CurlCommand @CurlArgs
  if ($LASTEXITCODE -ne 0) { throw "OSS upload failed (curl exit code $LASTEXITCODE)" }
  Write-Host "oss-upload=ok bytes=$Bytes elapsed-ms=$($Timer.ElapsedMilliseconds)"
}

function Write-SafeOssReceipt {
  param([object]$Creds, [string]$ZipPath)
  $Receipt = [ordered]@{
    bucket = [string]$Creds.bucket
    key = [string]$Creds.key
    url = [string]$Creds.url
    domain = [string]$Creds.domain
    endPointDomain = Get-OssUploadEndpoint $Creds
    expiration = $Creds.expiration
    validDuration = $Creds.validDuration
    zipBytes = if ($ZipPath -and (Test-Path $ZipPath)) { (Get-Item $ZipPath).Length } else { 0 }
    uploadedAt = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
  }
  $Receipt | ConvertTo-Json -Depth 4 | Set-Content -Encoding UTF8 (Join-Path $Root "last-build.json")
}

function Update-ManifestFromOssUpload {
  param([object]$Creds, [string]$ZipPath)
  if (!(Test-Path $Manifest)) { Write-DefaultManifest }
  $Data = Get-Content $Manifest -Raw | ConvertFrom-Json
  $BundleUrl = [string]$Creds.url
  if ([string]::IsNullOrWhiteSpace($BundleUrl)) {
    $Protocol = if ($Creds.protocol) { [string]$Creds.protocol } else { "https://" }
    $Domain = [string]$Creds.domain
    $Key = ([string]$Creds.key).TrimStart('/')
    if ($Domain -and $Key) { $BundleUrl = "$Protocol$Domain/$Key" }
  }
  if ([string]::IsNullOrWhiteSpace($BundleUrl)) { $BundleUrl = Get-OssPutUrl $Creds }
  $Data | Add-Member -NotePropertyName bundleUrl -NotePropertyValue $BundleUrl -Force
  $Data | Add-Member -NotePropertyName packageType -NotePropertyValue 1024 -Force
  $Data | Add-Member -NotePropertyName bundleEntry -NotePropertyValue "index.html" -Force
  $Data | Add-Member -NotePropertyName buildEntry -NotePropertyValue "index.html" -Force
  if ($ZipPath -and (Test-Path $ZipPath)) {
    $BundleSize = (Get-Item $ZipPath).Length
    $Data | Add-Member -NotePropertyName bundleSize -NotePropertyValue $BundleSize -Force
    $Data | Add-Member -NotePropertyName buildSize -NotePropertyValue $BundleSize -Force
    $Data | Add-Member -NotePropertyName bundleMd5 -NotePropertyValue ((Get-FileHash -Path $ZipPath -Algorithm MD5).Hash.ToLowerInvariant()) -Force
  }
  $Key = ([string]$Creds.key).TrimStart('/')
  if ($Key -match '/([^/]+)$') { $Data | Add-Member -NotePropertyName bundleVersion -NotePropertyValue $Matches[1] -Force }
  if ($Key -match '^(.*)/[^/]+$') { $Data | Add-Member -NotePropertyName buildPrefix -NotePropertyValue $Matches[1] -Force }
  $Data | ConvertTo-Json -Depth 8 | Set-Content -Encoding UTF8 $Manifest
  Write-Host "Updated $Manifest with OSS upload fields."
  Write-Host "bundleUrl=$BundleUrl"
}

function Invoke-UploadBuild {
  param([string]$Package, [string]$File = $Manifest, [int]$ApkBit = 0, [bool]$CompatibilityReviewed = $false)
  if (!$Package -or !(Test-Path -LiteralPath $Package -PathType Leaf)) { throw 'zip or apk file required' }
  $FullPath = (Resolve-Path -LiteralPath $Package).Path
  $Extension = [IO.Path]::GetExtension($FullPath).ToLowerInvariant()
  if ($Extension -eq '.zip') {
    Test-BundleZip $FullPath $false | Out-Null
    Assert-H5CompatibilityReview $CompatibilityReviewed
  } elseif ($Extension -ne '.apk') { throw 'build package must be .zip or .apk' }
  Assert-OssPutSize (Get-Item -LiteralPath $FullPath).Length
  if ($Extension -eq '.apk') {
    $Abis = Get-ApkAbis $FullPath
    $Bit = if ($ApkBit) { $ApkBit } else { if ($Abis.Has64) { 64 } elseif ($Abis.Has32) { 32 } else { 0 } }
    if ($Bit -notin @(32, 64)) { throw 'Unable to detect APK bitness; pass 32 or 64 after the APK path.' }
  }
  Need-Token
  $Creds = Get-OssUploadCredentials -Suffix $Extension
  Invoke-OssPutWithSts -File $FullPath -Creds $Creds
  Write-SafeOssReceipt -Creds $Creds -ZipPath $FullPath
  $OldManifest = $script:Manifest; $script:Manifest = $File
  try {
    if ($Extension -eq '.zip') { Update-ManifestFromOssUpload -Creds $Creds -ZipPath $FullPath }
    else {
      if (!(Test-Path $File)) { Write-DefaultManifest }
      $Data = Get-Content $File -Raw | ConvertFrom-Json
      $Url = [string]$Creds.url
      if ([string]::IsNullOrWhiteSpace($Url) -and $Creds.domain -and $Creds.key) { $Url = "$(if ($Creds.protocol) { $Creds.protocol } else { 'https://' })$($Creds.domain)/$(([string]$Creds.key).TrimStart('/'))" }
      $Resources = @($Data.apkInfo.apkResources | Where-Object { [int]$_.bit -ne $Bit })
      $Resources += [ordered]@{ apkUrl = $Url; bit = $Bit; name = [IO.Path]::GetFileName($FullPath); apkMd5 = (Get-FileHash -LiteralPath $FullPath -Algorithm MD5).Hash.ToLowerInvariant() }
      $ApkInfo = [ordered]@{ apkResources = $Resources; compatible = $(if ($Bit -eq 64 -and $Abis.Has32) { 1 } elseif ($null -ne $Data.apkInfo.compatible) { [int]$Data.apkInfo.compatible } else { 0 }); unityHighVersion = [bool]($Data.apkInfo.unityHighVersion -eq $true) }
      $Data | Add-Member -NotePropertyName packageType -NotePropertyValue 2 -Force
      $Data | Add-Member -NotePropertyName apkInfo -NotePropertyValue $ApkInfo -Force
      $Data | ConvertTo-Json -Depth 10 | Set-Content -Encoding UTF8 $File
      Write-Host "apkUrl=$Url"
      Write-Host "apk-bit=$Bit"
      Write-Host "apk-compatible=$($ApkInfo.compatible)"
    }
  } finally { $script:Manifest = $OldManifest }
  Write-Host "upload-build=ok"
}

function Format-SubmissionAsset {
  param([object]$Value)
  $Text = [string]$Value
  if ([string]::IsNullOrWhiteSpace($Text)) { return '(missing)' }
  if (Test-Path -LiteralPath $Text -PathType Leaf) {
    $Item = Get-Item -LiteralPath $Text
    return "local: $($Item.FullName) ($([Math]::Round($Item.Length / 1MB, 2)) MB)"
  }
  return "URL: $Text"
}

function Confirm-GameSubmission {
  param([object]$ManifestData, [ValidateSet('create', 'create-version', 'update', 'publish')][string]$Action, [string]$GameCode = '', [string]$BundlePath = '')
  if ($Action -ne 'publish' -and $script:SubmissionConfirmed) { return }
  Write-Host ''
  Write-Host '=== 233 submission preview ==='
  $ActionLabel = @{ create = '创建游戏'; 'create-version' = '创建游戏新版本'; update = '更新游戏'; publish = '发布游戏' }[$Action]; Write-Host "操作：$ActionLabel"
  if ($GameCode) { Write-Host "游戏编号：$GameCode" }
  Write-Host "游戏名称：$([string]$ManifestData.name)"
  Write-Host "游戏描述：$([string]$ManifestData.description)"
  Write-Host "本次更新说明：$([string]$ManifestData.updateDescription)"
  Write-Host "游戏一句话介绍：$([string]$ManifestData.brief)"
  $PreviewPackageType = if ($ManifestData.packageType) { [int64]$ManifestData.packageType } else { 1024 }
  Write-Host "游戏类型：$(if ($PreviewPackageType -eq 2) { 'APK' } else { 'H5' })"
  if ($PreviewPackageType -eq 2) {
    foreach ($Resource in @($ManifestData.apkInfo.apkResources)) { Write-Host "APK（$($Resource.bit) 位）：$(Format-SubmissionAsset $Resource.apkUrl)" }
  } else { Write-Host "游戏包地址：$([string]$ManifestData.bundleUrl)" }
  if ($BundlePath) { Write-Host "待上传游戏包：$(Format-SubmissionAsset $BundlePath)" }
  $Orientation = if ($ManifestData.isLandscape -eq $true) { '横屏' } elseif ($ManifestData.isLandscape -eq $false) { '竖屏' } else { '未设置' }; Write-Host "游戏方向：$Orientation"
  Write-Host "游戏图标：$(Format-SubmissionAsset $ManifestData.icon)"
  $Snapshots = @($ManifestData.snapshots)
  Write-Host "游戏截图（$($Snapshots.Count) 张）："
  for ($Index = 0; $Index -lt $Snapshots.Count; $Index++) { Write-Host "  [$($Index + 1)] $(Format-SubmissionAsset $Snapshots[$Index])" }
  Write-Host "首页宣传图（16:9）：$(Format-SubmissionAsset $ManifestData.cover2)"
  if ($ManifestData.ageAppropriateInfo) {
    Write-Host "适龄分级：$($ManifestData.ageAppropriateInfo.ageClass)"
    if (![string]::IsNullOrWhiteSpace([string]$ManifestData.ageAppropriateInfo.screenshot)) { Write-Host "适龄截图：$(Format-SubmissionAsset $ManifestData.ageAppropriateInfo.screenshot)" } else { Write-Host '适龄截图：未提供（可选，不上传）' }
  }
  if ($ManifestData.cover) { Write-Host "首页宣传图（16:13）：$(Format-SubmissionAsset $ManifestData.cover)" }
  if ($ManifestData.video -and $ManifestData.video.video) { Write-Host "游戏视频：$(Format-SubmissionAsset $ManifestData.video.video)" }
  Write-Host '已输出提交预览。'
  if ($Action -eq 'publish') { $script:SubmissionConfirmed = $true }
}


function Invoke-GameCreate {
  param([string]$File = $Manifest)
  $ManifestData = Get-ManifestObject $File
  Ensure-GameProperties $ManifestData $File
  Confirm-GameSubmission $ManifestData 'create'
  Need-Token
  $PackageType = if ($ManifestData.packageType) { [int64]$ManifestData.packageType } else { 1024 }
  $Request = Get-GameRequest $ManifestData -File $File -ResolvedPackageType $PackageType
  $Request.packageType = $PackageType
  if ($PackageType -eq 2) {
    $PrimaryApk = @($Request.apkInfo.apkResources | Where-Object { [int]$_.bit -eq 64 } | Select-Object -First 1)[0]
    Invoke-ApkDeveloperUpload ([string]$PrimaryApk.apkUrl)
    $Request.packageName = Get-ApkPackageName ([string]$PrimaryApk.apkUrl)
  }
  $Resp = Invoke-AiRequest "$Base/developer/open/ai/game/create" @{ token = Get-Token } ($Request | ConvertTo-Json -Depth 10 -Compress) 'Game create'
  $Data = Get-ApiData $Resp 'Game create'
  $Resp | ConvertTo-Json -Depth 8 | Set-Content -Encoding UTF8 (Join-Path $Root "last-game.json")
  if (!$Data.gameCode -or !$Data.upgradeVersion) { throw 'Game create response missing gameCode or upgradeVersion.' }
  if ($PackageType -eq 1024) { Move-SkillOfferToGame ([string]$Data.gameCode) }
  Write-ProjectGame ([string]$Data.gameCode) ([string]$ManifestData.name) ([string]$Data.upgradeVersion) $PackageType ([string]$ManifestData.updateDescription)
  Write-Host "game-create=ok gameCode=$($Data.gameCode) upgradeVersion=$($Data.upgradeVersion)"
  if ($PackageType -eq 1024) { Write-Host "Get SDK initialization parameters: 233 game/sdk-config (cpId = developerId)" }
  Show-ManualReviewNotice
  Open-WorksPage
  $Resp | ConvertTo-Json -Depth 8
}

function Test-GameUpdateRequiresNewVersion {
  param([object]$Response)
  return $null -ne $Response -and [string]$Response.code -eq '20011'
}

function Confirm-CreateGameVersion {
  param([string]$GameCode)
  Write-Host '当前游戏版本已审核通过，不能继续更新该版本。'
  Write-Host '创建新版本只会把游戏内容提交到开发者平台，不会自动提审。'
  $Choice = (Read-Host "是否为游戏 $GameCode 创建一个新版本并提交内容？[Y/n]").Trim()
  return [string]::IsNullOrWhiteSpace($Choice) -or $Choice -match '^(?i:y|yes)$'
}

function Invoke-GameCreateVersionRequest {
  param([object]$ManifestData, [string]$GameCode, [string]$File = $Manifest, [int64]$PackageType = 1024)
  $ManifestData = Sync-NewVersionMetadataFromPlatform $GameCode $PackageType $File
  $Binding = Get-ManifestObject $ProjectFile
  Assert-FreshUpdateDescription $ManifestData $Binding
  Confirm-GameSubmission $ManifestData 'create-version' $GameCode
  $Request = Get-GameRequest $ManifestData $GameCode -File $File -ResolvedPackageType $PackageType
  $Request.packageType = $PackageType
  $Resp = Invoke-AiRequest "$Base/developer/open/ai/game/create/version" @{ token = Get-Token } ($Request | ConvertTo-Json -Depth 10 -Compress) 'Game create version'
  $Data = Get-ApiData $Resp 'Game create version'
  $Resp | ConvertTo-Json -Depth 8 | Set-Content -Encoding UTF8 (Join-Path $Root 'last-game.json')
  if (!$Data.gameCode -or !$Data.upgradeVersion) { throw 'Game create version response missing gameCode or upgradeVersion.' }
  Write-ProjectGame ([string]$Data.gameCode) ([string]$ManifestData.name) ([string]$Data.upgradeVersion) $PackageType ([string]$ManifestData.updateDescription)
  Write-Host "game-create-version=ok gameCode=$($Data.gameCode) upgradeVersion=$($Data.upgradeVersion)"
  Show-ManualReviewNotice
  Open-WorksPage
  $Resp | ConvertTo-Json -Depth 8
}
function Invoke-GameCreateVersion {
  param([string]$File = $Manifest)
  $ManifestData = Get-ManifestObject $File
  Ensure-GameProperties $ManifestData $File
  $Binding = Get-ManifestObject $ProjectFile
  $GameCode = if ($Binding.gameCode) { [string]$Binding.gameCode } else { [string]$Binding.gameId }
  if (!$GameCode) { throw 'game.json missing gameCode; bind or create the game first.' }
  $PackageType = if ($Binding.packageType) { [int64]$Binding.packageType } elseif ([string]$Binding.provider -match 'apk') { 2 } elseif ($ManifestData.packageType) { [int64]$ManifestData.packageType } else { 1024 }
  Need-Token
  return Invoke-GameCreateVersionRequest $ManifestData $GameCode $File $PackageType
}
function Invoke-GameUpdate {
  param([string]$File = $Manifest)
  $ManifestData = Get-ManifestObject $File
  Ensure-GameProperties $ManifestData $File
  $Binding = Get-ManifestObject $ProjectFile
  $GameCode = if ($Binding.gameCode) { [string]$Binding.gameCode } else { [string]$Binding.gameId }
  if (!$GameCode -or !$Binding.upgradeVersion) { throw 'game.json missing gameCode or upgradeVersion; bind the game first.' }
  Need-Token
  $PackageType = if ($Binding.packageType) { [int64]$Binding.packageType } elseif ([string]$Binding.provider -match 'apk') { 2 } else { 1024 }
  $ManifestData = Sync-BoundGameMetadataFromPlatform $GameCode $PackageType $File
  Assert-FreshUpdateDescription $ManifestData $Binding
  Confirm-GameSubmission $ManifestData 'update' $GameCode
  $Request = Get-GameRequest $ManifestData $GameCode ([string]$Binding.upgradeVersion) $File $PackageType
  $Resp = Invoke-AiRequest "$Base/developer/open/ai/game/update" @{ token = Get-Token } ($Request | ConvertTo-Json -Depth 10 -Compress) 'Game update'
  if ($Resp.code -eq 1001) {
    Write-Host 'game-update=blocked reason=under-review code=1001'
    throw 'Game update blocked: code=1001. The current game is under review and cannot be updated. Please wait for the review result before submitting another update.'
  }
  if (Test-GameUpdateRequiresNewVersion $Resp) {
    Write-Host 'game-update=blocked reason=create-new-version-required code=20011'
    if (!(Confirm-CreateGameVersion $GameCode)) { throw 'Game update stopped: the current version is approved. Create a new version when you are ready.' }
    return Invoke-GameCreateVersionRequest $ManifestData $GameCode $File $PackageType
  }
  $Data = Get-ApiData $Resp 'Game update'
  $Resp | ConvertTo-Json -Depth 8 | Set-Content -Encoding UTF8 (Join-Path $Root "last-game.json")
  if ($Data.upgradeVersion) { Write-ProjectGame $GameCode ([string]$ManifestData.name) ([string]$Data.upgradeVersion) $PackageType ([string]$ManifestData.updateDescription) }
  Write-Host "game-update=ok gameCode=$GameCode"
  Show-ManualReviewNotice
  Open-WorksPage
  $Resp | ConvertTo-Json -Depth 8
}

function Invoke-GameSubmit {
  param([string]$File = $Manifest)
  if (!(Get-ProjectGameId)) {
    $null = Bind-ExistingGame
  }
  if (Get-ProjectGameId) { Invoke-GameUpdate $File } else { Invoke-GameCreate $File }
}

function Remove-LeftoverSkillMd {
  param([string]$Directory)
  if ([string]::IsNullOrWhiteSpace($Directory)) { return }
  $Leftover = Join-Path $Directory 'SKILL.md'
  if (Test-Path $Leftover) { Remove-Item -Force $Leftover }
}

function Get-InstalledToolVersion {
  param([string]$Directory)
  $VersionFile = Join-Path $Directory 'VERSION'
  if (!(Test-Path $VersionFile)) { return '' }
  return (Get-Content -Raw $VersionFile).Trim()
}

function Get-RemoteToolVersion {
  $Remote = Invoke-RestMethod -Method Get -Uri "$AgentBase/version" -ErrorAction Stop
  $RemoteVersion = [string]$Remote.version
  if ([string]::IsNullOrWhiteSpace($RemoteVersion)) { throw "Version endpoint returned no version: $AgentBase/version" }
  return $RemoteVersion.Trim()
}

function Update-ArkTool {
  param([Parameter(Mandatory = $true)][string]$NewVersion)
  $UserRoot = Join-Path $HOME '.233-agent'
  $BootstrapSkill = Join-Path (Join-Path (Join-Path (Join-Path $HOME '.agents') 'skills') '233-bootstrap') 'SKILL.md'
  $ProjectRoot = if (![string]::IsNullOrWhiteSpace((Get-GameProjectType))) { $Root } else { $null }
  $Stage = Join-Path ([System.IO.Path]::GetTempPath()) ("233-update-" + [guid]::NewGuid().ToString('N'))
  try {
    $Directories = @($Stage, $UserRoot, (Split-Path $BootstrapSkill))
    if ($ProjectRoot) { $Directories += $ProjectRoot }
    New-Item -ItemType Directory -Force -Path $Directories | Out-Null
    foreach ($Name in @('233.ps1', '233', '233-skill.md', '233-preview.html', '233-bootstrap-skill.md')) {
      Invoke-WebRequest -UseBasicParsing "$AgentBase/releases/$NewVersion/$Name" -OutFile (Join-Path $Stage $Name) -ErrorAction Stop
      if ((Get-Item (Join-Path $Stage $Name)).Length -eq 0) { throw "Downloaded update file is empty: $Name" }
    }
    Ensure-RuntimePs1 (Join-Path $Stage '233.ps1') "$AgentBase/releases/$NewVersion/233.ps1"

    # Update both independent layers from the same verified download.  Do not
    # touch project state, credentials, or publish.env.
    if ($ProjectRoot) {
      foreach ($Name in @('233.ps1', '233', '233-skill.md', '233-preview.html')) {
        Copy-Item -Force (Join-Path $Stage $Name) (Join-Path $ProjectRoot $Name)
      }
      Repair-Ps1Utf8Bom (Join-Path $ProjectRoot '233.ps1')
      Set-UnixExecutableIfNeeded (Join-Path $ProjectRoot '233')
      Remove-LeftoverSkillMd $ProjectRoot
      $NewVersion | Set-Content -Encoding ASCII (Join-Path $ProjectRoot 'VERSION')
    }

    foreach ($Name in @('233.ps1', '233', '233-skill.md', '233-preview.html', '233-bootstrap-skill.md')) {
      Copy-Item -Force (Join-Path $Stage $Name) (Join-Path $UserRoot $Name)
    }
    Repair-Ps1Utf8Bom (Join-Path $UserRoot '233.ps1')
    Set-UnixExecutableIfNeeded (Join-Path $UserRoot '233')
    Remove-LeftoverSkillMd $UserRoot
    $NewVersion | Set-Content -Encoding ASCII (Join-Path $UserRoot 'VERSION')
    Copy-Item -Force (Join-Path $Stage '233-bootstrap-skill.md') $BootstrapSkill
    $Layers = if ($ProjectRoot) { 'user,project' } else { 'user' }
    Write-Host "self-update=updated version=$NewVersion layers=$Layers"
  } catch {
    throw "233 update failed; keeping current files. Retry after resolving the network/release issue. Details: $($_.Exception.Message)"
  } finally {
    if (Test-Path $Stage) { Remove-Item -Recurse -Force $Stage -ErrorAction SilentlyContinue }
  }
}

function Check-SelfUpdate {
  Write-Host "233-version=$Version"
  try {
    $RemoteVersion = Get-RemoteToolVersion
    Write-Host "remote-version=$RemoteVersion"
    $UserRoot = Join-Path $HOME '.233-agent'
    $HasProjectContext = (Test-Path 'index.html') -or (Test-Path 'package.json')
    $ProjectVersion = if ($HasProjectContext) { Get-InstalledToolVersion $Root } else { $RemoteVersion }
    $UserVersion = Get-InstalledToolVersion $UserRoot
    $ProjectSkillMissing = $HasProjectContext -and !(Test-Path (Join-Path $Root '233-skill.md'))
    $ProjectPreviewMissing = $HasProjectContext -and !(Test-Path (Join-Path $Root '233-preview.html'))
    if ($RemoteVersion -ne $Version -or $ProjectVersion -ne $RemoteVersion -or $UserVersion -ne $RemoteVersion -or $ProjectSkillMissing -or $ProjectPreviewMissing -or !(Test-Path (Join-Path $UserRoot '233-skill.md')) -or !(Test-Path (Join-Path $UserRoot '233-preview.html'))) {
      Update-ArkTool -NewVersion $RemoteVersion
      return $true
    }
    if ($HasProjectContext) { Remove-LeftoverSkillMd $Root }
    Remove-LeftoverSkillMd $UserRoot
    Write-Host "self-update=current"
    return $false
  } catch {
    Write-Host "233 update check failed: $($_.Exception.Message)"
    Write-Host "233-update-warning=continuing with current version; please retry the update later"
    return $false
  }
}

function Maybe-SelfUpdate {
  param([string[]]$OriginalArgs)
  if ($env:ARK_DISABLE_AUTO_UPDATE -eq '1') { return }
  if (Check-SelfUpdate) {
    # Re-enter through the downloaded runtime.  Refresh registrations from the
    # new script too, so their instructions cannot retain the old version.
    if ((Test-Path 'index.html') -or (Test-Path 'package.json')) {
      $env:ARK_DISABLE_AUTO_UPDATE = '1'
      & (Join-Path $Root '233.ps1') sync-project
      $SyncSucceeded = $?
      $SyncExit = $LASTEXITCODE
      Remove-Item Env:ARK_DISABLE_AUTO_UPDATE -ErrorAction SilentlyContinue
      if (!$SyncSucceeded -or ($null -ne $SyncExit -and $SyncExit -ne 0)) {
        $ExitDescription = if ($null -eq $SyncExit) { 'unknown' } else { $SyncExit }
        throw "233 update succeeded but project registration refresh failed (exit code $ExitDescription)."
      }
    }
    & (Join-Path $Root '233.ps1') @OriginalArgs
    exit $LASTEXITCODE
  }
}

function Invoke-Uninstall {
  param([string[]]$Options)
  $Purge = ($Options -contains "--purge")
  Remove-IfExists ".cursor/rules/233.mdc"
  Remove-IfExists ".claude/skills/233"
  Remove-IfExists ".clinerules/233.md"
  Remove-IfExists ".roo/rules/233.md"
  Remove-IfExists ".windsurf/rules/233.md"
  Remove-AgentsMdBlock
  if ($Purge) {
    Remove-IfExists $TokenPath
    Remove-IfExists $RefreshPath
    Remove-IfExists $TokenMetaPath
    Remove-IfExists $Root
    Write-Host "uninstall=ok mode=purge"
    return
  }
  foreach ($Name in @("SKILL.md", "233-skill.md", "233-preview.html", "233", "233.ps1", "233.cmd", "VERSION", "AGENT_INSTALL.md", "publish.env", "skills")) {
    Remove-IfExists (Join-Path $Root $Name)
  }
  Write-Host "uninstall=ok mode=keep-project-data"
}

function Remove-IfExists {
  param([string]$Path)
  if (Test-Path $Path) {
    Remove-Item -Recurse -Force $Path
    Write-Host "removed=$Path"
  }
}

function Get-PreviewMime {
  param([string]$Name)
  switch ([System.IO.Path]::GetExtension($Name).ToLowerInvariant()) {
    '.html' { return 'text/html; charset=utf-8' }
    '.js' { return 'text/javascript; charset=utf-8' }
    '.mjs' { return 'text/javascript; charset=utf-8' }
    '.css' { return 'text/css; charset=utf-8' }
    '.json' { return 'application/json; charset=utf-8' }
    '.wasm' { return 'application/wasm' }
    '.svg' { return 'image/svg+xml' }
    '.png' { return 'image/png' }
    '.jpg' { return 'image/jpeg' }
    '.jpeg' { return 'image/jpeg' }
    '.webp' { return 'image/webp' }
    '.gif' { return 'image/gif' }
    '.ico' { return 'image/x-icon' }
    '.woff' { return 'font/woff' }
    '.woff2' { return 'font/woff2' }
    '.ttf' { return 'font/ttf' }
    '.otf' { return 'font/otf' }
    '.mp3' { return 'audio/mpeg' }
    '.ogg' { return 'audio/ogg' }
    '.wav' { return 'audio/wav' }
    '.mp4' { return 'video/mp4' }
    '.webm' { return 'video/webm' }
    default { return 'application/octet-stream' }
  }
}

function Invoke-H5Preview {
  param([string[]]$Options)
  if ($Options.Count -eq 1 -and $Options[0] -in @('-h', '--help')) {
    Write-Host 'Usage: 233 preview <build-directory|build.zip> [--orientation auto|portrait|landscape] [--port 18088] [--host local-ip]'
    return
  }
  if ((Get-GameProjectType) -ne 'h5') { throw 'Screen preview is only available for H5 projects.' }
  if ($Options.Count -lt 1 -or !(Test-Path -LiteralPath $Options[0])) { throw 'Preview requires an H5 build directory or ZIP.' }
  $Port = 18088
  $BindAddress = [System.Net.IPAddress]::Loopback
  $OrientationOption = 'auto'
  for ($I = 1; $I -lt $Options.Count; $I++) {
    switch ($Options[$I]) {
      '--port' {
        $I++
        if ($I -ge $Options.Count -or $Options[$I] -notmatch '^\d+$') { throw '--port must be 0-65535' }
        $Port = [int]$Options[$I]
        if ($Port -gt 65535) { throw '--port must be 0-65535' }
      }
      '--host' {
        $I++
        $ParsedAddress = $null
        if ($I -ge $Options.Count -or ![System.Net.IPAddress]::TryParse($Options[$I], [ref]$ParsedAddress) -or $ParsedAddress.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork) {
          throw '--host must be a local IPv4 address'
        }
        $BindAddress = $ParsedAddress
      }
      '--orientation' {
        $I++
        if ($I -ge $Options.Count -or $Options[$I] -cnotin @('auto', 'portrait', 'landscape')) { throw '--orientation must be auto, portrait, or landscape' }
        $OrientationOption = $Options[$I]
      }
      default { throw "Unknown preview option: $($Options[$I])" }
    }
  }

  $ShellFile = Join-Path $SelfDir '233-preview.html'
  if (!(Test-Path -LiteralPath $ShellFile -PathType Leaf)) { throw '233-preview.html is missing; update or reinstall the 233 CLI.' }
  $Source = (Resolve-Path -LiteralPath $Options[0]).ProviderPath
  $IsDirectory = (Get-Item -LiteralPath $Source).PSIsContainer
  $Archive = $null
  if ($IsDirectory) {
    $SourceRoot = [System.IO.Path]::GetFullPath($Source).TrimEnd([System.IO.Path]::DirectorySeparatorChar)
    if (!(Test-Path -LiteralPath (Join-Path $SourceRoot 'index.html') -PathType Leaf)) { throw 'Preview build directory must contain root index.html' }
  } else {
    if ([System.IO.Path]::GetExtension($Source).ToLowerInvariant() -ne '.zip') { throw 'Preview file must be a .zip H5 bundle' }
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $Archive = [System.IO.Compression.ZipFile]::OpenRead($Source)
    foreach ($Entry in $Archive.Entries) { Assert-SafeZipEntryName $Entry.FullName }
    if (!$Archive.GetEntry('index.html')) { $Archive.Dispose(); throw 'Preview ZIP must contain root index.html' }
  }

  $Orientation = 'portrait'
  $OrientationSource = 'default'
  if ($OrientationOption -ne 'auto') {
    $Orientation = $OrientationOption
    $OrientationSource = 'parameter'
  } elseif (Test-Path -LiteralPath $Manifest) {
    try {
      $Publish = Get-Content -LiteralPath $Manifest -Raw | ConvertFrom-Json
      $Landscape = if ($Publish.packageInfo -and $Publish.packageInfo.isLandscape -is [bool]) { $Publish.packageInfo.isLandscape } else { $Publish.isLandscape }
      if ($Landscape -is [bool]) {
        $Orientation = if ($Landscape) { 'landscape' } else { 'portrait' }
        $OrientationSource = $Manifest
      }
    } catch { }
  }
  $ShellBytes = [System.IO.File]::ReadAllBytes($ShellFile)
  $Listener = $null
  $Ports = if ($Port -eq 0) { @(0) } else { @($Port..([Math]::Min($Port + 20, 65535))) }
  foreach ($Candidate in $Ports) {
    try {
      $Listener = [System.Net.Sockets.TcpListener]::new($BindAddress, $Candidate)
      $Listener.Start()
      break
    } catch {
      if ($Listener) { $Listener.Stop() }
      $Listener = $null
    }
  }
  if (!$Listener) { if ($Archive) { $Archive.Dispose() }; throw "Could not bind preview port starting at $Port on $BindAddress" }
  $ActualPort = ([System.Net.IPEndPoint]$Listener.LocalEndpoint).Port
  $Query = "orientation=$Orientation"
  Write-Host 'preview=ok'
  $UrlHost = if ($BindAddress.ToString() -eq '0.0.0.0') { '127.0.0.1' } else { $BindAddress.ToString() }
  Write-Host "preview-url=http://${UrlHost}:$ActualPort/?$Query"
  Write-Host "preview-orientation=$Orientation"
  Write-Host "preview-orientation-source=$OrientationSource"
  Write-Host "game-url=http://${UrlHost}:$ActualPort/game/index.html"
  Write-Host "preview-source=$Source"
  Write-Host "preview-bind=$BindAddress"
  Write-Host "preview-mode=$(if ($BindAddress.ToString() -eq '127.0.0.1') { 'local-only' } else { 'lan' })"

  try {
    while ($true) {
      $Client = $Listener.AcceptTcpClient()
      $Payload = $null
      $PayloadLength = 0
      $Reader = $null
      try {
        $Client.ReceiveTimeout = 10000
        $Stream = $Client.GetStream()
        $Reader = [System.IO.StreamReader]::new($Stream, [System.Text.Encoding]::ASCII, $false, 1024, $true)
        $FirstLine = $Reader.ReadLine()
        if (!$FirstLine) { continue }
        while ($true) { $HeaderLine = $Reader.ReadLine(); if (!$HeaderLine) { break } }
        $Status = '200 OK'
        $Name = ''
        $Method = ''
        if ($FirstLine -notmatch '^(GET|HEAD) (\S+) HTTP/1\.[01]$') {
          $Status = '405 Method Not Allowed'
        } else {
          $Method = $Matches[1]
          $Pathname = ([uri]::new("http://localhost$($Matches[2])")).AbsolutePath
          if ($Pathname -eq '/' -or $Pathname -eq '/233-preview.html') {
            $Name = '233-preview.html'
            $Payload = [System.IO.MemoryStream]::new($ShellBytes, $false)
            $PayloadLength = $ShellBytes.Length
          } elseif ($Pathname.StartsWith('/game/')) {
            $Name = [uri]::UnescapeDataString($Pathname.Substring(6))
            Assert-SafeZipEntryName $Name
            if ($IsDirectory) {
              $Relative = $Name.Replace('/', [System.IO.Path]::DirectorySeparatorChar)
              $CandidatePath = [System.IO.Path]::GetFullPath((Join-Path $SourceRoot $Relative))
              if ($CandidatePath.StartsWith($SourceRoot + [System.IO.Path]::DirectorySeparatorChar, [System.StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $CandidatePath -PathType Leaf)) {
                $Cursor = $SourceRoot
                $HasLink = $false
                foreach ($Segment in $Name.Split('/')) {
                  $Cursor = Join-Path $Cursor $Segment
                  $Item = Get-Item -LiteralPath $Cursor
                  if (($Item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { $HasLink = $true; break }
                }
                if (!$HasLink) {
                  $Payload = [System.IO.File]::OpenRead($CandidatePath)
                  $PayloadLength = $Payload.Length
                }
              }
            } else {
              $Entry = $Archive.GetEntry($Name)
              if ($Entry -and !$Entry.FullName.EndsWith('/')) { $Payload = $Entry.Open(); $PayloadLength = $Entry.Length }
            }
          }
          if (!$Payload) { $Status = '404 Not Found' }
        }
        if (!$Payload) { $Payload = [System.IO.MemoryStream]::new([System.Text.Encoding]::UTF8.GetBytes($Status), $false); $PayloadLength = $Payload.Length }
        $Mime = if ($Status -eq '200 OK') { Get-PreviewMime $Name } else { 'text/plain; charset=utf-8' }
        $Response = "HTTP/1.1 $Status`r`nContent-Type: $Mime`r`nContent-Length: $PayloadLength`r`nCache-Control: no-store`r`nX-Content-Type-Options: nosniff`r`nConnection: close`r`n`r`n"
        $HeaderBytes = [System.Text.Encoding]::ASCII.GetBytes($Response)
        $Stream.Write($HeaderBytes, 0, $HeaderBytes.Length)
        if ($Method -ne 'HEAD') { $Payload.CopyTo($Stream) }
      } catch {
        Write-Host "preview-request-error=$($_.Exception.Message)"
      } finally {
        if ($Payload) { $Payload.Dispose() }
        if ($Reader) { $Reader.Dispose() }
        $Client.Dispose()
      }
    }
  } finally {
    $Listener.Stop()
    if ($Archive) { $Archive.Dispose() }
  }
}

if ($env:ARK_233_LIBRARY_MODE -eq '1') { return }

$Cmd = if ($args.Count -gt 0) { $args[0] } else { "" }
[string[]]$Rest = if ($args.Count -gt 1) { @($args[1..($args.Count - 1)]) } else { @() }
if ($Cmd -notin @("", "-h", "--help", "help", "version", "--version", "-v", "sync-project")) {
  Require-ProjectContext -OriginalArgs $args
}
Maybe-SelfUpdate -OriginalArgs $args

switch ($Cmd) {
  "auth" {
    if ($Rest -contains "--force") { Ensure-Authorization -Force } else { Ensure-Authorization }
  }
  "check" {
    Check-SelfUpdate
    Sync-ProjectRegistrations *> $null
    Write-Host "project-registrations=ensured"
    Write-Host "ARK_BASE=$Base"
    Write-Host "ARK_AGENT_BASE=$AgentBase"
    if (Test-Path $TokenPath) { Write-Host "grant=present" } else { Write-Host "grant=missing" }
    if (Test-Path $RefreshPath) { Write-Host "agent-authorization=present" } else { Write-Host "agent-authorization=missing" }
    $DetectedType = Get-GameProjectType
    if ($DetectedType) { Write-Host "project-type=$DetectedType" } else { Write-Host "project-type=invalid" }
    $GameId = Get-ProjectGameId
    if ($GameId) { Write-Host "project-game-id=$GameId" } else { Write-Host "project-game-id=missing" }
  }
  "update" {
    $null = Check-SelfUpdate
  }
  "sync-project" { Sync-ProjectRegistrations }
  "install-project" { Install-ProjectToolchain }
  "skill" { Invoke-OptionalSkillCommand $Rest }
  "new-manifest" { Write-DefaultManifest }
  "bundle-pack" {
    if ($Rest.Count -ne 2) { throw 'Usage: 233 bundle-pack [build-directory] [output.zip]' }
    New-BundleZip $Rest[0] $Rest[1]
  }
  "bundle-check" {
    if ($Rest.Count -lt 1) { throw "zip file required" }
    Test-BundleZip $Rest[0]
  }
  "preview" { Invoke-H5Preview $Rest }
  "upload-build" {
    $Reviewed = $Rest -contains '--compatibility-reviewed'
    $ArgsWithoutReview = @($Rest | Where-Object { $_ -ne '--compatibility-reviewed' })
    if ($ArgsWithoutReview.Count -lt 1) { throw "zip or apk file required" }
    $Bit = if ($ArgsWithoutReview.Count -gt 1 -and $ArgsWithoutReview[1] -in @('32', '64')) { [int]$ArgsWithoutReview[1] } else { 0 }
    $File = if ($ArgsWithoutReview.Count -gt 2) { $ArgsWithoutReview[2] } elseif ($ArgsWithoutReview.Count -gt 1 -and !$Bit) { $ArgsWithoutReview[1] } else { $Manifest }
    Invoke-UploadBuild $ArgsWithoutReview[0] $File $Bit $Reviewed
  }
  "game/create" { Invoke-GameCreate $(if ($Rest.Count -gt 0) { $Rest[0] } else { $Manifest }) }
  "game/create/version" { Invoke-GameCreateVersion $(if ($Rest.Count -gt 0) { $Rest[0] } else { $Manifest }) }
  "game/update" { Invoke-GameUpdate $(if ($Rest.Count -gt 0) { $Rest[0] } else { $Manifest }) }
  "game/submit" { Invoke-GameSubmit $(if ($Rest.Count -gt 0) { $Rest[0] } else { $Manifest }) }
  "game/iap-config" { Get-GameConfig }
  "game/sdk-config" { Get-GameConfig -Sdk }
  "game/list" { (Get-GameList) | ConvertTo-Json -Depth 10 }
  "game/bind" { if ($Rest.Count -lt 1) { throw 'Usage: 233 game/bind <gameCode>' }; Bind-ExistingGame '' $Rest[0] }
  "publish" {
    $Reviewed = $Rest -contains '--compatibility-reviewed'
    $ArgsWithoutReview = @($Rest | Where-Object { $_ -ne '--compatibility-reviewed' })
    $Zip = if ($ArgsWithoutReview.Count -gt 0) { $ArgsWithoutReview[0] } else { "" }
    $File = if ($ArgsWithoutReview.Count -gt 1) { $ArgsWithoutReview[1] } else { $Manifest }
    $IconArg = ($Rest | Where-Object { $_ -like '--icon=*' } | Select-Object -First 1)
    $ShotsArg = ($Rest | Where-Object { $_ -like '--snapshots=*' } | Select-Object -First 1)
    if ($IconArg -or $ShotsArg) {
      $M = Get-ManifestObject $File
      if ($IconArg) { $M.icon = $IconArg.Substring(7) }
      if ($ShotsArg) { $M.snapshots = @($ShotsArg.Substring(12) -split ',' | ForEach-Object { $_.Trim() }) }
      $M | ConvertTo-Json -Depth 10 | Set-Content -Encoding UTF8 $File
    }
    if ($Zip -eq "-h" -or $Zip -eq "--help") {
      Write-Host "Usage: 233 publish [build.zip] [manifest] [--compatibility-reviewed]"
      return
    }
    if (!(Test-Path $File)) { throw "manifest not found: $File" }
    if ($Zip) {
      if (!(Test-Path $Zip)) { throw "build package not found: $Zip" }
      if ([IO.Path]::GetExtension($Zip).ToLowerInvariant() -eq '.zip') { Assert-H5CompatibilityReview $Reviewed }
      $PublishManifest = Get-ManifestObject $File
      Ensure-GameProperties $PublishManifest $File
      Confirm-GameSubmission $PublishManifest 'publish' '' $Zip
      Invoke-UploadBuild $Zip $File 0 $Reviewed
    } else {
      $PublishData = Get-Content $File -Raw | ConvertFrom-Json
      if ([int64]$PublishData.packageType -eq 2) {
        if (@($PublishData.apkInfo.apkResources).Count -eq 0) { throw 'No APK provided and publish.json has no apkInfo.apkResources.' }
      } else {
        Assert-H5CompatibilityReview $Reviewed
        if (!$PublishData.bundleUrl -and !$PublishData.packageInfo.url) { throw 'No ZIP provided and publish.json has no H5 package URL.' }
      }
    }
    Invoke-GameSubmit $File
  }
  "status" {
    Write-Host "root=$Root"
    if (Test-Path $TokenPath) { Write-Host "grant=present" } else { Write-Host "grant=missing" }
    if (Test-Path $Manifest) { Write-Host "manifest=$Manifest" }
    $GameId = Get-ProjectGameId
    if ($GameId) { Write-Host "project-game-id=$GameId" }
    if (Test-Path (Join-Path $Root "last-build.json")) { Write-Host "last-build=present" }
    if (Test-Path (Join-Path $Root "last-game.json")) { Write-Host "last-game=present" }
  }
  "uninstall" { Invoke-Uninstall $Rest }
  "version" { Write-Host $Version }
  "--version" { Write-Host $Version }
  "-v" { Write-Host $Version }
  { $_ -in @("", "-h", "--help", "help") } { Show-Usage }
  default {
    Write-Error "Unknown command: $Cmd"
    Show-Usage
    exit 1
  }
}
