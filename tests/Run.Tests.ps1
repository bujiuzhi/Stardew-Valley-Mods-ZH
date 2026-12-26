#requires -Version 7.2
<#
.SYNOPSIS
用临时夹具检查错误拒绝、配置合并、备份和目录回滚。失败以非零状态退出。
#>
. "$PSScriptRoot/../scripts/modules/Common.ps1"
. "$PSScriptRoot/../scripts/modules/Backup.ps1"
. "$PSScriptRoot/../scripts/modules/Validation.ps1"
. "$PSScriptRoot/../scripts/modules/Settings.ps1"

function Assert-Rejection([scriptblock]$Action,[string]$Pattern) {
    try { & $Action }
    catch {
        if ($_.Exception.Message -match $Pattern) { return }
        throw
    }
    throw "应拒绝但通过 $Pattern"
}
$testRoot=Join-Path ([IO.Path]::GetTempPath()) "sdv-tests-$([guid]::NewGuid())"
$fixture="$testRoot/Mods/Sample"
[void][IO.Directory]::CreateDirectory($fixture)
try {
    foreach ($file in 'sample/desktop.ini','sample/test.pdb','.sdv-settings.json') {
        if (!(Test-ExcludedFile $file)) { throw "未过滤运行杂项 $file" }
    }
    foreach ($file in 'Sample/Saves/farmer.json','Saves/player.json','data/player_12345678.json','mod/data/1.save','config.players/1.json','config.json') {
        if (!(Test-MutableFile $file)) { throw "漏掉玩家数据 $file" }
    }
    if (Test-MutableFile 'Sample/Data/festival.json') { throw '误排除资源文件' }
    foreach ($file in 'Sample/config.players/config.json','Sample/Saves/config.json','Sample/data/农场_12345678.json','Sample/data/1.save') {
        if (!(Test-PlayerFile $file)) { throw "快照漏掉玩家数据 $file" }
    }
    foreach ($file in 'Sample/config.json','Sample/i18n/zh.json','Sample/data/spring.json') {
        if (Test-PlayerFile $file) { throw "快照误排除配置或资源 $file" }
    }
    'fixture' | Set-Content "$fixture/desktop.ini"
    'private' | Set-Content "$fixture/player.save"
    Assert-Rejection {Get-StaticIndex $fixture} '公开快照不能包含玩家数据'
    if ((Get-StaticIndex $fixture -Live).Count) { throw '运行目录不应计入玩家数据' }
    [IO.File]::Delete("$fixture/player.save")
    if ((Get-StaticIndex $fixture -Live).Count -ne 0 -or (Get-StaticIndex $fixture).Count -ne 1) {
        throw '已运行目录和仓库的杂项校验范围错误'
    }
    $manifest="$fixture/manifest.json"
    '{"UniqueId":"Annosz.UiInfoSuite2","Version":"1.0"}' | Set-Content $manifest
    Assert-Rejection {Get-InstalledMods "$testRoot/Mods"} '已淘汰'
    $retired=Get-InstalledMods "$testRoot/Mods" @{'Annosz.UiInfoSuite2'='Sample/manifest.json'}
    if (!$retired.ContainsKey('Annosz.UiInfoSuite2')) { throw '已登记旧组件未识别' }
    Assert-Rejection {Get-InstalledMods "$testRoot/Mods" @{'Annosz.UiInfoSuite2'='Other/manifest.json'}} '已淘汰'
    '{"UniqueID":"unexpected","Version":"1.0"}' | Set-Content $manifest
    Assert-Rejection {Get-InstalledMods "$testRoot/Mods"} '未知组件'
    '{"UniqueId":"bcmpinc.MovementSpeed","Version":"1.0","EntryDll":"missing.dll"}' | Set-Content $manifest
    $found=Get-InstalledMods "$testRoot/Mods"
    Assert-Rejection {Assert-Components "$testRoot/Mods" $found} '入口 DLL'
    Assert-Rejection {Assert-MinimumVersion '1.2' '1.3' '前置'} '至少需要'
    Assert-Rejection {Assert-StaticIndex @{}} '缺失或变更'
    $mod=$managedIds['bcmpinc.MovementSpeed']
    $lock.mods=@($mod)
    $id=$mod.id
    $found[$id].Manifest.Version=$mod.version
    $stage="$testRoot/stage"
    [void][IO.Directory]::CreateDirectory("$stage/Sample/i18n")
    $target=@{$id=@{Directory="$stage/Sample"}}
    'invalid' | Set-Content "$stage/Sample/i18n/zh.json"
    $mod.chinese=@('zh.json')
    Assert-Rejection {Test-Languages $target} 'JSON'
    '{"MovementSpeedMultiplier":2.5,"ToolChargeDelay":300,"MyKey":"F9"}' | Set-Content "$fixture/config.json"
    $history=@{$id=@{MovementSpeedMultiplier=1.2;ToolChargeDelay=300}}
    $state=New-InstallState
    Merge-Settings $found $target $history $state
    $merged=Get-Settings "$stage/Sample/config.json"
    $default=Get-Settings "$repository/Mods/$(Split-Path $mod.manifest)/config.json"
    if ($merged.MovementSpeedMultiplier -ne 2.5 -or $merged.MyKey -ne 'F9' -or $merged.ToolChargeDelay -ne $default.ToolChargeDelay) {
        throw '三方合并失败'
    }
    if ($state.defaults[$id].ToolChargeDelay -ne $default.ToolChargeDelay) { throw '首次安装未记录基准' }
    $found[$id].Manifest.Version='1.0'
    '{"MovementSpeedMultiplier":1.5,"ToolChargeDelay":399,"Added":true}' | Set-Content "$stage/Sample/config.json"
    Assert-Rejection {Merge-Settings $found $target $history $state} '无法安全迁移'
    Merge-Settings $found $target $history $state @($id)
    if ((Get-Settings "$stage/Sample/config.json").MovementSpeedMultiplier -ne 1.5) { throw '重置配置失败' }
    '{"MovementSpeedMultiplier":2.5,"ToolChargeDelay":300}' | Set-Content "$fixture/config.json"
    Merge-Settings $found $target $history $state
    $result=Get-Settings "$stage/Sample/config.json"
    if (!$result.Added -or $result.MovementSpeedMultiplier -ne 2.5) { throw '兼容升级丢失字段' }
    '{"MovementSpeedMultiplier":"fast"}' | Set-Content "$fixture/config.json"
    Assert-Rejection {Merge-Settings $found $target $history $state} '无法安全迁移'
    # 本次只测试临时目录，不要求玩家退出真实游戏。
    function Assert-GameStopped { Write-Verbose '临时目录测试' }
    $state|ConvertTo-Json -Depth 10|Set-Content "$testRoot/.sdv-install.json"
    $disabled=New-Item -ItemType Directory -Path "$testRoot/Mods_disabled"
    '保留' | Set-Content -LiteralPath "$disabled/original.txt"
    $backup=New-PrivateBackup $testRoot "$testRoot/backups"
    Assert-Backup $backup
    Assert-Rejection {Switch-Mods $testRoot "$testRoot/not-created" $backup} 'Move'
    if (!(Test-Path $manifest)) { throw '切换异常后没有复原' }
    # 同一备份名对应的旧目录已存在时，不得覆盖或误回滚。
    $collision="$testRoot/.previous-$(Split-Path $backup -Leaf)"
    [void][IO.Directory]::CreateDirectory($collision)
    Assert-Rejection {Switch-Mods $testRoot $stage $backup} 'Move'
    if (!(Test-Path $manifest) -or (Get-ChildItem -LiteralPath $testRoot -Filter '.pending-*')) {
        throw '旧目录冲突时未保留原状'
    }
    [IO.Directory]::Delete($collision,$false)
    Switch-Mods $testRoot $stage $backup
    if ((Get-Content -LiteralPath "$disabled/original.txt") -ne '保留' -or (Test-Path "$backup/files/Mods_disabled")) {
        throw '切换范围超出当前 Mods'
    }
    $old=Get-VerifiedPrevious $testRoot $backup
    'changed'|Set-Content "$old/added.txt"
    Assert-Rejection {Get-VerifiedPrevious $testRoot $backup} '拒绝清理'
    Copy-Tree "$backup/files/Mods" "$testRoot/restore"
    $second=New-PrivateBackup $testRoot "$testRoot/backups"
    Switch-Mods $testRoot "$testRoot/restore" $second "$backup/files/install-state.json"
    if ((Get-Digest "$testRoot/.sdv-install.json") -ne (Get-Digest "$backup/files/install-state.json")) { throw '配置基准未恢复' }
    if ((Get-Digest $manifest) -ne (Get-Digest "$backup/files/Mods/Sample/manifest.json")) { throw '恢复失败' }
    'changed' | Set-Content "$backup/files/Mods/Sample/manifest.json"
    Assert-Rejection {Assert-Backup $backup} '备份校验失败'
    Write-Host '通过：隐私过滤、组件识别、前置与文件校验、语言文件、配置合并、切换失败回滚和备份恢复。'
} finally {
    $folder=Get-Item -LiteralPath $testRoot
    if ($folder.Name -match '^sdv-tests-[a-f0-9-]{36}$' -and $folder.Parent.FullName -eq [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetTempPath())) {
        Remove-Item -LiteralPath $folder.FullName -Recurse -Force
    }
}
