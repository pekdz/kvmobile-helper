param(
    [string]$Version = "1.0.0",
    [string]$OutDir = ""
)

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoDir = Split-Path -Parent $ScriptDir
if ([string]::IsNullOrEmpty($OutDir)) {
    $OutDir = Join-Path $RepoDir "dist"
}
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

$CscCandidates = @(
    "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe",
    "$env:WINDIR\Microsoft.NET\Framework\v4.0.30319\csc.exe"
)
$Csc = $CscCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $Csc) {
    throw "Could not find .NET Framework csc.exe."
}

$IconPng = Join-Path $RepoDir "assets\AppIcon.png"
$WorkDir = Join-Path ([System.IO.Path]::GetTempPath()) ("kvmobile-win-build-" + [System.Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null

try {
    $IcoPath = Join-Path $WorkDir "AppIcon.ico"
    $IconArg = @()
    if (Test-Path $IconPng) {
        Add-Type -AssemblyName System.Drawing
        $src = [System.Drawing.Image]::FromFile($IconPng)
        $bmp = New-Object System.Drawing.Bitmap(256, 256)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.DrawImage($src, 0, 0, 256, 256)
        $g.Dispose()
        $src.Dispose()

        $pngStream = New-Object System.IO.MemoryStream
        $bmp.Save($pngStream, [System.Drawing.Imaging.ImageFormat]::Png)
        $pngBytes = $pngStream.ToArray()
        $pngStream.Dispose()
        $bmp.Dispose()

        # Write a standard PNG-encoded 256x256 ICO file
        $fs = [System.IO.File]::Create($IcoPath)
        $bw = New-Object System.IO.BinaryWriter($fs)
        $bw.Write([UInt16]0)   # Reserved
        $bw.Write([UInt16]1)   # Type: Icon
        $bw.Write([UInt16]1)   # Image count
        $bw.Write([Byte]0)     # Width (0 = 256)
        $bw.Write([Byte]0)     # Height (0 = 256)
        $bw.Write([Byte]0)     # Colors
        $bw.Write([Byte]0)     # Reserved
        $bw.Write([UInt16]1)   # Color planes
        $bw.Write([UInt16]32)  # Bits per pixel
        $bw.Write([UInt32]$pngBytes.Length)
        $bw.Write([UInt32]22)  # Header (6) + Directory entry (16)
        $bw.Write($pngBytes)
        $bw.Close()
        $fs.Close()

        $IconArg = @("/win32icon:$IcoPath")
    }

    $ExePath = Join-Path $OutDir "KVMobileHelper.exe"
    Write-Host "1/2 Compiling KVMobileHelper.exe (v$Version)..."
    & $Csc /nologo /optimize+ /target:winexe /utf8output `
        /r:System.Windows.Forms.dll /r:System.Drawing.dll `
        @IconArg `
        /out:$ExePath (Join-Path $ScriptDir "KVMobileHelper.cs")

    if ($LASTEXITCODE -ne 0) {
        throw "Compilation failed."
    }

    Write-Host "2/2 Running protocol self-test..."
    $testProc = Start-Process -FilePath $ExePath -ArgumentList "--self-test" -Wait -PassThru -NoNewWindow
    if ($testProc.ExitCode -ne 0) {
        throw "Self-test failed with exit code $($testProc.ExitCode)."
    }

    $hash = (Get-FileHash -Path $ExePath -Algorithm SHA256).Hash.ToLowerInvariant()
    "$hash  KVMobileHelper.exe" | Set-Content -Encoding ASCII -Path "$ExePath.sha256"
    Write-Host "Done: $ExePath"
}
finally {
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $WorkDir
}
