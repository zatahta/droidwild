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
- **Host scripts:** `droidwild.zsh` for macOS/Linux (built-in zsh), `droidwild.ps1` for Windows PowerShell 5.1 / PowerShell 7+ (also runs on macOS/Linux with `pwsh`).
- **No root** on the phone required. Values Android does not expose to shell users are shown as `N/A` (not faked).

## Install short command `dw`

**macOS / Linux:**

```zsh
./install.sh
dw                         # full audit
dw --deep                  # deeper check (non-redacted, real identifiers)
dw --deep --redact         # deeper check, identifiers masked
dw --output ~/Desktop/android-report           # non-redacted reports
dw --redact --output ~/Desktop/android-report  # redacted reports
```

Or run directly without installing: `./droidwild.zsh` with the same options.

**Windows (PowerShell):**

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
dw
dw -Deep
dw -Deep -Redact
dw -OutputDir C:\Reports
```

Or run directly: `powershell -ExecutionPolicy Bypass -File .\droidwild.ps1 -Deep -Redact` (or `dw.cmd` next to the script).

## Options

### macOS / Linux (`droidwild.zsh`)

| Option | What it does |
|---|---|
| `--deep` | Adds apps, disabled packages, system package count, default launcher, accessibility services and sensors. |
| `--redact` | Masks serial, Android ID, device name, hostname, Wi-Fi/Bluetooth MACs, IPv4 addresses, SSID and UUIDs. |
| `-o DIR`, `--output DIR` | Writes `<DeviceName>_YYYYMMDD-HHMMSS.{log,json,html,csv}` into `DIR` (e.g. `Zobaers-S20_20261215-200147.log`; uses the phone's Device Name setting, sanitized for filenames; `REDACTED` when `--redact` is set). |
| `-s ID`, `--serial ID` | Use a specific device serial instead of the first connected authorized device. |
| `--no-color` / `--color` | Disable or force ANSI colors (also honors `NO_COLOR`). |
| `-h`, `--help` | Show help. |
| `-V`, `--version` | Show version. |

### Windows (`droidwild.ps1`)

| Option | What it does |
|---|---|
| `-Deep` | Same as `--deep`. |
| `-Redact` | Same as `--redact`. |
| `-OutputDir DIR` | Same as `--output DIR`. |
| `-Serial ID` | Same as `--serial ID`. |
| `-NoColor` / `-Color` | Disable or force ANSI colors (also honors `NO_COLOR`). |
| `-Help` / `-Version` | Help / version. |

Both scripts accept `DROIDWILD_ADB` env var to point at a custom `adb` binary, and `DROIDWILD_TIMEOUT` (zsh) for per-command timeout seconds (default 20).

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

## What is read-only / privacy

- **Read-only commands only.** droidwild never runs install, push, pull, shell writes, settings changes, reboots or wipes.
- **No personal files or messages are read.** Only system properties, `dumpsys` service state, package lists, storage stats and `/proc` counters.
- **No network requests** are made by droidwild itself; ADB communicates with the connected device over USB or your local network if you set up wireless ADB.
- **Sensitive IDs not queried:** IMEI/MEID, phone number, Google account, SMS/call logs, contacts, app data. Android restricts IMEI to privileged/system apps anyway.
- **Not available without root / sign-in:** crash/ANR stability logs, Play Protect scan state, FRP/Google account state, exact battery cycle count on builds that don't expose it, hardware lens/sensor function tests. droidwild says `N/A` and tells you what to verify on-device instead of inventing data.
- **`-Redact` / `--redact`** applies retroactively to every report record and to the header device serial before rendering terminal and all exported files. Mask tokens: `[REDACTED]`, `[REDACTED-UUID]`, `[REDACTED-MAC]`, `[REDACTED-IP]`. Review shared reports anyway; app package names and model/firmware versions are not personal but remain visible.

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

- Verified offline with the mock ADB fixture on macOS (zsh and PowerShell 7.7.1): full, deep, redacted runs, ASCII checks, JSON/CSV/HTML validation and zero redaction leaks.
- **Verified live on a connected Samsung device** (Android 16, API 36, reported model SM-S918B, 8-core SM8250, 4000 mAh design battery): full `dw --deep` run completed, reports exported (`.log/.json/.html/.csv`), and `--redact` leak checks passed (serial, Android ID, device name, SSID, Wi-Fi/Bluetooth MACs, IPs masked).
- OEM ROMs vary; fields that an OEM build does not expose to shell users show `N/A` rather than guessed values.

## Credits

- Inspired by the `gowild` (Windows) and `macwild` (Apple Silicon MacBook) read-only audit tools:
  - https://github.com/zatahta/gowild
  - https://github.com/zatahta/macwild
- License: MIT (see `LICENSE`).
