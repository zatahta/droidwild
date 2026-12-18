<#
.SYNOPSIS
    Installs the `dw` (droidwild) command for the current Windows user.

.DESCRIPTION
    Copies droidwild.ps1 and dw.cmd into %LOCALAPPDATA%\Programs\droidwild and
    adds that folder to the per-user PATH so that "dw" works from cmd.exe,
    Windows PowerShell and PowerShell 7. No administrator rights required.

.PARAMETER InstallDir
    Target folder. Defaults to %LOCALAPPDATA%\Programs\droidwild.

.PARAMETER Uninstall
    Removes the install folder and the PATH entry.

.PARAMETER FromGitHub
    Optional raw base URL, for example
    https://raw.githubusercontent.com/zatahta/droidwild/main
    When set (or when run without local files, e.g. via irm | iex),
    droidwild.ps1 and dw.cmd are downloaded from that URL.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\install.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\install.ps1 -Uninstall

.EXAMPLE
    powershell -ExecutionPolicy Bypass -Command "[Net.ServicePointManager]::SecurityProtocol='Tls12'; $p=Join-Path $env:TEMP 'droidwild-install.ps1'; iwr 'https://raw.githubusercontent.com/zatahta/droidwild/main/install.ps1' -OutFile $p -UseBasicParsing; & powershell -ExecutionPolicy Bypass -File $p"
