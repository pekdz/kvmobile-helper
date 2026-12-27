$ErrorActionPreference = "Stop"

$InstallDir = Join-Path $env:LOCALAPPDATA "KVMobile"
$ExePath = Join-Path $InstallDir "KVMobileHelper.exe"
$StartupDir = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs\Startup"
$ShortcutPath = Join-Path $StartupDir "KVMobile Helper.lnk"

Get-Process -Name "KVMobileHelper", "KVMobilePaste" -ErrorAction SilentlyContinue | Stop-Process -Force
Remove-Item -Force -ErrorAction SilentlyContinue `
    $ShortcutPath, $ExePath, `
    (Join-Path $StartupDir "KVMobile Paste Helper.lnk"), `
    (Join-Path $InstallDir "KVMobilePaste.exe")

if ((Test-Path $InstallDir) -and ((Get-ChildItem $InstallDir | Measure-Object).Count -eq 0)) {
    Remove-Item -Force $InstallDir
}

Write-Host "已卸载 KVMobile Helper。"
