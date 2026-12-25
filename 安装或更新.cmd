@echo off
setlocal DisableDelayedExpansion
chcp 65001 >nul
where pwsh.exe >nul 2>nul
if errorlevel 1 (
    echo 请先安装 PowerShell 7.2 或更高版本，再重新打开此文件。
    echo winget install --id Microsoft.PowerShell -e
    pause
    exit /b 1
)
pwsh.exe -NoProfile -File "%~dp0scripts\Install-Mods.ps1" -Mode Update -GamePath "%~1" -BackupRoot "%LOCALAPPDATA%\Stardew-Valley-Mods-ZH\backups"
if errorlevel 1 (
    echo 操作失败。若无法定位游戏，请将含 Stardew Valley.exe 的文件夹拖到本脚本上重试。
    echo 其他问题请查看上方提示和 README.md，勿删除原有 Mods 或备份。
    pause
    exit /b 1
)
echo 完成。请通过 SMAPI 启动游戏，先用临时标准农场验证。
pause
exit /b 0
