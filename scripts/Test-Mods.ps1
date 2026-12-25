param(
    [Parameter(Mandatory)][string]$ModsPath,
    [switch]$ApplyChinese
)

$ErrorActionPreference = 'Stop'
$repository = Split-Path $PSScriptRoot
$root = (Resolve-Path -LiteralPath $ModsPath).Path
$lock = Get-Content -LiteralPath "$repository/mods.lock.json" -Raw | ConvertFrom-Json -AsHashtable
if ($lock.schemaVersion -ne 1) { throw '不支持的清单格式。' }

$installed = @{}
foreach ($file in Get-ChildItem -LiteralPath $root -Filter manifest.json -Recurse -File) {
    $manifest = Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json -AsHashtable
    if (!$manifest.UniqueID) { continue }
    if ($installed.ContainsKey($manifest.UniqueID)) { throw "模组 ID 重复：$($manifest.UniqueID)" }
    $installed[$manifest.UniqueID] = @{ Version = $manifest.Version; Directory = $file.DirectoryName }
}

$issues = [System.Collections.Generic.List[string]]::new()
$copies = [System.Collections.Generic.List[object]]::new()
foreach ($mod in $lock.mods) {
    if (!$installed.ContainsKey($mod.id)) {
        $issues.Add("缺少 $($mod.id) $($mod.version)")
        continue
    }
    $record = $installed[$mod.id]
    if ($record.Version -ne $mod.version) {
        $issues.Add("$($mod.id) 版本为 $($record.Version)，应为 $($mod.version)")
    }
    foreach ($dependency in $mod.requires) {
        if (!$installed.ContainsKey($dependency)) { $issues.Add("$($mod.id) 缺少前置 $dependency") }
    }
    foreach ($name in $mod.chinese) {
        if ($name -notin 'zh.json', 'zh-CN.json' -or $mod.id -notmatch '^[\w.-]+$') {
            throw '清单包含不支持的语言文件路径。'
        }
        $source = Join-Path $repository "patches/i18n/$($mod.id)/$name"
        $destination = Join-Path $record.Directory "i18n/$name"
        if (!(Test-Path -LiteralPath $source -PathType Leaf)) {
            $issues.Add("仓库缺少 $($mod.id) 的 $name")
            continue
        }
        if ($ApplyChinese) { $copies.Add(@{ Source = $source; Destination = $destination }) }
        elseif (!(Test-Path -LiteralPath $destination -PathType Leaf)) { $issues.Add("本机缺少 $($mod.id) 的 $name") }
    }
}
foreach ($retired in $lock.retiredIds) {
    if ($installed.ContainsKey($retired)) { $issues.Add("仍启用了已替换的模组 $retired") }
}
if ($issues.Count) { throw ($issues -join [Environment]::NewLine) }

foreach ($copy in $copies) {
    [void][IO.Directory]::CreateDirectory((Split-Path $copy.Destination))
    Copy-Item -LiteralPath $copy.Source -Destination $copy.Destination -Force
    if ((Get-FileHash -LiteralPath $copy.Source).Hash -ne (Get-FileHash -LiteralPath $copy.Destination).Hash) {
        throw "语言文件校验失败：$($copy.Destination)"
    }
}
"已检查 $($lock.mods.Count) 个锁定组件。"
if ($ApplyChinese) { "已应用并校验 $($copies.Count) 份语言文件。" }
