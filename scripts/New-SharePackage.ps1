#requires -Version 7.2
<#
.SYNOPSIS
校验当前快照并生成可离线转发的 ZIP。只打包安装所需文件，排除已识别的玩家进度。
.OUTPUTS
返回包路径、文件数及 SHA256。源校验失败或目标已存在时停止，不覆盖已有文件。
#>
. "$PSScriptRoot/modules/Common.ps1"
& "$PSScriptRoot/Test-Mods.ps1"
$outputRoot=Join-Path $repository 'downloads'
[void][IO.Directory]::CreateDirectory($outputRoot)
if ((Get-Item -LiteralPath $outputRoot).LinkType) { throw '输出目录不能是链接。' }
$target=Join-Path $outputRoot "SDV-ZH-$(Get-Date -Format 'yyyyMMdd-HHmmss-fff').zip"
$assets=@(
    'README.md','安装或更新.cmd','mods.lock.json','CHANGELOG.md','VALIDATION.md',
    'docs/模组清单.md','docs/汉化维护.md','docs/Pathoschild-LICENSE.txt','prompts/分享安装.md',
    'scripts/Install-Mods.ps1','scripts/Restore-Mods.ps1','scripts/Test-Mods.ps1',
    'scripts/modules/Common.ps1','scripts/modules/Settings.ps1',
    'scripts/modules/Backup.ps1','scripts/modules/Validation.ps1'
)
$index=[Collections.Generic.List[string]]::new()
$excluded=0
$stream=[IO.File]::Open($target,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write)
try {
    try {
        $zip=[IO.Compression.ZipArchive]::new($stream,[IO.Compression.ZipArchiveMode]::Create,$true,[Text.Encoding]::UTF8)
        try {
            foreach ($file in $assets) {
                [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,"$repository/$file","SDV-ZH/$file")
            }
            # 仅遍历已校验清单，避免新生成的备份或未登记文件进入分享包。
            foreach ($line in [IO.File]::ReadLines("$repository/SHA256SUMS")) {
                $file=$line.Substring(66)
                if (Test-PlayerFile $file) { $excluded++; continue }
                [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,"$repository/Mods/$file","SDV-ZH/Mods/$file",[IO.Compression.CompressionLevel]::Fastest)
                $index.Add($line)
            }
            $writer=[IO.StreamWriter]::new($zip.CreateEntry('SDV-ZH/SHA256SUMS').Open())
            try { foreach ($line in $index) { $writer.WriteLine($line) } }
            finally { $writer.Dispose() }
        } finally { if ($zip) { $zip.Dispose() } }
    } finally { $stream.Dispose() }
} catch {
    [IO.File]::Delete($target)
    throw
}
Write-Host "分享包已生成，排除 $excluded 个玩家文件。发送前请复核配置和资源。"
[pscustomobject]@{Path=$target;Files=$index.Count;SHA256=Get-Digest $target}
