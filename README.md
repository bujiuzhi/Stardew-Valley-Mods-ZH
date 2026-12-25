# 星露谷物语简中模组 · 私用快照

Windows · 星露谷物语 **1.6.15** · SMAPI **4.5.2** · PowerShell **7.2+**

[Mods](Mods) 已包含全部 71 个组件（含 SMAPI 自带的两个组件）、44 份中文语言表、实装 DLL 和 44 份配置。无需另下模组、打汉化补丁或携带本机备份。[查看模组清单](docs/模组清单.md)

**实机验证**　2026-12-26 从 GitHub 克隆 `6798e85`，在本机隔离副本中安装并启动。SMAPI 加载了 43 个模组和 28 个内容包，临时标准农场使用沉浸式农场 2 地图，Automate 设置和里奇赛德村开场对白均显示中文。未验证 Steam 启动和旧存档兼容性。[完整验证记录](VALIDATION.md)

**隐私与存档**　快照包含 Mods 内的玩家数据，仓库读者可以查看。游戏主存档不在其中。换机继续原农场前，请先确认云同步或单独备份 `%APPDATA%\StardewValley\Saves`。

## 新电脑首次安装

1. 安装匹配版本的游戏，启动一次，选择简体中文后退出。下载并解压 [SMAPI 4.5.2](https://github.com/Pathoschild/SMAPI/releases/tag/4.5.2)，运行 `install on Windows.bat`，选择对应游戏目录。使用 Steam 时，将安装器输出的整行启动参数复制到游戏属性的「启动选项」。
2. 如果还没有 [Git](https://git-scm.com/install/windows) 和 [PowerShell 7](https://learn.microsoft.com/zh-cn/powershell/scripting/install/install-powershell-on-windows)，可用下面的命令安装，完成后重新打开 PowerShell 7。

```powershell
winget install --id Git.Git -e
winget install --id Microsoft.PowerShell -e
```

3. 退出游戏和 SMAPI。在游戏目录以外的短路径（例如 `D:\Games`）执行下列命令。按提示登录有仓库读取权限的 GitHub 账号。

```powershell
git clone https://github.com/bujiuzhi/Stardew-Valley-Mods-ZH.git &&
    Set-Location Stardew-Valley-Mods-ZH &&
    pwsh -NoProfile -File ./scripts/Install-Mods.ps1 -Mode Install
```

4. 脚本会检查版本、复制并校验文件、备份已有环境，再切换目录。启动 SMAPI，核对日志中的 `Loaded 43 mods` 和 `Loaded 28 content packs`，确认没有跳过模组。先用临时标准农场检查沉浸式农场 2、中文设置和道具。不要直接打开旧地图存档。

找不到游戏或有多个安装时，在安装命令末尾加 `-GamePath 'E:\steam\steamapps\common\Stardew Valley'`，替换为实际位置。只想演练时加 `-StageOnly`，不会切换目录。

## 已安装后的更新

**Install 会用仓库副本替换整个 Mods。** 已有本机进度时请用 Update。退出游戏，在仓库根目录运行以下命令。工作区有修改时先处理，拉取失败就停止。

```powershell
if (git status --porcelain) { throw '工作区有修改，请先检查。' }
git pull --ff-only && pwsh -NoProfile -File ./scripts/Install-Mods.ps1 -Mode Update
```

更新保留本机进度和已改动的设置。若配置不兼容，先查看报错字段。确定接受该组件的仓库配置后再加 `-ResetConfigFor '组件ID'`。哈希不一致时检查 Git 差异与安全软件隔离记录，不要刷新索引掩盖错误。

## 回滚与清理

每次切换前自动备份已有 Mods、安装基准及存在的主存档。恢复指定备份只替换 Mods 和配置基准，**不会恢复或覆盖主存档**。使用安装输出的实际路径。

```powershell
./scripts/Restore-Mods.ps1 -List
./scripts/Restore-Mods.ps1 -BackupPath '备份目录' -WhatIf
```

确认后去掉 `-WhatIf` 执行恢复。若只想释放空间，使用 `-BackupPath '备份目录' -CleanPrevious -WhatIf` 预览重复旧目录，去掉 `-WhatIf` 后还需确认。只清理与备份完全一致的旧副本，保留备份。

## 给本机 AI 的安装提示词

> 请按照 https://github.com/bujiuzhi/Stardew-Valley-Mods-ZH.git 的 README 还原我的私人模组环境。检查本地改动、游戏和 SMAPI 版本。新机用 Install，已有进度用 Update。遇到认证、配置冲突或版本不符时暂停并说明原因。只用临时标准农场验证，报告实际提交、测试范围和备份路径。不要修改正式存档或提交 Git。

[维护与同步](prompts/维护端.md) · [汉化与配置](docs/汉化维护.md) · [变更记录](CHANGELOG.md) · [Pathoschild 许可](docs/Pathoschild-LICENSE.txt)
