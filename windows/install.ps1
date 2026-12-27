$ErrorActionPreference = "Stop"

$RawBase = "https://raw.githubusercontent.com/pekdz/kvmobile-helper/main/windows"
$ScriptDir = if ($MyInvocation.MyCommand.Path) { Split-Path -Parent $MyInvocation.MyCommand.Path } else { "" }
$InstallDir = Join-Path $env:LOCALAPPDATA "KVMobile"
$ExePath = Join-Path $InstallDir "KVMobileHelper.exe"
$StartupDir = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs\Startup"
$ShortcutPath = Join-Path $StartupDir "KVMobile Helper.lnk"

$CscCandidates = @(
    "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe",
    "$env:WINDIR\Microsoft.NET\Framework\v4.0.30319\csc.exe"
)
$Csc = $CscCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $Csc) {
    throw "未找到 .NET Framework 的 C# 编译器（csc.exe）。"
}

$SourcePath = if ($ScriptDir) { Join-Path $ScriptDir "KVMobileHelper.cs" } else { "" }
$TempSource = $null
if (-not $SourcePath -or -not (Test-Path $SourcePath)) {
    Write-Host "正在下载 KVMobileHelper.cs…"
    $TempSource = Join-Path ([System.IO.Path]::GetTempPath()) "KVMobileHelper.cs"
    Invoke-WebRequest -UseBasicParsing -Uri "$RawBase/KVMobileHelper.cs" -OutFile $TempSource
    $SourcePath = $TempSource
}

try {
    # 停止并清理旧版本进程与文件（含旧名 KVMobilePaste）
    Get-Process -Name "KVMobileHelper", "KVMobilePaste" -ErrorAction SilentlyContinue | Stop-Process -Force
    Remove-Item -Force -ErrorAction SilentlyContinue `
        (Join-Path $InstallDir "KVMobilePaste.exe"), `
        (Join-Path $StartupDir "KVMobile Paste Helper.lnk")

    New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null

    Write-Host "1/3 编译 KVMobile Helper…"
    & $Csc /nologo /optimize+ /target:winexe /utf8output `
        /r:System.Windows.Forms.dll /r:System.Drawing.dll `
        /out:$ExePath $SourcePath

    if ($LASTEXITCODE -ne 0) {
        throw "编译失败。"
    }

    Write-Host "2/3 运行协议自检…"
    $testProc = Start-Process -FilePath $ExePath -ArgumentList "--self-test" -Wait -PassThru -NoNewWindow
    if ($testProc.ExitCode -ne 0) {
        throw "协议自检失败（退出码 $($testProc.ExitCode)）。"
    }

    Write-Host "3/3 设置登录时自动启动并运行助手…"
    $RunKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
    Set-ItemProperty -Path $RunKey -Name "KVMobileHelper" -Value "`"$ExePath`""
    Remove-Item -Force -ErrorAction SilentlyContinue $ShortcutPath

    Start-Process -FilePath $ExePath

    Write-Host ""
    Write-Host "KVMobile Helper 已安装到 $ExePath"
    Write-Host "右键单击任务栏通知区域中的助手图标，即可查看状态、暂停、开关自启或退出助手。"
}
finally {
    if ($TempSource -and (Test-Path $TempSource)) {
        Remove-Item -Force -ErrorAction SilentlyContinue $TempSource
    }
}
