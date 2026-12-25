#requires -Version 7.2
$ErrorActionPreference = 'Stop'
$repository = Split-Path (Split-Path $PSScriptRoot)
$lock = Get-Content -LiteralPath "$repository/mods.lock.json" -Raw | ConvertFrom-Json
if ($lock.schemaVersion -ne 3 -or !$lock.mods.Count) { throw '锁定清单格式错误。' }
$bundledIds = 'SMAPI.ConsoleCommands','SMAPI.SaveBackup'
$managedIds = @{}
foreach ($mod in $lock.mods) {
    if ($mod.id -notmatch '^[\w.-]+$' -or $managedIds.ContainsKey($mod.id) -or
        $mod.manifest -notmatch '^[^\\:]+/manifest\.json$' -or $mod.manifest -match '^/|(^|/)\.\.?/' -or
        $mod.sourceType -ne 'repository') { throw "清单定义无效 $($mod.id)" }
    $managedIds[$mod.id] = $mod
}

# 递归前拒绝目录联接，避免跨目录读写玩家数据。
function Get-RegularFiles([string]$Directory) {
    $folder = [IO.DirectoryInfo]::new($Directory)
    if (!$folder.Exists -or ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "目录不存在或为链接 $Directory" }
    foreach ($item in $folder.EnumerateFileSystemInfos()) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "不处理链接 $($item.FullName)" }
        if ($item -is [IO.DirectoryInfo]) { Get-RegularFiles $item.FullName }
        else { $item.FullName }
    }
}

function Get-RelativeName([string]$Root, [string]$File) {
    [IO.Path]::GetRelativePath($Root,$File).Replace('\','/')
}

function Copy-RegularFile([string]$File, [string]$Target) {
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Target))
    [IO.File]::Copy($File,$Target,$true)
}

function Get-Digest([string]$File) {
    $stream = [IO.File]::OpenRead($File)
    try { [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($stream)) }
    finally { $stream.Dispose() }
}

function Test-ExcludedFile([string]$Name) {
    $Name -match '(^|/)(desktop\.ini|\.sdv-settings\.json|[^/]+\.(pdb|log|tmp|bak))$'
}

function Test-MutableFile([string]$Name) {
    $Name -match '(^|/)config\.json$' -or (Test-PlayerFile $Name)
}

# 分享包和更新共用进度规则。玩家目录中即使有名为 config.json 的文件也不能随包分发。
function Test-PlayerFile([string]$Name) {
    $Name -match '(^|/)(config\.players/|Saves/|[^/]+\.save$)|(^|/)data/[^/]*\d{8,}[^/]*\.json$'
}

function Get-Settings([string]$File) {
    if (![IO.File]::Exists($File)) { return @{} }
    $settings = [IO.File]::ReadAllText($File) | ConvertFrom-Json -AsHashtable
    if ($settings -isnot [System.Collections.IDictionary]) { throw "应为 JSON 对象 $File" }
    $settings
}

function Get-ChineseSource($Mod,[string]$Name) {
    if ($Name -notin 'zh.json','zh-CN.json') { throw "语言文件名无效 $Name" }
    "$repository/Mods/$(Split-Path $Mod.manifest)/i18n/$Name"
}

function Get-InstalledMods([string]$Root,[System.Collections.IDictionary]$Previous=@{}) {
    $installed = @{}
    foreach ($file in [IO.Directory]::EnumerateFiles($Root,'manifest.json',[IO.SearchOption]::AllDirectories)) {
        $manifest = [IO.File]::ReadAllText($file) | ConvertFrom-Json
        $id = $manifest.UniqueID
        if (!$id -or !$manifest.Version) { throw "缺少组件标识或版本 $file" }
        if ($installed.ContainsKey($id)) { throw "重复组件 $id" }
        # 仅允许移出明确淘汰且上次确由本项目安装的原路径组件。
        $retired = $id -in $lock.retiredIds
        if ($retired -and $Previous[$id] -ne (Get-RelativeName $Root $file)) { throw "已淘汰组件 $id 缺少安装记录，请先检查" }
        if (!$retired -and !$managedIds.ContainsKey($id) -and $id -notin $bundledIds) { throw "未知组件 $id" }
        $installed[$id] = @{Manifest=$manifest; Directory=[IO.Path]::GetDirectoryName($file)}
    }
    $installed
}

function Assert-GameStopped {
    if (Get-Process -Name 'Stardew Valley','StardewModdingAPI' -ErrorAction SilentlyContinue) { throw '请先退出游戏和 SMAPI。' }
}

function Resolve-Game([string]$GamePath) {
    if (!$GamePath) {
        $found = @(Get-PSDrive -PSProvider FileSystem | ForEach-Object {
            foreach ($prefix in 'Steam','SteamLibrary','Program Files (x86)/Steam') {
                $candidate = Join-Path $_.Root "$prefix/steamapps/common/Stardew Valley"
                if ([IO.File]::Exists("$candidate/Stardew Valley.exe")) { [IO.Path]::GetFullPath($candidate) }
            }
        } | Sort-Object -Unique)
        if ($found.Count -ne 1) { throw '请使用 -GamePath 指定唯一游戏目录。' }
        $GamePath = $found[0]
    }
    $game = (Resolve-Path -LiteralPath $GamePath).Path
    foreach ($pair in @{'Stardew Valley.exe'=$lock.gameVersion; 'StardewModdingAPI.exe'=$lock.smapiVersion}.GetEnumerator()) {
        $version = (Get-Item -LiteralPath "$game/$($pair.Key)").VersionInfo.ProductVersion
        if ($version -notmatch ('^'+[regex]::Escape($pair.Value)+'(?:$|[+, ])')) { throw "$($pair.Key) 需要 $($pair.Value)，当前 $version" }
    }
    $game
}
