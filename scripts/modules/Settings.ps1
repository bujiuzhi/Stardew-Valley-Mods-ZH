# 配置基准单独保存在游戏根目录，保证首次安装的 Mods 与仓库逐字节一致。
function New-InstallState {
    $defaults=[ordered]@{}
    $paths=[ordered]@{}
    foreach ($mod in $lock.mods) {
        $paths[$mod.id]=$mod.manifest
        if ($mod.configPolicy -ne 'merge') { continue }
        $snapshot=Get-Settings "$repository/Mods/$(Split-Path $mod.manifest)/config.json"
        $fields=[ordered]@{}
        foreach ($key in $mod.mergeKeys) {
            if (!$snapshot.Contains($key)) { throw "$($mod.id) 缺少配置项 $key" }
            $fields[$key]=$snapshot[$key]
        }
        if (!$fields.Count) { throw "没有可合并的配置 $($mod.id)" }
        $defaults[$mod.id]=$fields
    }
    [ordered]@{
        snapshot=Get-Digest "$repository/SHA256SUMS"
        components=$paths
        defaults=$defaults
    }
}

function Get-SettingKind($Value) {
    if ($null -eq $Value) { return 'null' }
    if ($Value -is [System.Collections.IDictionary]) { return 'object' }
    if ($Value -is [array]) { return 'array' }
    if ($Value -is [bool]) { return 'bool' }
    if ($Value -is [string]) { return 'string' }
    'number'
}

# 跨版本仅自动合并结构兼容的顶层字段。未知的删除、嵌套结构变化交由用户决定。
function Merge-Settings([hashtable]$Existing,[hashtable]$Installed,$Previous,$State,[string[]]$ResetConfigFor) {
    foreach ($id in $ResetConfigFor) {
        if (!$managedIds.ContainsKey($id)) { throw "无法重置未知组件 $id" }
    }
    foreach ($mod in $lock.mods) {
        $id=$mod.id
        if (!$Existing[$id] -or $id -in $ResetConfigFor) { continue }
        $oldFile="$($Existing[$id].Directory)/config.json"
        if (![IO.File]::Exists($oldFile)) { continue }
        $newFile="$($Installed[$id].Directory)/config.json"
        $upgrade=$Existing[$id].Manifest.Version -ne $mod.version
        $values=Get-Settings $oldFile
        $next=Get-Settings $newFile
        if ($upgrade) {
            $incompatible=foreach ($key in $values.Keys) {
                $kind=Get-SettingKind $values[$key]
                if (!$next.Contains($key) -or $kind -ne (Get-SettingKind $next[$key]) -or
                    ($kind -in 'array','object' -and (ConvertTo-Json $values[$key] -Depth 100 -Compress) -cne (ConvertTo-Json $next[$key] -Depth 100 -Compress))) {
                    $key
                }
            }
            if ($incompatible -or ![IO.File]::Exists($newFile)) {
                throw "$id 配置无法安全迁移。请核对字段 $($incompatible -join '、')，如接受仓库配置则加 -ResetConfigFor $id。"
            }
            foreach ($key in $next.Keys) {
                if (!$values.Contains($key)) { $values[$key]=$next[$key] }
            }
        }
        if ($State.defaults[$id]) {
            foreach ($key in $State.defaults[$id].Keys) {
                if (!$values.Contains($key) -or ($Previous[$id] -and $Previous[$id].Contains($key) -and
                    (ConvertTo-Json $values[$key] -Compress) -ceq (ConvertTo-Json $Previous[$id][$key] -Compress))) {
                    $values[$key]=$State.defaults[$id][$key]
                }
            }
        }
        if (!$upgrade -and !$State.defaults[$id]) { Copy-RegularFile $oldFile $newFile }
        else { $values | ConvertTo-Json -Depth 100 -WarningAction Stop | Set-Content -LiteralPath $newFile }
    }
}
