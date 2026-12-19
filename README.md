# droidwild

**droidwild** is a read-only Android audit, hardware inventory, diagnostics and security check tool that runs over **ADB** — built to check new, used and refurbished Android phones and tablets from **Windows** or **macOS** (and Linux).

Connect an Android phone with USB debugging enabled, run `dw` (or `./droidwild.zsh` / `droidwild.ps1`), and droidwild automatically picks the first connected authorized device and pulls real data straight from Android shell commands (`getprop`, `dumpsys`, `pm`, `wm`, `settings`, `ip`, `df`, `/proc`). No root required, nothing installed on the phone, no settings changed, no personal files read, no telemetry sent anywhere.

## Built for new, used and refurbished Android phones

- **Battery honesty** — charge level, status, health (Good/Overheat/Dead/...), temperature, voltage, technology, charge counter, design vs full charge capacity and computed wear when `/sys/class/power_supply/battery/charge_full*` is readable, cycle count if the build exposes it.
- **Storage truth** — `/data` total/used/available/free percentage, disk stats, encryption state (including Samsung builds where `ro.crypto.state=unsupported` but metadata/FBE encryption is active).
- **Ownership & security checks that matter on used phones** — bootloader locked/unlocked, Verified Boot state (green/yellow/orange/red), build tags (`release-keys` vs `test-keys`), build type (`user` vs `userdebug`/`eng`), SELinux (Enforcing/Permissive), encryption, root indicators (su/Magisk/KernelSU), screen lock state, device admin apps, developer options, USB debugging, Google Play Services / Play Store versions, security patch age in days.
- **True hardware inventory** — manufacturer, model, codename, Android version/API, build ID, chipset (SoC manufacturer/model), CPU core count, max CPU frequency, RAM total/available, uptime, ABI, kernel, baseband, serial (redactable), Android ID, device name.
- **Display & hardware capabilities** — resolution, density, reported refresh rates, camera/front camera/flash, NFC, Bluetooth LE, Wi-Fi, cellular radio, GPS, fingerprint sensor, USB host (from `pm list features`).
- **Network** — Wi-Fi status, Wi-Fi MAC, IPv4 addresses (no IPv6 shown), default route, network operator, Bluetooth MAC where allowed.
- **Deep check (`-Deep` / `--deep`)** — third-party app package list, system package count, disabled packages, default launcher, accessibility services, sensor list.
- **Shareable proof** — `-Redact` / `--redact` masks serial numbers, Android ID, device name, hostname, Wi-Fi/Bluetooth MAC addresses, IPv4 addresses, SSID and UUIDs in the terminal and all exported files; `-OutputDir` / `--output` writes `.log`, `.json`, `.html` and `.csv`.
- **Summary scorecard** — verdict (`LOOKS HEALTHY` / `REVIEW` / `ATTENTION NEEDED`), issues, warnings and findings.

## Requirements

- **Android Platform Tools (`adb`)** installed on the host:
  - macOS: `brew install android-platform-tools`
  - Windows: download Android SDK Platform Tools, unzip, add the folder to `PATH` (or set `DROIDWILD_ADB=C:\platform-tools\adb.exe`)
  - Linux: `sudo apt install android-tools-adb`
- **Android device** connected by USB (or reachable over wireless ADB after `adb connect <ip>:<port>`), with **Developer options → USB debugging** enabled and the RSA prompt accepted.
- **Host scripts:** `droidwild.zsh` for macOS/Linux (built-in zsh plus system `perl`, standard on macOS/Linux, used for JSON/HTML escaping, redaction and command timeouts — checked at startup), `droidwild.ps1` for Windows PowerShell 5.1 / PowerShell 7+ (also runs on macOS/Linux with `pwsh`).
- **No root** on the phone required. Values Android does not expose to shell users are shown as `N/A` (not faked).

## Install short command `dw`

**macOS / Linux:**

Fresh Mac/Linux machine with no repo downloaded — one-line install (downloads `droidwild.zsh` over HTTPS, verifies it against `SHA256SUMS`, and adds `dw` to PATH; `adb` is auto-downloaded on first run if missing):

```zsh
curl -fsSL https://raw.githubusercontent.com/zatahta/droidwild/main/install.sh | zsh
```

Or clone locally:

```zsh
git clone https://github.com/zatahta/droidwild.git
cd droidwild
./install.sh
dw                         # full audit
dw --deep                  # deeper check + storage/RAM/CPU tests (non-redacted)
dw --deep --redact         # deeper check, identifiers masked
dw --output ~/Desktop/android-report           # non-redacted reports
dw --redact --output ~/Desktop/android-report  # redacted reports
dw --storage-test          # auto-sized storage speed test + score
dw --ram-test              # RAM check (capacity/pressure/bandwidth) + score
dw --stress-test           # 30s all-core CPU stress test + score
dw --benchmark             # storage + RAM + CPU tests + overall device score
```

