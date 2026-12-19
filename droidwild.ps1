# droidwild - Android device audit and diagnostics over ADB.
# Built to check new, used and refurbished Android phones/tablets from
# Windows (PowerShell 5.1+ / 7+) or macOS/Linux with pwsh installed.
#
# No dependencies beyond PowerShell and adb (Android Platform Tools).
# Audit mode is read-only; benchmark switches write a temporary file that is deleted.
#
# License: MIT

[CmdletBinding()]
param(
    [switch]$Deep,
    [switch]$Redact,
    [switch]$StorageTest,
    [string]$StorageSize = '',
    [switch]$RamTest,
    [switch]$StressTest,
    [ValidateRange(5, 600)]
    [int]$StressSeconds = 30,
    [switch]$Benchmark,
    [Alias('SkipBenchmark')]
    [switch]$NoBenchmark,
    [Alias('o')]
    [string]$OutputDir = '',
    [Alias('s')]
    [string]$Serial = '',
    [switch]$NoColor,
    [switch]$Color,
    [Alias('h')]
    [switch]$Help,
    [Alias('V')]
    [switch]$Version
)

$ErrorActionPreference = 'Stop'
$script:AppVersion = '1.2.2'
$script:AppName = 'droidwild'
$script:ColorOn = $false
$script:Adb = ''
$script:Serial = ''
$script:DeviceNote = ''

$script:Stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$script:GenHuman = Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz'
$script:GenIso = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')

# Report records
$script:SectionOrder = @()
$script:SectionSeen = @{}
$script:CurSec = ''
$script:RecSec = @()
$script:RecKind = @()
$script:RecLabel = @()
$script:RecValue = @()

# Redaction terms
$script:RedactTerms = @()

# Collected data caches
$script:Props = ''
$script:DumpsysBattery = ''
$script:DumpsysDiskstats = ''
$script:Meminfo = ''
$script:Cpuinfo = ''
$script:CpuPresent = ''
$script:CpuFreq = ''
$script:UptimeRaw = ''
$script:WmSize = ''
$script:WmDensity = ''
$script:RefreshRaw = ''
$script:Getenforce = ''
$script:DfData = ''
$script:IpAddr = ''
$script:IpRoute = ''
$script:IpRouteGet = ''
$script:WifiStatus = ''
$script:PmFeatures = ''
$script:DevicePolicy = ''
$script:SettingsAndroidId = ''
$script:SettingsAdbEnabled = ''
$script:SettingsDevSettings = ''
$script:SettingsDeviceName = ''
$script:LockscreenDisabled = ''
$script:LockScreenSetting = ''
$script:GmsVersion = ''
$script:VendingVersion = ''
$script:RootCheck = ''
$script:KernelVersion = ''
$script:BatFullRaw = ''
$script:BatDesignRaw = ''

# Summary
$script:SummaryIssues = 0
$script:SummaryWarnings = 0
$script:SummaryFindings = @()
$script:Verdict = ''

# Benchmark state
$script:BenchMode = $false
$script:DoStorageTest = $false
$script:DoRamTest = $false
$script:DoCpuTest = $false
$script:StorageTestMB = 2048
$script:BenchAdbFile = ''
$script:BenchAdbPids = ''
$script:BenchStorageScore = ''
$script:BenchRamScore = ''
$script:BenchCpuScore = ''
$script:BenchOverallScore = ''
$script:BenchStorageMetric = ''
$script:BenchRamMetric = ''
$script:BenchCpuMetric = ''
$script:StorageType = ''
$script:StorageNode = ''
$script:StorageModel = ''
$script:StorageSerial = ''
$script:StorageNand = ''
$script:StorageController = ''
$script:StorageVendor = ''
$script:StorageFirmware = ''
$script:StorageSizeRule = ''
$script:StorageSizeProbe = ''
$script:ResolvedSizeMB = 0
$script:StorageSizeAuto = $true

# Benchmark score scale (shared across gowild / macwild / droidwild)
$script:StorageScoreFloor = 50
$script:StorageScoreCap = 50000
$script:RamScoreFloor = 500
$script:RamScoreCap = 200000
$script:CpuScoreFloor = 100
$script:CpuScoreCap = 100000

# ---------------------------------------------------------------------------
# Basic helpers
# ---------------------------------------------------------------------------
function Fail {
    param([string]$Message)
    [Console]::Error.WriteLine("${script:AppName}: $Message")
    exit 1
}

function Get-Trim {
    param([string]$Value)
    if ($null -eq $Value) { return '' }
    return $Value.Trim()
}

function Format-Num {
    param([double]$Value, [string]$Fmt = '0.0')
    return $Value.ToString($Fmt, [System.Globalization.CultureInfo]::InvariantCulture)
}

function ConvertTo-FileTag {
    param([string]$Name)
    $s = if ($null -eq $Name) { '' } else { [string]$Name }
    $s = [regex]::Replace($s, "['\u2018\u2019`"]", '')
    $s = [regex]::Replace($s, '[^A-Za-z0-9._-]+', '-')
    $s = $s.Trim('-')
    $s = [regex]::Replace($s, '-+', '-')
    if (-not $s) { $s = 'device' }
    return $s
}

function Add-Term {
    param([string]$Term)
    $t = Get-Trim $Term
    if ($t.Length -lt 3) { return }
    $tl = $t.ToLowerInvariant()
    $generic = @('user', 'admin', 'administrator', 'root', 'guest', 'android', 'phone', 'tablet', 'device', 'host', 'local', 'localhost', 'home', 'public', 'default', 'owner', 'system', 'unknown', 'null', 'n/a', 'na', 'test', 'temp', 'temporary', 'pc', 'computer', 'mobile', 'samsung', 'galaxy', 'pixel', 'xiaomi', 'redmi', 'oneplus', 'oppo', 'vivo', 'motorola', 'google', 'nexus', 'pixel 7', 'pixel 8', 'pixel 9', 'galaxy s20', 'galaxy s21', 'galaxy s22', 'galaxy s23', 'galaxy s24', 'galaxy s25', 'android device', 'warning', 'critical', 'info', 'ok', 'data', 'summary', 'verdict', 'finding', 'findings', 'metadata', 'error', 'errors', 'benchmark', 'storage', 'stage', 'stage1', 'stage2', 'stage3', 'stage4', 'extra', 'all', 'true', 'false', 'none', 'enabled', 'disabled', 'yes', 'no', 'pass', 'fail', 'passed', 'failed', 'health', 'status', 'detail', 'details', 'json', 'html', 'csv', 'log')
    if ($generic -contains $tl) { return }
    $model = (Get-Prop 'ro.product.model')
    if ($model -and $tl -eq $model.ToLowerInvariant()) { return }
    foreach ($existing in $script:RedactTerms) {
        if ($existing -ceq $t) { return }
    }
    $script:RedactTerms += $t
}

function Get-Kv {
    param([string]$Text, [string]$Key)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $pattern = '^' + [regex]::Escape($Key) + '\s*[:=]\s*(.*)$'
    foreach ($rawLine in ($Text -split "`r?`n")) {
        $line = $rawLine.Trim()
        $m = [regex]::Match($line, $pattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if ($m.Success) { return $m.Groups[1].Value.Trim() }
    }
    return ''
}

function Get-Lines {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return @() }
    return @($Text -split "`r?`n")
}

function Join-Lines {
    param([string[]]$Lines)
    $items = @()
    foreach ($l in @($Lines)) {
        if ($null -eq $l) { continue }
        $t = ([string]$l).Trim()
        if ($t.Length -gt 0) { $items += $t }
    }
    if ($items.Count -eq 0) { return '' }
    return ($items -join ', ')
}

function Get-CountNonEmpty {
    param([string]$Text)
    $n = 0
    foreach ($l in (Get-Lines $Text)) {
        if ($l.Trim().Length -gt 0) { $n++ }
    }
    return $n
}

# ---------------------------------------------------------------------------
# Report record helpers
# ---------------------------------------------------------------------------
function Add-Section {
    param([string]$Title)
    $script:CurSec = $Title
    if (-not $script:SectionSeen.ContainsKey($Title)) {
        $script:SectionSeen[$Title] = $true
        $script:SectionOrder += $Title
    }
}

function Clean-Value {
    param([string]$Value)
    if ($null -eq $Value) { return '' }
    $v = $Value -replace "`r", ' ' -replace "`n", ' ' -replace "`t", ' '
    return $v.Trim()
}

function Add-Row {
    param([string]$Label, [string]$Value)
    if ([string]::IsNullOrEmpty($Value)) { $Value = 'N/A' }
    $Value = Clean-Value $Value
    if ([string]::IsNullOrEmpty($Value)) { $Value = 'N/A' }
    $script:RecSec += $script:CurSec
    $script:RecKind += 'row'
    $script:RecLabel += $Label
    $script:RecValue += $Value
}

function Add-Note {
    param([string]$Value)
    $script:RecSec += $script:CurSec
    $script:RecKind += 'note'
    $script:RecLabel += ''
    $script:RecValue += (Clean-Value $Value)
}

function Add-Subhead {
    param([string]$Value)
    $script:RecSec += $script:CurSec
    $script:RecKind += 'sub'
    $script:RecLabel += ''
    $script:RecValue += (Clean-Value $Value)
}

function Add-Raw {
    param([string]$Value)
    $script:RecSec += $script:CurSec
    $script:RecKind += 'raw'
    $script:RecLabel += ''
    $script:RecValue += (Clean-Value $Value)
}

# ---------------------------------------------------------------------------
# Help / usage
# ---------------------------------------------------------------------------
function Show-Usage {
    @'
droidwild - Android audit, hardware inventory, diagnostics and
security check over ADB, built to check new, used and refurbished Android
phones and tablets from Windows, macOS or Linux.

Usage:
  droidwild.ps1 [options]

Options:
  -Deep                Include installed third-party apps, disabled packages,
                       system app count, default launcher, accessibility
                       services and sensor list, plus storage/RAM/CPU tests and
                       scorecard (use -NoBenchmark to skip the tests).
  -Redact              Mask serial numbers, Android ID, device name, Wi-Fi/
                       Bluetooth MAC addresses, IPv4 addresses and SSID.
  -OutputDir DIR       Write reports to DIR: .log, .json, .html and .csv.
  -StorageTest         Run ONLY an auto-sized temp-file storage speed test.
  -StorageSize SIZE    Storage test size override (e.g. 2G, 2048M or 2048).
                       Default: auto by type (HDD 256M, eMMC 1G, UFS 3G,
                       NVMe 5G; other types probe speed and scale).
  -RamTest             Run ONLY the RAM check (capacity/pressure/bandwidth).
  -StressTest          Run ONLY the CPU stress test (all cores) with score.
  -StressSeconds N     Stress-test duration in seconds (5-600, default 30).
  -Benchmark           Run storage + RAM + CPU tests and compute overall score.
  -NoBenchmark         With -Deep, skip the storage/RAM/CPU tests (alias: -SkipBenchmark).
                       Run only the read-only deep inspection.
  -Serial ID           Use a specific device serial (default: first connected
                       authorized device).
  -NoColor             Disable ANSI colors (also honors NO_COLOR).
  -Color               Force ANSI colors even when not writing to a TTY.
  -Help                Show this help and exit.
  -Version             Show version and exit.

Requirements:
  - adb (Android Platform Tools) on PATH, or set DROIDWILD_ADB to adb.exe.
  - Android device connected over USB (or wireless ADB after `adb connect`)
    with USB debugging enabled and the RSA key authorized.
  - No root required; values Android does not expose to shell users are shown
    as N/A.

Examples:
  droidwild
  droidwild -Deep -Redact
  droidwild -OutputDir C:\Reports
  droidwild -Serial R58M123456A

Audit mode is read-only: no settings are changed, nothing is installed, and no
personal files are read or written. Benchmark modes (-StorageTest, -RamTest,
-StressTest, -Benchmark, and -Deep unless -NoBenchmark is given) create a
temporary file under /data/local/tmp and run CPU load; the file is deleted on
exit. droidwild only uses the network to automatically download Android Platform
Tools (adb) if missing; no telemetry.
'@ | Write-Output
}

