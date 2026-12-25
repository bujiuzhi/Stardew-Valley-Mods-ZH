<#
.SYNOPSIS
默认按完整快照逐字节检查仓库。缺失文件、额外文件、版本或依赖异常时抛错。
.PARAMETER ModsPath
目标 Mods 目录，默认为仓库内的 Mods。
.PARAMETER Live
检查使用中的副本时允许配置与玩家数据变化。
.PARAMETER ApplyChinese
从仓库恢复目标副本的中文语言表，不能对仓库自身使用。
.PARAMETER ReportTranslations
返回每个语言包的缺词条和占位符差异统计，供人工复核。
#>
param([string]$ModsPath="$PSScriptRoot/../Mods",[switch]$Live,[switch]$ApplyChinese,[switch]$ReportTranslations)
. "$PSScriptRoot/modules/Common.ps1"
. "$PSScriptRoot/modules/Validation.ps1"
$root=(Resolve-Path -LiteralPath $ModsPath).Path
if ($ApplyChinese -and $root -eq (Resolve-Path "$repository/Mods").Path) { throw '不能用仓库副本覆盖自身。' }
$index=Get-StaticIndex $root -Live:$Live -SkipChinese:$ApplyChinese
$installed=Get-InstalledMods $root
Assert-Components $root $installed
Assert-StaticIndex $index -Live:$Live -SkipChinese:$ApplyChinese
if ($ApplyChinese) {
    Assert-StaticIndex (Get-StaticIndex "$repository/Mods")
    Test-Languages $installed -Apply
}
Test-Languages $installed -Report:$ReportTranslations
Write-Host "已验证 $($installed.Count) 个组件、$($index.Count) 个文件和 $(@($lock.mods | Where-Object chinese).Count) 份汉化。"