Or run directly without installing: `./droidwild.zsh` with the same options.

**Windows (PowerShell):**

Fresh Windows machine with no repo downloaded — one-line install (downloads `droidwild.ps1` + `SHA256SUMS` over HTTPS, verifies the checksum, installs `dw.cmd`, adds `dw` to PATH, and auto-downloads Android Platform Tools `adb` into the install folder if no `adb` is found):

Paste this into **PowerShell** (Windows PowerShell 5.1 or PowerShell 7). It refreshes PATH in the current window automatically and starts `dw -Deep`; no new terminal window is required:

```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$p = Join-Path $env:TEMP 'droidwild-install.ps1'
Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/zatahta/droidwild/main/install.ps1' -OutFile $p
powershell -NoProfile -ExecutionPolicy Bypass -File $p
$env:Path = [Environment]::GetEnvironmentVariable('Path','User') + ';' + [Environment]::GetEnvironmentVariable('Path','Machine')
dw -Deep
```

The installer also updates the current PowerShell process PATH. If you use a separate installer window, the line starting with `$env:Path = ...` above is the one-command fix for an older window.

Then run (or reopen a new terminal if using Command Prompt):

```powershell
dw
dw -Deep
dw -Deep -Redact
dw -OutputDir C:\Reports
dw -StorageTest
dw -RamTest
dw -StressTest
dw -Benchmark
```

Or clone first and install locally:

```powershell
git clone https://github.com/zatahta/droidwild.git
cd droidwild
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

Or run directly from the cloned folder: `powershell -ExecutionPolicy Bypass -File .\droidwild.ps1 -Deep -Redact` (or `.\dw.cmd -Deep -Redact`). If you see a red "running scripts is disabled on this system" error, use the `powershell -ExecutionPolicy Bypass ...` form or `dw.cmd`.

If `adb` is missing, **droidwild downloads Android Platform Tools automatically** on first run (Windows: `%LOCALAPPDATA%\Programs\droidwild\platform-tools\adb.exe`; macOS/Linux: `~/.local/share/droidwild/platform-tools/adb`) from Google's official `dl.google.com/android/repository/platform-tools-latest-*.zip`. No manual unzip or PATH edit needed. Set `DROIDWILD_ADB` to override with a specific `adb` path. If the download fails, it shows manual install instructions.

## Options

### macOS / Linux (`droidwild.zsh`)

| Option | What it does |
|---|---|
| `--deep` | Adds apps, disabled packages, system package count, default launcher, accessibility services and sensors **plus** the auto-sized storage speed test, RAM test, CPU stress test, drive details and benchmark scorecard (use `--no-benchmark` to skip tests and keep the deep check read-only). |
| `--no-benchmark` | With `--deep`, skips the storage, RAM and CPU tests; runs only the read-only deep inspection. |
| `--redact` | Masks serial, Android ID, device name, hostname, Wi-Fi/Bluetooth MACs, IPv4/IPv6 addresses, SSID and UUIDs (longest-first; generic factory names are preserved). |
| `-o DIR`, `--output DIR` | Writes `<DeviceName>_YYYYMMDD-HHMMSS.{log,json,html,csv}` into `DIR` (e.g. `Zobaers-S20_20261215-200147.log`; uses the phone's Device Name setting, sanitized for filenames; `REDACTED` when `--redact` is set). |
| `-s ID`, `--serial ID` | Use a specific device serial instead of the first connected authorized device. |
| `--storage-test` | Test-only mode: auto-sized temp-file storage speed test (write+sync, read) with storage score. |
| `--storage-size SIZE` | Optional storage test size override: e.g. `2G`, `2048M` or `2048` (64-16384 MiB; `G` multiplies by 1024, so `2G` = 2048 MiB). Default is auto by storage type. |
| `--ram-test` | Test-only mode: RAM capacity/available/swap, memory copy bandwidth proxy and RAM score. |
| `--stress-test` | Test-only mode: all-core CPU stress test + hash throughput before/after + CPU score. |
| `--stress-seconds N` | Stress duration in seconds (5-600, default 30). |
| `--benchmark` | Runs storage + RAM + CPU tests and reports an overall device score. |
| `--no-color` / `--color` | Disable or force ANSI colors (also honors `NO_COLOR`). |
| `-h`, `--help` | Show help. |
| `-V`, `--version` | Show version. |

### Windows (`droidwild.ps1`)

| Option | What it does |
|---|---|
| `-Deep` | Same as `--deep`, including storage, RAM and CPU tests, drive details plus the scorecard. |
| `-NoBenchmark` / `-SkipBenchmark` | With `-Deep`, skips storage/RAM/CPU tests and runs only the read-only deep inspection. |
| `-Redact` | Same as `--redact`. |
| `-OutputDir DIR` | Same as `--output DIR`. |
| `-Serial ID` | Same as `--serial ID`. |
| `-StorageTest` / `-StorageSize SIZE` | Same as `--storage-test` / auto-sized `--storage-size` override. |
| `-RamTest` | Same as `--ram-test`. |
| `-StressTest` / `-StressSeconds N` | Same as `--stress-test` / `--stress-seconds`. |
| `-Benchmark` | Same as `--benchmark`. |
| `-NoColor` / `-Color` | Disable or force ANSI colors (also honors `NO_COLOR`). |
| `-Help` / `-Version` | Help / version. |

Both scripts accept `DROIDWILD_ADB` env var to point at a custom `adb` binary, and `DROIDWILD_TIMEOUT` (zsh) for per-command timeout seconds (default 20). Remote installers require HTTPS (reject plaintext `http://`) and verify downloaded scripts against `SHA256SUMS`; `-Uninstall` only removes known droidwild files and leaves unexpected files in the install folder untouched. If `adb` is not installed, the installer and the scripts automatically download Android Platform Tools from Google's official URL (`https://dl.google.com/android/repository/platform-tools-latest-<os>.zip`) into a per-user folder and use it — no manual setup required.

