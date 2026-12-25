<#
.SYNOPSIS
从仓库校验并安装模组，备份或切换失败时保留原环境。
.PARAMETER Mode
Install 完整复制当前包。Update 适用于朋友首次安装和后续更新，仅使用本机玩家数据并合并配置。
.PARAMETER GamePath
实际安装时校验游戏及 SMAPI，多个游戏安装时须指定目录。
.PARAMETER StageOnly
只准备隔离副本。首次安装演练不读取游戏目录。
.PARAMETER ResetConfigFor
更新时明确同意使用仓库配置的组件 ID。原配置保存在更新前的备份中。
.PARAMETER BackupRoot
本机备份根目录，默认使用仓库中被 Git 忽略的 backups。
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateSet('Install','Update')][string]$Mode='Install',
    [string]$GamePath,
    [switch]$StageOnly,
    [string[]]$ResetConfigFor,
    [string]$BackupRoot="$PSScriptRoot/../backups"
)
. "$PSScriptRoot/modules/Common.ps1"
. "$PSScriptRoot/modules/Backup.ps1"
. "$PSScriptRoot/modules/Validation.ps1"
. "$PSScriptRoot/modules/Settings.ps1"
$source="$repository/Mods"
$update=$Mode -eq 'Update'
if (!$update -and $ResetConfigFor) { throw '仅 Update 支持 -ResetConfigFor。' }
$removed=@()
if (!$StageOnly -or $update) {
    $game=Resolve-Game $GamePath
    $current=Join-Path $game 'Mods'
    if ($game -eq $repository) { throw '游戏和仓库不能共用目录。' }
    if (![IO.Directory]::Exists($current)) { throw '请先安装 SMAPI 并确认游戏的 Mods 目录。' }
    Assert-GameStopped
    $previousFiles=@(Get-RegularFiles $current)
    $history=Get-Settings "$game/.sdv-install.json"
    $known=@{}
    if ($update -and $history.components) { $known=$history.components }
    $existing=Get-InstalledMods $current $known
    foreach ($id in $existing.Keys) {
        if ($id -in $lock.retiredIds) {
            $removed+=$existing[$id].Directory
            Write-Host "移出已登记的旧组件 $id，原文件保留在备份中。"
        } elseif ($managedIds[$id] -and $existing[$id].Manifest.Version -ne $managedIds[$id].version) {
            Write-Host "$id 版本 $($existing[$id].Manifest.Version) → $($managedIds[$id].version)"
        }
    }
    $oldFolders=@($removed | ForEach-Object { (Get-RelativeName $current $_).Split('/')[0] })
    foreach ($file in $previousFiles) {
        $relative=Get-RelativeName $current $file
        $folder=$relative.Split('/')[0]
        if (!(Test-ExcludedFile $relative) -and $folder -notin $oldFolders -and ![IO.Directory]::Exists("$source/$folder")) {
            throw "未管理文件，保留现状 $relative"
        }
    }
}
$stage=if ($StageOnly) { "$repository/staging/$([guid]::NewGuid())" } else { "$game/.install-$([guid]::NewGuid())" }
$destination=if ($StageOnly) { $stage } else { $current }
if (!$PSCmdlet.ShouldProcess($destination,"$Mode 从仓库准备完整快照")) { return }
Write-Host "临时目录 $stage"
$state=New-InstallState
Copy-Tree $source $stage
& "$PSScriptRoot/Test-Mods.ps1" -ModsPath $stage
if ($update) {
    # 运行进度只从本机迁移。只修改新建的隔离副本。
    foreach ($file in Get-RegularFiles $stage) {
        $relative=Get-RelativeName $stage $file
        if (Test-PlayerFile $relative) {
            [IO.File]::Delete($file)
        }
    }
    foreach ($file in $previousFiles) {
        $relative=Get-RelativeName $current $file
        if (!(Test-PlayerFile $relative)) { continue }
        if ($removed | Where-Object { $file.StartsWith("$_\",[StringComparison]::OrdinalIgnoreCase) }) { continue }
        Copy-RegularFile $file "$stage/$relative"
    }
    $previous=$history.defaults
    if (!$previous) { $previous=Get-Settings "$current/.sdv-settings.json" }
    Merge-Settings $existing (Get-InstalledMods $stage) $previous $state $ResetConfigFor
    & "$PSScriptRoot/Test-Mods.ps1" -ModsPath $stage -Live
}
if ($StageOnly) { Write-Host '演练完成，未切换游戏目录。'; return }
$backup=New-PrivateBackup $game $BackupRoot -IncludeSaves
$statePath="$stage.json"
$state | ConvertTo-Json -Depth 100 -WarningAction Stop | Set-Content -LiteralPath $statePath
try { Switch-Mods $game $stage $backup $statePath }
finally { [IO.File]::Delete($statePath) }
# 回滚前的二次备份也放在原备份根目录，避免清理解压目录时丢失。
$restorePaths = @($game, $backup, [IO.Path]::GetDirectoryName($backup)) | ForEach-Object { $_.Replace("'", "''") }
Write-Host ("请用 SMAPI 启动验证。回滚预览命令：./scripts/Restore-Mods.ps1 -GamePath '{0}' -BackupPath '{1}' -BackupRoot '{2}' -WhatIf" -f $restorePaths)