# ---------------------------------------------------------------------------
# ADB handling
# ---------------------------------------------------------------------------
function Format-ProcessArgument {
    param([string]$Arg)
    if ($null -eq $Arg -or $Arg.Length -eq 0) { return '""' }
    if ($Arg -notmatch '[\s"]') { return $Arg }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    $bs = 0
    foreach ($ch in $Arg.ToCharArray()) {
        if ($ch -eq '\') { $bs++; continue }
        if ($ch -eq '"') {
            if ($bs -gt 0) { [void]$sb.Append('\' * ($bs * 2)); $bs = 0 }
            [void]$sb.Append('\"')
        }
        else {
            if ($bs -gt 0) { [void]$sb.Append('\' * $bs); $bs = 0 }
            [void]$sb.Append($ch)
        }
    }
    if ($bs -gt 0) { [void]$sb.Append('\' * ($bs * 2)) }
    [void]$sb.Append('"')
    return $sb.ToString()
}

function Convert-ToArgString {
    param([string[]]$Arguments)
    $parts = @()
    foreach ($a in $Arguments) {
        $parts += (Format-ProcessArgument ([string]$a))
    }
    return ($parts -join ' ')
}

function Invoke-AdbProcess {
    param([string[]]$Arguments, [int]$TimeoutSec = 20)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $script:Adb
    $psi.Arguments = Convert-ToArgString $Arguments
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $p = New-Object System.Diagnostics.Process
    $p.StartInfo = $psi
    try {
        try { [void]$p.Start() } catch { return '' }
        $outTask = $p.StandardOutput.ReadToEndAsync()
        $errTask = $p.StandardError.ReadToEndAsync()
        $exited = $p.WaitForExit($TimeoutSec * 1000)
        if (-not $exited) {
            try { $p.Kill() } catch { }
            return ''
        }
        try { $out = $outTask.Result } catch { $out = '' }
        if ($null -eq $out) { return '' }
        return (($out -replace "`r", '').TrimEnd("`n"))
    }
    finally {
        try { $p.Dispose() } catch { }
    }
}

function Invoke-AdbShell {
    param([string[]]$CmdArgs, [int]$TimeoutSec = 20)
    $all = @('-s', $script:Serial, 'shell') + $CmdArgs
    return (Invoke-AdbProcess -Arguments $all -TimeoutSec $TimeoutSec)
}

function Invoke-AdbSh {
    param([string]$Command, [int]$TimeoutSec = 20)
    return (Invoke-AdbProcess -Arguments @('-s', $script:Serial, 'shell', $Command) -TimeoutSec $TimeoutSec)
}

function Find-Adb {
    $explicitAdb = ''
    if ($env:DROIDWILD_ADB) {
        $explicitAdb = [string]$env:DROIDWILD_ADB
        if (-not (Test-Path -LiteralPath $explicitAdb -PathType Leaf)) {
            Fail "DROIDWILD_ADB is set to '$explicitAdb', which is not an existing adb file. Fix or unset DROIDWILD_ADB."
        }
    }
    $candidates = @()
    if ($explicitAdb) { $candidates += $explicitAdb }
    $cmd = Get-Command adb -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) {
        $cmdPath = ''
        try { $cmdPath = [string]$cmd.Path } catch { $cmdPath = '' }
        if (-not $cmdPath) { try { $cmdPath = [string]$cmd.Source } catch { $cmdPath = '' } }
        if ($cmdPath) { $candidates += $cmdPath }
    }
    try { $candidates += (Join-Path (Get-Location).Path 'adb.exe') } catch { }
    try { $candidates += (Join-Path (Get-Location).Path 'platform-tools\adb.exe') } catch { }
    if ($env:ANDROID_HOME) {
        $candidates += (Join-Path $env:ANDROID_HOME 'platform-tools\adb.exe')
        $candidates += (Join-Path $env:ANDROID_HOME 'platform-tools/adb')
    }
    if ($env:ANDROID_SDK_ROOT) {
        $candidates += (Join-Path $env:ANDROID_SDK_ROOT 'platform-tools\adb.exe')
        $candidates += (Join-Path $env:ANDROID_SDK_ROOT 'platform-tools/adb')
    }
    if ($env:LOCALAPPDATA) {
        $candidates += (Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe')
        $candidates += (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\adb.exe')
    }
    if ($env:ProgramFiles) { $candidates += (Join-Path $env:ProgramFiles 'Android\platform-tools\adb.exe') }
    if ($env:USERPROFILE) {
        $candidates += (Join-Path $env:USERPROFILE 'platform-tools\adb.exe')
        $candidates += (Join-Path $env:USERPROFILE 'AppData\Local\Android\Sdk\platform-tools\adb.exe')
    }
    if ($env:ProgramData) { $candidates += (Join-Path $env:ProgramData 'chocolatey\bin\adb.exe') }
    $candidates += 'C:\platform-tools\adb.exe'
    if ($env:HOME) {
        $candidates += "$env:HOME/Library/Android/sdk/platform-tools/adb"
        $candidates += "$env:HOME/.local/share/droidwild/platform-tools/adb"
        $candidates += '/opt/homebrew/bin/adb'
        $candidates += '/usr/local/bin/adb'
    }

    $isWin = $true
    try {
        $iv = Get-Variable -Name IsWindows -ErrorAction SilentlyContinue
        if ($null -ne $iv) { $isWin = [bool]$IsWindows }
    }
    catch { $isWin = $true }
    $isMac = $false
    if (-not $isWin) {
        $isMac = (Test-Path -LiteralPath '/System/Library/CoreServices/SystemVersion.plist') -or (Test-Path -LiteralPath '/Applications')
    }
    $dataDir = ''
    if ($isWin) {
        if ($env:LOCALAPPDATA) { $dataDir = Join-Path $env:LOCALAPPDATA 'Programs\droidwild' }
    }
    elseif ($env:HOME) {
        $dataDir = Join-Path $env:HOME '.local/share/droidwild'
    }
    $adbExeName = if ($isWin) { 'adb.exe' } else { 'adb' }
    if ($dataDir) {
        $candidates += (Join-Path (Join-Path $dataDir 'platform-tools') $adbExeName)
        $candidates += (Join-Path $dataDir $adbExeName)
    }
    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) {
            $script:Adb = $c
            break
        }
    }
    if (-not $script:Adb -and $explicitAdb) {
        Fail "DROIDWILD_ADB is set to '$explicitAdb', but that adb file could not be used."
    }
    if (-not $script:Adb) {
        # Automatic dependency bootstrap: download official Android Platform Tools.
        try {
            $osName = if ($isWin) { 'windows' } elseif ($isMac) { 'darwin' } else { 'linux' }
            $url = "https://dl.google.com/android/repository/platform-tools-latest-$osName.zip"
            if (-not $dataDir) { throw 'could not determine a writable data directory' }
            $destDir = $dataDir.TrimEnd('\', '/')
            if (-not (Test-Path -LiteralPath $destDir)) {
                New-Item -ItemType Directory -Force -Path $destDir | Out-Null
            }
            $zipPath = Join-Path ([System.IO.Path]::GetTempPath()) ("droidwild-platform-tools-" + [Guid]::NewGuid().ToString('N').Substring(0, 8) + ".zip")
            Write-Host "adb not found. Downloading Android Platform Tools automatically..." -ForegroundColor Yellow
            try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
            try {
                Invoke-WebRequest -Uri $url -OutFile $zipPath -UseBasicParsing
                Expand-Archive -LiteralPath $zipPath -DestinationPath $destDir -Force
            }
            finally {
                if (Test-Path -LiteralPath $zipPath) { try { Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue } catch { } }
            }
            $bundled = Join-Path (Join-Path $destDir 'platform-tools') $adbExeName
            if (-not (Test-Path -LiteralPath $bundled -PathType Leaf)) {
                throw "downloaded archive did not contain platform-tools/$adbExeName"
            }
            if (-not $isWin) {
                try { & chmod +x $bundled 2>$null | Out-Null } catch { }
            }
            $script:Adb = $bundled
            Write-Host "adb ready: $bundled" -ForegroundColor Green
        }
        catch {
            Fail ("adb not found and automatic download failed: {0}`nInstall Android Platform Tools manually:`n  Windows: download platform-tools, unzip, add to PATH or set DROIDWILD_ADB=C:\platform-tools\adb.exe`n  macOS:   brew install android-platform-tools`n  Linux:   sudo apt install android-tools-adb`nOr set DROIDWILD_ADB=/path/to/adb and try again." -f $_.Exception.Message)
        }
    }

    if ($NoColor -or $env:NO_COLOR) {
        $script:ColorOn = $false
    }
    elseif ($Color) {
        $script:ColorOn = $true
    }
    else {
        $script:ColorOn = $false
        try {
            if ($Host.UI.SupportsVirtualTerminal) { $script:ColorOn = $true }
        }
        catch { $script:ColorOn = $false }
    }
}

function Detect-Device {
    $out = Invoke-AdbProcess -Arguments @('devices', '-l')
    $serials = @()
    $states = @()
    foreach ($line in (Get-Lines $out)) {
        $t = $line.Trim()
        if ($t.Length -eq 0) { continue }
        if ($t.StartsWith('List of devices')) { continue }
        if ($t.StartsWith('*') -or $t.StartsWith('adb ')) { continue }
        $m = [regex]::Match($t, '^(\S+)\s+(device|unauthorized|offline|recovery|sideload|bootloader)\b')
        if ($m.Success) {
            $serials += $m.Groups[1].Value
            $states += $m.Groups[2].Value
        }
    }

    if ($serials.Count -eq 0) {
        Fail @'
no Android device detected by adb.
Connect the phone with a data-capable USB cable, unlock it, enable
Developer options -> USB debugging, and accept the RSA fingerprint prompt.
Then check: adb devices -l
'@
    }

    if ($Serial) {
        $found = $false
        for ($i = 0; $i -lt $serials.Count; $i++) {
            if ($serials[$i] -eq $Serial) {
                $found = $true
                if ($states[$i] -ne 'device') {
                    if ($states[$i] -eq 'unauthorized') {
                        Fail "device $Serial is unauthorized. Unlock it and accept the USB debugging RSA prompt, then retry."
                    }
                    elseif ($states[$i] -eq 'offline') {
                        Fail "device $Serial is offline. Reconnect USB or run: adb reconnect offline"
                    }
                    else {
                        Fail "device $Serial is in state '$($states[$i])', not 'device'."
                    }
                }
            }
        }
        if (-not $found) { Fail "device serial '$Serial' not found in: adb devices -l" }
        $script:Serial = $Serial
        Add-Term $script:Serial
        return
    }

    $chosen = ''
    $unauthorized = @()
    $offline = @()
    $others = @()
    $deviceCount = 0
    for ($i = 0; $i -lt $serials.Count; $i++) {
        if ($states[$i] -eq 'device') {
            $deviceCount++
            if (-not $chosen) { $chosen = $serials[$i] }
        }
        elseif ($states[$i] -eq 'unauthorized') {
            $unauthorized += $serials[$i]
        }
        elseif ($states[$i] -eq 'offline') {
            $offline += $serials[$i]
        }
        else {
            $others += "$($serials[$i]):$($states[$i])"
        }
    }

    if (-not $chosen) {
        if ($unauthorized.Count -gt 0) {
            Fail @"
connected device is unauthorized ($($unauthorized -join ', ')).
Unlock the phone, tap 'Allow' on the USB debugging RSA prompt, then retry.
If no prompt appears: adb kill-server; adb start-server
"@
        }
        if ($offline.Count -gt 0) {
            Fail "connected device is offline ($($offline -join ', ')). Reconnect USB or run: adb reconnect offline"
        }
        Fail "no device in 'device' state (found: $($others -join ', ')). Check USB debugging authorization."
    }

    $script:Serial = $chosen
    Add-Term $script:Serial
    if ($serials.Count -gt 1) {
        $script:DeviceNote = "Multiple adb devices detected; using first authorized device: $($script:Serial). Use -Serial to choose another."
    }
}

# ---------------------------------------------------------------------------
# Android data collection
# ---------------------------------------------------------------------------
function Get-Prop {
    param([string]$Key)
    if ([string]::IsNullOrEmpty($script:Props)) { return '' }
    $pattern = '^\[' + [regex]::Escape($Key) + '\]: \[(.*)\]$'
    foreach ($line in (Get-Lines $script:Props)) {
        $m = [regex]::Match($line, $pattern)
        if ($m.Success) { return $m.Groups[1].Value }
    }
    return ''
}

function Test-Feature {
    param([string]$Feature)
    if ([string]::IsNullOrEmpty($script:PmFeatures)) { return $false }
    $pattern = '(?m)^feature:' + [regex]::Escape($Feature) + '\s*$'
    return [regex]::IsMatch($script:PmFeatures, $pattern)
}

function Get-FeatureLabel {
    param([string[]]$Features)
    foreach ($f in $Features) {
        if (Test-Feature $f) { return 'Yes' }
    }
    return 'Not declared'
}

function Collect-DeviceData {
    $script:Props = Invoke-AdbShell @('getprop')
    $script:DumpsysBattery = Invoke-AdbShell @('dumpsys', 'battery')
    $script:DumpsysDiskstats = Invoke-AdbSh 'dumpsys diskstats | head -n 60'
    $script:Meminfo = Invoke-AdbShell @('cat', '/proc/meminfo')
    $script:Cpuinfo = Invoke-AdbShell @('cat', '/proc/cpuinfo')
    $script:CpuPresent = Invoke-AdbShell @('ls', '/sys/devices/system/cpu')
    $script:CpuFreq = Invoke-AdbSh 'for c in /sys/devices/system/cpu/cpu[0-9]*; do cat $c/cpufreq/cpuinfo_max_freq 2>/dev/null; done | sort -n | tail -1'
    if ((Get-Trim $script:CpuFreq) -notmatch '^\d+$') {
        $script:CpuFreq = Invoke-AdbShell @('cat', '/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq')
    }
    $script:CpuFreq = Get-Trim $script:CpuFreq
    $script:UptimeRaw = Invoke-AdbShell @('cat', '/proc/uptime')
    $script:KernelVersion = Invoke-AdbShell @('uname', '-r')
    $script:WmSize = Invoke-AdbShell @('wm', 'size')
    $script:WmDensity = Invoke-AdbShell @('wm', 'density')
    $script:RefreshRaw = Invoke-AdbSh "dumpsys display | grep -oE 'fps=[0-9.]+' | sort -u | head -n 5"
    $script:Getenforce = Invoke-AdbShell @('getenforce')
    $script:DfData = Invoke-AdbShell @('df', '-k', '/data')
    $script:IpAddr = Invoke-AdbShell @('ip', 'addr')
    $script:IpRoute = Invoke-AdbShell @('ip', 'route')
    $script:IpRouteGet = Invoke-AdbShell @('ip', 'route', 'get', '8.8.8.8')
    $script:WifiStatus = Invoke-AdbShell @('cmd', 'wifi', 'status')
    $script:PmFeatures = Invoke-AdbShell @('pm', 'list', 'features')
    $script:DevicePolicy = Invoke-AdbShell @('dumpsys', 'device_policy')
    $script:SettingsAndroidId = Invoke-AdbShell @('settings', 'get', 'secure', 'android_id')
    $script:SettingsAdbEnabled = Invoke-AdbShell @('settings', 'get', 'global', 'adb_enabled')
    $script:SettingsDevSettings = Invoke-AdbShell @('settings', 'get', 'global', 'development_settings_enabled')
    $script:SettingsDeviceName = Invoke-AdbShell @('settings', 'get', 'global', 'device_name')
    $script:LockscreenDisabled = Invoke-AdbShell @('locksettings', 'get-disabled')
    $script:LockScreenSetting = Invoke-AdbShell @('settings', 'get', 'secure', 'lockscreen.disabled')
    $script:GmsVersion = Invoke-AdbSh 'dumpsys package com.google.android.gms | grep -m1 versionName'
    $script:VendingVersion = Invoke-AdbSh 'dumpsys package com.android.vending | grep -m1 versionName'
    $script:RootCheck = Invoke-AdbSh "command -v su 2>/dev/null; pm list packages | grep -Ei 'magisk|superuser|kernelsu|topjohnwu' 2>/dev/null"
    $script:BatFullRaw = Invoke-AdbShell @('cat', '/sys/class/power_supply/battery/charge_full')
    $script:BatDesignRaw = Invoke-AdbShell @('cat', '/sys/class/power_supply/battery/charge_full_design')
    Collect-AndroidStorageDetails

    Add-Term (Get-Prop 'ro.serialno')
    Add-Term (Get-Prop 'ro.boot.serialno')
    Add-Term $script:SettingsAndroidId
    Add-Term $script:SettingsDeviceName
    Add-Term (Get-Prop 'ro.boot.hostname')
    Add-Term (Get-Prop 'ro.boot.wifimacaddr')
    Add-Term (Get-Prop 'ro.boot.btmacaddr')
    Add-Term $script:StorageSerial
}

function Collect-AndroidStorageDetails {
    # Uses simple single-line adb shell commands so Windows PowerShell 5.1 and CRLF
    # checkouts never suffer from multi-line/quoted script argument issues.
    $boot = Get-Trim (Invoke-AdbSh 'getprop ro.boot.bootdevice')
    $blocksRaw = Invoke-AdbSh 'ls /sys/block 2>/dev/null'
    $blocks = @()
    foreach ($b in ($blocksRaw -split '\s+')) {
        $n = $b.Trim()
        if (-not $n) { continue }
        if ($n -match '^(loop|ram|zram|dm-|md|sr)') { continue }
        $blocks += $n
    }
    $pick = ''
    foreach ($pref in @('nvme', 'sd', 'mmcblk')) {
        foreach ($n in $blocks) {
            if ($n.StartsWith($pref) -and -not $pick) { $pick = $n }
        }
    }
    if (-not $pick -and $blocks.Count -gt 0) { $pick = $blocks[0] }

    $rot = ''
    $vendor = ''
    $model = ''
    $name = ''
    $serial = ''
    $manfid = ''
    $devtype = ''
    $fw = ''
    if ($pick) {
        # Single remote shell call reads all sysfs attributes (reduces adb.exe spawns).
        $metaCmd = 'for f in queue/rotational device/vendor device/model device/name device/serial device/manfid device/type device/firmware_rev; do echo "$f=$(cat /sys/block/' + $pick + '/$f 2>/dev/null)"; done'
        $metaRaw = Invoke-AdbSh $metaCmd
        $meta = @{}
        foreach ($ml in (Get-Lines $metaRaw)) {
            $mm = [regex]::Match($ml.Trim(), '^([^=]+)=(.*)$')
            if ($mm.Success) { $meta[$mm.Groups[1].Value.Trim()] = $mm.Groups[2].Value.Trim() }
        }
        $rot = if ($meta.ContainsKey('queue/rotational')) { [string]$meta['queue/rotational'] } else { '' }
        $vendor = if ($meta.ContainsKey('device/vendor')) { [string]$meta['device/vendor'] } else { '' }
        $model = if ($meta.ContainsKey('device/model')) { [string]$meta['device/model'] } else { '' }
        $name = if ($meta.ContainsKey('device/name')) { [string]$meta['device/name'] } else { '' }
        $serial = if ($meta.ContainsKey('device/serial')) { [string]$meta['device/serial'] } else { '' }
        $manfid = if ($meta.ContainsKey('device/manfid')) { [string]$meta['device/manfid'] } else { '' }
        $devtype = if ($meta.ContainsKey('device/type')) { [string]$meta['device/type'] } else { '' }
        $fw = if ($meta.ContainsKey('device/firmware_rev')) { [string]$meta['device/firmware_rev'] } else { '' }
    }

    $procRaw = Invoke-AdbSh 'cat /sys/class/scsi_host/host*/proc_name 2>/dev/null'
    $procnames = @()
    foreach ($pn in (Get-Lines $procRaw)) {
        $t = $pn.Trim()
        if ($t) { $procnames += $t }
    }
    $procText = ($procnames -join ' ')
    $ufsRaw = Invoke-AdbSh 'ls /sys/class/ufs 2>/dev/null'
    $ufsPresent = -not [string]::IsNullOrWhiteSpace($ufsRaw)
    if ($boot -match 'ufs') { $ufsPresent = $true }
    if ($procText -match 'ufshcd|ufs') { $ufsPresent = $true }

    $nvmeClass = ''
    $nvmeRaw = Invoke-AdbSh 'ls /sys/class/nvme 2>/dev/null'
    foreach ($nv in ($nvmeRaw -split '\s+')) {
        $nvt = $nv.Trim()
        if ($nvt -match '^nvme[0-9]+$') { $nvmeClass = $nvt; break }
    }

    $stype = 'other'
    if ($pick.StartsWith('nvme')) {
        $stype = 'nvme'
    }
    elseif ($pick.StartsWith('mmcblk')) {
        if ($devtype -eq 'SD') { $stype = 'other' } else { $stype = 'emmc' }
    }
    elseif ($pick.StartsWith('sd')) {
        if ($ufsPresent) { $stype = 'ufs' }
        elseif ($rot -eq '1') { $stype = 'hdd' }
        else { $stype = 'other' }
    }
    if (($boot -match 'ufshc|ufs') -and ($stype -eq 'other' -or -not $pick)) { $stype = 'ufs' }

    if (-not $model -and ($stype -eq 'emmc' -or $stype -eq 'ufs')) { $model = $name }

    $nand = ''
    $mfl = $manfid.ToLowerInvariant()
    switch ($mfl) {
        '0x15' { $nand = 'Samsung' }
        '15' { $nand = 'Samsung' }
        '0x90' { $nand = 'SK Hynix' }
        '90' { $nand = 'SK Hynix' }
        '0x2c' { $nand = 'Micron' }
        '2c' { $nand = 'Micron' }
        '0x45' { $nand = 'SanDisk/Western Digital' }
        '45' { $nand = 'SanDisk/Western Digital' }
        '0x11' { $nand = 'Toshiba/Kioxia' }
        '11' { $nand = 'Toshiba/Kioxia' }
        '0x98' { $nand = 'Toshiba/Kioxia' }
        '98' { $nand = 'Toshiba/Kioxia' }
        '0x70' { $nand = 'Kingston' }
        '70' { $nand = 'Kingston' }
        '' { }
        default { $nand = "JEDEC $manfid" }
    }
    if (-not $nand -and $vendor) { $nand = $vendor }

    $ctrl = ''
    if ($pick.StartsWith('nvme')) {
        if ($nvmeClass) { $ctrl = Get-Trim (Invoke-AdbSh "cat /sys/class/nvme/$nvmeClass/model 2>/dev/null") }
        if (-not $ctrl) { $ctrl = 'NVMe controller' }
    }
    elseif ($pick.StartsWith('mmcblk')) {
        $ctrl = 'MMC/eMMC host controller'
    }
    else {
        if ($procnames.Count -gt 0) { $ctrl = $procnames[0] }
        if (-not $ctrl) {
            if ($stype -eq 'ufs') { $ctrl = 'UFS host controller' }
            elseif ($pick) { $ctrl = 'SCSI/SATA controller' }
        }
    }
    if ($boot) {
        if ($ctrl) { $ctrl = "$ctrl ($boot)" } else { $ctrl = $boot }
    }

    $script:StorageType = $stype
    $script:StorageNode = $pick
    $script:StorageModel = $model
    $script:StorageSerial = $serial
    $script:StorageNand = $nand
    $script:StorageController = $ctrl
    $script:StorageVendor = $vendor
    $script:StorageFirmware = $fw
}
function Get-CryptoSummary {
    $raw = Get-Prop 'ro.crypto.state'
    $type = Get-Prop 'ro.crypto.type'
    $meta = Get-Prop 'ro.crypto.volume.metadata.method'
    $fmode = Get-Prop 'ro.crypto.volume.filenames_mode'
    $details = @()
    if ($type) { $details += "$type-based" }
    if ($meta) { $details += "metadata=$meta" }
    if ($fmode) { $details += "filenames=$fmode" }
    $detailText = ''
    if ($details.Count -gt 0) { $detailText = " ($($details -join ', '))" }
    if ($raw -eq 'unencrypted') { return 'unencrypted' }
    if ($raw -eq 'encrypted') { return "encrypted$detailText" }
    if ($meta -or $fmode -or $type) {
        $rawSuffix = ''
        if ($raw) { $rawSuffix = " [ro.crypto.state=$raw]" }
        return "encrypted$detailText$rawSuffix"
    }
    if ($raw) { return "$raw$detailText" }
    return 'Unknown'
}

function Get-CryptoStateClass {
    $raw = Get-Prop 'ro.crypto.state'
    $type = Get-Prop 'ro.crypto.type'
    $meta = Get-Prop 'ro.crypto.volume.metadata.method'
    $fmode = Get-Prop 'ro.crypto.volume.filenames_mode'
    if ($raw -eq 'unencrypted') { return 'unencrypted' }
    if ($raw -eq 'encrypted' -or $meta -or $fmode -or $type) { return 'encrypted' }
    if ($raw) { return $raw }
    return 'unknown'
}

# ---------------------------------------------------------------------------
# Section: Identity
# ---------------------------------------------------------------------------
function Collect-Identity {
    Add-Section 'Identity'

    $manufacturer = Get-Prop 'ro.product.manufacturer'
    $brand = Get-Prop 'ro.product.brand'
    $model = Get-Prop 'ro.product.model'
    $device = Get-Prop 'ro.product.device'
    $android = Get-Prop 'ro.build.version.release'
    $api = Get-Prop 'ro.build.version.sdk'
    $buildId = Get-Prop 'ro.build.id'
    $patch = Get-Prop 'ro.build.version.security_patch'
    $kernel = $script:KernelVersion
    if (-not $kernel) { $kernel = Get-Prop 'ro.kernel.version' }
    $baseband = Get-Prop 'gsm.version.baseband'
    $abi = Get-Prop 'ro.product.cpu.abi'
    $abilist = Get-Prop 'ro.product.cpu.abilist'

    Add-Row 'Manufacturer' $manufacturer
    Add-Row 'Brand' $brand
    Add-Row 'Model' $model
    Add-Row 'Device Codename' $device
    Add-Row 'Android Version' $android
    Add-Row 'API Level' $api
    Add-Row 'Build ID' $buildId
    Add-Row 'Security Patch' $patch
    Add-Row 'Kernel' $kernel
    Add-Row 'Baseband' $baseband
    $abiText = $abi
    if ($abilist) {
        if ($abiText) { $abiText = "$abiText ($abilist)" } else { $abiText = $abilist }
    }
    Add-Row 'ABI' $abiText

    $socMfr = Get-Prop 'ro.soc.manufacturer'
    $socModel = Get-Prop 'ro.soc.model'
    $chip = Get-Trim ("$socMfr $socModel")
    if (-not $chip) { $chip = Get-Prop 'ro.board.platform' }
    if (-not $chip) { $chip = Get-Prop 'ro.hardware' }
    if (-not $chip) {
        foreach ($l in (Get-Lines $script:Cpuinfo)) {
            $m = [regex]::Match($l.Trim(), '^Hardware\s*:\s*(.*)$')
            if ($m.Success) { $chip = $m.Groups[1].Value.Trim(); break }
        }
    }
    Add-Row 'Chipset' $chip

    $cpuCores = 0
    foreach ($l in (Get-Lines $script:CpuPresent)) {
        if ($l.Trim() -match '^cpu[0-9]+$') { $cpuCores++ }
    }
    if ($cpuCores -eq 0) {
        foreach ($l in (Get-Lines $script:Cpuinfo)) {
            if ($l -match '^processor\s*:') { $cpuCores++ }
        }
    }
    if ($cpuCores -gt 0) { Add-Row 'CPU Cores' "$cpuCores" }

    if ($script:CpuFreq -match '^\d+$' -and [int64]$script:CpuFreq -gt 0) {
        $freqGhz = [double]$script:CpuFreq / 1000000.0
        Add-Row 'Max CPU Frequency' "$(Format-Num $freqGhz '0.00') GHz"
    }

    $memTotalKb = 0
    $memAvailKb = 0
    foreach ($l in (Get-Lines $script:Meminfo)) {
        $t = $l.Trim()
        if ($t -match '^MemTotal:\s+(\d+)\s+kB') { $memTotalKb = [int64]$Matches[1] }
        if ($t -match '^MemAvailable:\s+(\d+)\s+kB') { $memAvailKb = [int64]$Matches[1] }
    }
    if ($memAvailKb -eq 0) {
        foreach ($l in (Get-Lines $script:Meminfo)) {
            $t = $l.Trim()
            if ($t -match '^MemFree:\s+(\d+)\s+kB') { $memAvailKb = [int64]$Matches[1] }
        }
    }
    $memSummary = ''
    if ($memTotalKb -gt 0) {
        $memSummary = "$(Format-Num ($memTotalKb / 1048576.0)) GB total"
        if ($memAvailKb -gt 0) {
            $memSummary += ", $(Format-Num ($memAvailKb / 1048576.0)) GB available ($(Format-Num ($memAvailKb / $memTotalKb * 100) '0')%)"
        }
    }
    Add-Row 'Memory (RAM)' $memSummary
    Add-Row 'Serial Number' (Get-Prop 'ro.serialno')
    Add-Row 'Android ID' $script:SettingsAndroidId
    Add-Row 'Device Name' $script:SettingsDeviceName

    $uptime = $script:UptimeRaw.Trim()
    $upParts = $uptime -split '\s+'
    $upFmt = ''
    if ($upParts.Count -gt 0 -and $upParts[0] -match '^\d+(\.\d+)?$') {
        $s = [int64][math]::Floor([double]$upParts[0])
        $d = [int64][math]::Floor($s / 86400); $s -= $d * 86400
        $h = [int64][math]::Floor($s / 3600); $s -= $h * 3600
        $m = [int64][math]::Floor($s / 60)
        $dWord = if ($d -eq 1) { 'day' } else { 'days' }
        $hWord = if ($h -eq 1) { 'hour' } else { 'hours' }
        $mWord = if ($m -eq 1) { 'minute' } else { 'minutes' }
        if ($d -gt 0) { $upFmt += "$d $dWord, " }
        $upFmt += "$h $hWord, $m $mWord"
    }
    Add-Row 'Uptime' $upFmt
    Add-Row 'Time Zone' (Get-Prop 'persist.sys.timezone')

    $script:Manufacturer = $manufacturer
    $script:Model = $model
    $script:AndroidVersion = $android
    $script:ApiLevel = $api
    $script:SecurityPatch = $patch

    if ($script:DeviceNote) { Add-Note $script:DeviceNote }
}

# ---------------------------------------------------------------------------
# Section: Battery
# ---------------------------------------------------------------------------
function Collect-Battery {
    Add-Section 'Battery'

    $level = Get-Kv $script:DumpsysBattery 'level'
    $scale = Get-Kv $script:DumpsysBattery 'scale'
    $statusNum = Get-Kv $script:DumpsysBattery 'status'
    $healthNum = Get-Kv $script:DumpsysBattery 'health'
    $present = Get-Kv $script:DumpsysBattery 'present'
    $voltageRaw = Get-Kv $script:DumpsysBattery 'voltage'
    $tempRaw = Get-Kv $script:DumpsysBattery 'temperature'
    $technology = Get-Kv $script:DumpsysBattery 'technology'
    $counterRaw = Get-Kv $script:DumpsysBattery 'charge counter'

    $batStatus = switch ($statusNum) {
        '2' { 'Charging' }
        '3' { 'Discharging' }
        '4' { 'Not charging' }
        '5' { 'Full' }
        '1' { 'Unknown' }
        default { if ($statusNum) { $statusNum } else { 'Unknown' } }
    }
    $batHealth = switch ($healthNum) {
        '2' { 'Good' }
        '3' { 'Overheat' }
        '4' { 'Dead' }
        '5' { 'Over voltage' }
        '6' { 'Unspecified failure' }
        '7' { 'Cold' }
        '1' { 'Unknown' }
        default { if ($healthNum) { $healthNum } else { 'Unknown' } }
    }

    $charge = 'N/A'
    if ($level -match '^\d+$') {
        if ($scale -match '^\d+$' -and $scale -ne '100' -and [int]$scale -gt 0) {
            $charge = "$(Format-Num ([double]$level / [double]$scale * 100) '0')%"
        }
        else {
            $charge = "${level}%"
        }
    }

    $powerSource = 'Battery'
    if ((Get-Kv $script:DumpsysBattery 'AC powered') -eq 'true') { $powerSource = 'AC' }
    if ((Get-Kv $script:DumpsysBattery 'USB powered') -eq 'true') { $powerSource = 'USB' }
    if ((Get-Kv $script:DumpsysBattery 'Wireless powered') -eq 'true') { $powerSource = 'Wireless' }

    $tempC = ''
    $tempSummary = 'N/A'
    if ($tempRaw -match '^-?\d+$') {
        $tempC = Format-Num ([double]$tempRaw / 10.0) '0.0'
        $tempSummary = "$tempC C"
    }

    $voltageSummary = 'N/A'
    if ($voltageRaw -match '^\d+$') {
        $voltageSummary = "$voltageRaw mV ($(Format-Num ([double]$voltageRaw / 1000.0) '0.00') V)"
    }

    $counterSummary = 'N/A'
    if ($counterRaw -match '^\d+$') {
        $counterSummary = "$(Format-Num ([double]$counterRaw / 1000.0) '0') mAh ($counterRaw uAh)"
    }

    $cycles = ''
    foreach ($l in (Get-Lines $script:DumpsysBattery)) {
        $m = [regex]::Match($l.Trim(), '^[Cc]ycle[ _][Cc]ount\s*:\s*(\d+)')
        if ($m.Success) { $cycles = $m.Groups[1].Value; break }
    }

    Add-Row 'Charge Level' $charge
    Add-Row 'Status' $batStatus
    Add-Row 'Health' $batHealth
    Add-Row 'Power Source' $powerSource
    Add-Row 'Temperature' $tempSummary
    Add-Row 'Voltage' $voltageSummary
    Add-Row 'Technology' $technology
    $fullRaw = Get-Trim $script:BatFullRaw
    $designRaw = Get-Trim $script:BatDesignRaw
    $fullMah = ''
    $designMah = ''
    $wearDisplay = 'N/A (sysfs not readable on this device)'
    $wearNum = ''
    if ($fullRaw -match '^\d+$' -and $designRaw -match '^\d+$' -and [double]$designRaw -gt 0) {
        $fullMah = Format-Num ([double]$fullRaw / 1000.0) '0'
        $designMah = Format-Num ([double]$designRaw / 1000.0) '0'
        $wearNum = Format-Num (([double]$designRaw - [double]$fullRaw) / [double]$designRaw * 100.0) '0.0'
        $wearDisplay = "$wearNum% (computed from charge_full vs charge_full_design)"
    }

    Add-Row 'Charge Counter' $counterSummary
    Add-Row 'Design Capacity' $(if ($designMah) { "$designMah mAh" } else { 'N/A' })
    Add-Row 'Full Charge Capacity' $(if ($fullMah) { "$fullMah mAh" } else { 'N/A' })
    Add-Row 'Computed Wear' $wearDisplay
    if ($cycles) { Add-Row 'Cycle Count' $cycles } else { Add-Row 'Cycle Count' 'N/A (not exposed by Android)' }
    Add-Row 'Present' $present

    $script:BatHealth = $batHealth
    $script:BatTempC = $tempC
    $script:BatWearNum = $wearNum
    $script:BatCycles = $cycles
}

# ---------------------------------------------------------------------------
# Section: Storage
# ---------------------------------------------------------------------------
function Collect-Storage {
    Add-Section 'Storage'

    $dfLine = ''
    foreach ($l in (Get-Lines $script:DfData)) {
        $t = $l.Trim()
        if ($t.Length -gt 0) {
            $parts = $t -split '\s+'
            if ($parts.Count -ge 5) { $dfLine = $t }
        }
    }
    $script:FreePct = ''
    if ($dfLine) {
        $parts = $dfLine -split '\s+'
        $n = $parts.Count
        $totalK = $parts[$n - 5]
        $usedK = $parts[$n - 4]
        $availK = $parts[$n - 3]
        $usePct = $parts[$n - 2]
        if ($totalK -match '^\d+$' -and $usedK -match '^\d+$' -and $availK -match '^\d+$' -and [double]$totalK -gt 0) {
            $t = [double]$totalK; $u = [double]$usedK; $a = [double]$availK
            Add-Row 'Storage (/data)' "$(Format-Num ($t / 1048576.0)) GB total, $(Format-Num ($u / 1048576.0)) GB used ($(Format-Num ($u / $t * 100) '0')%), $(Format-Num ($a / 1048576.0)) GB available"
            $freeNum = [math]::Round($a / $t * 100, 0)
            $script:FreePct = Format-Num $freeNum '0'
            Add-Row 'Space Used' "$(Format-Num ($u / $t * 100))%"
            Add-Row 'Free Space' "$($script:FreePct)%"
        }
        else {
            Add-Row 'Storage (/data)' 'N/A'
        }
    }
    else {
        Add-Row 'Storage (/data)' 'N/A'
        Add-Note 'df -k /data did not return parsable storage numbers.'
    }

    $dsLines = @()
    foreach ($l in (Get-Lines $script:DumpsysDiskstats)) {
        if ($l -match '(?i)lifetime|Data-Free|Cache-Free|System-Free|Metadata-Free') {
            $dsLines += ($l.Trim() -replace '\s+', ' ')
        }
    }
    if ($dsLines.Count -gt 4) { $dsLines = $dsLines[0..3] }
    Add-Row 'Disk Stats' (Join-Lines $dsLines)

    Add-Row 'Drive Type' (Get-StorageTypeLabel)
    Add-Row 'Drive Node' $(if ($script:StorageNode) { $script:StorageNode } else { 'N/A' })
    Add-Row 'Drive Model' $(if ($script:StorageModel) { $script:StorageModel } else { 'N/A' })
    Add-Row 'Drive Serial' $(if ($script:StorageSerial) { $script:StorageSerial } else { 'N/A' })
    Add-Row 'NAND Maker' $(if ($script:StorageNand) { $script:StorageNand } else { 'N/A (not exposed)' })
    Add-Row 'Drive Controller' $(if ($script:StorageController) { $script:StorageController } else { 'N/A' })
    if ($script:StorageVendor) { Add-Row 'Drive Vendor' $script:StorageVendor }
    Add-Row 'Drive Firmware' $(if ($script:StorageFirmware) { $script:StorageFirmware } else { 'N/A' })

    $script:EncryptionState = Get-CryptoStateClass
    Add-Row 'Encryption State' (Get-CryptoSummary)
}

# ---------------------------------------------------------------------------
# Section: Security & Locks
# ---------------------------------------------------------------------------
function Collect-Security {
    Add-Section 'Security & Locks'

    $vbState = Get-Prop 'ro.boot.verifiedbootstate'
    $flashLocked = Get-Prop 'ro.boot.flash.locked'
    $vbmeta = Get-Prop 'ro.boot.vbmeta.device_state'

    $bootloader = 'Unknown'
    if ($flashLocked -eq '0' -or $vbmeta -eq 'unlocked' -or $vbState -eq 'orange' -or $vbState -eq 'red') {
        $bootloader = 'Unlocked'
    }
    elseif ($vbState -eq 'yellow') {
        $bootloader = 'Locked (custom key)'
    }
    elseif ($flashLocked -eq '1' -or $vbmeta -eq 'locked' -or $vbState -eq 'green') {
        $bootloader = 'Locked'
    }

    $vbDisplay = switch ($vbState) {
        'green' { 'green (locked, stock verified boot)' }
        'yellow' { 'yellow (locked, custom signing key)' }
        'orange' { 'orange (bootloader unlocked)' }
        'red' { 'red (verification failed / unlocked)' }
        '' { 'N/A' }
        default { $vbState }
    }

    $buildTags = Get-Prop 'ro.build.tags'
    $buildType = Get-Prop 'ro.build.type'
    $selinux = Get-Trim $script:Getenforce
    if (-not $selinux) { $selinux = 'Unknown' }

    $blText = $bootloader
    if ($vbState) { $blText = "$bootloader (verified boot: $vbState)" }
    Add-Row 'Bootloader' $blText
    Add-Row 'Verified Boot State' $vbDisplay
    Add-Row 'Build Tags' $(if ($buildTags) { $buildTags } else { 'Unknown' })
    Add-Row 'Build Type' $(if ($buildType) { $buildType } else { 'Unknown' })
    Add-Row 'SELinux' $selinux

    Add-Row 'Encryption' (Get-CryptoSummary)

    $patch = Get-Prop 'ro.build.version.security_patch'
    $patchAgeDays = ''
    if ($patch -match '^\d{4}-\d{2}-\d{2}$') {
        try {
            $parsed = [datetime]::ParseExact($patch, 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
            $patchAgeDays = ((Get-Date).Date - $parsed.Date).Days
        }
        catch { $patchAgeDays = '' }
    }
    $patchDisplay = if ($patch) { $patch } else { 'Unknown' }
    if ($patchAgeDays -ne '') { $patchDisplay = "$patch ($patchAgeDays days ago)" }
    Add-Row 'Security Patch' $patchDisplay

    $rootLines = @()
    foreach ($l in (Get-Lines $script:RootCheck)) {
        $t = $l.Trim()
        if ($t.Length -gt 0) { $rootLines += $t }
    }
    $rootFound = 0
    if ($rootLines.Count -gt 0) {
        $rootFound = 1
        if ($rootLines.Count -gt 5) { $rootLines = $rootLines[0..4] }
        Add-Row 'Root Indicators' (Join-Lines $rootLines)
    }
    else {
        Add-Row 'Root Indicators' 'None detected'
    }
    $debuggable = Get-Prop 'ro.debuggable'
    Add-Row 'Build Debuggable' $(if ($debuggable) { $debuggable } else { 'Unknown' })

    $lockState = 'unknown'
    $lockDisplay = 'Unknown (not exposed to shell on this Android build)'
    $lsd = (Get-Trim $script:LockscreenDisabled).ToLowerInvariant()
    if ($lsd -eq 'true') {
        $lockState = 'disabled'
        $lockDisplay = 'Disabled (no secure lock set)'
    }
    elseif ($lsd -eq 'false') {
        $lockState = 'enabled'
        $lockDisplay = 'Enabled (secure lock set)'
    }
    else {
        $lsSetting = (Get-Trim $script:LockScreenSetting)
        if ($lsSetting -eq '1') {
            $lockState = 'disabled'
            $lockDisplay = 'Disabled (lockscreen.disabled=1)'
        }
        elseif ($lsSetting -eq '0') {
            $lockState = 'enabled'
            $lockDisplay = 'Enabled (lockscreen.disabled=0)'
        }
    }
    Add-Row 'Screen Lock' $lockDisplay

    $admins = @()
    foreach ($l in (Get-Lines $script:DevicePolicy)) {
        foreach ($m in [regex]::Matches($l, 'ComponentInfo\{([^}]*)\}')) {
            $admins += $m.Groups[1].Value
        }
    }
    $admins = @($admins | Sort-Object -Unique)
    if ($admins.Count -gt 0) {
        $showAdmins = $admins
        if ($showAdmins.Count -gt 6) { $showAdmins = $showAdmins[0..5] }
        Add-Row 'Device Admin Apps' "$($admins.Count): $(Join-Lines $showAdmins)"
    }
    else {
        Add-Row 'Device Admin Apps' 'None detected'
    }

    $devOpts = (Get-Trim $script:SettingsDevSettings)
    $adbEnabled = (Get-Trim $script:SettingsAdbEnabled)
    $devDisplay = switch ($devOpts) { '1' { 'Enabled' } '0' { 'Disabled' } default { if ($devOpts) { $devOpts } else { 'Unknown' } } }
    $adbDisplay = switch ($adbEnabled) { '1' { 'Enabled' } '0' { 'Disabled' } default { if ($adbEnabled) { $adbEnabled } else { 'Unknown' } } }
    Add-Row 'Developer Options' $devDisplay
    Add-Row 'USB Debugging (ADB)' $adbDisplay

    $gms = Get-Kv $script:GmsVersion 'versionName'
    if (-not $gms -and $script:GmsVersion -match 'versionName=([^\s]+)') { $gms = $Matches[1] }
    $vending = Get-Kv $script:VendingVersion 'versionName'
    if (-not $vending -and $script:VendingVersion -match 'versionName=([^\s]+)') { $vending = $Matches[1] }
    Add-Row 'Google Play Services' $(if ($gms) { $gms } else { 'Not installed or unavailable' })
    Add-Row 'Google Play Store' $(if ($vending) { $vending } else { 'Not installed or unavailable' })

    Add-Note 'Play Protect status, Google account, and FRP state are not exposed to ADB without signing in; verify on-device.'
    Add-Note 'Sensitive hardware IDs (IMEI/MEID) are intentionally not queried; Android restricts them to privileged apps.'

    $script:BootloaderState = $bootloader
    $script:SelinuxState = $selinux
    $script:BuildTags = $buildTags
    $script:BuildType = $buildType
    $script:PatchAgeDays = $patchAgeDays
    $script:RootFound = $rootFound
    $script:ScreenLockState = $lockState
    $script:DevOptionsState = $devOpts
    $script:AdbEnabledState = $adbEnabled
    $script:AdminCount = $admins.Count
}

# ---------------------------------------------------------------------------
# Section: Display & Hardware
# ---------------------------------------------------------------------------
function Collect-Hardware {
    Add-Section 'Display & Hardware'

    $physSize = ''
    $overSize = ''
    foreach ($l in (Get-Lines $script:WmSize)) {
        $t = $l.Trim()
        if ($t -match '^Physical size:\s*(.+)$') { $physSize = $Matches[1].Trim() }
        if ($t -match '^Override size:\s*(.+)$') { $overSize = $Matches[1].Trim() }
    }
    $physDensity = ''
    $overDensity = ''
    foreach ($l in (Get-Lines $script:WmDensity)) {
        $t = $l.Trim()
        if ($t -match '^Physical density:\s*(.+)$') { $physDensity = $Matches[1].Trim() }
        if ($t -match '^Override density:\s*(.+)$') { $overDensity = $Matches[1].Trim() }
    }

    $resText = if ($physSize) { $physSize } else { 'N/A' }
    if ($overSize) { $resText = "$resText (override: $overSize)" }
    Add-Row 'Screen Resolution' $resText

    $denText = ''
    if ($physDensity) { $denText = "$physDensity dpi" }
    if ($overDensity) { $denText += " (override: $overDensity dpi)" }
    Add-Row 'Screen Density' $denText

    $rates = @()
    foreach ($l in (Get-Lines $script:RefreshRaw)) {
        $m = [regex]::Match($l, 'fps=(\d+)')
        if ($m.Success) {
            $r = $m.Groups[1].Value
            if ($rates -notcontains $r) { $rates += $r }
        }
    }
    $rates = @($rates | Sort-Object { [int]$_ })
    $refreshText = 'N/A (not reported)'
    if ($rates.Count -gt 0) { $refreshText = (($rates -join ', ') + ' Hz') }
    Add-Row 'Refresh Rates' $refreshText

    Add-Row 'Camera' (Get-FeatureLabel @('android.hardware.camera', 'android.hardware.camera.any'))
    Add-Row 'Front Camera' (Get-FeatureLabel @('android.hardware.camera.front'))
    Add-Row 'Camera Flash' (Get-FeatureLabel @('android.hardware.camera.flash'))
    Add-Row 'NFC' (Get-FeatureLabel @('android.hardware.nfc'))
    Add-Row 'Bluetooth LE' (Get-FeatureLabel @('android.hardware.bluetooth_le'))
    Add-Row 'Wi-Fi' (Get-FeatureLabel @('android.hardware.wifi'))
    Add-Row 'Cellular Radio' (Get-FeatureLabel @('android.hardware.telephony', 'android.hardware.telephony.gsm'))
    Add-Row 'GPS' (Get-FeatureLabel @('android.hardware.location.gps'))
    Add-Row 'Fingerprint Sensor' (Get-FeatureLabel @('android.hardware.fingerprint'))
    Add-Row 'USB Host' (Get-FeatureLabel @('android.hardware.usb.host'))
}

# ---------------------------------------------------------------------------
# Section: Network
# ---------------------------------------------------------------------------
function Collect-Network {
    Add-Section 'Network'

    $ssid = ''
    if ($script:WifiStatus -match 'connected to "([^"]+)"') { $ssid = $Matches[1] }
    elseif ($script:WifiStatus -match 'SSID[:=]\s*"?([^",]+)"?') { $ssid = $Matches[1].Trim() }
    $ssid = Get-Trim $ssid
    $ssidUnknown = $false
    if ($ssid -eq '' -or $ssid -match '^(?i)(<unknown ssid>|unknown|<none>|none)$') { $ssid = ''; $ssidUnknown = $true }
    if ($ssid) { Add-Term $ssid }

    $wifiStd = ''
    $wifiRssi = ''
    $wifiLink = ''
    $wifiFreq = ''
    foreach ($f in ($script:WifiStatus -split ',')) {
        $ft = $f.Trim()
        if ($ft -match '^(?:WifiInfo:\s*)?Wi-Fi standard:\s*(.+)$' -and -not $wifiStd) { $wifiStd = $Matches[1].Trim() }
        elseif ($ft -match '^RSSI:\s*(-?\d+)' -and -not $wifiRssi) { $wifiRssi = $Matches[1] }
        elseif ($ft -match '^Link speed:\s*(\d+Mbps)' -and -not $wifiLink) { $wifiLink = $Matches[1] }
        elseif ($ft -match '^Frequency:\s*(\d+MHz)' -and -not $wifiFreq) { $wifiFreq = $Matches[1] }
    }
    $wifiText = ''
    if ($ssid) {
        $wifiText = "Connected to `"$ssid`""
        $wparts = @()
        if ($wifiStd) { $wparts += "Wi-Fi standard $wifiStd" }
        if ($wifiRssi) { $wparts += "RSSI $wifiRssi dBm" }
        if ($wifiLink) { $wparts += "link $wifiLink" }
        if ($wifiFreq) { $wparts += $wifiFreq }
        if ($wparts.Count -gt 0) { $wifiText += " ($($wparts -join ', '))" }
    }
    elseif ($ssidUnknown) { $wifiText = 'Connected (SSID hidden/unknown)' }
    elseif ($script:WifiStatus -match 'Wifi is disabled') { $wifiText = 'Disabled' }
    elseif ($script:WifiStatus -match 'Wifi is enabled') { $wifiText = 'Enabled (not connected)' }
    else { $wifiText = 'N/A (cmd wifi status unavailable)' }
    Add-Row 'Wi-Fi Status' $wifiText

    $wifiIface = ''
    $mWifi = [regex]::Match($script:WifiStatus, '(swlan|wlan|wl)[0-9]+')
    if ($mWifi.Success) { $wifiIface = $mWifi.Value }
    if (-not $wifiIface) {
        foreach ($l in (Get-Lines $script:IpAddr)) {
            $mi = [regex]::Match($l, '^\d+:\s+((?:swlan|wlan|wl)[0-9]+)[:@\s]')
            if ($mi.Success) { $wifiIface = $mi.Groups[1].Value; break }
        }
    }
    if (-not $wifiIface) { $wifiIface = 'wlan0' }
    $wifiMac = ''
    $inWifi = $false
    foreach ($l in (Get-Lines $script:IpAddr)) {
        if ($l -match ('^\d+:\s+' + [regex]::Escape($wifiIface) + '([:@\s]|$)')) { $inWifi = $true; continue }
        if ($inWifi -and $l -match '^\d+:\s+') { $inWifi = $false }
        if ($inWifi -and $l -match 'link/ether\s+([0-9A-Fa-f:]{17})') { $wifiMac = $Matches[1]; break }
    }
    if ($wifiMac) { Add-Term $wifiMac }
    Add-Row 'Wi-Fi MAC Address' $(if ($wifiMac) { $wifiMac } else { 'N/A' })

    $iface = ''
    $ipv4s = @()
    foreach ($l in (Get-Lines $script:IpAddr)) {
        $m = [regex]::Match($l, '^\d+:\s+([^:@\s]+)')
        if ($m.Success) { $iface = $m.Groups[1].Value; continue }
        $m2 = [regex]::Match($l, '^\s+inet\s+(\S+)')
        if ($m2.Success -and $iface -and $iface -ne 'lo') {
            $ipv4s += "${iface}: $($m2.Groups[1].Value)"
        }
    }
    $ipText = Join-Lines $ipv4s
    Add-Row 'IPv4 Addresses' $(if ($ipText) { $ipText } else { 'N/A' })

    $defaultRoute = ''
    foreach ($l in (Get-Lines $script:IpRoute)) {
        $t = ($l.Trim() -replace '\s+', ' ')
        if ($t -match '^default\s') { $defaultRoute = $t; break }
    }
    $routeSource = ''
    if (-not $defaultRoute) {
        foreach ($l in (Get-Lines $script:IpRouteGet)) {
            $t = ($l.Trim() -replace '\s+', ' ')
            if ($t -match ' via ' -and $t -match ' dev ') { $defaultRoute = $t; $routeSource = ' (via route lookup)'; break }
        }
    }
    $gw = ''
    $dev = ''
    if ($defaultRoute) {
        $parts = $defaultRoute -split ' '
        for ($i = 0; $i -lt $parts.Count; $i++) {
            if ($parts[$i] -eq 'via' -and ($i + 1) -lt $parts.Count) { $gw = $parts[$i + 1] }
            if ($parts[$i] -eq 'dev' -and ($i + 1) -lt $parts.Count) { $dev = $parts[$i + 1] }
        }
    }
    if ($gw -or $dev) {
        $gwText = if ($gw) { $gw } else { 'N/A' }
        $devText = if ($dev) { $dev } else { 'N/A' }
        Add-Row 'Default Route' "gateway $gwText, interface $devText$routeSource"
    }
    else {
        Add-Row 'Default Route' 'None (no active default route)'
    }

    $operator = Get-Prop 'gsm.operator.alpha'
    if ($operator -eq 'null') { $operator = '' }
    Add-Row 'Network Operator' $(if ($operator) { $operator } else { 'N/A' })

    $btAddr = (Get-Trim (Invoke-AdbShell @('settings', 'get', 'secure', 'bluetooth_address')))
    if ($btAddr -and $btAddr -ne 'null' -and $btAddr -ne '02:00:00:00:00:00') {
        Add-Term $btAddr
        Add-Row 'Bluetooth MAC Address' $btAddr
    }
    else {
        Add-Row 'Bluetooth MAC Address' 'N/A (restricted on modern Android)'
    }
}

# ---------------------------------------------------------------------------
# Section: Deep Check
# ---------------------------------------------------------------------------
function Collect-Deep {
    Add-Section 'Deep Check'

    $pkgs = Invoke-AdbShell @('pm', 'list', 'packages', '-3')
    $apps = @()
    foreach ($l in (Get-Lines $pkgs)) {
        $t = $l.Trim()
        if ($t.StartsWith('package:')) { $apps += $t.Substring(8) }
    }
    $apps = @($apps | Sort-Object -Unique)
    $appShow = $apps
    $suffix = ''
    if ($appShow.Count -gt 60) {
        $suffix = ", ... (+$($appShow.Count - 60) more)"
        $appShow = $appShow[0..59]
    }
    $appText = "$($apps.Count) installed"
    if ($appShow.Count -gt 0) { $appText += ": $((Join-Lines $appShow))$suffix" }
    Add-Row 'Third-Party Apps' $appText

    $sysCount = (Get-Trim (Invoke-AdbSh 'pm list packages -s | wc -l'))
    Add-Row 'System Packages' $(if ($sysCount) { $sysCount } else { 'N/A' })

    $disabledRaw = Invoke-AdbShell @('pm', 'list', 'packages', '-d')
    $disabled = @()
    foreach ($l in (Get-Lines $disabledRaw)) {
        $t = $l.Trim()
        if ($t.StartsWith('package:')) { $disabled += $t.Substring(8) }
    }
    $disabled = @($disabled | Sort-Object -Unique)
    $disabledShow = $disabled
    $dsuffix = ''
    if ($disabledShow.Count -gt 30) {
        $dsuffix = ", ... (+$($disabledShow.Count - 30) more)"
        $disabledShow = $disabledShow[0..29]
    }
    $disabledText = "$($disabled.Count)"
    if ($disabledShow.Count -gt 0) { $disabledText += ": $((Join-Lines $disabledShow))$dsuffix" }
    Add-Row 'Disabled Packages' $disabledText

    $launcherRaw = Invoke-AdbSh 'cmd package resolve-activity --brief -c android.intent.category.HOME -a android.intent.action.MAIN | tail -n 1'
    $launcher = ''
    foreach ($l in (Get-Lines $launcherRaw)) {
        if ($l.Trim().Length -gt 0) { $launcher = $l.Trim() }
    }
    Add-Row 'Default Launcher' $(if ($launcher) { $launcher } else { 'N/A' })

    $accessRaw = (Get-Trim (Invoke-AdbShell @('settings', 'get', 'secure', 'enabled_accessibility_services')))
    if (-not $accessRaw -or $accessRaw -eq 'null') {
        Add-Row 'Accessibility Services' 'None'
    }
    else {
        $accessItems = @($accessRaw -split ':' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        Add-Row 'Accessibility Services' (Join-Lines $accessItems)
    }

    $sensorsRaw = Invoke-AdbSh "dumpsys sensorservice | grep -oE 'android\.sensor\.[a-z0-9_]+' | sort -u | head -n 30"
    $sensors = @()
    foreach ($l in (Get-Lines $sensorsRaw)) {
        $t = $l.Trim()
        if ($t.StartsWith('android.sensor.')) {
            $sensors += ($t.Substring(15) -replace '_', ' ')
        }
    }
    $sensors = @($sensors | Sort-Object -Unique)
    $sensorText = Join-Lines $sensors
    if (-not $sensorText) { $sensorText = 'N/A (not exposed)' }
    Add-Row 'Sensors' $sensorText
}

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
function Add-Finding {
    param([string]$Level, [string]$Text)
    $script:SummaryFindings += "[$Level] $Text"
    if ($Level -eq 'ISSUE') { $script:SummaryIssues++ }
    elseif ($Level -eq 'WARN') { $script:SummaryWarnings++ }
}

function Build-Summary {
    if ($script:BatHealth -and $script:BatHealth -ne 'Good' -and $script:BatHealth -ne 'Unknown') {
        Add-Finding 'ISSUE' "Battery health reported as '$($script:BatHealth)'"
    }
    if ($script:BatTempC -ne '' -and [double]$script:BatTempC -gt 45) {
        Add-Finding 'WARN' "Battery temperature is high ($($script:BatTempC) C)"
    }
    if ($script:BatWearNum -ne '' -and $script:BatWearNum -match '^\d+(\.\d+)?$') {
        $wearVal = [double]$script:BatWearNum
        if ($wearVal -ge 35) {
            Add-Finding 'ISSUE' "Battery wear is $($script:BatWearNum)% (>= 35%)"
        }
        elseif ($wearVal -ge 20) {
            Add-Finding 'WARN' "Battery wear is $($script:BatWearNum)% (>= 20%)"
        }
    }

    if ($script:FreePct -match '^\d+$') {
        $fp = [int]$script:FreePct
        if ($fp -lt 5) { Add-Finding 'ISSUE' "Storage almost full ($fp% free)" }
        elseif ($fp -lt 10) { Add-Finding 'WARN' "Storage low ($fp% free)" }
    }

    switch ($script:BootloaderState) {
        'Locked' { }
        'Locked (custom key)' { Add-Finding 'WARN' 'Bootloader is locked with a custom signing key (non-stock firmware?)' }
        'Unlocked' { Add-Finding 'WARN' 'Bootloader is Unlocked (verified boot not stock-secure; data can be wiped/reflashed)' }
        default { Add-Finding 'WARN' 'Bootloader state could not be determined' }
    }
    if ($script:SelinuxState -eq 'Permissive' -or $script:SelinuxState -eq 'Disabled') {
        Add-Finding 'WARN' "SELinux is $($script:SelinuxState)"
    }
    if ("$($script:EncryptionState)".ToLowerInvariant() -eq 'unencrypted') {
        Add-Finding 'ISSUE' 'Device storage reports as not encrypted'
    }
    if ($script:BuildTags -and $script:BuildTags -ne 'release-keys') {
        Add-Finding 'WARN' "Build tags are '$($script:BuildTags)' (not release-keys)"
    }
    if ($script:BuildType -and $script:BuildType -ne 'user') {
        Add-Finding 'WARN' "Build type is '$($script:BuildType)' (not user build)"
    }
    if ($script:RootFound -eq 1) {
        Add-Finding 'WARN' "Root indicators detected ($($script:RootCheck -replace "`r?`n", ', '))"
    }
    if ($script:PatchAgeDays -ne '') {
        if ([int]$script:PatchAgeDays -gt 730) {
            Add-Finding 'ISSUE' "Security patch is $($script:PatchAgeDays) days old (> 2 years)"
        }
        elseif ([int]$script:PatchAgeDays -gt 365) {
            Add-Finding 'WARN' "Security patch is $($script:PatchAgeDays) days old (> 1 year)"
        }
    }
    if ($script:ScreenLockState -eq 'disabled') {
        Add-Finding 'WARN' 'Screen lock appears disabled (no secure lock set)'
    }
    if ($script:DevOptionsState -eq '1') { Add-Finding 'INFO' 'Developer options are enabled' }
    if ($script:AdbEnabledState -eq '1') { Add-Finding 'INFO' 'USB debugging (ADB) is enabled; turn it off when not needed' }
    if ($script:AdminCount -gt 0) {
        Add-Finding 'INFO' "Device administrator app(s) active: $($script:AdminCount) (review in Settings > Security)"
    }

    $verdict = 'LOOKS HEALTHY'
    if ($script:SummaryIssues -gt 0) { $verdict = 'ATTENTION NEEDED' }
    elseif ($script:SummaryWarnings -gt 0) { $verdict = 'REVIEW' }
    $script:Verdict = $verdict

    Add-Section 'Summary'
    Add-Row 'Overall Verdict' $verdict
    Add-Row 'Issues' "$($script:SummaryIssues)"
    Add-Row 'Warnings' "$($script:SummaryWarnings)"
    if ($script:SummaryFindings.Count -eq 0) {
        Add-Row 'Findings' "No issues or warnings detected by droidwild's checks."
    }
    else {
        foreach ($f in $script:SummaryFindings) { Add-Row 'Finding' $f }
    }
    $mfr = if ($script:Manufacturer) { $script:Manufacturer } else { 'Unknown' }
    $mdl = if ($script:Model) { $script:Model } else { '' }
    $andText = ''
    if ($script:AndroidVersion) {
        $apiText = if ($script:ApiLevel) { $script:ApiLevel } else { '?' }
        $andText = " (Android $($script:AndroidVersion), API $apiText)"
    }
    Add-Row 'Device' "$mfr $mdl$andText"
    $batT = if ($script:BatTempC -ne '') { $script:BatTempC } else { 'N/A' }
    $wearDisp = if ($script:BatWearNum -ne '') { "$($script:BatWearNum)%" } else { 'N/A' }
    $cyclesDisp = if ($script:BatCycles) { $script:BatCycles } else { 'N/A' }
    Add-Row 'Battery' "Health: $(if ($script:BatHealth) { $script:BatHealth } else { 'N/A' }), Wear: $wearDisp, Cycles: $cyclesDisp, Temp: $batT C"
    Add-Row 'Storage' "$(if ($script:FreePct -ne '') { $script:FreePct } else { 'N/A' })% free"
    $bl = if ($script:BootloaderState) { $script:BootloaderState } else { 'Unknown' }
    $se = if ($script:SelinuxState) { $script:SelinuxState } else { 'Unknown' }
    $pat = if ($script:SecurityPatch) { $script:SecurityPatch } else { 'Unknown' }
    $sl = if ($script:ScreenLockState) { $script:ScreenLockState } else { 'unknown' }
    Add-Row 'Security' "Bootloader: $bl, SELinux: $se, Patch: $pat, Screen lock: $sl"
    Add-Note 'This is a read-only health and configuration snapshot pulled over ADB, not a hardware stress test or a guarantee.'
    Add-Note 'Crashes/stability logs on modern Android are not readable via ADB without root; inspect the device directly if needed.'
}

# ---------------------------------------------------------------------------
# Redaction
# ---------------------------------------------------------------------------
function Protect-Line {
    param([string]$Text, [bool]$AllowIp = $true)
    $s = $Text
    foreach ($t in $script:RedactTerms) {
        if (-not $t) { continue }
        $pattern = '(?<![A-Za-z0-9_])' + [regex]::Escape($t) + '(?![A-Za-z0-9_])'
        $s = [regex]::Replace($s, $pattern, '[REDACTED]')
    }
    $s = [regex]::Replace($s, '\b[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\b', '[REDACTED-UUID]')
    $s = [regex]::Replace($s, '\b(?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}\b', '[REDACTED-MAC]')
    if ($AllowIp) {
        $s = [regex]::Replace($s, '(?<![A-Za-z0-9_:])::ffff:(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![A-Za-z0-9_:])', '[REDACTED-IP]', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        $s = [regex]::Replace($s, '(?<![0-9A-Za-z._-])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![0-9A-Za-z._-])', '[REDACTED-IP]')
        $s = [regex]::Replace($s, '(?<![A-Za-z0-9_:])(?:(?:[0-9A-Fa-f]{1,4}:){7}[0-9A-Fa-f]{1,4}|(?:[0-9A-Fa-f]{1,4}:){1,7}:|(?:[0-9A-Fa-f]{1,4}:){1,6}:[0-9A-Fa-f]{1,4}|(?:[0-9A-Fa-f]{1,4}:){1,5}(?::[0-9A-Fa-f]{1,4}){1,2}|(?:[0-9A-Fa-f]{1,4}:){1,4}(?::[0-9A-Fa-f]{1,4}){1,3}|(?:[0-9A-Fa-f]{1,4}:){1,3}(?::[0-9A-Fa-f]{1,4}){1,4}|(?:[0-9A-Fa-f]{1,4}:){1,2}(?::[0-9A-Fa-f]{1,4}){1,5}|[0-9A-Fa-f]{1,4}:(?:(?::[0-9A-Fa-f]{1,4}){1,6})|:(?:(?::[0-9A-Fa-f]{1,4}){1,7}))(?![0-9A-Fa-f:])', '[REDACTED-IP]')
    }
    return $s
}

function Apply-Redaction {
    if (-not $Redact) { return }
    $script:RedactTerms = @($script:RedactTerms | Sort-Object -Property @{ Expression = { $_.Length } } -Descending)
    for ($i = 0; $i -lt $script:RecValue.Count; $i++) {
        $allowIp = $true
        $label = [string]$script:RecLabel[$i]
        if ($label -match '(?i)\b(?:version|firmware|revision|build|kernel|driver|model|bundle|hardware|serial|os|culture|locale)\b') { $allowIp = $false }
        $script:RecValue[$i] = Protect-Line $script:RecValue[$i] $allowIp
    }
}

# ---------------------------------------------------------------------------
# Benchmark / test suite (storage, RAM, CPU stress)
# ---------------------------------------------------------------------------
function Convert-StorageSizeToMB {
    param([string]$Value)
    $v = Get-Trim $Value
    $raw = ''
    $mult = 1
    if ($v -match '^(?i)(\d+)\s*([GM])$') {
        $raw = $Matches[1]
        if ($Matches[2] -ieq 'G') { $mult = 1024 }
    }
    elseif ($v -match '^\d+$') {
        $raw = $v
    }
    else {
        Fail "--storage-size / -StorageSize must look like 2G, 2048M or 2048 (MiB)"
    }
    if ($raw.Length -gt 7) { Fail '-StorageSize must be between 64 MiB and 16384 MiB' }
    [int64]$num = 0
    if (-not [int64]::TryParse($raw, [ref]$num)) { Fail "--storage-size / -StorageSize must look like 2G, 2048M or 2048 (MiB)" }
    [int64]$scaled = $num * [int64]$mult
    if ($scaled -lt 64 -or $scaled -gt 16384) { Fail '-StorageSize must be between 64 MiB and 16384 MiB' }
    return [int]$scaled
}

function ConvertTo-MbSizeText {
    param([int]$Mb)
    return "$Mb MiB ($(Format-Num ($Mb / 1024.0) '0.0') GiB)"
}

function Get-ScoreFromMetric {
    param([double]$Metric, [double]$Floor, [double]$Cap)
    if ($Metric -le 0 -or $Floor -le 0 -or $Cap -le $Floor) { return 0 }
    $s = 100.0 * [Math]::Log($Metric / $Floor) / [Math]::Log($Cap / $Floor)
    if ($s -lt 0) { $s = 0 }
    if ($s -gt 100) { $s = 100 }
    return [int][Math]::Round($s)
}

function Get-ScoreLabel {
    param([int]$Score)
    if ($Score -ge 85) { return 'Excellent' }
    if ($Score -ge 70) { return 'Very Good' }
    if ($Score -ge 55) { return 'Good' }
    if ($Score -ge 40) { return 'Average' }
    if ($Score -ge 25) { return 'Below Average' }
    return 'Bad'
}

function Get-ScoreText {
    param([int]$Score)
    return "$Score / 100 ($(Get-ScoreLabel $Score))"
}

function Get-AndroidCpuCores {
    $n = 0
    foreach ($l in (Get-Lines $script:CpuPresent)) {
        if ($l.Trim() -match '^cpu[0-9]+$') { $n++ }
    }
    if ($n -eq 0) {
        foreach ($l in (Get-Lines $script:Cpuinfo)) {
            if ($l -match '^processor\s*:') { $n++ }
        }
    }
    if ($n -eq 0) { $n = 1 }
    return $n
}

function Remove-BenchAdbFile {
    if ($script:BenchAdbPids) {
        try {
            $pcmd = 'for p in $(cat ' + $script:BenchAdbPids + ' 2>/dev/null); do kill -9 $p 2>/dev/null; done; rm -f ' + $script:BenchAdbPids
            Invoke-AdbSh $pcmd -TimeoutSec 10 | Out-Null
        }
        catch { }
        $script:BenchAdbPids = ''
    }
    if ($script:BenchAdbFile) {
        try { Invoke-AdbSh "rm -f $($script:BenchAdbFile)" -TimeoutSec 30 | Out-Null } catch { }
        $script:BenchAdbFile = ''
    }
}

function Get-RemoteSpanSeconds {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return -1.0 }
    $line = ''
    foreach ($l in (Get-Lines $Text)) {
        $t = $l.Trim()
        if ($t) { $line = $t }
    }
    $m = [regex]::Match($line, '^(\d+(?:\.\d+)?)\|(\d+(?:\.\d+)?)$')
    if (-not $m.Success) { return -1.0 }
    $a = [double]::Parse($m.Groups[1].Value, [System.Globalization.CultureInfo]::InvariantCulture)
    $b = [double]::Parse($m.Groups[2].Value, [System.Globalization.CultureInfo]::InvariantCulture)
    $d = $b - $a
    if ($d -le 0.000001) { $d = 0.000001 }
    return $d
}

function Invoke-AndroidHashBench {
    param([string]$Algo, [int]$Cores, [int]$PerCoreMB = 64)
    $cmd = 'read a _ < /proc/uptime; i=0; while [ $i -lt ' + $Cores + ' ]; do (dd if=/dev/zero bs=1048576 count=' + $PerCoreMB + ' 2>/dev/null | ' + $Algo + ' > /dev/null) & i=$((i+1)); done; wait; read b _ < /proc/uptime; echo "$a|$b"'
    $out = ''
    try { $out = Invoke-AdbSh $cmd -TimeoutSec 300 } catch { $out = '' }
    $sec = Get-RemoteSpanSeconds $out
    if ($sec -le 0) { return "0|0.000|$Algo" }
    $totalMb = $Cores * $PerCoreMB
    $metric = [Math]::Round(($totalMb * 1048576.0 / 1000000.0) / $sec)
    return "$metric|$(Format-Num $sec '0.000')|$Algo"
}

function Get-StorageTypeLabel {
    switch ($script:StorageType) {
        'hdd' { return 'HDD (hard disk drive)' }
        'emmc' { return 'eMMC (embedded flash)' }
        'ufs' { return 'UFS (Universal Flash Storage)' }
        'nvme' { return 'NVMe SSD' }
        default { return "Other/unknown ($(if ($script:StorageType) { $script:StorageType } else { 'unknown' }))" }
    }
}

function Get-StorageTypeDefaultMB {
    switch ($script:StorageType) {
        'hdd' { return 256 }
        'emmc' { return 1024 }
        'ufs' { return 3072 }
        'nvme' { return 5120 }
        default { return 0 }
    }
}

function Invoke-AndroidOtherStorageProbe {
    $probe = "/data/local/tmp/droidwild-size-probe-$PID.bin"
    $script:BenchAdbFile = $probe
    $out = ''
    $sizeText = ''
    try {
        $cmd = 'read a _ < /proc/uptime; dd if=/dev/zero of=' + $probe + ' bs=1048576 count=64 2>/dev/null; sync; read b _ < /proc/uptime; echo "$a|$b"'
        $out = Invoke-AdbSh $cmd -TimeoutSec 180
        $sizeText = Get-Trim (Invoke-AdbSh ("wc -c < " + $probe + " 2>/dev/null") -TimeoutSec 30)
    }
    catch { }
    try { Invoke-AdbSh "rm -f $probe" -TimeoutSec 30 | Out-Null } catch { }
    $script:BenchAdbFile = ''
    $sec = Get-RemoteSpanSeconds $out
    if ($sizeText -ne '67108864' -or $sec -le 0) { return "0|0.000" }
    $mbs = [Math]::Round((64.0 * 1048576.0 / 1000000.0) / $sec)
    return "$mbs|$(Format-Num $sec '0.000')"
}

function Resolve-StorageTestSize {
    if (-not $script:StorageSizeAuto) {
        $script:ResolvedSizeMB = [int]$script:StorageTestMB
        $script:StorageSizeRule = "manual override (-StorageSize $($script:ResolvedSizeMB) MiB)"
        $script:StorageSizeProbe = ''
        return
    }
    $type = $script:StorageType
    if (-not $type) { $type = 'other' }
    $defaultMb = Get-StorageTypeDefaultMB
    if ($defaultMb -gt 0) {
        $script:ResolvedSizeMB = [int]$defaultMb
        $script:StorageSizeRule = "auto by storage type: $(Get-StorageTypeLabel) -> $defaultMb MiB"
        $script:StorageSizeProbe = ''
        return
    }
    $probeOut = Invoke-AndroidOtherStorageProbe
    $parts = $probeOut -split '\|'
    $probeMbs = if ($parts.Count -ge 1) { $parts[0] } else { '0' }
    $chosen = 1024
    if ($probeMbs -match '^\d+$' -and [int]$probeMbs -gt 0) {
        $pm = [int]$probeMbs
        if ($pm -lt 80) { $chosen = 256 }
        elseif ($pm -lt 250) { $chosen = 1024 }
        elseif ($pm -lt 700) { $chosen = 3072 }
        else { $chosen = 5120 }
        $script:StorageSizeRule = "auto by probe (other storage): write probe $probeMbs MB/s -> $chosen MiB (fast storage gets a larger file)"
        $script:StorageSizeProbe = "$probeMbs MB/s write probe; probe file deleted"
    }
    else {
        $script:StorageSizeRule = "auto fallback (other storage): probe failed -> $chosen MiB"
        $script:StorageSizeProbe = 'probe failed'
    }
    $script:ResolvedSizeMB = $chosen
}

function Invoke-StorageTest {
    Add-Section 'Storage Speed Test'

    $dfLine = ''
    foreach ($l in (Get-Lines $script:DfData)) {
        $t = $l.Trim()
        if ($t.Length -gt 0) {
            $parts = $t -split '\s+'
            if ($parts.Count -ge 5) { $dfLine = $t }
        }
    }
    $availK = 0
    if ($dfLine) {
        $parts = $dfLine -split '\s+'
        $n = $parts.Count
        if ($parts[$n - 3] -match '^\d+$') { $availK = [int64]$parts[$n - 3] }
    }
    $typeNorm = if ($script:StorageType) { ([string]$script:StorageType).ToLowerInvariant() } else { 'other' }
    $typeKnown = @('hdd', 'emmc', 'ufs', 'nvme') -contains $typeNorm
    $overrideGiven = -not $script:StorageSizeAuto
    $skipProbe = ((-not $typeKnown) -and (-not $overrideGiven) -and ($availK -lt 131072))
    $sizeMb = 0
    if (-not $skipProbe) {
        Resolve-StorageTestSize
        $sizeMb = [int]$script:ResolvedSizeMB
    }

    Add-Row 'Storage Type' (Get-StorageTypeLabel)
    Add-Row 'Drive Model' $(if ($script:StorageModel) { $script:StorageModel } else { 'N/A' })
    Add-Row 'Drive Serial' $(if ($script:StorageSerial) { $script:StorageSerial } else { 'N/A' })
    Add-Row 'NAND Maker' $(if ($script:StorageNand) { $script:StorageNand } else { 'N/A (not exposed)' })
    Add-Row 'Drive Controller' $(if ($script:StorageController) { $script:StorageController } else { 'N/A' })
    Add-Row 'Target' '/data/local/tmp'
    if ($skipProbe) {
        Add-Row 'Status' "Skipped: not enough free space for 64 MiB size probe (need at least 128 MiB free, have $([int]($availK / 1024)) MiB)"
        Add-Note 'No probe or temporary file was created on the phone.'
        $script:BenchStorageScore = ''
        $script:BenchStorageMetric = ''
        return
    }
    Add-Row 'Test Size' (ConvertTo-MbSizeText $sizeMb)
    Add-Row 'Size Rule' $(if ($script:StorageSizeRule) { $script:StorageSizeRule } else { 'auto' })
    if ($script:StorageSizeProbe) { Add-Row 'Size Probe' $script:StorageSizeProbe }
    $needK = [int64]$sizeMb * 1024 + 524288

    if ($availK -lt $needK) {
        Add-Row 'Status' "Skipped: not enough free space on /data (need $([int]($needK / 1024)) MiB free, have $([int]($availK / 1024)) MiB)"
        Add-Note 'No temporary file was created on the phone.'
        $script:BenchStorageScore = ''
        $script:BenchStorageMetric = ''
        return
    }

    $remotePath = "/data/local/tmp/droidwild-storage-test-$PID.bin"
    $script:BenchAdbFile = $remotePath
    $expectedBytes = [int64]$sizeMb * 1048576
    $writeOk = $false
    $readOk = $false
    $wmbs = ''
    $rmbs = ''

    try {
        $wout = ''
        $sizeText = ''
        try {
            $wcmd = 'read a _ < /proc/uptime; dd if=/dev/zero of=' + $remotePath + ' bs=1048576 count=' + $sizeMb + ' 2>/dev/null; sync; read b _ < /proc/uptime; echo "$a|$b"'
            $wout = Invoke-AdbSh $wcmd -TimeoutSec 900
            $sizeText = Get-Trim (Invoke-AdbSh ("wc -c < " + $remotePath + " 2>/dev/null") -TimeoutSec 30)
        }
        catch { }
        $wsec = Get-RemoteSpanSeconds $wout
        if ($sizeText -eq "$expectedBytes" -and $wsec -gt 0) {
            $writeOk = $true
            $wsecs = Format-Num $wsec '0.000'
            $wmbs = [Math]::Round(($expectedBytes / 1000000.0) / $wsec, 0).ToString([System.Globalization.CultureInfo]::InvariantCulture)
            Add-Row 'Write Speed' "$wmbs MB/s ($wsecs s, dd + sync, $sizeText bytes verified)"
        }
        else {
            $haveBytes = if ($sizeText) { $sizeText } else { '0' }
            Add-Row 'Write Speed' "Failed (incomplete temp file on /data/local/tmp: $haveBytes of $expectedBytes bytes)"
        }

        if ($writeOk) {
            $rout = ''
            try {
                $rcmd = 'read a _ < /proc/uptime; dd if=' + $remotePath + ' of=/dev/null bs=1048576 count=' + $sizeMb + ' 2>/dev/null; read b _ < /proc/uptime; echo "$a|$b"'
                $rout = Invoke-AdbSh $rcmd -TimeoutSec 900
            }
            catch { }
            $rsec = Get-RemoteSpanSeconds $rout
            if ($rsec -gt 0) {
                $readOk = $true
                $rsecs = Format-Num $rsec '0.000'
                $rmbs = [Math]::Round(($expectedBytes / 1000000.0) / $rsec, 0).ToString([System.Globalization.CultureInfo]::InvariantCulture)
                Add-Row 'Read Speed' "$rmbs MB/s ($rsecs s, dd read; may include page cache)"
            }
            else {
                Add-Row 'Read Speed' 'Failed (could not measure read time on device)'
            }
        }
        else {
            Add-Row 'Read Speed' 'Skipped (write failed)'
        }
    }
    finally {
        Remove-BenchAdbFile
    }

    if ($writeOk -and $readOk -and ($wmbs -match '^\d+$') -and ($rmbs -match '^\d+$')) {
        $metric = [int][Math]::Round([Math]::Sqrt([double]$rmbs * [double]$wmbs))
        $score = Get-ScoreFromMetric $metric $script:StorageScoreFloor $script:StorageScoreCap
        $script:BenchStorageMetric = "$metric"
        $script:BenchStorageScore = "$score"
        Add-Row 'Storage Metric' "$metric MB/s (geometric mean of read/write)"
        Add-Row 'Storage Score' (Get-ScoreText $score)
    }
    else {
        Add-Row 'Storage Score' 'N/A (write or read pass failed)'
        $script:BenchStorageScore = ''
        $script:BenchStorageMetric = ''
    }

    Add-Row 'I/O Mode' 'dd in /data/local/tmp; temp file deleted after test'
    Add-Note 'Android shell dd has no direct-I/O flag here; page cache may inflate read speed, so write speed is usually the more reliable number.'
    Add-Note "Run 'dw --deep' for storage capacity, encryption and disk-free details."
}

function Invoke-RamTest {
    Add-Section 'RAM Test'

    $memTotal = 0
    $memAvail = 0
    $swapTotal = 0
    $swapFree = 0
    foreach ($l in (Get-Lines $script:Meminfo)) {
        $t = $l.Trim()
        if ($t -match '^MemTotal:\s+(\d+)\s+kB') { $memTotal = [int64]$Matches[1] }
        if ($t -match '^MemAvailable:\s+(\d+)\s+kB') { $memAvail = [int64]$Matches[1] }
        if ($t -match '^SwapTotal:\s+(\d+)\s+kB') { $swapTotal = [int64]$Matches[1] }
        if ($t -match '^SwapFree:\s+(\d+)\s+kB') { $swapFree = [int64]$Matches[1] }
    }
    if ($memAvail -eq 0) {
        foreach ($l in (Get-Lines $script:Meminfo)) {
            $t = $l.Trim()
            if ($t -match '^MemFree:\s+(\d+)\s+kB') { $memAvail = [int64]$Matches[1] }
        }
    }
    $memText = 'N/A'
    if ($memTotal -gt 0) {
        if ($memAvail -gt 0) {
            $memText = "$(Format-Num ($memTotal / 1048576.0)) GB total, $(Format-Num ($memAvail / 1048576.0)) GB available ($(Format-Num ($memAvail / $memTotal * 100) '0')%)"
        }
        else {
            $memText = "$(Format-Num ($memTotal / 1048576.0)) GB total"
        }
    }
    $availText = if ($memAvail -gt 0) { "$(Format-Num ($memAvail / 1048576.0)) GB" } else { 'N/A' }
    $swapText = 'N/A'
    if ($swapTotal -gt 0 -and $swapFree -ge 0) {
        $swapText = "$(Format-Num (($swapTotal - $swapFree) / 1024.0) '0') MB used of $(Format-Num ($swapTotal / 1024.0) '0') MB ($(Format-Num ($swapFree / $swapTotal * 100) '0')% free)"
    }

    Add-Row 'Total RAM' $memText
    Add-Row 'Memory Available' $availText
    Add-Row 'Swap / ZRAM' $swapText

    $out = ''
    try { $out = Invoke-AdbSh 'read a _ < /proc/uptime; dd if=/dev/zero of=/dev/null bs=1048576 count=512 2>/dev/null; read b _ < /proc/uptime; echo "$a|$b"' -TimeoutSec 180 } catch { $out = '' }
    $sec = Get-RemoteSpanSeconds $out
    $metric = 0
    if ($sec -gt 0) {
        $metric = [int][Math]::Round((512.0 * 1048576.0 / 1000000.0) / $sec)
    }
    if ($metric -gt 0) {
        Add-Row 'Memory Copy Bandwidth' "$metric MB/s (512 MiB dd zero->null proxy, on-device timed $(Format-Num $sec '0.000')s)"
        Add-Row 'Integrity Pattern Check' 'Skipped (requires root or an on-device app; not installed per policy)'
        $score = Get-ScoreFromMetric $metric $script:RamScoreFloor $script:RamScoreCap
        $script:BenchRamMetric = "$metric"
        $script:BenchRamScore = "$score"
        Add-Row 'RAM Metric' "$metric MB/s (copy bandwidth proxy)"
        Add-Row 'RAM Score' (Get-ScoreText $score)
    }
    else {
        Add-Row 'Memory Copy Bandwidth' 'Failed'
        Add-Row 'Integrity Pattern Check' 'Skipped'
        $script:BenchRamScore = ''
        $script:BenchRamMetric = ''
    }
    Add-Note 'RAM integrity/memory-retention testing needs root or a sideloaded app; skipped without installing anything.'
    Add-Note "Use 'dw --deep' for RAM total, available memory and storage; restart apps if available RAM stays very low."
}

function Invoke-CpuStressTest {
    Add-Section 'CPU Stress Test'

    $cores = Get-AndroidCpuCores
    $algo = ''
    $preMbs = ''
    $preOut = ''
    foreach ($cand in @('sha256sum', 'md5sum', 'cksum')) {
        $preOut = Invoke-AndroidHashBench $cand $cores 64
        $parts = $preOut -split '\|'
        if ($parts.Count -ge 1 -and $parts[0] -match '^\d+$' -and [int]$parts[0] -gt 0) {
            $algo = $cand
            $preMbs = $parts[0]
            break
        }
    }

    if (-not $algo) {
        Add-Row 'Status' 'Skipped: could not run a CPU hash benchmark (sha256sum/md5sum/cksum unavailable)'
        Add-Note 'CPU benchmark uses Android shell built-ins only; no app installed.'
        $script:BenchCpuScore = ''
        $script:BenchCpuMetric = ''
        return
    }

    $preBatt = Invoke-AdbShell @('dumpsys', 'battery')
    $tempBefore = Get-Kv $preBatt 'temperature'
    $tempBeforeC = 'N/A'
    if ($tempBefore -match '^-?\d+$') { $tempBeforeC = Format-Num ([double]$tempBefore / 10.0) '0.0' }

    $stressPids = "/data/local/tmp/droidwild-stress-$PID.pids"
    $script:BenchAdbPids = $stressPids
    $stressCmd = 'pf=' + $stressPids + '; : > $pf; trap ''for p in $(cat $pf 2>/dev/null); do kill -9 $p 2>/dev/null; done; rm -f $pf'' EXIT HUP INT TERM; i=0; while [ $i -lt ' + $cores + ' ]; do (while :; do :; done) & echo $! >> $pf; i=$((i+1)); done; sleep ' + $script:StressSeconds + '; for p in $(cat $pf 2>/dev/null); do kill -9 $p 2>/dev/null; done; rm -f $pf; trap - EXIT HUP INT TERM; wait 2>/dev/null'
    try { Invoke-AdbSh $stressCmd -TimeoutSec ($script:StressSeconds + 60) | Out-Null } catch { }
    $script:BenchAdbPids = ''

    $postBatt = Invoke-AdbShell @('dumpsys', 'battery')
    $tempAfter = Get-Kv $postBatt 'temperature'
    $tempAfterC = 'N/A'
    if ($tempAfter -match '^-?\d+$') { $tempAfterC = Format-Num ([double]$tempAfter / 10.0) '0.0' }

    $postOut = Invoke-AndroidHashBench $algo $cores 64
    $postParts = $postOut -split '\|'
    $postMbs = if ($postParts.Count -ge 1 -and $postParts[0] -match '^\d+$' -and [int]$postParts[0] -gt 0) { $postParts[0] } else { '' }

    Add-Row 'CPU Cores Used' "$cores"
    Add-Row 'Stress Duration' "$($script:StressSeconds) s all-core busy loops"
    Add-Row 'CPU Hash Benchmark' "$($algo.ToUpperInvariant()) across $cores cores ($cores x 64 MiB streaming)"
    Add-Row 'Throughput' "$preMbs MB/s hashed (total across $cores cores)"
    $postDisplay = if ($postMbs) { $postMbs } else { 'Failed' }
    Add-Row 'Before / After Stress' "$preMbs / $postDisplay MB/s"
    $stability = 'N/A'
    if ($preMbs -match '^\d+$' -and [int]$preMbs -gt 0) {
        if ($postMbs -match '^\d+$' -and [int]$postMbs -gt 0) {
            $pct = [int][Math]::Round([double]$postMbs / [double]$preMbs * 100)
            if ($pct -lt 80) { $stability = "Throttled (after/before $pct%)" }
            elseif ($pct -lt 90) { $stability = "Slight drop (after/before $pct%)" }
            else { $stability = "Stable (after/before $pct%)" }
        }
        else {
            $stability = 'N/A (post-stress benchmark failed)'
        }
    }
    Add-Row 'Thermal Stability' $stability
    Add-Row 'Battery Temp Before/After' "$tempBeforeC C -> $tempAfterC C"

    $cpuFloor = $script:CpuScoreFloor
    $cpuCap = $script:CpuScoreCap
    switch ($algo) {
        'md5sum' { $cpuFloor = 150; $cpuCap = 150000 }
        'cksum' { $cpuFloor = 300; $cpuCap = 300000 }
    }
    $score = Get-ScoreFromMetric ([double]$preMbs) $cpuFloor $cpuCap
    $script:BenchCpuMetric = "$preMbs"
    $script:BenchCpuScore = "$score"
    Add-Row 'CPU Metric' "$preMbs MB/s hashed (total all-core)"
    Add-Row 'CPU Score' (Get-ScoreText $score)
    Add-Row 'GPU Stress Test' 'Skipped (no on-device app/root required; GPU not tested)'
    Add-Note "CPU stress spawns one busy loop per core for $($script:StressSeconds)s, then re-runs the hash benchmark to detect throttling."
    Add-Note 'Battery temperature is a proxy; SoC thermal zones are generally not readable via ADB without root.'
}

function Invoke-BenchmarkSuite {
    if ($script:DoStorageTest) { Invoke-StorageTest }
    if ($script:DoRamTest) { Invoke-RamTest }
    if ($script:DoCpuTest) { Invoke-CpuStressTest }
    Remove-BenchAdbFile
}

function Build-BenchmarkSummary {
    Add-Section 'Scorecard'

    $haveAll = $true
    if ($script:BenchStorageScore) { Add-Row 'Storage Score' (Get-ScoreText ([int]$script:BenchStorageScore)) }
    else { Add-Row 'Storage Score' 'Not run'; $haveAll = $false }
    if ($script:BenchRamScore) { Add-Row 'RAM Score' (Get-ScoreText ([int]$script:BenchRamScore)) }
    else { Add-Row 'RAM Score' 'Not run'; $haveAll = $false }
    if ($script:BenchCpuScore) { Add-Row 'CPU Score' (Get-ScoreText ([int]$script:BenchCpuScore)) }
    else { Add-Row 'CPU Score' 'Not run'; $haveAll = $false }

    if ($haveAll) {
        $v = 0.40 * [double]$script:BenchStorageScore + 0.25 * [double]$script:BenchRamScore + 0.35 * [double]$script:BenchCpuScore
        if ($v -lt 0) { $v = 0 }
        if ($v -gt 100) { $v = 100 }
        $overall = [int][Math]::Round($v)
        $script:BenchOverallScore = "$overall"
        $script:Verdict = "$(Get-ScoreLabel $overall) ($overall/100)"
        Add-Row 'Overall Device Score' (Get-ScoreText $overall)
    }
    else {
        $script:BenchOverallScore = ''
        $single = ''
        if ($script:BenchStorageScore) { $single = $script:BenchStorageScore }
        elseif ($script:BenchRamScore) { $single = $script:BenchRamScore }
        elseif ($script:BenchCpuScore) { $single = $script:BenchCpuScore }
        if ($single) { $script:Verdict = "$(Get-ScoreLabel ([int]$single)) ($single/100 test score)" }
        else { $script:Verdict = 'Tests Skipped' }
        Add-Row 'Overall Device Score' 'Not calculated (run -Benchmark to run all three tests)'
    }

    $mfr = Get-Prop 'ro.product.manufacturer'
    $mdl = Get-Prop 'ro.product.model'
    if (-not $mfr) { $mfr = 'Unknown' }
    Add-Row 'Device' "$mfr $mdl"
    Add-Row 'GPU Stress Test' 'Skipped (not included; no app/root install required)'
    Add-Row 'Score Scale' '85-100 Excellent | 70-84 Very Good | 55-69 Good | 40-54 Average | 25-39 Below Average | 0-24 Bad'
    Add-Row 'Reference Scores' 'MacBook Air M2 (8 GB): 57 (Good) | Samsung Galaxy S20 5G (Android 16): 42 (Average)'
    Add-Note 'The score is a relative index calibrated against the reference devices; compare devices using the same flags/tool.'
    Add-Note 'Additional checks that help: dw --deep for bootloader, patch age, storage, battery health and sensors; run benchmark while charging to spot thermal throttling.'
}

# ---------------------------------------------------------------------------
# Rendering: text
# ---------------------------------------------------------------------------
function Build-Text {
    param([bool]$UseColor)
    $sb = New-Object System.Text.StringBuilder

    $reset = ''; $bold = ''; $cyan = ''; $yellow = ''; $red = ''; $green = ''; $dim = ''
    if ($UseColor) {
        $esc = [char]27
        $reset = "$esc[0m"
        $bold = "$esc[1m"
        $cyan = "$esc[1;36m"
        $yellow = "$esc[1;33m"
        $red = "$esc[1;31m"
        $green = "$esc[1;32m"
        $dim = "$esc[2m"
    }

    $bar = '=' * 80
    $thin = '-' * 80
    $mode = 'Full audit'
    if ($script:BenchMode) {
        $mode = 'Benchmark tests:'
        if ($script:DoStorageTest) { $mode += ' storage' }
        if ($script:DoRamTest) { $mode += ' ram' }
        if ($script:DoCpuTest) { $mode += ' cpu' }
    }
    elseif ($Deep) { $mode += ' + Deep'; if (-not $NoBenchmark) { $mode += ' + Benchmark tests' } }
    if ($Redact) { $mode += ' + Redacted' }
    $devLabel = $script:Serial
    if ($Redact) { $devLabel = Protect-Line $script:Serial }

    [void]$sb.AppendLine("${cyan}${bar}${reset}")
    [void]$sb.AppendLine("${bold} $($script:AppName) v$($script:AppVersion) - Android device audit over ADB${reset}")
    [void]$sb.AppendLine(" Generated: $($script:GenHuman)")
    [void]$sb.AppendLine(" Device: $devLabel")
    [void]$sb.AppendLine(" Mode: $mode")
    [void]$sb.AppendLine("${cyan}${bar}${reset}")

    foreach ($sec in $script:SectionOrder) {
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine("${cyan}[$sec]${reset}")
        [void]$sb.AppendLine("${dim}${thin}${reset}")

        $width = 1
        for ($i = 0; $i -lt $script:RecSec.Count; $i++) {
            if ($script:RecSec[$i] -eq $sec -and $script:RecKind[$i] -eq 'row') {
                $len = $script:RecLabel[$i].Length
                if ($len -gt $width) { $width = $len }
            }
        }
        if ($width -gt 34) { $width = 34 }

        for ($i = 0; $i -lt $script:RecSec.Count; $i++) {
            if ($script:RecSec[$i] -ne $sec) { continue }
            $kind = $script:RecKind[$i]
            $label = $script:RecLabel[$i]
            $value = $script:RecValue[$i]
            switch ($kind) {
                'row' {
                    $padded = if ($label.Length -ge $width) { $label } else { $label.PadRight($width) }
                    $vcolor = ''
                    if ($sec -eq 'Summary' -and $label -eq 'Overall Verdict' -and $UseColor) {
                        if ($value -like 'LOOKS HEALTHY*') { $vcolor = $green }
                        elseif ($value -like 'REVIEW*') { $vcolor = $yellow }
                        elseif ($value -like 'ATTENTION NEEDED*') { $vcolor = $red }
                    }
                    [void]$sb.AppendLine("  ${bold}${padded}${reset} : ${vcolor}${value}${reset}")
                }
                'note' {
                    [void]$sb.AppendLine("  ${dim}* ${value}${reset}")
                }
                'sub' {
                    [void]$sb.AppendLine('')
                    [void]$sb.AppendLine("  ${bold}-- ${value} --${reset}")
                }
                'raw' {
                    [void]$sb.AppendLine("  $value")
                }
            }
        }
    }

    [void]$sb.AppendLine('')
    [void]$sb.AppendLine("${dim}Generated by $($script:AppName) v$($script:AppVersion) - audit read-only; benchmark temp files deleted; no telemetry.${reset}")
    [void]$sb.AppendLine("${dim}${bar}${reset}")
    return $sb.ToString()
}

# ---------------------------------------------------------------------------
# Rendering: JSON / CSV / HTML
# ---------------------------------------------------------------------------
function ConvertTo-JsonString {
    param([string]$Text)
    if ($null -eq $Text) { $Text = '' }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    foreach ($ch in $Text.ToCharArray()) {
        $code = [int]$ch
        switch ($ch) {
            '"' { [void]$sb.Append('\"') }
            '\' { [void]$sb.Append('\\') }
            "`n" { [void]$sb.Append('\n') }
            "`r" { [void]$sb.Append('\r') }
            "`t" { [void]$sb.Append('\t') }
            default {
                if ($code -lt 32) { [void]$sb.Append(('\u{0:x4}' -f $code)) }
                else { [void]$sb.Append($ch) }
            }
        }
    }
    [void]$sb.Append('"')
    return $sb.ToString()
}

function Build-Json {
    $redactedBool = if ($Redact) { 'true' } else { 'false' }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("{`n")
    [void]$sb.Append("  `"tool`": $(ConvertTo-JsonString $script:AppName),`n")
    [void]$sb.Append("  `"version`": $(ConvertTo-JsonString $script:AppVersion),`n")
    [void]$sb.Append("  `"generated`": $(ConvertTo-JsonString $script:GenIso),`n")
    [void]$sb.Append("  `"redacted`": $redactedBool,`n")
    [void]$sb.Append("  `"verdict`": $(ConvertTo-JsonString $script:Verdict),`n")
    [void]$sb.Append("  `"sections`": [`n")
    $firstSec = $true
    foreach ($sec in $script:SectionOrder) {
        if (-not $firstSec) { [void]$sb.Append(",`n") }
        $firstSec = $false
        [void]$sb.Append("    {`n")
        [void]$sb.Append("      `"title`": $(ConvertTo-JsonString $sec),`n")
        [void]$sb.Append("      `"items`": [`n")
        $firstRec = $true
        for ($i = 0; $i -lt $script:RecSec.Count; $i++) {
            if ($script:RecSec[$i] -ne $sec) { continue }
            if (-not $firstRec) { [void]$sb.Append(",`n") }
            $firstRec = $false
            [void]$sb.Append("        {`"kind`": $(ConvertTo-JsonString $script:RecKind[$i]), `"label`": $(ConvertTo-JsonString $script:RecLabel[$i]), `"value`": $(ConvertTo-JsonString $script:RecValue[$i])}")
        }
        [void]$sb.Append("`n      ]`n")
        [void]$sb.Append("    }")
    }
    [void]$sb.Append("`n  ]`n")
    [void]$sb.Append("}`n")
    return $sb.ToString()
}

function ConvertTo-CsvField {
    param([string]$Text)
    if ($null -eq $Text) { $Text = '' }
    if ($Text -match '^[=+\-@\t\r]') { $Text = "'" + $Text }
    return '"' + ($Text -replace '"', '""') + '"'
}

function Build-Csv {
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("section,kind,label,value`n")
    foreach ($sec in $script:SectionOrder) {
        for ($i = 0; $i -lt $script:RecSec.Count; $i++) {
            if ($script:RecSec[$i] -ne $sec) { continue }
            $line = (ConvertTo-CsvField $sec) + ',' + (ConvertTo-CsvField $script:RecKind[$i]) + ',' + (ConvertTo-CsvField $script:RecLabel[$i]) + ',' + (ConvertTo-CsvField $script:RecValue[$i]) + "`n"
            [void]$sb.Append($line)
        }
    }
    return $sb.ToString()
}

function ConvertTo-HtmlText {
    param([string]$Text)
    if ($null -eq $Text) { return '' }
    return ($Text -replace '&', '&amp;' -replace '<', '&lt;' -replace '>', '&gt;' -replace '"', '&quot;')
}

function Build-Html {
    $mode = 'Full audit'
    if ($script:BenchMode) {
        $mode = 'Benchmark tests:'
        if ($script:DoStorageTest) { $mode += ' storage' }
        if ($script:DoRamTest) { $mode += ' ram' }
        if ($script:DoCpuTest) { $mode += ' cpu' }
    }
    elseif ($Deep) { $mode += ' + Deep'; if (-not $NoBenchmark) { $mode += ' + Benchmark tests' } }
    if ($Redact) { $mode += ' + Redacted' }
    $devLabel = $script:Serial
    if ($Redact) { $devLabel = Protect-Line $script:Serial }
    $verdict = $script:Verdict
    if (-not $verdict) { $verdict = 'N/A' }

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('<!DOCTYPE html>')
    [void]$sb.AppendLine('<html lang="en">')
    [void]$sb.AppendLine('<head>')
    [void]$sb.AppendLine('<meta charset="utf-8">')
    [void]$sb.AppendLine('<meta name="viewport" content="width=device-width, initial-scale=1">')
    [void]$sb.AppendLine("<title>$($script:AppName) report - $(ConvertTo-HtmlText $script:GenHuman)</title>")
    [void]$sb.AppendLine('<style>')
    [void]$sb.AppendLine('  :root { color-scheme: light dark; }')
    [void]$sb.AppendLine('  body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif; margin: 0; padding: 24px; line-height: 1.45; }')
    [void]$sb.AppendLine('  .wrap { max-width: 1040px; margin: 0 auto; }')
    [void]$sb.AppendLine('  header { border-bottom: 2px solid #8884; padding-bottom: 12px; margin-bottom: 20px; }')
    [void]$sb.AppendLine('  h1 { margin: 0 0 6px; font-size: 1.5rem; }')
    [void]$sb.AppendLine('  .meta { font-size: 0.9rem; opacity: 0.75; }')
    [void]$sb.AppendLine('  .verdict { display: inline-block; margin-top: 10px; padding: 4px 10px; border-radius: 999px; font-weight: 600; font-size: 0.85rem; border: 1px solid #8886; }')
    [void]$sb.AppendLine('  section { margin: 22px 0; }')
    [void]$sb.AppendLine('  h2 { font-size: 1.1rem; margin: 0 0 8px; border-left: 4px solid #3ddc84; padding-left: 8px; }')
    [void]$sb.AppendLine('  table { width: 100%; border-collapse: collapse; font-size: 0.9rem; }')
    [void]$sb.AppendLine('  td { padding: 5px 8px; border-bottom: 1px solid #8883; vertical-align: top; }')
    [void]$sb.AppendLine('  td.label { width: 32%; font-weight: 600; white-space: normal; }')
    [void]$sb.AppendLine('  td.value { word-break: break-word; }')
    [void]$sb.AppendLine('  tr.note td { font-style: italic; opacity: 0.8; }')
    [void]$sb.AppendLine('  tr.sub td { font-weight: 700; padding-top: 12px; border-bottom: none; }')
    [void]$sb.AppendLine('  tr.raw td { opacity: 0.85; }')
    [void]$sb.AppendLine('  footer { margin-top: 28px; padding-top: 10px; border-top: 1px solid #8884; font-size: 0.8rem; opacity: 0.7; }')
    [void]$sb.AppendLine('</style>')
    [void]$sb.AppendLine('</head>')
    [void]$sb.AppendLine('<body>')
    [void]$sb.AppendLine('<div class="wrap">')
    [void]$sb.AppendLine('<header>')
    [void]$sb.AppendLine("  <h1>$($script:AppName) v$($script:AppVersion) - Android device audit over ADB</h1>")
    [void]$sb.AppendLine("  <div class=`"meta`">Generated: $(ConvertTo-HtmlText $script:GenHuman) &middot; Device: $(ConvertTo-HtmlText $devLabel) &middot; Mode: $(ConvertTo-HtmlText $mode)</div>")
    [void]$sb.AppendLine("  <div class=`"verdict`">Verdict: $(ConvertTo-HtmlText $verdict)</div>")
    [void]$sb.AppendLine('</header>')

    foreach ($sec in $script:SectionOrder) {
        [void]$sb.AppendLine('<section>')
        [void]$sb.AppendLine("<h2>$(ConvertTo-HtmlText $sec)</h2>")
        [void]$sb.AppendLine('<table>')
        for ($i = 0; $i -lt $script:RecSec.Count; $i++) {
            if ($script:RecSec[$i] -ne $sec) { continue }
            $kind = $script:RecKind[$i]
            $label = ConvertTo-HtmlText $script:RecLabel[$i]
            $value = ConvertTo-HtmlText $script:RecValue[$i]
            switch ($kind) {
                'row' { [void]$sb.AppendLine("<tr><td class=`"label`">$label</td><td class=`"value`">$value</td></tr>") }
                'note' { [void]$sb.AppendLine("<tr class=`"note`"><td colspan=`"2`">* $value</td></tr>") }
                'sub' { [void]$sb.AppendLine("<tr class=`"sub`"><td colspan=`"2`">-- $value --</td></tr>") }
                'raw' { [void]$sb.AppendLine("<tr class=`"raw`"><td colspan=`"2`">$value</td></tr>") }
            }
        }
        [void]$sb.AppendLine('</table>')
        [void]$sb.AppendLine('</section>')
    }

    [void]$sb.AppendLine("<footer>Generated by $($script:AppName) v$($script:AppVersion) - audit read-only; benchmark temp files deleted; no telemetry; network only used if adb is auto-downloaded.</footer>")
    [void]$sb.AppendLine('</div>')
    [void]$sb.AppendLine('</body>')
    [void]$sb.AppendLine('</html>')
    return $sb.ToString()
}

# ---------------------------------------------------------------------------
# Output
# ---------------------------------------------------------------------------
function Write-Outputs {
    if (-not $OutputDir) { return }
    try {
        if (-not (Test-Path -LiteralPath $OutputDir)) {
            New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null
        }
        $resolved = (Resolve-Path -LiteralPath $OutputDir).Path
    }
    catch {
        Fail "could not create output directory: $OutputDir"
    }

    $deviceTag = 'REDACTED'
    if (-not $Redact) {
        $rawName = $script:SettingsDeviceName
        if (-not $rawName -or $rawName -eq 'null') { $rawName = $script:Model }
        if (-not $rawName -or $rawName -eq 'null') { $rawName = 'device' }
        $deviceTag = ConvertTo-FileTag $rawName
    }
    $base = Join-Path $resolved "${deviceTag}_$($script:Stamp)"
    $logFile = "$base.log"
    $jsonFile = "$base.json"
    $csvFile = "$base.csv"
    $htmlFile = "$base.html"
    $utf8 = New-Object System.Text.UTF8Encoding($false)

    try {
        [System.IO.File]::WriteAllText($logFile, (Build-Text $false), $utf8)
        [System.IO.File]::WriteAllText($jsonFile, (Build-Json), $utf8)
        [System.IO.File]::WriteAllText($csvFile, (Build-Csv), $utf8)
        [System.IO.File]::WriteAllText($htmlFile, (Build-Html), $utf8)
    }
    catch {
        Fail "failed writing report files: $($_.Exception.Message)"
    }

    Write-Output ''
    Write-Output 'Reports written:'
    Write-Output "  $logFile"
    Write-Output "  $jsonFile"
    Write-Output "  $csvFile"
    Write-Output "  $htmlFile"
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
if ($Help) { Show-Usage; exit 0 }
if ($Version) { Write-Output "$($script:AppName) $($script:AppVersion)"; exit 0 }

# Validate -StorageSize whenever supplied, even in audit-only mode.
if (-not [string]::IsNullOrWhiteSpace($StorageSize) -and $StorageSize.Trim() -ine 'auto') {
    $script:StorageSizeAuto = $false
    $script:StorageTestMB = Convert-StorageSizeToMB $StorageSize
    if ($script:StorageTestMB -lt 64 -or $script:StorageTestMB -gt 16384) {
        Fail '-StorageSize must be between 64 MiB and 16384 MiB'
    }
}
else {
    $script:StorageSizeAuto = $true
    $script:StorageTestMB = 0
}

if ($StorageTest -or $RamTest -or $StressTest -or $Benchmark) {
    $script:BenchMode = $true
    if ($Benchmark) {
        $script:DoStorageTest = $true
        $script:DoRamTest = $true
        $script:DoCpuTest = $true
    }
    else {
        $script:DoStorageTest = [bool]$StorageTest
        $script:DoRamTest = [bool]$RamTest
        $script:DoCpuTest = [bool]$StressTest
    }
    $script:StressSeconds = $StressSeconds
}
elseif ($Deep -and -not $NoBenchmark) {
    $script:DoStorageTest = $true
    $script:DoRamTest = $true
    $script:DoCpuTest = $true
    $script:StressSeconds = $StressSeconds
}

Find-Adb
if ($script:BenchMode) {
    Detect-Device
    try {
        Collect-DeviceData
        Invoke-BenchmarkSuite
        Build-BenchmarkSummary
        Apply-Redaction
        [Console]::Write((Build-Text $script:ColorOn))
        Write-Outputs
    }
    finally {
        Remove-BenchAdbFile
    }
    exit 0
}

Detect-Device
Collect-DeviceData

Collect-Identity
Collect-Battery
Collect-Storage
Collect-Security
Collect-Hardware
Collect-Network
if ($Deep) {
    Collect-Deep
    if (-not $NoBenchmark) {
        $script:DoStorageTest = $true
        $script:DoRamTest = $true
        $script:DoCpuTest = $true
        try {
            Invoke-BenchmarkSuite
            Build-BenchmarkSummary
        }
        finally {
            Remove-BenchAdbFile
        }
    }
}
Build-Summary

Apply-Redaction

[Console]::Write((Build-Text $script:ColorOn))
Write-Outputs

if ($script:SummaryIssues -gt 0) { exit 3 }
exit 0