### Exit codes

- `0` — no issues detected (warnings may still exist; see Summary).
- `3` — at least one issue detected.
- `1` — argument error, missing `adb`, no authorized device, or setup failure.

## How device detection works

1. Runs `adb devices -l`.
2. If `-Serial` / `--serial` is given, uses that device and validates it is in `device` state.
3. Otherwise picks the **first device in `device` state** (authorized). Extra authorized devices are noted in the report (use `--serial`/`-Serial` to choose).
4. If only `unauthorized` or `offline` devices are present (or none), exits with clear instructions instead of printing garbage.

Typical first-time setup on the phone: enable Developer options (tap Build number 7 times), enable USB debugging, plug into computer, unlock phone and tap **Allow** on the RSA fingerprint prompt. If no prompt appears: `adb kill-server; adb start-server`.

## Benchmark tests & score scale

Benchmark flags run **only** the requested tests (not the full audit); reports can still be exported with `--output` / `-OutputDir` using the same device-name + date filenames. GPU stress is intentionally **not** included (no app/root install required). Android shell has no direct-I/O dd flag here, so read speed may benefit from page cache; write speed is the more reliable storage number.

### Automatic storage test size & drive details

`--storage-test` (and the storage test inside `--deep` / `--benchmark`) detects the storage type first and picks the temp-file size automatically:

| Detected storage | Test file size |
|---|---|
| HDD | 256 MiB (under 500 MB) |
| eMMC | 1024 MiB (1 GiB) |
| UFS | 3072 MiB (3 GiB) |
| NVMe | 5120 MiB (5 GiB) |
| Other / unknown | 64 MiB write probe: < 80 MB/s → 256 MiB; < 250 MB/s → 1024 MiB; < 700 MB/s → 3072 MiB; ≥ 700 MB/s → 5120 MiB |

The test file and probe file live in `/data/local/tmp` and are deleted after the test (also on interrupt). Override with `--storage-size` / `-StorageSize`. Storage output lists drive type, model, serial, NAND maker (when exposed; may be `N/A` on locked builds), controller, vendor and firmware, plus a readable **Drive Type / Model / Serial / NAND Maker / Drive Controller** block in the Storage and Storage Speed Test sections.

| Score | Rating |
|---|---|
| 85-100 | Excellent |
| 70-84 | Very Good |
| 55-69 | Good |
| 40-54 | Average |
| 25-39 | Below Average |
| 0-24 | Bad |

**Reference scores:** MacBook Air M2 (8 GB, macOS 27.2.1): **57 (Good)** · Samsung Galaxy S20 5G (Android 16): **42 (Average)**. Scores are a relative performance index calibrated against those reference devices; compare devices using the same flags/tool.

Other useful checks to learn more about hardware condition: `dw --deep` (bootloader/Verified Boot, patch age, encryption, Play Services, battery health/wear, sensors, app list), run benchmarks while charging to spot thermal throttling, and check battery temperature rise during `--stress-test`.

## What is read-only / privacy

