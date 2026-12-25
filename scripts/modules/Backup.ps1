# 私用备份包括模组状态和个人配置，独立于仓库快照。
function Get-TreeIndex([string]$Root) {
    $lines = foreach ($file in Get-RegularFiles $Root) {
        "$(Get-Digest $file)  $(Get-RelativeName $Root $file)"
    }
    [string[]]$sorted = @($lines)
    [Array]::Sort($sorted,[StringComparer]::Ordinal)
    $sorted
}

function Copy-Tree([string]$Source,[string]$Target) {
    if ([IO.Path]::GetFullPath($Target).StartsWith([IO.Path]::GetFullPath($Source).TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)) {
        throw '目标目录不能位于源目录内部。'
    }
    [void][IO.Directory]::CreateDirectory($Target)
    foreach ($file in Get-RegularFiles $Source) {
        Copy-RegularFile $file (Join-Path $Target (Get-RelativeName $Source $file))
    }
}

function Assert-Backup([string]$Path) {
    if (![IO.Directory]::Exists("$Path/files/Mods")) { throw '备份中没有 Mods 目录。' }
    $record = Get-Content -LiteralPath "$Path/installation.json" -Raw | ConvertFrom-Json
    $expected = [IO.File]::ReadAllLines("$Path/SHA256SUMS")
    $actual = @(Get-TreeIndex "$Path/files")
    if ($expected.Count -ne $record.files -or ($actual -join "\n") -cne ($expected -join "\n")) { throw "备份校验失败 $Path" }
}

function New-PrivateBackup([string]$Game,[string]$Base,[switch]$IncludeSaves) {
    Assert-GameStopped
    $Base = [IO.Path]::GetFullPath($Base)
    $relative = Get-RelativeName $repository $Base
    if ($relative -notmatch '^(backups(/|$)|\.\./|[A-Za-z]:/|//)') { throw '仓库内的私用备份仅允许写入 backups。' }
    $destination = Join-Path $Base ((Get-Date -Format 'yyyyMMdd-HHmmss-fff')+'-'+[guid]::NewGuid().ToString('N').Substring(0,8))
    $sources = [ordered]@{Mods="$Game/Mods"}
    $saves = "$env:APPDATA/StardewValley/Saves"
    if ($IncludeSaves -and (Test-Path -LiteralPath $saves -ErrorAction Stop)) { $sources.Saves=$saves }
    foreach ($source in $sources.Values) {
        if ((Get-RelativeName $source $Base) -notmatch '^(\.\./|[A-Za-z]:/|//)') { throw '备份目录不能放在源目录中。' }
    }
    $index = [System.Collections.Generic.List[string]]::new()
    foreach ($key in $sources.Keys) {
        $source = $sources[$key]
        foreach ($line in Get-TreeIndex $source) { $index.Add($line.Insert(66,"$key/")) }
        Copy-Tree $source "$destination/files/$key"
    }
    $state="$Game/.sdv-install.json"
    if ([IO.File]::Exists($state)) {
        $index.Add("$(Get-Digest $state)  install-state.json")
        Copy-RegularFile $state "$destination/files/install-state.json"
    }
    $index.Sort([StringComparer]::Ordinal)
    [IO.File]::WriteAllLines("$destination/SHA256SUMS",$index)
    $actual = @(Get-TreeIndex "$destination/files")
    if (($actual -join "\n") -cne ($index -join "\n")) { throw '源目录和备份不一致，停止切换。' }
    [ordered]@{created=(Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); files=$index.Count; saves=$sources.Contains('Saves')
        game=$lock.gameVersion; smapi=$lock.smapiVersion; lockHash=(Get-Digest "$repository/mods.lock.json")} |
        ConvertTo-Json | Set-Content -LiteralPath "$destination/installation.json"
    Write-Host "已验证私用备份 $destination，共 $($index.Count) 个文件。"
    $destination
}

# 只在游戏目录内做同卷切换。失败时保留新旧目录以便诊断。
function Switch-Mods([string]$Game,[string]$Candidate,[string]$Backup,[string]$StateFile) {
    Assert-GameStopped
    $old = "$Game/.previous-$(Split-Path $Backup -Leaf)"
    $pending="$Game/.pending-$([guid]::NewGuid()).json"
    $state="$Game/.sdv-install.json"
    if ($StateFile) { Copy-RegularFile $StateFile $pending }
    else { [IO.File]::WriteAllText($pending,'{}') }
    $hadMods=[IO.Directory]::Exists("$Game/Mods")
    $movedOld=$false
    $switched=$false
    try {
        if ($hadMods) {
            [IO.Directory]::Move("$Game/Mods",$old)
            $movedOld=$true
        }
        [IO.Directory]::Move($Candidate,"$Game/Mods")
        $switched=$true
        [IO.File]::Move($pending,$state,$true)
    }
    catch {
        if ($switched) { [IO.Directory]::Move("$Game/Mods",$Candidate) }
        if ($movedOld) { [IO.Directory]::Move($old,"$Game/Mods") }
        throw
    }
    finally {
        if ([IO.File]::Exists($pending)) { [IO.File]::Delete($pending) }
    }
    if ($hadMods) { Write-Host "切换完成，原目录保留于 $old" }
}

# 只定位由本脚本命名、且逐文件匹配指定完整备份的冗余目录。
function Get-VerifiedPrevious([string]$Game,[string]$Backup) {
    $name=Split-Path $Backup -Leaf
    if ($name -notmatch '^\d{8}-\d{6}-\d{3}-[0-9a-f]{8}$') { throw '备份目录名无效。' }
    $previous=Join-Path $Game ".previous-$name"
    Assert-Backup $Backup
    $saved=Get-TreeIndex "$Backup/files/Mods"
    $old=Get-TreeIndex $previous
    if (($saved -join "\n") -cne ($old -join "\n")) { throw '旧目录与备份不一致，拒绝清理。' }
    $previous
}