#>
[CmdletBinding()]
param(
    [string]$InstallDir = (Join-Path $env:LOCALAPPDATA 'Programs\droidwild'),
    [switch]$Uninstall,
    [string]$FromGitHub = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-UserPath {
    $key = Get-Item -Path 'HKCU:\Environment' -ErrorAction SilentlyContinue
    if ($null -eq $key) { return '' }
    $val = $key.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
    if ($null -eq $val) { return '' }
    return [string]$val
}

function Set-UserPath {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) {
        Remove-ItemProperty -Path 'HKCU:\Environment' -Name 'Path' -ErrorAction SilentlyContinue
    }
    else {
        Set-ItemProperty -Path 'HKCU:\Environment' -Name 'Path' -Value $Value -Type ExpandString
    }
    try {
        if (-not ('DroidwildNativeMethods' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class DroidwildNativeMethods {
    [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
    public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);
}
'@
        }
        $result = [UIntPtr]::Zero
        [void][DroidwildNativeMethods]::SendMessageTimeout([IntPtr]0xffff, 0x001A, [UIntPtr]::Zero, 'Environment', 2, 5000, [ref]$result)
    }
    catch { }
}

$srcDir = $null
try { $srcDir = Split-Path -Parent $MyInvocation.MyCommand.Path } catch { $srcDir = $null }
$srcScript = if ($srcDir) { Join-Path $srcDir 'droidwild.ps1' } else { $null }
$srcCmd = if ($srcDir) { Join-Path $srcDir 'dw.cmd' } else { $null }

if ($Uninstall) {
    $current = Get-UserPath
    $normInstall = $InstallDir.TrimEnd('\')
    $parts = @($current -split ';' | Where-Object { $_ -and ($_.TrimEnd('\') -ine $normInstall) })
    Set-UserPath -Value ($parts -join ';')
    if (Test-Path -LiteralPath $InstallDir) {
        Remove-Item -LiteralPath $InstallDir -Recurse -Force
        Write-Host "Removed $InstallDir"
    }
    Write-Host 'Uninstalled droidwild. Open a new terminal for PATH changes to take effect.'
    exit 0
}

$remoteBase = ''
if (-not [string]::IsNullOrWhiteSpace($FromGitHub)) {
    $remoteBase = $FromGitHub.TrimEnd('/')
}
elseif ([string]::IsNullOrWhiteSpace($srcDir) -or -not (Test-Path -LiteralPath $srcScript)) {
    $remoteBase = 'https://raw.githubusercontent.com/zatahta/droidwild/main'
}

if (-not (Test-Path -LiteralPath $InstallDir)) {
    New-Item -Path $InstallDir -ItemType Directory -Force | Out-Null
}

# Installed script uses a non-command name so no PowerShell execution-policy
# conflict can shadow the dw.cmd shim (-ExecutionPolicy Bypass).
$corePath = Join-Path $InstallDir 'droidwild-core.ps1'
$legacyPath = Join-Path $InstallDir 'droidwild.ps1'
if (Test-Path -LiteralPath $legacyPath) { try { Remove-Item -LiteralPath $legacyPath -Force -ErrorAction SilentlyContinue } catch { } }

if ($remoteBase) {
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
    Write-Host "Downloading droidwild.ps1 from $remoteBase ..."
    try {
        Invoke-WebRequest -Uri ($remoteBase + '/droidwild.ps1') -OutFile $corePath -UseBasicParsing
    }
    catch {
        throw "Download failed from $remoteBase : $($_.Exception.Message). Check internet access and the URL, then retry."
    }
}
else {
    if ([string]::IsNullOrWhiteSpace($srcScript) -or -not (Test-Path -LiteralPath $srcScript)) {
        throw "Missing required file: $srcScript"
    }
    Copy-Item -LiteralPath $srcScript -Destination $corePath -Force
}
$shimText = "@echo off`r`nsetlocal`r`npowershell.exe -NoProfile -ExecutionPolicy Bypass -File `"%~dp0droidwild-core.ps1`" %*`r`nexit /b %errorlevel%`r`n"
Set-Content -LiteralPath (Join-Path $InstallDir 'dw.cmd') -Value $shimText -Encoding ASCII -NoNewline

# Ensure adb (Android Platform Tools) is available; download the official
# Windows platform-tools zip automatically when no adb is found.
$bundledAdb = Join-Path $InstallDir 'platform-tools\adb.exe'
$hasAdb = (Test-Path -LiteralPath $bundledAdb -PathType Leaf)
if (-not $hasAdb) {
    $adbCmd = Get-Command adb -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($adbCmd) { $hasAdb = $true }
}
if (-not $hasAdb) {
    $zipPath = $null
    try {
        try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
        Write-Host 'adb not found. Downloading Android Platform Tools automatically...'
        $zipPath = Join-Path ([System.IO.Path]::GetTempPath()) ("droidwild-platform-tools-" + [Guid]::NewGuid().ToString('N').Substring(0, 8) + ".zip")
        Invoke-WebRequest -Uri 'https://dl.google.com/android/repository/platform-tools-latest-windows.zip' -OutFile $zipPath -UseBasicParsing
        Expand-Archive -LiteralPath $zipPath -DestinationPath $InstallDir -Force
        if (Test-Path -LiteralPath $bundledAdb -PathType Leaf) {
            Write-Host "adb ready: $bundledAdb"
        }
        else {
            Write-Host '[WARN] Platform Tools download did not produce platform-tools\adb.exe; droidwild will try again on first run.' -ForegroundColor Yellow
        }
    }
    catch {
        Write-Host ('[WARN] Automatic adb download failed: {0}' -f $_.Exception.Message) -ForegroundColor Yellow
        Write-Host '       droidwild will try to download adb automatically on first run, or install Android Platform Tools manually.' -ForegroundColor Yellow
    }
    finally {
        if ($zipPath -and (Test-Path -LiteralPath $zipPath)) { try { Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue } catch { } }
    }
}

$current = Get-UserPath
$entries = @($current -split ';' | Where-Object { $_ })
$already = $false
foreach ($e in $entries) {
    if ($e.TrimEnd('\') -ieq $InstallDir.TrimEnd('\')) { $already = $true }
}
if (-not $already) {
    $entries += $InstallDir
    Set-UserPath -Value ($entries -join ';')
    Write-Host "Added to user PATH: $InstallDir"
}
else {
    Write-Host "Already on user PATH: $InstallDir"
}

Write-Host ''
Write-Host "droidwild installed to $InstallDir"
Write-Host 'Open a NEW Command Prompt or PowerShell window and type: dw'
Write-Host ''
Write-Host 'Examples:'
Write-Host '  dw'
Write-Host '  dw -Deep -Redact'
Write-Host '  dw -OutputDir C:\Reports'
Write-Host ''
Write-Host 'Requirements: Android Platform Tools (adb) on PATH, USB debugging enabled,'
Write-Host 'and the RSA prompt accepted on the connected Android device.'