- **Audit mode is read-only.** droidwild never runs install, push, pull, settings changes, reboots or wipes.
- **Benchmark modes are opt-in:** `--storage-test` / `--benchmark` (and `--deep` unless `--no-benchmark` is given) temporarily write an auto-sized test file in `/data/local/tmp` (256 MiB-5 GiB by detected storage type), verify its size, and delete it on exit/interrupt. `--stress-test` runs CPU busy loops for the chosen duration (heats the device) with trap/pidfile cleanup on interrupt; RAM integrity testing and GPU stress are skipped without root/app installation.
- `DROIDWILD_ADB` must point to an existing executable adb; an invalid value fails fast instead of silently triggering a download.
- **No personal files or messages are read.** Only system properties, `dumpsys` service state, package lists, storage stats and `/proc` counters.
- **No telemetry.** The only network access is the one-time automatic download of Android Platform Tools (`adb`) from Google's official URL when `adb` is missing; the audit itself makes no network requests. ADB communicates with the connected device over USB or your local network if you set up wireless ADB.
- **Sensitive IDs not queried:** IMEI/MEID, phone number, Google account, SMS/call logs, contacts, app data. Android restricts IMEI to privileged/system apps anyway.
- **Not available without root / sign-in:** crash/ANR stability logs, Play Protect scan state, FRP/Google account state, exact battery cycle count on builds that don't expose it, hardware lens/sensor function tests. droidwild says `N/A` and tells you what to verify on-device instead of inventing data.
- **`-Redact` / `--redact`** applies retroactively to every report record and to the header device serial before rendering terminal and all exported files. Terms are replaced word-bounded with `[REDACTED]`, generic factory names (e.g. `Pixel 7`, `user`, `admin`) are preserved, UUIDs use `[REDACTED-UUID]`, MACs `[REDACTED-MAC]`, and IPv4/IPv6 (including `::ffff:` mapped addresses) use `[REDACTED-IP]` while 4-part version/model fields stay intact. CSV exports neutralize spreadsheet formula prefixes. Review shared reports anyway; app package names and model/firmware versions are not personal but remain visible.

## Sections

| Section | Contents |
|---|---|
| Identity | Manufacturer/brand/model/codename, Android version/API, build ID, security patch, kernel, baseband, ABI, chipset, CPU cores, max frequency, RAM, serial, Android ID, device name, uptime, timezone. |
| Battery | Charge level, status, health, power source, temperature, voltage, technology, charge counter, cycle count if exposed, present. |
| Storage | `/data` total/used/available/used%, free%, disk stats, encryption state. |
| Security & Locks | Bootloader, Verified Boot state, build tags/type, SELinux, encryption, security patch age, root indicators, debuggable build, screen lock, device admin apps, developer options, USB debugging, Play Services/Play Store versions. |
| Display & Hardware | Screen resolution/density, refresh rates, camera/front/flash, NFC, BLE, Wi-Fi, cellular, GPS, fingerprint, USB host. |
| Network | Wi-Fi status, Wi-Fi MAC, IPv4 addresses, default route, operator, Bluetooth MAC. |
| Deep Check | Only with deep flag. Third-party apps, system package count, disabled packages, default launcher, accessibility services, sensors. |
| Summary | Verdict, issues, warnings, findings, device/battery/storage/security lines and honest limitations note. |

## Optional extras

- **shortcuts already included:** `dw` via `install.sh` (macOS/Linux) or `dw.cmd` + `install.ps1` (Windows).
- **CI smoke tests** use `tests/mock-adb.sh` (a fake authorized Pixel 7 fixture) to exercise both zsh and PowerShell scripts, redaction, JSON/CSV/HTML export without a physical device.

## Testing status

- Verified offline with the mock ADB fixture on macOS (zsh and PowerShell 7.7.1): full, deep, deep `--no-benchmark`, redacted and benchmark runs, byte-size verification, ASCII checks, JSON/CSV/HTML validation and zero redaction leaks.
- **Verified live on a connected Samsung device** (Android 16, API 36, reported model SM-S918B, 8-core SM8250, 4000 mAh design battery): full `dw --deep` run completed, reports exported (`.log/.json/.html/.csv`), and `--redact` leak checks passed (serial, Android ID, device name, SSID, Wi-Fi/Bluetooth MACs, IPs masked).
- OEM ROMs vary; fields that an OEM build does not expose to shell users show `N/A` rather than guessed values.
- Benchmark modes verified with the mock ADB fixture (zsh + PowerShell): storage temp-file cleanup, RAM bandwidth proxy, CPU stress/throttling path, scorecard and redacted exports; live Samsung benchmark calibration/verification is pending reconnecting the phone.

## Credits

- Inspired by the `gowild` (Windows) and `macwild` (Apple Silicon MacBook) read-only audit tools:
  - https://github.com/zatahta/gowild
  - https://github.com/zatahta/macwild
- License: MIT (see `LICENSE`).
