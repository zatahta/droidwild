# Changelog

All notable changes to droidwild are documented here.

## [1.1.0] - 2026-12-16

### Added
- Test-only benchmark modes for zsh and PowerShell: `--storage-test` / `-StorageTest` (2 GiB temp file in `/data/local/tmp`, write+sync/read with cleanup, default `--storage-size 2G`), `--ram-test` / `-RamTest` (RAM capacity/available/swap + copy-bandwidth proxy), `--stress-test` / `-StressTest` (all-core busy loops, hash throughput before/after stress, thermal stability, default 30s) and `--benchmark` / `-Benchmark` (all three tests).
- Shared score scale (Excellent/Very Good/Good/Average/Below Average/Bad), component scores and overall device score; reference anchors MacBook Air M2 = 57 (Good), Samsung Galaxy S20 5G (Android 16) = 42 (Average).
- GPU stress skipped and marked Skipped in reports; RAM integrity test skipped when it would require root or a sideloaded app.
- README quick-start benchmark lines, options, score scale and hardware-condition suggestions.
- Mock ADB fixture extended to exercise benchmark paths.

## [Unreleased]

### Added
- Automatic Android Platform Tools (`adb`) bootstrap: if `adb` is missing, `droidwild.zsh` and `droidwild.ps1` download the official `platform-tools-latest-*.zip` from Google and extract it to `~/.local/share/droidwild/platform-tools` (macOS/Linux) or `%LOCALAPPDATA%\Programs\droidwild\platform-tools` (Windows); the Windows and Unix installers also provide one-line remote install (downloads scripts + adb). No manual adb download/PATH setup required; `DROIDWILD_ADB` still overrides.

### Fixed
- Installed Windows command (`dw`) avoids PowerShell execution-policy conflicts by installing the script as `droidwild-core.ps1` and pointing `dw.cmd` at it (typing `dw` always runs the `-ExecutionPolicy Bypass` shim; old `droidwild.ps1` is removed on reinstall).
- One-line installer avoids `iex` (downloads `install.ps1` to a temp file and runs it with `-ExecutionPolicy Bypass`), reducing AMSI/Defender friction.
- Windows fresh-machine install: `install.ps1` now supports `-FromGitHub` and auto-downloads `droidwild.ps1` + `dw.cmd` when run without local files (e.g. via `irm .../install.ps1 | iex`). README now includes the one-line Windows install command and clone-first instructions so the script no longer has to be downloaded manually.
- Windows PowerShell 5.1 storage detection rewritten to use simple single-line `adb shell` commands (avoids multi-line/CRLF quoting issues), plus `.gitattributes` LF rules and broader `adb.exe` discovery paths.

### Changed
- Storage benchmark size is now automatic by detected storage type: HDD 256 MiB (under 500 MB), eMMC 1024 MiB (1 GiB), UFS 3072 MiB (3 GiB), NVMe 5120 MiB (5 GiB). Other/unknown storage runs a 64 MiB write probe and scales the file size (256/1024/3072/5120 MiB) by probe speed. `--storage-size` / `-StorageSize` remains an optional manual override.
- Added full drive detail reporting in Storage and Storage Speed Test sections: drive type, drive node, model, serial, NAND maker (when exposed), controller, vendor and firmware; serial is included in `--redact` masking.
- Test and size-probe files in `/data/local/tmp` are always deleted after testing (including interrupt cleanup).
- `--deep` / `-Deep` now also runs the storage speed test (2 GiB default), RAM test, CPU stress test (30s default) and benchmark scorecard, appended after the Deep Check section and before Summary. `--storage-size` / `--stress-seconds` apply; `--deep --redact` masks identifiers in the test output too.
- Report files from `-OutputDir` / `--output` are now named `<DeviceName>_YYYYMMDD-HHMMSS.{log,json,html,csv}` (Android Device Name setting, sanitized for filenames; falls back to model) instead of `droidwild-YYYYMMDD-HHMMSS.*`. Under `-Redact` / `--redact` the device tag is `REDACTED`.

## [1.0.1] - 2026-12-15

### Fixed after first live Samsung test (Android 16 / API 36)
- Encryption detection: `ro.crypto.state` reports `unsupported` on some Samsung builds even when file/metadata-based encryption is active. droidwild now checks `ro.crypto.type`, `ro.crypto.volume.metadata.method` and `ro.crypto.volume.filenames_mode` and reports encrypted storage correctly instead of "unsupported".
- Battery wear: reads `/sys/class/power_supply/battery/charge_full` and `charge_full_design` when accessible and reports design capacity, full charge capacity and computed wear (e.g. 3273 / 4000 mAh = 18.2% wear on the test device). Added >= 20% WARN / >= 35% ISSUE thresholds to Summary.
- Wi-Fi status: `cmd wifi status` on Samsung returns one very long line; parsing is now concise and extracts SSID (redactable), standard, RSSI, link speed and frequency instead of dumping raw output. Verified `--redact` masks the SSID.
- Default route: falls back to `ip route get 8.8.8.8` when Android hides the default route from `ip route` (shows gateway/interface with "(via route lookup)").
- Storage disk stats: filters to meaningful free-space/lifetime-write lines instead of picking up latency/write-speed lines.
- CPU max frequency: reads the maximum across all cores via sysfs instead of only CPU0 (e.g. 2.84 GHz vs 1.80 GHz on the test device).

### Changed
- Verified live on a connected Samsung device (Android 16, API 36, reported model SM-S918B): full `dw --deep` run, JSON/CSV/HTML validation and `--redact` leak checks passed.

## [1.0.0] - 2026-12-15

### Added
- Initial release: read-only Android device audit over ADB for Windows (PowerShell 5.1+/7) and macOS/Linux (zsh).
- Automatically detects the first connected authorized ADB device; handles unauthorized/offline/no-device states with clear instructions; supports selecting a device with `-Serial` / `--serial`.
- Sections: Identity, Battery, Storage, Security & Locks, Display & Hardware, Network, Deep Check (`-Deep` / `--deep`) and Summary scorecard.
- Real data via `adb shell`: `getprop`, `dumpsys battery`, `dumpsys diskstats`, `df -k /data`, `/proc/meminfo`, `/proc/cpuinfo`, `wm size/density`, `getenforce`, `ip addr/route`, `cmd wifi status`, `pm list features/packages`, `dumpsys device_policy`, `settings get`, `locksettings get-disabled`, `dumpsys package` version queries, `cmd package resolve-activity`, `dumpsys sensorservice`.
- Ownership/security checks relevant to used phones: bootloader lock state, Verified Boot state, SELinux, encryption, build tags/type, root indicators, screen lock, device admin apps, developer options/ADB state, Google Play Services/Play Store versions, security patch age.
- `-Redact` / `--redact` masks serial numbers, Android ID, device name, hostname, Wi-Fi/Bluetooth MAC addresses, IPv4 addresses, SSID and UUIDs in terminal and all exported outputs (including the report header device serial).
- `-OutputDir` / `--output` writes `.log`, `.json`, `.html` and `.csv` reports.
- `install.sh` (macOS/Linux) and `install.ps1` + `dw.cmd` (Windows) provide a short `dw` command.
- Offline mock-adb test fixture (`tests/mock-adb.sh`) used by CI for both zsh and PowerShell smoke tests.
- README, MIT license, .gitignore and CI workflow.
