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
    Optional HTTPS raw base URL, for example
    https://raw.githubusercontent.com/zatahta/droidwild/main
    When set (or when run without local files, e.g. via irm | iex),
    droidwild.ps1 and SHA256SUMS are downloaded from that URL and verified.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\install.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\install.ps1 -Uninstall

.EXAMPLE
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $p = Join-Path $env:TEMP 'droidwild-install.ps1'
    Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/zatahta/droidwild/main/install.ps1' -OutFile $p
    powershell -NoProfile -ExecutionPolicy Bypass -File $p
    $env:Path = [Environment]::GetEnvironmentVariable('Path','User') + ';' + [Environment]::GetEnvironmentVariable('Path','Machine')
    dw -Deep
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

$inMemory = [string]::IsNullOrWhiteSpace($PSCommandPath)

if ($Uninstall) {
    $current = Get-UserPath
    $normInstall = $InstallDir.TrimEnd('\')
    $parts = @($current -split ';' | Where-Object { $_ -and ($_.TrimEnd('\') -ine $normInstall) })
    Set-UserPath -Value ($parts -join ';')
    if (Test-Path -LiteralPath $InstallDir) {
        $resolvedInstall = (Resolve-Path -LiteralPath $InstallDir -ErrorAction Stop).Path
        $homeNorm = [System.IO.Path]::GetFullPath($HOME).TrimEnd('\')
        if ([string]::IsNullOrWhiteSpace($resolvedInstall) -or $resolvedInstall.TrimEnd('\').Length -le 3 -or $resolvedInstall.TrimEnd('\') -ieq $homeNorm) {
            throw "Refusing to uninstall unsafe path: $resolvedInstall"
        }
        $markerCore = Join-Path $resolvedInstall 'droidwild-core.ps1'
        $markerCmd = Join-Path $resolvedInstall 'dw.cmd'
        if ((Test-Path -LiteralPath $markerCore) -or (Test-Path -LiteralPath $markerCmd)) {
            foreach ($knownName in @('droidwild-core.ps1', 'dw.cmd', 'droidwild.ps1')) {
                $knownPath = Join-Path $resolvedInstall $knownName
                if (Test-Path -LiteralPath $knownPath) {
                    Remove-Item -LiteralPath $knownPath -Force -ErrorAction SilentlyContinue
                }
            }
            $platformTools = Join-Path $resolvedInstall 'platform-tools'
            if (Test-Path -LiteralPath $platformTools) {
                $ptLooksLikeAdb = (Test-Path -LiteralPath (Join-Path $platformTools 'adb.exe')) -or (Test-Path -LiteralPath (Join-Path $platformTools 'adb'))
                if ($ptLooksLikeAdb) {
                    Remove-Item -LiteralPath $platformTools -Recurse -Force -ErrorAction SilentlyContinue
                }
                else {
                    Write-Host "Leaving $platformTools untouched because it does not look like downloaded Android Platform Tools."
                }
            }
            $remaining = @(Get-ChildItem -LiteralPath $resolvedInstall -Force -ErrorAction SilentlyContinue)
            if ($remaining.Count -eq 0) {
                Remove-Item -LiteralPath $resolvedInstall -Force -ErrorAction SilentlyContinue
                Write-Host "Removed $resolvedInstall"
            }
            else {
                Write-Host "Removed droidwild files from $resolvedInstall (left $($remaining.Count) unexpected item(s) untouched)."
            }
        }
        else {
            Write-Host "Refusing to delete $InstallDir because it does not look like a droidwild install directory."
        }
    }
    Write-Host 'Uninstalled droidwild. Open a new terminal for PATH changes to take effect.'
    if ($inMemory) { return } else { exit 0 }
}

$remoteBase = ''
if (-not [string]::IsNullOrWhiteSpace($FromGitHub)) {
    $remoteBase = $FromGitHub.TrimEnd('/')
}
elseif ([string]::IsNullOrWhiteSpace($srcDir) -or -not (Test-Path -LiteralPath $srcScript)) {
    $remoteBase = 'https://raw.githubusercontent.com/zatahta/droidwild/main'
}
if ($remoteBase) {
    $uri = $null
    if (-not [Uri]::TryCreate($remoteBase, [UriKind]::Absolute, [ref]$uri) -or $uri.Scheme -ine 'https') {
        throw "-FromGitHub must be an https:// URL (plaintext http:// is not allowed): $remoteBase"
    }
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
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
    $tmpDownload = Join-Path ([System.IO.Path]::GetTempPath()) ('droidwild-core-' + [Guid]::NewGuid().ToString('N').Substring(0, 8) + '.ps1')
    $manifestPath = Join-Path ([System.IO.Path]::GetTempPath()) ('droidwild-sha256-' + [Guid]::NewGuid().ToString('N').Substring(0, 8) + '.txt')
    try {
        Write-Host "Downloading droidwild.ps1 from $remoteBase ..."
        try {
            Invoke-WebRequest -Uri ($remoteBase + '/droidwild.ps1') -OutFile $tmpDownload -UseBasicParsing
            Invoke-WebRequest -Uri ($remoteBase + '/SHA256SUMS') -OutFile $manifestPath -UseBasicParsing
        }
        catch {
            throw "Download failed from $remoteBase : $($_.Exception.Message). Check internet access and the URL, then retry."
        }
        $expected = $null
        foreach ($line in (Get-Content -LiteralPath $manifestPath -ErrorAction Stop)) {
            if ($line -match '^\s*([0-9A-Fa-f]{64})\s+\*?droidwild\.ps1\s*$') { $expected = $Matches[1].ToLowerInvariant(); break }
        }
        if (-not $expected) { throw "SHA256SUMS did not contain an entry for droidwild.ps1" }
        $actual = (Get-FileHash -LiteralPath $tmpDownload -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actual -ne $expected) { throw "SHA-256 verification failed for droidwild.ps1 (expected $expected, got $actual)" }
        Move-Item -LiteralPath $tmpDownload -Destination $corePath -Force
    }
    finally {
        if (Test-Path -LiteralPath $tmpDownload) { try { Remove-Item -LiteralPath $tmpDownload -Force -ErrorAction SilentlyContinue } catch { } }
        if (Test-Path -LiteralPath $manifestPath) { try { Remove-Item -LiteralPath $manifestPath -Force -ErrorAction SilentlyContinue } catch { } }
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
        try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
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

# Make dw available immediately in this PowerShell process/session too.
try {
    $procPath = [Environment]::GetEnvironmentVariable('Path', 'Process')
    if ([string]::IsNullOrWhiteSpace($procPath)) { $procPath = '' }
    $procHasDir = $false
    foreach ($pe in @($procPath -split ';')) {
        if ($pe -and ($pe.TrimEnd('\') -ieq $InstallDir.TrimEnd('\'))) { $procHasDir = $true; break }
    }
    if (-not $procHasDir) {
        $newProcPath = if ($procPath) { $procPath.TrimEnd(';') + ';' + $InstallDir } else { $InstallDir }
        [Environment]::SetEnvironmentVariable('Path', $newProcPath, 'Process')
    }
}
catch { }

Write-Host ''
Write-Host "droidwild installed to $InstallDir"
Write-Host 'Open a NEW terminal window and type: dw'
Write-Host 'Or in your CURRENT PowerShell window, refresh PATH and run dw with:'
Write-Host '  $env:Path = [Environment]::GetEnvironmentVariable("Path","User") + ";" + [Environment]::GetEnvironmentVariable("Path","Machine"); dw -Deep'
Write-Host ''
Write-Host 'Examples:'
Write-Host '  dw'
Write-Host '  dw -Deep -Redact'
Write-Host '  dw -OutputDir C:\Reports'
Write-Host ''
Write-Host 'Requirements: Android Platform Tools (adb) on PATH, USB debugging enabled,'
Write-Host 'and the RSA prompt accepted on the connected Android device.'
