# Changelog

All notable changes to droidwild are documented here.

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
