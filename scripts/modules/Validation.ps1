# 仓库与首次安装必须逐字节相同。仅在检查已经运行的游戏时豁免可变状态。
function Get-StaticIndex([string]$Root,[switch]$Live,[switch]$SkipChinese) {
    $index=@{}
    foreach ($file in Get-RegularFiles $Root) {
        $relative=Get-RelativeName $Root $file
        if ($Live -and ((Test-MutableFile $relative) -or (Test-ExcludedFile $relative))) { continue }
        if (!$Live -and (Test-PlayerFile $relative)) { throw '公开快照不能包含玩家数据。' }
        if ($SkipChinese -and $relative -match '/i18n/zh(-CN)?\.json$') { continue }
        $index[$relative]=Get-Digest $file
    }
    $index
}

function Assert-StaticIndex([hashtable]$Index,[switch]$Live,[switch]$SkipChinese) {
    $expected=@{}
    foreach ($line in [IO.File]::ReadLines("$repository/SHA256SUMS")) {
        if ($line -notmatch '^([0-9A-F]{64})  (.+)$') { throw '文件校验清单格式错误。' }
        $path=$Matches[2]
        $digest=$Matches[1]
        if ($Live -and (Test-MutableFile $path)) { continue }
        if ($SkipChinese -and $path -match '/i18n/zh(-CN)?\.json$') { continue }
        if ($expected.ContainsKey($path)) { throw "文件索引存在重复项 $path" }
        $expected[$path]=$digest
    }
    if (!$expected.Count) { throw '校验清单为空。' }
    $bad = @($expected.Keys | Where-Object { $Index[$_] -ne $expected[$_] })
    $extra = @($Index.Keys | Where-Object { !$expected.ContainsKey($_) })
    if ($bad.Count -or $extra.Count) {
        throw "缺失或变更 $($bad.Count) 个文件，额外 $($extra.Count) 个。前十项：$(($bad+$extra | Select-Object -First 10) -join '、')"
    }
}

function Assert-MinimumVersion([string]$Actual,[string]$Minimum,[string]$Description) {
    if (!$Minimum) { return }
    $parts = $Actual.Split('-')[0].Split('.')
    $required = $Minimum.Split('-')[0].Split('.')
    $left = [version]((@($parts)+@('0','0','0') | Select-Object -First 4) -join '.')
    $right = [version]((@($required)+@('0','0','0') | Select-Object -First 4) -join '.')
    if ($left -lt $right -or ($left -eq $right -and $Actual.Contains('-') -and $Actual -ne $Minimum)) {
        throw "$Description 至少需要 $Minimum，实际 $Actual"
    }
}

function Assert-Components([string]$Root,[hashtable]$Installed) {
    foreach ($id in $Installed.Keys) {
        $item=$Installed[$id]
        $manifest=$item.Manifest
        if ($manifest.EntryDll) {
            if ($manifest.EntryDll -match '[/\\:]' -or ![IO.File]::Exists("$($item.Directory)/$($manifest.EntryDll)")) { throw "$id 缺少有效入口 DLL" }
        } elseif (!$manifest.ContentPackFor) { throw "$id 无入口或内容包声明" }
        if ($id -in $bundledIds) {
            if ($manifest.Version -ne $lock.smapiVersion) { throw "SMAPI 自带组件版本错误 $id" }
            continue
        }
        $mod = $managedIds[$id]
        if ($manifest.Version -ne $mod.version) { throw "$id 版本应为 $($mod.version)，当前 $($manifest.Version)" }
        if ((Get-RelativeName $Root "$($item.Directory)/manifest.json") -ne $mod.manifest) { throw "$id 目录与清单不匹配" }
        Assert-MinimumVersion $lock.smapiVersion $manifest.MinimumApiVersion "$id 的 SMAPI"
        if ($manifest.ContentPackFor.UniqueID -eq 'Pathoschild.ContentPatcher') {
            if (![IO.File]::Exists("$($item.Directory)/content.json")) { throw "$id 缺少 content.json" }
        }
        foreach ($dep in $mod.requires) { if (!$Installed.ContainsKey($dep)) { throw "$id 缺少前置 $dep" } }
        foreach ($dep in @($manifest.Dependencies)+@($manifest.ContentPackFor)) {
            if (!$dep) { continue }
            if (!$Installed.ContainsKey($dep.UniqueID)) {
                if ($dep.IsRequired -eq $false) { continue }
                throw "$id 缺少实际前置 $($dep.UniqueID)"
            }
            Assert-MinimumVersion $Installed[$dep.UniqueID].Manifest.Version $dep.MinimumVersion "$id 的前置 $($dep.UniqueID)"
        }
    }
    $missing = @((@($managedIds.Keys) + $bundledIds) | Where-Object { !$Installed.ContainsKey($_) })
    if ($missing.Count) { throw "缺少组件 $($missing -join '、')" }
}

function Test-Languages([hashtable]$Installed,[switch]$Apply,[switch]$Report) {
    $copies=@{}
    foreach ($mod in $lock.mods) {
        foreach ($name in $mod.chinese) {
            $source=Get-ChineseSource $mod $name
            $dir=$Installed[$mod.id].Directory
            $target="$dir/i18n/$name"
            $translation=Get-Settings $source
            if (!$translation.Count) { throw "汉化缺失或为空 $source" }
            if ($Report) {
                $original=Get-Settings "$dir/i18n/default.json"
                $missing=0
                $different=0
                foreach ($key in $original.Keys) {
                    if (!"$($original[$key])".Trim()) { continue }
                    if (!$translation.Contains($key) -or !"$($translation[$key])".Trim()) { $missing++; continue }
                    $pattern='\{\{[^{}]+\}\}|\{\d+\}'
                    $before=[regex]::Matches($original[$key],$pattern).Value | Sort-Object
                    $after=[regex]::Matches($translation[$key],$pattern).Value | Sort-Object
                    if (($before -join '|') -cne ($after -join '|')) { $different++ }
                }
                [pscustomobject]@{Id=$mod.id;Original=$original.Count;Chinese=$translation.Count;Missing=$missing;Tokens=$different}
            }
            if ($Apply) { $copies[$target]=$source }
            else {
                $actual=Get-Settings $target
                if ((ConvertTo-Json $actual -Depth 100 -Compress) -cne (ConvertTo-Json $translation -Depth 100 -Compress)) { throw "汉化不一致 $($mod.id)" }
            }
        }
    }
    foreach ($target in $copies.Keys) {
        Copy-RegularFile $copies[$target] $target
        if ((Get-Digest $target) -ne (Get-Digest $copies[$target])) { throw "复制失败 $target" }
    }
}
