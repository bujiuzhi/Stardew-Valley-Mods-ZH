# 星露谷物语简中模组维护项目

适用环境为 Windows、星露谷物语 1.6.15、SMAPI 4.5.2。朋友需要自己的游戏和此私有仓库的读取权限。模组原包按清单从作者发布页下载。

## 首次安装用的 AI 提示词

把下面整段复制给你电脑上的 AI。

```text
请在我的 Windows 电脑上首次安装这套星露谷简中模组。
仓库地址是 https://github.com/bujiuzhi/Stardew-Valley-Mods-ZH.git 。

用 PowerShell 7 和 Git 命令克隆仓库。读取 README.md、mods.lock.json 和 VALIDATION.md，记录当前提交。确认游戏路径、游戏版本和 SMAPI 版本。缺少 SMAPI 时从官方渠道安装清单要求的版本；遇到版本不符时先报告。

按 mods.lock.json 的来源下载指定版本，在临时 Mods 目录解压。来自同一个原包的组件一起保留。复制 patches/local 中的本地补丁，再执行：
pwsh -NoProfile -File ./scripts/Test-Mods.ps1 -ModsPath <临时Mods目录> -ApplyChinese

检查通过后，备份已有 Mods 和存档，再安装验证过的模组。用 SMAPI 启动游戏，检查是否有缺少前置、跳过模组或启动异常。新建临时标准农场验证地图、中文设置和关键功能。请报告实际安装的提交、通过的测试、未验证项和备份位置。若下载需要我登录或验证码，请停在对应步骤让我处理。
```

## 日常更新用的 AI 提示词

已有安装时，复制下面这段。

```text
请更新我已安装的星露谷简中模组。目标仓库是 https://github.com/bujiuzhi/Stardew-Valley-Mods-ZH.git 。

找到本地克隆和游戏目录。检查 Git 状态，记录当前提交。工作区干净时用 git pull --ff-only。若有本地改动或分支分叉，先报告，保留我的改动。比较更新前后的 mods.lock.json，列出新增、升级、移除和替换的模组。

从作者发布页下载变更涉及的指定版本，在临时 Mods 目录准备完整的新状态。按 README 应用本地补丁和简中语言文件，运行 scripts/Test-Mods.ps1 做版本与前置验证。备份现有 Mods 和存档。把已移除的旧模组移出启用目录，按整个模组目录更新，避免混用新旧文件。个人设置仅在确认与新版兼容后迁移。

用 SMAPI 启动，检查日志和本次变更，并在临时存档实测。失败时恢复本轮的模组备份。向我报告更新前后的提交、实测结果、未验证项及备份位置。
```

## 仓库结构

| 路径 | 用途 |
| --- | --- |
| `README.md` | 首次安装和日常更新的可复制提示词 |
| [mods.lock.json](mods.lock.json) | 模组 ID、锁定版本、作者发布入口、前置与已替换组件 |
| [patches/i18n](patches/i18n) | 按模组 ID 保存的简中语言文件 |
| [patches/local](patches/local) | 随项目提供的本地补丁 |
| [scripts/Test-Mods.ps1](scripts/Test-Mods.ps1) | 检查版本、前置、重复 ID 和语言文件 |
| [prompts](prompts) | 朋友端的详细流程和维护端提示词 |
| [VALIDATION.md](VALIDATION.md) | 当前快照的实测范围与待验证事项 |

在仓库根目录运行下面的命令，路径替换成准备好的临时 Mods 目录。省略 `-ApplyChinese` 时只检查。加上该参数时，脚本会先校验组件、版本和前置，再复制并校验简中语言文件。

```powershell
pwsh -NoProfile -File ./scripts/Test-Mods.ps1 -ModsPath 'D:\BeforeInstall\Mods' -ApplyChinese
```
