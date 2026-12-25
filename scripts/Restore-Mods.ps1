<#
.SYNOPSIS
列出或恢复已校验的私用 Mods 快照。仅恢复模组，永不覆盖游戏存档。
.PARAMETER BackupPath
指定含 installation.json 的备份目录。损坏或不匹配时停止。
.PARAMETER CleanPrevious
仅清理与指定备份完全相同的冗余旧目录，保留备份本身。
#>
[CmdletBinding(SupportsShouldProcess,DefaultParameterSetName='List')]
param(
    [Parameter(ParameterSetName='List')][switch]$List,
    [Parameter(Mandatory,ParameterSetName='Latest')][switch]$Latest,
    [Parameter(Mandatory,ParameterSetName='Path')][string]$BackupPath,
    [Parameter(ParameterSetName='Path')][switch]$CleanPrevious,
    [string]$GamePath,
    [string]$BackupRoot="$PSScriptRoot/../backups"
)
. "$PSScriptRoot/modules/Common.ps1"
. "$PSScriptRoot/modules/Backup.ps1"
if (!$BackupPath) {
    if (!(Test-Path -LiteralPath $BackupRoot) -and !$Latest) { Write-Host '尚无备份。'; return }
    $items = @(Get-ChildItem -LiteralPath $BackupRoot -Directory | Where-Object {
        Test-Path -LiteralPath "$($_.FullName)/installation.json"
    } | Sort-Object Name -Descending)
    if (!$Latest) { $items.FullName; return }
    if (!$items.Count) { throw '未找到可恢复的备份。' }
    $BackupPath=$items[0].FullName
}
$game = Resolve-Game $GamePath
$BackupPath=(Resolve-Path -LiteralPath $BackupPath).Path
if ($CleanPrevious) {
    Assert-GameStopped
    $previous=Get-VerifiedPrevious $game $BackupPath
    if ($PSCmdlet.ShouldProcess($previous,'移除重复旧目录，保留已验证备份') -and
        $PSCmdlet.ShouldContinue("确认清理 $previous 并保留 $BackupPath 吗？",'清理重复副本')) {
        $verified=Get-VerifiedPrevious $game $BackupPath
        Remove-Item -LiteralPath $verified -Recurse -Force
    }
    return
}
Assert-Backup $BackupPath
$metadata = Get-Content -LiteralPath "$BackupPath/installation.json" -Raw | ConvertFrom-Json
if ($metadata.game -ne $lock.gameVersion -or $metadata.smapi -ne $lock.smapiVersion) { throw '备份与当前游戏环境不匹配。' }
if ($PSCmdlet.ShouldProcess("$game/Mods","恢复 $BackupPath")) {
    $candidate = "$game/.restore-$([guid]::NewGuid())"
    $source = "$BackupPath/files/Mods"
    Assert-GameStopped
    Copy-Tree $source $candidate
    if (((Get-TreeIndex $candidate) -join "\n") -cne ((Get-TreeIndex $source) -join "\n")) { throw '恢复副本校验失败。' }
    Assert-Backup $BackupPath
    $before=$BackupPath
    if (Test-Path -LiteralPath "$game/Mods") { $before = New-PrivateBackup $game $BackupRoot -IncludeSaves }
    $savedState="$BackupPath/files/install-state.json"
    if (![IO.File]::Exists($savedState)) { $savedState=$null }
    Switch-Mods $game $candidate $before $savedState
}
