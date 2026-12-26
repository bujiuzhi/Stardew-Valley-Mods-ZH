<#
.SYNOPSIS
默认比较实装与仓库；可另选完整备份、同步已登记组件或刷新索引。不会执行 Git 操作。
.PARAMETER Sync
从游戏生成候选快照。用 -WhatIf 预览，组件及版本需先在 mods.lock.json 中登记。
.PARAMETER PrivateBackup
按原始字节保存私用备份，包括被仓库忽略的运行数据。
.PARAMETER IncludeSaves
同时备份游戏主存档，恢复脚本不覆盖主存档。
.PARAMETER RefreshIndex
直接根据仓库 Mods 重建文件校验表和中文清单。
#>
[CmdletBinding(SupportsShouldProcess,DefaultParameterSetName='Preview')]
param(
    [string]$GamePath,
    [Parameter(Mandatory,ParameterSetName='Backup')][switch]$PrivateBackup,
    [Parameter(ParameterSetName='Backup')][switch]$IncludeSaves,
    [Parameter(ParameterSetName='Backup')][string]$BackupRoot="$PSScriptRoot/../backups",
    [Parameter(Mandatory,ParameterSetName='Sync')][switch]$Sync,
    [Parameter(Mandatory,ParameterSetName='Index')][switch]$RefreshIndex
)
. "$PSScriptRoot/modules/Common.ps1"
. "$PSScriptRoot/modules/Backup.ps1"
. "$PSScriptRoot/modules/Validation.ps1"
. "$PSScriptRoot/modules/Settings.ps1"

function Assert-PortableFile([string]$File,[string]$Name) {
    if ($Name -match '(^|/)(\.git|\.env(\..*)?|id_rsa|id_ed25519)(/|$)|\.(pem|key|pfx|p12|zip|7z)$') {
        throw "禁止同步敏感或非快照文件 $Name"
    }
    if ($Name -match '\.(json|txt|ini|xml|yaml|yml|toml|config)$') {
        $content=[IO.File]::ReadAllText($File)
        if ($content -match 'BEGIN [A-Z ]*PRIVATE KEY|gh[pousr]_[a-z0-9]{25,}|github_pat_[a-z0-9_]{30,}|"(api[_-]?key|access[_-]?token|password|client[_-]?secret|authorization|connectionstring)"\s*:\s*"[^"]+"') {
            throw "发现疑似凭据，请在本机检查 $Name"
        }
    }
}

if (!$RefreshIndex) { $game=Resolve-Game $GamePath }
if ($PrivateBackup) {
    if ($PSCmdlet.ShouldProcess($BackupRoot,'创建并验证私用备份')) {
        New-PrivateBackup $game $BackupRoot -IncludeSaves:$IncludeSaves
    }
    return
}
$root=Join-Path $repository 'Mods'
if (!$RefreshIndex -and !$Sync) {
    & "$PSScriptRoot/Test-Mods.ps1" -ModsPath "$game/Mods" -Live
    return
}
$source=if ($Sync) { Join-Path $game 'Mods' } else { $root }
if ($Sync) {
    Assert-GameStopped
    if ($source -eq $root) { throw '不能将仓库当作游戏目录。' }
    $old=Get-StaticIndex $root
    # 有尚未审核的仓库改动时不允许从游戏覆盖。
    Assert-StaticIndex $old
}
$files=@{}
foreach ($file in Get-RegularFiles $source) {
    $relative=Get-RelativeName $source $file
    if ((Test-ExcludedFile $relative) -or (Test-PlayerFile $relative)) {
        if ($Sync) { continue }
        throw '仓库 Mods 含运行杂项或玩家数据，请移到本机备份后重试。'
    }
    Assert-PortableFile $file $relative
    $files[$relative]=Get-Digest $file
}
$installed=Get-InstalledMods $source
Assert-Components $source $installed
if ($Sync) {
    $changes=@($files.Keys | Where-Object { $old[$_] -ne $files[$_] })
    $removed=@($old.Keys | Where-Object { !$files.ContainsKey($_) })
    Write-Host "新增或修改 $($changes.Count)，移出 $($removed.Count)。"
    foreach ($name in ($changes | Sort-Object)) { Write-Host "写入 $name" }
    foreach ($name in ($removed | Sort-Object)) { Write-Host "移出 $name" }
    if (!$changes.Count -and !$removed.Count) { Write-Host '快照已一致。'; return }
}
if (!$PSCmdlet.ShouldProcess($repository,'更新已审核快照、文件索引和模组清单')) { return }
$work=Join-Path $repository "staging/export-$([guid]::NewGuid())"
[void][IO.Directory]::CreateDirectory($work)
if ($Sync) {
    foreach ($name in $files.Keys) {
        Copy-RegularFile (Join-Path $source $name) (Join-Path "$work/Mods" $name)
    }
    $candidate=Get-StaticIndex "$work/Mods"
    if ($candidate.Count -ne $files.Count) { throw '同步副本文件数不一致。' }
    foreach ($name in $files.Keys) {
        if ($candidate[$name] -ne $files[$name]) { throw "同步期间文件发生变化 $name" }
    }
}
$lines=[string[]]@($files.Keys | ForEach-Object { "$($files[$_])  $_" })
[Array]::Sort($lines,[StringComparer]::Ordinal)
[IO.File]::WriteAllLines("$work/SHA256SUMS",$lines)
$table=foreach ($item in $lock.mods) {
    $links=@($item.sources | ForEach-Object { "[$(([uri]$_).Host)]($_)" }) -join ' '
    "| $($item.name.Replace('|','\|')) | $($item.version) | $links |"
}
@('# 模组清单','','由 mods.lock.json 生成。所有组件均随 Mods 提供，另含 SMAPI 的 Console Commands 与 Save Backup。','','| 组件 | 版本 | 作者页面 |','|---|---|---|') + $table |
    Set-Content -LiteralPath "$work/模组清单.md"

# 保留原文件直到整组切换和校验成功，异常时按相反顺序撤销。
$archive=Join-Path $repository "backups/export-$([guid]::NewGuid())"
[void][IO.Directory]::CreateDirectory($archive)
$targets=[ordered]@{'SHA256SUMS'="$repository/SHA256SUMS";'模组清单.md'="$repository/docs/模组清单.md"}
$replaced=[System.Collections.Generic.Stack[string]]::new()
$swapped=$false
try {
    if ($Sync) {
        [IO.Directory]::Move($root,"$archive/Mods")
        $swapped=$true
        [IO.Directory]::Move("$work/Mods",$root)
    }
    $null=New-InstallState
    Test-Languages (Get-InstalledMods $root)
    foreach ($name in $targets.Keys) {
        [IO.File]::Replace("$work/$name",$targets[$name],"$archive/$name")
        $replaced.Push($name)
    }
    [IO.Directory]::Delete($work,$false)
    Write-Host "已更新 $($files.Count) 个文件的索引。旧版本保留在 $archive"
} catch {
    while ($replaced.Count) {
        $name=$replaced.Pop()
        [IO.File]::Move("$archive/$name",$targets[$name],$true)
    }
    if ($swapped) {
        if ([IO.Directory]::Exists($root)) { [IO.Directory]::Move($root,"$work/Mods") }
        [IO.Directory]::Move("$archive/Mods",$root)
    }
    throw
}
