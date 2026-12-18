#!/usr/bin/env zsh
# droidwild - Android device audit and diagnostics over ADB (audit mode read-only).
# Built to check new, used and refurbished Android phones/tablets from
# a macOS or Linux host (Windows counterpart: droidwild.ps1).
#
# Pure zsh + Android Platform Tools (adb). Uses system perl (standard on
# macOS/Linux, checked at startup) for JSON/HTML escaping, redaction and
# command timeouts.
#
# License: MIT

emulate -L zsh
zmodload zsh/datetime 2>/dev/null

VERSION="1.2.1"
APP_NAME="droidwild"

# ---------------------------------------------------------------------------
# Defaults / globals
# ---------------------------------------------------------------------------
REDACT=0
DEEP=0
NO_BENCHMARK=0
BENCH_MODE=0
DO_STORAGE_TEST=0
DO_RAM_TEST=0
DO_CPU_TEST=0
STORAGE_TEST_MB="auto"
STRESS_SECONDS=30
OUTDIR=""
SERIAL=""
COLOR_MODE="auto"
COLOR_ON=0
ADB=""

STAMP="$(date '+%Y%m%d-%H%M%S')"
GEN_HUMAN="$(date '+%Y-%m-%d %H:%M:%S %Z')"
GEN_ISO="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"

# Report records
typeset -a SECTION_ORDER
typeset -A SECTION_SEEN
CUR_SEC=""
typeset -a REC_SEC REC_KIND REC_LABEL REC_VALUE

# Redaction terms and generic factory/default names that must not be masked
typeset -a REDACT_TERMS
typeset -a REDACT_GENERIC_TERMS
REDACT_GENERIC_TERMS=(
  user admin administrator root guest android phone tablet device host local
  localhost home public default owner system unknown null n/a na test temp
  temporary pc computer mobile samsung galaxy pixel xiaomi redmi oneplus oppo
  vivo motorola google nexus
  "pixel 7" "pixel 8" "pixel 9" "galaxy s20" "galaxy s21" "galaxy s22"
  "galaxy s23" "galaxy s24" "galaxy s25" "android device"
  warning critical info ok data summary verdict finding findings metadata
  error errors benchmark storage stage stage1 stage2 stage3 stage4 extra all
  true false none enabled disabled yes no pass fail passed failed health status
  detail details json html csv log
)

# Collected data caches
PROPS=""
DUMPSYS_BATTERY=""
DUMPSYS_DISKSTATS=""
MEMINFO=""
CPUINFO=""
CPU_PRESENT=""
CPU_FREQ=""
UPTIME_RAW=""
WM_SIZE=""
WM_DENSITY=""
REFRESH_RAW=""
GETENFORCE=""
DF_DATA=""
IP_ADDR=""
IP_ROUTE=""
IP_ROUTE_GET=""
WIFI_STATUS=""
PM_FEATURES=""
DEVICE_POLICY=""
SETTINGS_ANDROID_ID=""
SETTINGS_ADB_ENABLED=""
SETTINGS_DEV_SETTINGS=""
SETTINGS_DEVICE_NAME=""
LOCKSCREEN_DISABLED=""
LOCK_SCREEN_SETTING=""
GMS_VERSION=""
VENDING_VERSION=""
ROOT_CHECK=""
KERNEL_VERSION=""
BAT_FULL_RAW=""
BAT_DESIGN_RAW=""

# Summary values
SUMMARY_ISSUES=0
SUMMARY_WARNINGS=0
SUMMARY_FINDINGS=()
DEVICE_NOTE=""
BENCH_ADB_FILE=""
BENCH_ADB_PIDS=""
ADB_DOWNLOAD_TMP=""
BENCH_STORAGE_SCORE=""
BENCH_RAM_SCORE=""
BENCH_CPU_SCORE=""
BENCH_OVERALL_SCORE=""
BENCH_STORAGE_METRIC=""
BENCH_RAM_METRIC=""
BENCH_CPU_METRIC=""
STORAGE_TYPE=""
STORAGE_NODE=""
STORAGE_MODEL=""
STORAGE_SERIAL=""
STORAGE_NAND=""
STORAGE_CONTROLLER=""
STORAGE_VENDOR=""
STORAGE_FIRMWARE=""
STORAGE_SIZE_RULE=""
STORAGE_SIZE_PROBE=""

# Benchmark score scale (shared across gowild / macwild / droidwild)
STORAGE_SCORE_FLOOR=50
STORAGE_SCORE_CAP=50000
RAM_SCORE_FLOOR=500
RAM_SCORE_CAP=200000
CPU_SCORE_FLOOR=100
CPU_SCORE_CAP=100000

# ---------------------------------------------------------------------------
# Basic helpers
# ---------------------------------------------------------------------------
die() {
  print -u2 -r -- "${APP_NAME}: $1"
  exit 1
}

have() {
  (( $+commands[$1] ))
}

trim() {
  local s="$1"
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"
  print -r -- "$s"
}

sanitize_device_tag() {
  local s="$1"
  s="$(printf '%s' "$s" | LC_ALL=C tr -d $'\047\042' | LC_ALL=C sed -E 's/[^A-Za-z0-9._-]+/-/g; s/^-+//; s/-+$//; s/-+/-/g')"
  [[ -n "$s" ]] || s="device"
  print -r -- "$s"
}

add_term() {
  local t="$1" tl existing g
  t="$(trim "$t")"
  [[ ${#t} -ge 3 ]] || return 0
  tl="${t:l}"
  for g in "${REDACT_GENERIC_TERMS[@]}"; do
    [[ "$tl" == "$g" ]] && return 0
  done
  # Never mask the hardware model label when the Android device name is
  # still the factory model name (for example "Pixel 7").
  local mdl
  mdl="$(prop ro.product.model 2>/dev/null | tr '[:upper:]' '[:lower:]')"
  if [[ -n "$mdl" && "$tl" == "$mdl" ]]; then
    return 0
  fi
  for existing in "${REDACT_TERMS[@]}"; do
    [[ "$existing" == "$t" ]] && return 0
  done
  REDACT_TERMS+=("$t")
}

sort_redaction_terms() {
  local i j n t
  n=${#REDACT_TERMS[@]}
  (( n > 1 )) || return 0
  for (( i = 2; i <= n; i++ )); do
    t="${REDACT_TERMS[$i]}"
    j=$(( i - 1 ))
    while (( j >= 1 )) && (( ${#REDACT_TERMS[$j]} < ${#t} )); do
      REDACT_TERMS[$(( j + 1 ))]="${REDACT_TERMS[$j]}"
      (( j-- ))
    done
    REDACT_TERMS[$(( j + 1 ))]="$t"
  done
}

kv_get() {
  local text="$1" key="$2"
  printf '%s\n' "$text" | awk -v key="$key" '
    BEGIN { lk = tolower(key) }
    {
      line = $0
      sub(/^[ \t]+/, "", line)
      sub(/[ \t]+$/, "", line)
      ll = tolower(line)
      if (index(ll, lk ":") == 1 || index(ll, lk "=") == 1) {
        v = substr(line, length(key) + 2)
        sub(/^[ \t]+/, "", v)
        print v
        exit
      }
    }'
}

count_lines() {
  awk 'END { print NR }'
}

join_lines() {
  awk '
    {
      gsub(/^[ \t]+/, "")
      gsub(/[ \t]+$/, "")
      if ($0 == "") next
      if (NR > 1 && printed) printf ", "
      printf "%s", $0
      printed = 1
    }
    END { if (printed) printf "\n" }'
}

# ---------------------------------------------------------------------------
# Report record helpers
# ---------------------------------------------------------------------------
section() {
  CUR_SEC="$1"
  if [[ -z "${SECTION_SEEN[$CUR_SEC]:-}" ]]; then
    SECTION_SEEN[$CUR_SEC]=1
    SECTION_ORDER+=("$CUR_SEC")
  fi
}

_sanitize_value() {
  local v="$1"
  v="${v//$'\n'/ }"
  v="${v//$'\r'/ }"
  v="${v//$'\t'/ }"
  v="$(trim "$v")"
  print -r -- "$v"
}

row() {
  local label="$1" value="${2:-N/A}"
  [[ -n "$value" ]] || value="N/A"
  value="$(_sanitize_value "$value")"
  REC_SEC+=("$CUR_SEC")
  REC_KIND+=("row")
  REC_LABEL+=("$label")
  REC_VALUE+=("$value")
}

note() {
  local value
  value="$(_sanitize_value "$1")"
  REC_SEC+=("$CUR_SEC")
  REC_KIND+=("note")
  REC_LABEL+=("")
  REC_VALUE+=("$value")
}

subhead() {
  local value
  value="$(_sanitize_value "$1")"
  REC_SEC+=("$CUR_SEC")
  REC_KIND+=("sub")
  REC_LABEL+=("")
  REC_VALUE+=("$value")
}

raw() {
  local value
  value="$(_sanitize_value "$1")"
  REC_SEC+=("$CUR_SEC")
  REC_KIND+=("raw")
  REC_LABEL+=("")
  REC_VALUE+=("$value")
}

# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------
usage() {
  cat <<'EOF'
droidwild - Android audit, hardware inventory, diagnostics and
security check over ADB, built to check new, used and refurbished Android
phones and tablets from macOS or Linux.

Usage:
  droidwild.zsh [options]

Options:
  --deep              Include installed third-party apps, disabled packages,
                      system app count, default launcher, accessibility
                      services and sensor list, plus the storage, RAM and CPU
                      tests and scorecard (use --no-benchmark to skip tests).
  --no-benchmark      With --deep, skip the storage/RAM/CPU tests and only run
                      the read-only deep inspection.
  --redact            Mask serial numbers, Android ID, device name, Wi-Fi/Bluetooth
                      MAC addresses, IP addresses and SSID identifiers.
  -o, --output DIR    Write reports to DIR: .log, .json, .html and .csv.
  -s, --serial ID     Use a specific device serial (default: first connected
                      authorized device).
  --storage-test      Run ONLY an auto-sized temp-file storage speed test.
  --storage-size SIZE Storage test size override (e.g. 2G, 2048M or 2048).
                      G multiplies by 1024 (2G = 2048 MiB).
                      Default: auto by storage type (HDD 256M, eMMC 1G,
                      UFS 3G, NVMe 5G; other types probe speed and scale).
  --ram-test          Run ONLY the RAM check (capacity/pressure/bandwidth).
  --stress-test       Run ONLY the CPU stress test (all cores) with a score.
  --stress-seconds N  Stress-test duration in seconds (5-600, default 30).
  --benchmark         Run storage + RAM + CPU tests and compute overall score.
  --no-color          Disable ANSI colors (also honors NO_COLOR).
  --color             Force ANSI colors even when not writing to a TTY.
  -h, --help          Show this help and exit.
  -V, --version       Show version and exit.

Requirements:
  - adb (Android Platform Tools) on PATH, or set DROIDWILD_ADB to its path.
  - perl (standard on macOS/Linux; used for JSON/HTML escaping, redaction
    and ADB command timeouts; checked at startup).
  - Android device connected over USB (or wireless ADB after `adb connect`)
    with USB debugging enabled and the RSA key authorized.
  - No root required; values Android does not expose to shell users are shown
    as N/A.

Examples:
  droidwild.zsh
  droidwild.zsh --deep --redact
  droidwild.zsh --output ~/Desktop/android-report
  droidwild.zsh --serial R58M123456A

Audit mode is read-only: no settings are changed, nothing is installed, and no
personal files are read or written. Benchmark modes (--storage-test, --ram-test,
--stress-test, --benchmark, and --deep unless --no-benchmark is given) create a
temporary file under /data/local/tmp and run CPU load; the file is deleted on
exit. droidwild only uses the network to automatically download Android Platform
Tools (adb) if missing; no telemetry.
EOF
}

parse_args() {
  while (( $# )); do
    case "$1" in
      --deep) DEEP=1 ;;
      --no-benchmark) NO_BENCHMARK=1 ;;
      --redact) REDACT=1 ;;
      -o|--output)
        shift
        [[ -n "${1:-}" ]] || die "--output requires a directory"
        OUTDIR="$1"
        ;;
      --output=*)
        OUTDIR="${1#*=}"
        [[ -n "$OUTDIR" ]] || die "--output requires a directory"
        ;;
      -s|--serial)
        shift
        [[ -n "${1:-}" ]] || die "--serial requires a device serial"
        SERIAL="$1"
        ;;
      --serial=*)
        SERIAL="${1#*=}"
        [[ -n "$SERIAL" ]] || die "--serial requires a device serial"
        ;;
      --storage-test)
        DO_STORAGE_TEST=1
        BENCH_MODE=1
        ;;
      --ram-test)
        DO_RAM_TEST=1
        BENCH_MODE=1
        ;;
      --stress-test)
        DO_CPU_TEST=1
        BENCH_MODE=1
        ;;
      --benchmark|--all-tests)
        DO_STORAGE_TEST=1
        DO_RAM_TEST=1
        DO_CPU_TEST=1
        BENCH_MODE=1
        ;;
      --storage-size)
        shift
        [[ -n "${1:-}" ]] || die "--storage-size requires a size (e.g. 2G, 2048M)"
        STORAGE_TEST_MB="$1"
        ;;
      --storage-size=*)
        STORAGE_TEST_MB="${1#*=}"
        ;;
      --stress-seconds)
        shift
        [[ -n "${1:-}" ]] || die "--stress-seconds requires seconds (5-600)"
        STRESS_SECONDS="$1"
        ;;
      --stress-seconds=*)
        STRESS_SECONDS="${1#*=}"
        ;;
      --no-color) COLOR_MODE="never" ;;
      --color) COLOR_MODE="always" ;;
      -h|--help) usage; exit 0 ;;
      -V|--version) print -r -- "${APP_NAME} ${VERSION}"; exit 0 ;;
      --) shift; break ;;
      -*) die "unknown option: $1 (try --help)" ;;
      *) die "unexpected argument: $1 (try --help)" ;;
    esac
    shift
  done
  (( $# )) && die "unexpected argument: $1 (try --help)"

  if [[ "$STORAGE_TEST_MB" == [Aa][Uu][Tt][Oo] ]]; then
    STORAGE_TEST_MB="auto"
  else
    local _size_mult=1
    case "$STORAGE_TEST_MB" in
      *[Gg]) STORAGE_TEST_MB="${STORAGE_TEST_MB%[Gg]}"; _size_mult=1024 ;;
      *[Mm]) STORAGE_TEST_MB="${STORAGE_TEST_MB%[Mm]}" ;;
    esac
    [[ "$STORAGE_TEST_MB" == <-> ]] || die "--storage-size must be auto or look like 2G, 2048M or 2048 (MiB)"
    (( ${#STORAGE_TEST_MB} <= 7 )) || die "--storage-size must be between 64 MiB and 16384 MiB"
    (( STORAGE_TEST_MB = STORAGE_TEST_MB * _size_mult ))
    (( STORAGE_TEST_MB >= 64 && STORAGE_TEST_MB <= 16384 )) || die "--storage-size must be between 64 MiB and 16384 MiB"
  fi

  [[ "$STRESS_SECONDS" == <-> ]] || die "--stress-seconds must be an integer between 5 and 600"
  (( STRESS_SECONDS >= 5 && STRESS_SECONDS <= 600 )) || die "--stress-seconds must be between 5 and 600"
}

auto_download_adb() {
  local os_name data_dir zip_url bundled
  case "$(uname -s)" in
    Darwin) os_name="darwin" ;;
    Linux) os_name="linux" ;;
    *) die "adb not found and automatic download is not supported on $(uname -s). Install Android Platform Tools manually or set DROIDWILD_ADB=/path/to/adb." ;;
  esac
  if ! have curl; then
    die "adb not found and curl is unavailable for automatic download. Install Android Platform Tools (macOS: brew install android-platform-tools; Linux: sudo apt install android-tools-adb) or set DROIDWILD_ADB=/path/to/adb."
  fi
  if ! have unzip; then
    die "adb not found and unzip is unavailable for automatic download. Install unzip or Android Platform Tools, or set DROIDWILD_ADB=/path/to/adb."
  fi
  data_dir="${XDG_DATA_HOME:-$HOME/.local/share}/droidwild"
  if ! mkdir -p -- "$data_dir" 2>/dev/null; then
    die "adb not found and could not create $data_dir for automatic download. Set DROIDWILD_ADB=/path/to/adb."
  fi
  zip_url="https://dl.google.com/android/repository/platform-tools-latest-${os_name}.zip"
  ADB_DOWNLOAD_TMP="$(mktemp "${TMPDIR:-/tmp}/droidwild-platform-tools.XXXXXX" 2>/dev/null)" || die "adb not found and could not create a temporary file for automatic download. Set DROIDWILD_ADB=/path/to/adb."
  print -u2 -r -- "adb not found. Downloading Android Platform Tools automatically..."
  if ! curl -fL --retry 3 --connect-timeout 15 -o "$ADB_DOWNLOAD_TMP" "$zip_url" >/dev/null 2>&1; then
    rm -f -- "$ADB_DOWNLOAD_TMP" 2>/dev/null
    ADB_DOWNLOAD_TMP=""
    die "adb not found and automatic download failed. Install Android Platform Tools manually (macOS: brew install android-platform-tools; Linux: sudo apt install android-tools-adb) or set DROIDWILD_ADB=/path/to/adb."
  fi
  if ! unzip -q -o "$ADB_DOWNLOAD_TMP" -d "$data_dir" >/dev/null 2>&1; then
    rm -f -- "$ADB_DOWNLOAD_TMP" 2>/dev/null
    ADB_DOWNLOAD_TMP=""
    die "adb not found and extracting the downloaded Platform Tools archive failed. Install Android Platform Tools manually or set DROIDWILD_ADB=/path/to/adb."
  fi
  rm -f -- "$ADB_DOWNLOAD_TMP" 2>/dev/null
  ADB_DOWNLOAD_TMP=""
  bundled="$data_dir/platform-tools/adb"
  [[ -x "$bundled" ]] || chmod +x "$bundled" 2>/dev/null
  if [[ ! -x "$bundled" ]]; then
    die "adb not found after automatic download. Install Android Platform Tools manually or set DROIDWILD_ADB=/path/to/adb."
  fi
  ADB="$bundled"
  print -u2 -r -- "adb ready: $bundled"
}

find_adb() {
  local bundled_adb="${XDG_DATA_HOME:-$HOME/.local/share}/droidwild/platform-tools/adb"
  if [[ -n "${DROIDWILD_ADB:-}" ]]; then
    if [[ ! -f "$DROIDWILD_ADB" || ! -x "$DROIDWILD_ADB" ]]; then
      die "DROIDWILD_ADB is set to '$DROIDWILD_ADB', which is not an executable adb file. Fix or unset DROIDWILD_ADB."
    fi
    ADB="$DROIDWILD_ADB"
  elif have adb; then
    ADB="$(command -v adb)"
  else
    local c
    for c in \
      "$HOME/Library/Android/sdk/platform-tools/adb" \
      "$bundled_adb" \
      "/opt/homebrew/bin/adb" \
      "/opt/homebrew/share/android-commandlinetools/platform-tools/adb" \
      "/usr/local/bin/adb" \
      "$HOME/Android/Sdk/platform-tools/adb" \
      "/usr/bin/adb"; do
      if [[ -x "$c" ]]; then
        ADB="$c"
        break
      fi
    done
  fi
  if [[ -z "$ADB" || ! -x "$ADB" ]]; then
    auto_download_adb
  fi

  if [[ "$COLOR_MODE" == "always" ]]; then
    COLOR_ON=1
  elif [[ "$COLOR_MODE" == "never" || -n "${NO_COLOR:-}" || ! -t 1 ]]; then
    COLOR_ON=0
  else
    COLOR_ON=1
  fi
}

adb_capture_to() {
  local timeout="$1"
  shift
  local out
  if have perl; then
    out="$(perl -e 'alarm shift; exec @ARGV' "$timeout" "$ADB" "$@" 2>/dev/null)"
  else
    out="$("$ADB" "$@" 2>/dev/null)"
  fi
  printf '%s' "$out" | tr -d '\r'
}

adb_capture() {
  adb_capture_to "${DROIDWILD_TIMEOUT:-20}" "$@"
}

cleanup() {
  if [[ -n "${BENCH_ADB_PIDS:-}" ]]; then
    adb_capture_to 10 -s "$SERIAL" shell "for p in \$(cat $BENCH_ADB_PIDS 2>/dev/null); do kill -9 \$p 2>/dev/null; done; rm -f $BENCH_ADB_PIDS" >/dev/null 2>&1 || true
    BENCH_ADB_PIDS=""
  fi
  if [[ -n "${BENCH_ADB_FILE:-}" ]]; then
    adb_capture_to 30 -s "$SERIAL" shell "rm -f $BENCH_ADB_FILE" >/dev/null 2>&1 || true
    BENCH_ADB_FILE=""
  fi
  if [[ -n "${ADB_DOWNLOAD_TMP:-}" && -e "$ADB_DOWNLOAD_TMP" ]]; then
    rm -f -- "$ADB_DOWNLOAD_TMP" 2>/dev/null
  fi
}

adb_shell() {
  adb_capture -s "$SERIAL" shell "$@"
}

adb_sh() {
  adb_capture -s "$SERIAL" shell "$1"
}

detect_device() {
  local out line
  out="$(adb_capture devices -l)"
  local -a serials states
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    [[ "$line" == "List of devices"* ]] && continue
    [[ "$line" == \** ]] && continue
    [[ "$line" == "adb "* ]] && continue
    local ser st rest
    read -r ser st rest <<< "$line"
    [[ -n "$ser" && -n "$st" ]] || continue
    serials+=("$ser")
    states+=("$st")
  done < <(printf '%s\n' "$out")

  if (( ${#serials[@]} == 0 )); then
    die "no Android device detected by adb.
Connect the phone with a data-capable USB cable, unlock it, enable
Developer options -> USB debugging, and accept the RSA fingerprint prompt.
Then check: $ADB devices -l"
  fi

  if [[ -n "$SERIAL" ]]; then
    local found=0 i
    for (( i = 1; i <= ${#serials[@]}; i++ )); do
      if [[ "${serials[$i]}" == "$SERIAL" ]]; then
        found=1
        if [[ "${states[$i]}" != "device" ]]; then
          case "${states[$i]}" in
            unauthorized) die "device ${SERIAL} is unauthorized. Unlock it and accept the USB debugging RSA prompt, then retry." ;;
            offline) die "device ${SERIAL} is offline. Reconnect USB or run: $ADB reconnect offline" ;;
            *) die "device ${SERIAL} is in state '${states[$i]}', not 'device'." ;;
          esac
        fi
      fi
    done
    (( found )) || die "device serial '${SERIAL}' not found in: $ADB devices -l"
    add_term "$SERIAL"
    return
  fi

  local chosen="" chosen_i=0 i
  local -a unauthorized offline others
  for (( i = 1; i <= ${#serials[@]}; i++ )); do
    if [[ "${states[$i]}" == "device" ]]; then
      if [[ -z "$chosen" ]]; then
        chosen="${serials[$i]}"
        chosen_i=$i
      fi
    elif [[ "${states[$i]}" == "unauthorized" ]]; then
      unauthorized+=("${serials[$i]}")
    elif [[ "${states[$i]}" == "offline" ]]; then
      offline+=("${serials[$i]}")
    else
      others+=("${serials[$i]}:${states[$i]}")
    fi
  done

  if [[ -z "$chosen" ]]; then
    if (( ${#unauthorized[@]} > 0 )); then
      die "connected device is unauthorized (${(j:, :)unauthorized}).
Unlock the phone, tap 'Allow' on the USB debugging RSA prompt, then retry.
If no prompt appears: $ADB kill-server && $ADB start-server"
    fi
    if (( ${#offline[@]} > 0 )); then
      die "connected device is offline (${(j:, :)offline}). Reconnect USB or run: $ADB reconnect offline"
    fi
    die "no device in 'device' state (found: ${(j:, :)others}). Check USB debugging authorization."
  fi

  SERIAL="$chosen"
  add_term "$SERIAL"
  if (( ${#serials[@]} > 1 )); then
    DEVICE_NOTE="Multiple adb devices detected; using first authorized device: ${SERIAL}. Use --serial to choose another."
  fi
}

# ---------------------------------------------------------------------------
# Android data collection
# ---------------------------------------------------------------------------
prop() {
  local key="$1"
  printf '%s\n' "$PROPS" | awk -v key="$key" '
    {
      if (index($0, "[" key "]: [") == 1) {
        line = $0
        sub(/^\[[^]]*\]: \[/, "", line)
        sub(/\]$/, "", line)
        print line
        exit
      }
    }'
}

feature_has() {
  printf '%s\n' "$PM_FEATURES" | grep -Fqx "feature:$1"
}

feature_has_any() {
  local f
  for f in "$@"; do
    feature_has "$f" && return 0
  done
  return 1
}

feature_label() {
  if feature_has_any "$@"; then
    print -r -- "Yes"
  else
    print -r -- "Not declared"
  fi
}

collect_device_data() {
  PROPS="$(adb_shell getprop)"
  DUMPSYS_BATTERY="$(adb_shell dumpsys battery)"
  DUMPSYS_DISKSTATS="$(adb_sh "dumpsys diskstats | head -n 60")"
  MEMINFO="$(adb_shell cat /proc/meminfo)"
  CPUINFO="$(adb_shell cat /proc/cpuinfo)"
  CPU_PRESENT="$(adb_shell ls /sys/devices/system/cpu)"
  CPU_FREQ="$(adb_sh 'for c in /sys/devices/system/cpu/cpu[0-9]*; do cat $c/cpufreq/cpuinfo_max_freq 2>/dev/null; done | sort -n | tail -1')"
  if [[ "$(trim "$CPU_FREQ")" != <-> ]]; then
    CPU_FREQ="$(adb_shell cat /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq)"
  fi
  CPU_FREQ="$(trim "$CPU_FREQ")"
  UPTIME_RAW="$(adb_shell cat /proc/uptime)"
  KERNEL_VERSION="$(adb_shell uname -r)"
  WM_SIZE="$(adb_shell wm size)"
  WM_DENSITY="$(adb_shell wm density)"
  REFRESH_RAW="$(adb_sh "dumpsys display | grep -oE 'fps=[0-9.]+' | sort -u | head -n 5")"
  GETENFORCE="$(adb_shell getenforce)"
  DF_DATA="$(adb_shell df -k /data)"
  IP_ADDR="$(adb_shell ip addr)"
  IP_ROUTE="$(adb_shell ip route)"
  IP_ROUTE_GET="$(adb_shell ip route get 8.8.8.8)"
  WIFI_STATUS="$(adb_shell cmd wifi status)"
  PM_FEATURES="$(adb_shell pm list features)"
  DEVICE_POLICY="$(adb_shell dumpsys device_policy)"
  SETTINGS_ANDROID_ID="$(adb_shell settings get secure android_id)"
  SETTINGS_ADB_ENABLED="$(adb_shell settings get global adb_enabled)"
  SETTINGS_DEV_SETTINGS="$(adb_shell settings get global development_settings_enabled)"
  SETTINGS_DEVICE_NAME="$(adb_shell settings get global device_name)"
  LOCKSCREEN_DISABLED="$(adb_shell locksettings get-disabled)"
  LOCK_SCREEN_SETTING="$(adb_shell settings get secure lockscreen.disabled)"
  GMS_VERSION="$(adb_sh "dumpsys package com.google.android.gms | grep -m1 versionName")"
  VENDING_VERSION="$(adb_sh "dumpsys package com.android.vending | grep -m1 versionName")"
  ROOT_CHECK="$(adb_sh "command -v su 2>/dev/null; pm list packages | grep -Ei 'magisk|superuser|kernelsu|topjohnwu' 2>/dev/null")"
  BAT_FULL_RAW="$(adb_shell cat /sys/class/power_supply/battery/charge_full)"
  BAT_DESIGN_RAW="$(adb_shell cat /sys/class/power_supply/battery/charge_full_design)"
  collect_android_storage_details

  # Register identifiers for --redact (applied retroactively before rendering)
  add_term "$(prop ro.serialno)"
  add_term "$(prop ro.boot.serialno)"
  add_term "$SETTINGS_ANDROID_ID"
  add_term "$SETTINGS_DEVICE_NAME"
  add_term "$(prop ro.boot.hostname)"
  add_term "$(prop ro.boot.wifimacaddr)"
  add_term "$(prop ro.boot.btmacaddr)"
  add_term "$STORAGE_SERIAL"
}

collect_android_storage_details() {
  local script out
  script="$(cat <<'SHEOF'
boot=$(getprop ro.boot.bootdevice 2>/dev/null)
rd() { if [ -r "$1" ]; then cat "$1" 2>/dev/null | tr -d "\r\n"; fi; }
blks=""
for d in /sys/block/*; do
  n=${d##*/}
  case "$n" in loop*|ram*|zram*|dm-*|md*|sr*) continue;; esac
  blks="$blks $n"
done
pick=""
for pref in nvme sd mmcblk; do
  for n in $blks; do
    case "$n" in
      ${pref}*) if [ -z "$pick" ]; then pick=$n; fi;;
    esac
  done
done
if [ -z "$pick" ]; then pick=$(echo $blks | awk '{print $1}'); fi
base="/sys/block/$pick"
rot=$(rd "$base/queue/rotational")
vendor=$(rd "$base/device/vendor")
model=$(rd "$base/device/model")
name=$(rd "$base/device/name")
serial=$(rd "$base/device/serial")
manfid=$(rd "$base/device/manfid")
devtype=$(rd "$base/device/type")
fw=$(rd "$base/device/firmware_rev")
procnames=""
for h in /sys/class/scsi_host/host*; do
  p=$(rd "$h/proc_name"); if [ -n "$p" ]; then procnames="$procnames $p"; fi
done
ufs_present=0
if [ -d /sys/class/ufs ]; then ufs_present=1; fi
case "$boot" in *ufs*) ufs_present=1;; esac
case "$procnames" in *ufshcd*|*ufs*) ufs_present=1;; esac
nvme_cls=""
for x in /sys/class/nvme/nvme*; do if [ -d "$x" ]; then nvme_cls="$x"; break; fi; done
stype="other"
case "$pick" in
  nvme*) stype="nvme";;
  mmcblk*)
    if [ "$devtype" = "SD" ]; then stype="other"; else stype="emmc"; fi;;
  sd*)
    if [ "$ufs_present" = "1" ]; then stype="ufs"
    elif [ "$rot" = "1" ]; then stype="hdd"
    else stype="other"; fi;;
esac
case "$boot" in *ufshc*|*ufs*) if [ "$stype" = "other" ] || [ -z "$pick" ]; then stype="ufs"; fi;; esac
if [ -z "$model" ]; then
  if [ "$stype" = "emmc" ] || [ "$stype" = "ufs" ]; then model="$name"; fi
fi
nand=""
case "$manfid" in
  0x15|15) nand="Samsung";;
  0x90|90) nand="SK Hynix";;
  0x2c|2c) nand="Micron";;
  0x45|45) nand="SanDisk/Western Digital";;
  0x11|11|0x98|98) nand="Toshiba/Kioxia";;
  0x70|70) nand="Kingston";;
  "") ;;
  *) nand="JEDEC $manfid";;
esac
if [ -z "$nand" ] && [ -n "$vendor" ]; then nand="$vendor"; fi
ctrl=""
case "$pick" in
  nvme*) ctrl=$(rd "$nvme_cls/model"); if [ -z "$ctrl" ]; then ctrl="NVMe controller"; fi;;
  mmcblk*) ctrl="MMC/eMMC host controller";;
  sd*) ctrl=$(echo $procnames | awk '{print $1}'); if [ -z "$ctrl" ]; then if [ "$stype" = "ufs" ]; then ctrl="UFS host controller"; else ctrl="SCSI/SATA controller"; fi; fi;;
  *) ctrl=$(echo $procnames | awk '{print $1}');;
esac
if [ -n "$boot" ]; then ctrl="$ctrl ($boot)"; fi
echo "storage_type=$stype"
echo "storage_node=$pick"
echo "storage_model=$model"
echo "storage_serial=$serial"
echo "storage_nand=$nand"
echo "storage_controller=$ctrl"
echo "storage_vendor=$vendor"
echo "storage_firmware=$fw"
SHEOF
)"
  out="$(adb_sh "$script")"
  STORAGE_TYPE="$(bench_helper_kv "$out" "storage_type")"
  STORAGE_NODE="$(bench_helper_kv "$out" "storage_node")"
  STORAGE_MODEL="$(bench_helper_kv "$out" "storage_model")"
  STORAGE_SERIAL="$(bench_helper_kv "$out" "storage_serial")"
  STORAGE_NAND="$(bench_helper_kv "$out" "storage_nand")"
  STORAGE_CONTROLLER="$(bench_helper_kv "$out" "storage_controller")"
  STORAGE_VENDOR="$(bench_helper_kv "$out" "storage_vendor")"
  STORAGE_FIRMWARE="$(bench_helper_kv "$out" "storage_firmware")"
  [[ -n "$STORAGE_TYPE" ]] || STORAGE_TYPE="other"
}

storage_type_label() {
  case "$1" in
    hdd) print -r -- "HDD (hard disk drive)" ;;
    emmc) print -r -- "eMMC (embedded flash)" ;;
    ufs) print -r -- "UFS (Universal Flash Storage)" ;;
    nvme) print -r -- "NVMe SSD" ;;
    *) print -r -- "Other/unknown (${1:-unknown})" ;;
  esac
}

storage_type_default_mb() {
  case "$1" in
    hdd) print -r -- 256 ;;
    emmc) print -r -- 1024 ;;
    ufs) print -r -- 3072 ;;
    nvme) print -r -- 5120 ;;
    *) print -r -- "" ;;
  esac
}

get_crypto_summary() {
  local raw type meta fmode details=""
  raw="$(prop ro.crypto.state)"
  type="$(prop ro.crypto.type)"
  meta="$(prop ro.crypto.volume.metadata.method)"
  fmode="$(prop ro.crypto.volume.filenames_mode)"
  [[ -n "$type" ]] && details+="${type}-based"
  [[ -n "$meta" ]] && details+="${details:+, }metadata=${meta}"
  [[ -n "$fmode" ]] && details+="${details:+, }filenames=${fmode}"
  if [[ "$raw" == "unencrypted" ]]; then
    print -r -- "unencrypted"
  elif [[ "$raw" == "encrypted" ]]; then
    print -r -- "encrypted${details:+ (${details})}"
  elif [[ -n "$meta$fmode$type" ]]; then
    print -r -- "encrypted${details:+ (${details})}${raw:+ [ro.crypto.state=${raw}]}"
  elif [[ -n "$raw" ]]; then
    print -r -- "${raw}${details:+ (${details})}"
  else
    print -r -- "Unknown"
  fi
}

get_crypto_state_class() {
  local raw type meta fmode
  raw="$(prop ro.crypto.state)"
  type="$(prop ro.crypto.type)"
  meta="$(prop ro.crypto.volume.metadata.method)"
  fmode="$(prop ro.crypto.volume.filenames_mode)"
  if [[ "$raw" == "unencrypted" ]]; then
    print -r -- "unencrypted"
  elif [[ "$raw" == "encrypted" || -n "$meta$fmode$type" ]]; then
    print -r -- "encrypted"
  elif [[ -n "$raw" ]]; then
    print -r -- "$raw"
  else
    print -r -- "unknown"
  fi
}

# ---------------------------------------------------------------------------
# Section: Identity
# ---------------------------------------------------------------------------
collect_identity() {
  section "Identity"

  local manufacturer brand model device android api build_id patch kernel baseband abi abilist
  manufacturer="$(prop ro.product.manufacturer)"
  brand="$(prop ro.product.brand)"
  model="$(prop ro.product.model)"
  device="$(prop ro.product.device)"
  android="$(prop ro.build.version.release)"
  api="$(prop ro.build.version.sdk)"
  build_id="$(prop ro.build.id)"
  patch="$(prop ro.build.version.security_patch)"
  kernel="$KERNEL_VERSION"
  [[ -n "$kernel" ]] || kernel="$(prop ro.kernel.version)"
  baseband="$(prop gsm.version.baseband)"
  abi="$(prop ro.product.cpu.abi)"
  abilist="$(prop ro.product.cpu.abilist)"

  row "Manufacturer" "$manufacturer"
  row "Brand" "$brand"
  row "Model" "$model"
  row "Device Codename" "$device"
  row "Android Version" "$android"
  row "API Level" "$api"
  row "Build ID" "$build_id"
  row "Security Patch" "$patch"
  row "Kernel" "$kernel"
  row "Baseband" "$baseband"
  row "ABI" "${abi}${abilist:+ (${abilist})}"

  local soc_mfr soc_model chip hw_from_cpu
  soc_mfr="$(prop ro.soc.manufacturer)"
  soc_model="$(prop ro.soc.model)"
  chip="$(trim "${soc_mfr} ${soc_model}")"
  if [[ -z "$chip" ]]; then
    chip="$(prop ro.board.platform)"
  fi
  if [[ -z "$chip" ]]; then
    chip="$(prop ro.hardware)"
  fi
  hw_from_cpu="$(printf '%s\n' "$CPUINFO" | awk -F': ' '/^Hardware[ \t]*:/ {print $2; exit}')"
  if [[ -z "$chip" ]]; then
    chip="$hw_from_cpu"
  fi
  row "Chipset" "$chip"

  local cpu_cores=""
  if [[ -n "$CPU_PRESENT" ]]; then
    cpu_cores="$(printf '%s\n' "$CPU_PRESENT" | grep -c '^cpu[0-9][0-9]*$')"
  fi
  if [[ -z "$cpu_cores" || "$cpu_cores" == 0 ]]; then
    cpu_cores="$(printf '%s\n' "$CPUINFO" | grep -cE '^processor[[:space:]]*:')"
  fi
  row "CPU Cores" "$cpu_cores"

  if [[ "$CPU_FREQ" == <-> && "$CPU_FREQ" -gt 0 ]]; then
    row "Max CPU Frequency" "$(awk -v k="$CPU_FREQ" 'BEGIN { printf "%.2f GHz", k / 1000000 }')"
  fi

  local mem_total_kb mem_avail_kb mem_summary=""
  mem_total_kb="$(printf '%s\n' "$MEMINFO" | awk '/^MemTotal:/ { print $2; exit }')"
  mem_avail_kb="$(printf '%s\n' "$MEMINFO" | awk '/^MemAvailable:/ { print $2; exit }')"
  if [[ -z "$mem_avail_kb" ]]; then
    mem_avail_kb="$(printf '%s\n' "$MEMINFO" | awk '/^MemFree:/ { print $2; exit }')"
  fi
  if [[ "$mem_total_kb" == <-> ]]; then
    if [[ "$mem_avail_kb" == <-> ]]; then
      mem_summary="$(awk -v t="$mem_total_kb" -v a="$mem_avail_kb" 'BEGIN { printf "%.1f GB total, %.1f GB available (%.0f%%)", t/1048576, a/1048576, a/t*100 }')"
    else
      mem_summary="$(awk -v t="$mem_total_kb" 'BEGIN { printf "%.1f GB total", t/1048576 }')"
    fi
  fi
  row "Memory (RAM)" "$mem_summary"

  row "Serial Number" "$(prop ro.serialno)"
  row "Android ID" "$SETTINGS_ANDROID_ID"
  row "Device Name" "$SETTINGS_DEVICE_NAME"

  local up_secs up_fmt=""
  up_secs="$(printf '%s\n' "$UPTIME_RAW" | awk '{ print $1; exit }')"
  if [[ "$up_secs" == <-> || "$up_secs" == <->.* ]]; then
    up_fmt="$(awk -v s="$up_secs" 'BEGIN {
      s = int(s); d = int(s/86400); s -= d*86400; h = int(s/3600); s -= h*3600; m = int(s/60)
      out = ""
      if (d > 0) out = out d " day" (d==1?"":"s") ", "
      out = out h " hour" (h==1?"":"s") ", " m " minute" (m==1?"":"s")
      print out
    }')"
  fi
  row "Uptime" "$up_fmt"
  row "Time Zone" "$(prop persist.sys.timezone)"

  MANUFACTURER="$manufacturer"
  MODEL="$model"
  ANDROID_VERSION="$android"
  API_LEVEL="$api"
  SECURITY_PATCH="$patch"

  if [[ -n "${DEVICE_NOTE:-}" ]]; then
    note "$DEVICE_NOTE"
  fi
}

# ---------------------------------------------------------------------------
# Section: Battery
# ---------------------------------------------------------------------------
collect_battery() {
  section "Battery"

  local level scale charge status_num bat_status health_num bat_health present
  local voltage_raw voltage temp_raw temp technology counter_raw counter
  level="$(kv_get "$DUMPSYS_BATTERY" "level")"
  scale="$(kv_get "$DUMPSYS_BATTERY" "scale")"
  status_num="$(kv_get "$DUMPSYS_BATTERY" "status")"
  health_num="$(kv_get "$DUMPSYS_BATTERY" "health")"
  present="$(kv_get "$DUMPSYS_BATTERY" "present")"
  voltage_raw="$(kv_get "$DUMPSYS_BATTERY" "voltage")"
  temp_raw="$(kv_get "$DUMPSYS_BATTERY" "temperature")"
  technology="$(kv_get "$DUMPSYS_BATTERY" "technology")"
  counter_raw="$(kv_get "$DUMPSYS_BATTERY" "charge counter")"

  case "$status_num" in
    2) bat_status="Charging" ;;
    3) bat_status="Discharging" ;;
    4) bat_status="Not charging" ;;
    5) bat_status="Full" ;;
    1) bat_status="Unknown" ;;
    *) bat_status="${status_num:-Unknown}" ;;
  esac
  case "$health_num" in
    2) bat_health="Good" ;;
    3) bat_health="Overheat" ;;
    4) bat_health="Dead" ;;
    5) bat_health="Over voltage" ;;
    6) bat_health="Unspecified failure" ;;
    7) bat_health="Cold" ;;
    1) bat_health="Unknown" ;;
    *) bat_health="${health_num:-Unknown}" ;;
  esac

  if [[ "$level" == <-> ]]; then
    if [[ "$scale" == <-> && "$scale" != 100 && "$scale" -gt 0 ]]; then
      charge="$(awk -v l="$level" -v s="$scale" 'BEGIN { printf "%.0f%%", l/s*100 }')"
    else
      charge="${level}%"
    fi
  else
    charge="N/A"
  fi

  local power_source="Battery"
  [[ "$(kv_get "$DUMPSYS_BATTERY" "AC powered")" == "true" ]] && power_source="AC"
  [[ "$(kv_get "$DUMPSYS_BATTERY" "USB powered")" == "true" ]] && power_source="USB"
  [[ "$(kv_get "$DUMPSYS_BATTERY" "Wireless powered")" == "true" ]] && power_source="Wireless"

  local temp_c="" temp_summary="N/A"
  if [[ "$temp_raw" == <-> || "$temp_raw" == -<-> ]]; then
    temp_c="$(awk -v t="$temp_raw" 'BEGIN { printf "%.1f", t / 10 }')"
    temp_summary="${temp_c} C"
  fi

  local voltage_summary="N/A"
  if [[ "$voltage_raw" == <-> ]]; then
    voltage_summary="${voltage_raw} mV ($(awk -v v="$voltage_raw" 'BEGIN { printf "%.2f", v / 1000 }') V)"
  fi

  local counter_summary="N/A"
  if [[ "$counter_raw" == <-> ]]; then
    counter_summary="$(awk -v c="$counter_raw" 'BEGIN { printf "%.0f mAh (%d uAh)", c/1000, c }')"
  fi

  local cycles
  cycles="$(printf '%s\n' "$DUMPSYS_BATTERY" | sed -nE 's/^[[:space:]]*[Cc]ycle[ _][Cc]ount[[:space:]]*:[[:space:]]*([0-9]+).*/\1/p' | head -1)"

  row "Charge Level" "$charge"
  row "Status" "$bat_status"
  row "Health" "$bat_health"
  row "Power Source" "$power_source"
  row "Temperature" "$temp_summary"
  row "Voltage" "$voltage_summary"
  row "Technology" "$technology"
  local full_raw design_raw full_mah design_mah wear_display wear_num
  full_raw="$(trim "$BAT_FULL_RAW")"
  design_raw="$(trim "$BAT_DESIGN_RAW")"
  full_mah=""
  design_mah=""
  wear_display="N/A (sysfs not readable on this device)"
  wear_num=""
  if [[ "$full_raw" == <-> && "$design_raw" == <-> && "$design_raw" -gt 0 ]]; then
    full_mah="$(awk -v v="$full_raw" 'BEGIN { printf "%.0f", v / 1000 }')"
    design_mah="$(awk -v v="$design_raw" 'BEGIN { printf "%.0f", v / 1000 }')"
    wear_num="$(awk -v d="$design_raw" -v f="$full_raw" 'BEGIN { printf "%.1f", (d - f) / d * 100 }')"
    wear_display="${wear_num}% (computed from charge_full vs charge_full_design)"
  fi

  row "Charge Counter" "$counter_summary"
  row "Design Capacity" "${design_mah:+${design_mah} mAh}"
  row "Full Charge Capacity" "${full_mah:+${full_mah} mAh}"
  row "Computed Wear" "$wear_display"
  row "Cycle Count" "${cycles:-N/A (not exposed by Android)}"
  row "Present" "$present"

  BAT_HEALTH="$bat_health"
  BAT_TEMP_C="$temp_c"
  BAT_WEAR_NUM="$wear_num"
  BAT_CYCLES="${cycles:-}"
}

# ---------------------------------------------------------------------------
# Section: Storage
# ---------------------------------------------------------------------------
collect_storage() {
  section "Storage"

  local df_line total_k used_k avail_k use_pct
  df_line="$(printf '%s\n' "$DF_DATA" | awk 'NF >= 5 { line=$0 } END { print line }')"
  total_k="$(printf '%s\n' "$df_line" | awk '{ print $(NF-4) }')"
  used_k="$(printf '%s\n' "$df_line" | awk '{ print $(NF-3) }')"
  avail_k="$(printf '%s\n' "$df_line" | awk '{ print $(NF-2) }')"
  use_pct="$(printf '%s\n' "$df_line" | awk '{ print $(NF-1) }')"

  FREE_PCT=""
  if [[ "$total_k" == <-> && "$used_k" == <-> && "$avail_k" == <-> && "$total_k" -gt 0 ]]; then
    row "Storage (/data)" "$(awk -v t="$total_k" -v u="$used_k" -v a="$avail_k" -v p="$use_pct" 'BEGIN { printf "%.1f GB total, %.1f GB used (%.0f%%), %.1f GB available", t/1048576, u/1048576, u/t*100, a/1048576 }')"
    FREE_PCT="$(awk -v a="$avail_k" -v t="$total_k" 'BEGIN { printf "%.0f", a/t*100 }')"
    row "Space Used" "$(awk -v u="$used_k" -v t="$total_k" 'BEGIN { printf "%.1f%%", u/t*100 }')"
    row "Free Space" "${FREE_PCT}%"
  else
    row "Storage (/data)" "N/A"
    note "df -k /data did not return parsable storage numbers."
  fi

  local ds
  ds="$(printf '%s\n' "$DUMPSYS_DISKSTATS" | grep -iE 'lifetime|Data-Free|Cache-Free|System-Free|Metadata-Free' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+/ /g' | head -4 | join_lines)"
  row "Disk Stats" "${ds:-N/A}"

  row "Drive Type" "$(storage_type_label "$STORAGE_TYPE")"
  row "Drive Node" "${STORAGE_NODE:-N/A}"
  row "Drive Model" "${STORAGE_MODEL:-N/A}"
  row "Drive Serial" "${STORAGE_SERIAL:-N/A}"
  row "NAND Maker" "${STORAGE_NAND:-N/A (not exposed)}"
  row "Drive Controller" "${STORAGE_CONTROLLER:-N/A}"
  if [[ -n "$STORAGE_VENDOR" ]]; then
    row "Drive Vendor" "$STORAGE_VENDOR"
  fi
  row "Drive Firmware" "${STORAGE_FIRMWARE:-N/A}"

  ENCRYPTION_STATE="$(get_crypto_state_class)"
  row "Encryption State" "$(get_crypto_summary)"
}

# ---------------------------------------------------------------------------
# Section: Security & Locks
# ---------------------------------------------------------------------------
collect_security() {
  section "Security & Locks"

  local vb_state flash_locked vbmeta vb_display bootloader_state
  vb_state="$(prop ro.boot.verifiedbootstate)"
  flash_locked="$(prop ro.boot.flash.locked)"
  vbmeta="$(prop ro.boot.vbmeta.device_state)"

  bootloader_state="Unknown"
  if [[ "$flash_locked" == "0" || "$vbmeta" == "unlocked" || "$vb_state" == "orange" || "$vb_state" == "red" ]]; then
    bootloader_state="Unlocked"
  elif [[ "$vb_state" == "yellow" ]]; then
    bootloader_state="Locked (custom key)"
  elif [[ "$flash_locked" == "1" || "$vbmeta" == "locked" || "$vb_state" == "green" ]]; then
    bootloader_state="Locked"
  fi

  local vb_map="$vb_state"
  case "$vb_state" in
    green) vb_display="green (locked, stock verified boot)" ;;
    yellow) vb_display="yellow (locked, custom signing key)" ;;
    orange) vb_display="orange (bootloader unlocked)" ;;
    red) vb_display="red (verification failed / unlocked)" ;;
    "") vb_display="N/A" ;;
    *) vb_display="$vb_state" ;;
  esac

  local build_tags build_type selinux
  build_tags="$(prop ro.build.tags)"
  build_type="$(prop ro.build.type)"
  selinux="$(trim "$GETENFORCE")"
  [[ -n "$selinux" ]] || selinux="Unknown"

  row "Bootloader" "$bootloader_state${vb_state:+ (verified boot: ${vb_state})}"
  row "Verified Boot State" "$vb_display"
  row "Build Tags" "${build_tags:-Unknown}"
  row "Build Type" "${build_type:-Unknown}"
  row "SELinux" "$selinux"

  row "Encryption" "$(get_crypto_summary)"

  local patch patch_age_days="" patch_display patch_re
  patch_re='^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
  patch="$(prop ro.build.version.security_patch)"
  if [[ "$patch" =~ $patch_re ]] && have perl; then
    patch_age_days="$(perl -MPOSIX -MTime::Local=timelocal -e '
      my $p = shift;
      my ($y,$m,$d) = split(/-/, $p);
      my $t = eval { timelocal(0,0,0,$d,$m-1,$y) };
      if (!defined $t) { exit 1 }
      my $days = int((time() - $t) / 86400);
      print $days;
    ' "$patch" 2>/dev/null)"
  fi
  patch_display="${patch:-Unknown}"
  if [[ "$patch_age_days" == <-> ]]; then
    patch_display="${patch} (${patch_age_days} days ago)"
  fi
  row "Security Patch" "$patch_display"

  local root_lines root_found=0
  root_lines="$(printf '%s\n' "$ROOT_CHECK" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//' | grep -v '^$' | head -5 | join_lines)"
  if [[ -n "$root_lines" ]]; then
    root_found=1
    row "Root Indicators" "$root_lines"
  else
    row "Root Indicators" "None detected"
  fi
  local debuggable
  debuggable="$(prop ro.debuggable)"
  row "Build Debuggable" "${debuggable:-Unknown}"

  local lock_state lock_display
  lock_state="unknown"
  lock_display="Unknown (not exposed to shell on this Android build)"
  local lsd
  lsd="$(trim "$LOCKSCREEN_DISABLED" | tr '[:upper:]' '[:lower:]')"
  case "$lsd" in
    true)
      lock_state="disabled"
      lock_display="Disabled (no secure lock set)"
      ;;
    false)
      lock_state="enabled"
      lock_display="Enabled (secure lock set)"
      ;;
    *)
      case "$(trim "$LOCK_SCREEN_SETTING")" in
        1) lock_state="disabled"; lock_display="Disabled (lockscreen.disabled=1)" ;;
        0) lock_state="enabled"; lock_display="Enabled (lockscreen.disabled=0)" ;;
      esac
      ;;
  esac
  row "Screen Lock" "$lock_display"

  local admins admin_display admin_count
  admins="$(printf '%s\n' "$DEVICE_POLICY" | sed -nE 's/.*ComponentInfo\{([^}]*)\}.*/\1/p' | sort -u)"
  admin_count=0
  [[ -n "$admins" ]] && admin_count="$(printf '%s\n' "$admins" | count_lines)"
  admin_display="$(printf '%s\n' "$admins" | head -6 | join_lines)"
  if [[ -n "$admin_display" ]]; then
    row "Device Admin Apps" "${admin_count}: ${admin_display}"
  else
    row "Device Admin Apps" "None detected"
  fi

  local dev_opts adb_enabled
  dev_opts="$(trim "$SETTINGS_DEV_SETTINGS")"
  adb_enabled="$(trim "$SETTINGS_ADB_ENABLED")"
  local dev_display adb_display
  case "$dev_opts" in
    1) dev_display="Enabled" ;;
    0) dev_display="Disabled" ;;
    *) dev_display="${dev_opts:-Unknown}" ;;
  esac
  case "$adb_enabled" in
    1) adb_display="Enabled" ;;
    0) adb_display="Disabled" ;;
    *) adb_display="${adb_enabled:-Unknown}" ;;
  esac
  row "Developer Options" "$dev_display"
  row "USB Debugging (ADB)" "$adb_display"

  local gms ver vending vver
  gms="$(kv_get "$GMS_VERSION" "versionName")"
  [[ -n "$gms" ]] || gms="$(printf '%s' "$GMS_VERSION" | sed -nE 's/.*versionName=([^[:space:]]+).*/\1/p' | head -1)"
  ver="$(kv_get "$VENDING_VERSION" "versionName")"
  [[ -n "$ver" ]] || ver="$(printf '%s' "$VENDING_VERSION" | sed -nE 's/.*versionName=([^[:space:]]+).*/\1/p' | head -1)"
  row "Google Play Services" "${gms:-Not installed or unavailable}"
  row "Google Play Store" "${ver:-Not installed or unavailable}"

  note "Play Protect status, Google account, and FRP state are not exposed to ADB without signing in; verify on-device."
  note "Sensitive hardware IDs (IMEI/MEID) are intentionally not queried; Android restricts them to privileged apps."

  BOOTLOADER_STATE="$bootloader_state"
  SELINUX_STATE="$selinux"
  BUILD_TAGS="$build_tags"
  BUILD_TYPE="$build_type"
  PATCH_AGE_DAYS="$patch_age_days"
  ROOT_FOUND="$root_found"
  SCREEN_LOCK_STATE="$lock_state"
  DEV_OPTIONS_STATE="$dev_opts"
  ADB_ENABLED_STATE="$adb_enabled"
  ADMIN_COUNT="$admin_count"
}

# ---------------------------------------------------------------------------
# Section: Display & Hardware
# ---------------------------------------------------------------------------
collect_hardware() {
  section "Display & Hardware"

  local phys_size over_size phys_density over_density
  phys_size="$(printf '%s\n' "$WM_SIZE" | sed -nE 's/^Physical size:[[:space:]]*//p' | head -1)"
  over_size="$(printf '%s\n' "$WM_SIZE" | sed -nE 's/^Override size:[[:space:]]*//p' | head -1)"
  phys_density="$(printf '%s\n' "$WM_DENSITY" | sed -nE 's/^Physical density:[[:space:]]*//p' | head -1)"
  over_density="$(printf '%s\n' "$WM_DENSITY" | sed -nE 's/^Override density:[[:space:]]*//p' | head -1)"

  row "Screen Resolution" "${phys_size:-N/A}${over_size:+ (override: ${over_size})}"
  row "Screen Density" "${phys_density:+${phys_density} dpi}${over_density:+ (override: ${over_density} dpi)}"

  local refresh_rates
  refresh_rates="$(printf '%s\n' "$REFRESH_RAW" | sed -nE 's/.*fps=([0-9]+).*/\1/p' | sort -nu | awk '{printf "%s%s", (NR>1?", ":""), $1} END {if (NR>0) print " Hz"}')"
  [[ -n "$refresh_rates" ]] || refresh_rates="N/A (not reported)"
  row "Refresh Rates" "$refresh_rates"

  row "Camera" "$(feature_label android.hardware.camera android.hardware.camera.any)"
  row "Front Camera" "$(feature_label android.hardware.camera.front)"
  row "Camera Flash" "$(feature_label android.hardware.camera.flash)"
  row "NFC" "$(feature_label android.hardware.nfc)"
  row "Bluetooth LE" "$(feature_label android.hardware.bluetooth_le)"
  row "Wi-Fi" "$(feature_label android.hardware.wifi)"
  row "Cellular Radio" "$(feature_label android.hardware.telephony android.hardware.telephony.gsm)"
  row "GPS" "$(feature_label android.hardware.location.gps)"
  row "Fingerprint Sensor" "$(feature_label android.hardware.fingerprint)"
  row "USB Host" "$(feature_label android.hardware.usb.host)"
}

# ---------------------------------------------------------------------------
# Section: Network
# ---------------------------------------------------------------------------
collect_network() {
  section "Network"

  local wifi_summary wifi_mac ssid wifi_fields wifi_std wifi_rssi wifi_link wifi_freq wifi_details wifi_part wifi_iface ssid_unknown=0
  ssid="$(printf '%s\n' "$WIFI_STATUS" | sed -nE 's/.*connected to "([^"]+)".*/\1/p' | head -1)"
  if [[ -z "$ssid" ]]; then
    ssid="$(printf '%s\n' "$WIFI_STATUS" | sed -nE 's/.*SSID[:=][[:space:]]*"?([^",]+)"?.*/\1/p' | head -1)"
  fi
  ssid="$(trim "$ssid")"
  case "${ssid:l}" in
    ""|"<unknown ssid>"|"unknown"|"<none>"|"none") ssid=""; ssid_unknown=1 ;;
  esac
  [[ -n "$ssid" ]] && add_term "$ssid"

  wifi_fields="$(printf '%s' "$WIFI_STATUS" | tr ',' '\n')"
  wifi_std="$(printf '%s\n' "$wifi_fields" | sed -nE 's/^[[:space:]]*(WifiInfo: )?Wi-Fi standard:[[:space:]]*//p' | head -1)"
  wifi_rssi="$(printf '%s\n' "$wifi_fields" | sed -nE 's/^[[:space:]]*RSSI:[[:space:]]*(-?[0-9]+).*/\1/p' | head -1)"
  wifi_link="$(printf '%s\n' "$wifi_fields" | sed -nE 's/^[[:space:]]*Link speed:[[:space:]]*([0-9]+Mbps).*/\1/p' | head -1)"
  wifi_freq="$(printf '%s\n' "$wifi_fields" | sed -nE 's/^[[:space:]]*Frequency:[[:space:]]*([0-9]+MHz).*/\1/p' | head -1)"
  if [[ -n "$ssid" ]]; then
    wifi_summary="Connected to \"${ssid}\""
    wifi_details=""
    [[ -n "$wifi_std" ]] && wifi_details+="${wifi_details:+, }Wi-Fi standard ${wifi_std}"
    [[ -n "$wifi_rssi" ]] && wifi_details+="${wifi_details:+, }RSSI ${wifi_rssi} dBm"
    [[ -n "$wifi_link" ]] && wifi_details+="${wifi_details:+, }link ${wifi_link}"
    [[ -n "$wifi_freq" ]] && wifi_details+="${wifi_details:+, }${wifi_freq}"
    [[ -n "$wifi_details" ]] && wifi_summary+=" (${wifi_details})"
  elif (( ssid_unknown )); then
    wifi_summary="Connected (SSID hidden/unknown)"
  elif [[ "$WIFI_STATUS" == *"Wifi is disabled"* ]]; then
    wifi_summary="Disabled"
  elif [[ "$WIFI_STATUS" == *"Wifi is enabled"* ]]; then
    wifi_summary="Enabled (not connected)"
  else
    wifi_summary="N/A (cmd wifi status unavailable)"
  fi
  row "Wi-Fi Status" "$wifi_summary"

  wifi_iface="$(printf '%s\n' "$WIFI_STATUS" | grep -oE '(swlan|wlan|wl)[0-9]+' | head -1)"
  if [[ -z "$wifi_iface" ]]; then
    wifi_iface="$(printf '%s\n' "$IP_ADDR" | awk '
      /^[0-9]+: / {
        line=$0; sub(/^[0-9]+: /,"",line); sub(/[:@].*/,"",line)
        if (line ~ /^(swlan|wlan|wl)[0-9]+$/) { print line; exit }
      }')"
  fi
  [[ -n "$wifi_iface" ]] || wifi_iface="wlan0"
  wifi_mac="$(printf '%s\n' "$IP_ADDR" | awk -v iface="$wifi_iface" '
    $0 ~ "^[0-9]+: " iface "([:@]|$)" { inw=1; next }
    inw && /^[0-9]+: / { inw=0 }
    inw && /link\/ether/ { print $2; exit }
  ')"
  [[ -n "$wifi_mac" ]] && add_term "$wifi_mac"
  row "Wi-Fi MAC Address" "${wifi_mac:-N/A}"

  local ipv4s
  ipv4s="$(printf '%s\n' "$IP_ADDR" | awk '
    /^[0-9]+: / {
      line = $0
      sub(/^[0-9]+: /, "", line)
      sub(/:.*/, "", line)
      sub(/@.*/, "", line)
      iface = line
      next
    }
    /^[[:space:]]+inet / {
      if (iface != "lo") print iface ": " $2
    }
  ' | join_lines)"
  row "IPv4 Addresses" "${ipv4s:-N/A}"

  local def_route gw dev route_source
  def_route="$(printf '%s\n' "$IP_ROUTE" | awk '/^default / { print; exit }' | sed -E 's/[[:space:]]+/ /g')"
  route_source=""
  if [[ -z "$def_route" ]]; then
    def_route="$(printf '%s\n' "$IP_ROUTE_GET" | awk '/ via / && / dev / { print; exit }' | sed -E 's/[[:space:]]+/ /g')"
    [[ -n "$def_route" ]] && route_source=" (via route lookup)"
  fi
  gw="$(printf '%s\n' "$def_route" | awk '{ for (i=1; i<=NF; i++) if ($i == "via") { print $(i+1); exit } }')"
  dev="$(printf '%s\n' "$def_route" | awk '{ for (i=1; i<=NF; i++) if ($i == "dev") { print $(i+1); exit } }')"
  if [[ -n "$gw" || -n "$dev" ]]; then
    row "Default Route" "gateway ${gw:-N/A}, interface ${dev:-N/A}${route_source}"
  else
    row "Default Route" "None (no active default route)"
  fi

  local operator
  operator="$(prop gsm.operator.alpha)"
  [[ "$operator" == "null" ]] && operator=""
  row "Network Operator" "${operator:-N/A}"

  local bt_addr
  bt_addr="$(adb_shell settings get secure bluetooth_address)"
  bt_addr="$(trim "$bt_addr")"
  if [[ -n "$bt_addr" && "$bt_addr" != "null" && "$bt_addr" != "02:00:00:00:00:00" ]]; then
    add_term "$bt_addr"
    row "Bluetooth MAC Address" "$bt_addr"
  else
    row "Bluetooth MAC Address" "N/A (restricted on modern Android)"
  fi
}

# ---------------------------------------------------------------------------
# Section: Deep Check
# ---------------------------------------------------------------------------
collect_deep() {
  section "Deep Check"

  local pkgs all_apps app_count app_show
  pkgs="$(adb_shell pm list packages -3)"
  all_apps="$(printf '%s\n' "$pkgs" | sed -nE 's/^package://p' | sort -u)"
  app_count=0
  [[ -n "$all_apps" ]] && app_count="$(printf '%s\n' "$all_apps" | count_lines)"
  app_show="$(printf '%s\n' "$all_apps" | head -60 | join_lines)"
  if (( app_count > 60 )); then
    app_show+=", ... (+$((app_count - 60)) more)"
  fi
  row "Third-Party Apps" "${app_count} installed${app_show:+: ${app_show}}"

  local sys_count
  sys_count="$(trim "$(adb_sh "pm list packages -s | wc -l")")"
  row "System Packages" "${sys_count:-N/A}"

  local disabled_pkgs disabled_count disabled_show
  disabled_pkgs="$(adb_shell pm list packages -d)"
  disabled_show="$(printf '%s\n' "$disabled_pkgs" | sed -nE 's/^package://p' | sort -u)"
  disabled_count=0
  [[ -n "$disabled_show" ]] && disabled_count="$(printf '%s\n' "$disabled_show" | count_lines)"
  local disabled_list
  disabled_list="$(printf '%s\n' "$disabled_show" | head -30 | join_lines)"
  if (( disabled_count > 30 )); then
    disabled_list+=", ... (+$((disabled_count - 30)) more)"
  fi
  row "Disabled Packages" "${disabled_count}${disabled_list:+: ${disabled_list}}"

  local launcher
  launcher="$(adb_sh "cmd package resolve-activity --brief -c android.intent.category.HOME -a android.intent.action.MAIN | tail -n 1" | awk 'NF { line=$0 } END { if (line != "") print line }')"
  launcher="$(trim "$launcher")"
  row "Default Launcher" "${launcher:-N/A}"

  local access_raw access_display
  access_raw="$(adb_shell settings get secure enabled_accessibility_services)"
  access_raw="$(trim "$access_raw")"
  if [[ -z "$access_raw" || "$access_raw" == "null" ]]; then
    access_display="None"
  else
    access_display="$(printf '%s' "$access_raw" | tr ':' '\n' | join_lines)"
  fi
  row "Accessibility Services" "$access_display"

  local sensors_raw sensors_display
  sensors_raw="$(adb_sh "dumpsys sensorservice | grep -oE 'android\\.sensor\\.[a-z0-9_]+' | sort -u | head -n 30")"
  sensors_display="$(printf '%s\n' "$sensors_raw" | sed -nE 's/^android\.sensor\.//p' | tr '_' ' ' | sort -u | join_lines)"
  row "Sensors" "${sensors_display:-N/A (not exposed)}"
}

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
add_finding() {
  local level="$1" text="$2"
  SUMMARY_FINDINGS+=("[${level}] ${text}")
  if [[ "$level" == "ISSUE" ]]; then
    (( SUMMARY_ISSUES++ ))
  elif [[ "$level" == "WARN" ]]; then
    (( SUMMARY_WARNINGS++ ))
  fi
}

build_summary() {
  if [[ -n "${BAT_HEALTH:-}" && "${BAT_HEALTH}" != "Good" && "${BAT_HEALTH}" != "Unknown" ]]; then
    add_finding "ISSUE" "Battery health reported as '${BAT_HEALTH}'"
  fi
  if [[ "${BAT_TEMP_C:-}" == <->* ]] && (( ${BAT_TEMP_C%%.*} > 45 )); then
    add_finding "WARN" "Battery temperature is high (${BAT_TEMP_C} C)"
  fi
  if [[ "${BAT_WEAR_NUM:-}" == <->* ]]; then
    local wear_i
    wear_i="${BAT_WEAR_NUM%%.*}"
    if (( wear_i >= 35 )); then
      add_finding "ISSUE" "Battery wear is ${BAT_WEAR_NUM}% (>= 35%)"
    elif (( wear_i >= 20 )); then
      add_finding "WARN" "Battery wear is ${BAT_WEAR_NUM}% (>= 20%)"
    fi
  fi

  if [[ "${FREE_PCT:-}" == <-> ]]; then
    if (( FREE_PCT < 5 )); then
      add_finding "ISSUE" "Storage almost full (${FREE_PCT}% free)"
    elif (( FREE_PCT < 10 )); then
      add_finding "WARN" "Storage low (${FREE_PCT}% free)"
    fi
  fi

  case "${BOOTLOADER_STATE:-}" in
    Locked) ;;
    "Locked (custom key)") add_finding "WARN" "Bootloader is locked with a custom signing key (non-stock firmware?)" ;;
    Unlocked) add_finding "WARN" "Bootloader is Unlocked (verified boot not stock-secure; data can be wiped/reflashed)" ;;
    *) add_finding "WARN" "Bootloader state could not be determined" ;;
  esac

  if [[ "${SELINUX_STATE:-}" == "Permissive" || "${SELINUX_STATE:-}" == "Disabled" ]]; then
    add_finding "WARN" "SELinux is ${SELINUX_STATE}"
  fi

  case "$(printf '%s' "${ENCRYPTION_STATE:-}" | tr '[:upper:]' '[:lower:]')" in
    encrypted) ;;
    unencrypted) add_finding "ISSUE" "Device storage reports as not encrypted" ;;
  esac

  if [[ -n "${BUILD_TAGS:-}" && "${BUILD_TAGS}" != "release-keys" ]]; then
    add_finding "WARN" "Build tags are '${BUILD_TAGS}' (not release-keys)"
  fi
  if [[ -n "${BUILD_TYPE:-}" && "${BUILD_TYPE}" != "user" ]]; then
    add_finding "WARN" "Build type is '${BUILD_TYPE}' (not user build)"
  fi
  if [[ "${ROOT_FOUND:-0}" == "1" ]]; then
    add_finding "WARN" "Root indicators detected (${ROOT_CHECK//$'\n'/, })"
  fi
  if [[ "${PATCH_AGE_DAYS:-}" == <-> ]]; then
    if (( PATCH_AGE_DAYS > 730 )); then
      add_finding "ISSUE" "Security patch is ${PATCH_AGE_DAYS} days old (> 2 years)"
    elif (( PATCH_AGE_DAYS > 365 )); then
      add_finding "WARN" "Security patch is ${PATCH_AGE_DAYS} days old (> 1 year)"
    fi
  fi
  if [[ "${SCREEN_LOCK_STATE:-}" == "disabled" ]]; then
    add_finding "WARN" "Screen lock appears disabled (no secure lock set)"
  fi
  if [[ "${DEV_OPTIONS_STATE:-}" == "1" ]]; then
    add_finding "INFO" "Developer options are enabled"
  fi
  if [[ "${ADB_ENABLED_STATE:-}" == "1" ]]; then
    add_finding "INFO" "USB debugging (ADB) is enabled; turn it off when not needed"
  fi
  if [[ "${ADMIN_COUNT:-0}" =~ ^[0-9]+$ ]] && (( ADMIN_COUNT > 0 )); then
    add_finding "INFO" "Device administrator app(s) active: ${ADMIN_COUNT} (review in Settings > Security)"
  fi

  local verdict
  if (( SUMMARY_ISSUES > 0 )); then
    verdict="ATTENTION NEEDED"
  elif (( SUMMARY_WARNINGS > 0 )); then
    verdict="REVIEW"
  else
    verdict="LOOKS HEALTHY"
  fi
  VERDICT="$verdict"

  section "Summary"
  row "Overall Verdict" "$verdict"
  row "Issues" "${SUMMARY_ISSUES}"
  row "Warnings" "${SUMMARY_WARNINGS}"
  if (( ${#SUMMARY_FINDINGS[@]} == 0 )); then
    row "Findings" "No issues or warnings detected by droidwild's checks."
  else
    local f
    for f in "${SUMMARY_FINDINGS[@]}"; do
      row "Finding" "$f"
    done
  fi
  row "Device" "${MANUFACTURER:-Unknown} ${MODEL:-}${ANDROID_VERSION:+ (Android ${ANDROID_VERSION}, API ${API_LEVEL:-?})}"
  local wear_disp="N/A"
  [[ -n "${BAT_WEAR_NUM:-}" ]] && wear_disp="${BAT_WEAR_NUM}%"
  row "Battery" "Health: ${BAT_HEALTH:-N/A}, Wear: ${wear_disp}, Cycles: ${BAT_CYCLES:-N/A}, Temp: ${BAT_TEMP_C:-N/A} C"
  row "Storage" "${FREE_PCT:-N/A}% free"
  row "Security" "Bootloader: ${BOOTLOADER_STATE:-Unknown}, SELinux: ${SELINUX_STATE:-Unknown}, Patch: ${SECURITY_PATCH:-Unknown}, Screen lock: ${SCREEN_LOCK_STATE:-unknown}"
  note "This is a read-only health and configuration snapshot pulled over ADB, not a hardware stress test or a guarantee."
  note "Crashes/stability logs on modern Android are not readable via ADB without root; inspect the device directly if needed."
}

# ---------------------------------------------------------------------------
# Redaction
# ---------------------------------------------------------------------------
redact_line() {
  local s="$1" allow_ip="${2:-1}" terms_joined
  terms_joined="$(printf '%s\n' "${REDACT_TERMS[@]}")"
  s="$(printf '%s' "$s" | ALLOW_IP="$allow_ip" REDACT_TERMS="$terms_joined" perl -0777 -pe '
    BEGIN { @terms = split /\n/, ($ENV{REDACT_TERMS}//""); }
    for my $t (@terms) {
      next if $t eq "";
      my $re = qr/(?<![A-Za-z0-9_])\Q$t\E(?![A-Za-z0-9_])/;
      s/$re/[REDACTED]/g;
    }
    s/\b[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\b/[REDACTED-UUID]/g;
    s/\b(?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}\b/[REDACTED-MAC]/g;
    if (($ENV{ALLOW_IP}//"1") eq "1") {
      s/(?<![A-Za-z0-9_:])::ffff:(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![A-Za-z0-9_:])/[REDACTED-IP]/gi;
      s/(?<![0-9A-Za-z._-])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![0-9A-Za-z._-])/[REDACTED-IP]/g;
      s/(?<![A-Za-z0-9_:])(?:(?:[0-9A-Fa-f]{1,4}:){7}[0-9A-Fa-f]{1,4}|(?:[0-9A-Fa-f]{1,4}:){1,7}:|(?:[0-9A-Fa-f]{1,4}:){1,6}:[0-9A-Fa-f]{1,4}|(?:[0-9A-Fa-f]{1,4}:){1,5}(?::[0-9A-Fa-f]{1,4}){1,2}|(?:[0-9A-Fa-f]{1,4}:){1,4}(?::[0-9A-Fa-f]{1,4}){1,3}|(?:[0-9A-Fa-f]{1,4}:){1,3}(?::[0-9A-Fa-f]{1,4}){1,4}|(?:[0-9A-Fa-f]{1,4}:){1,2}(?::[0-9A-Fa-f]{1,4}){1,5}|[0-9A-Fa-f]{1,4}:(?:(?::[0-9A-Fa-f]{1,4}){1,6})|:(?:(?::[0-9A-Fa-f]{1,4}){1,7}))(?![0-9A-Fa-f:])/[REDACTED-IP]/g;
    }
  ' 2>/dev/null)"
  print -r -- "$s"
}

apply_redaction() {
  (( REDACT )) || return 0
  sort_redaction_terms
  local i label allow_ip non_ip_re
  non_ip_re='(^|[^a-z])(version|firmware|revision|build|kernel|driver|model|bundle|hardware|serial|os|culture|locale)([^a-z]|$)'
  for (( i = 1; i <= ${#REC_VALUE[@]}; i++ )); do
    label="${REC_LABEL[$i]:-}"
    allow_ip=1
    if [[ "${label:l}" =~ $non_ip_re ]]; then
      allow_ip=0
    fi
    REC_VALUE[$i]="$(redact_line "${REC_VALUE[$i]}" "$allow_ip")"
  done
}

# ---------------------------------------------------------------------------
# Rendering: text
# ---------------------------------------------------------------------------
_build_text() {
  local color="$1"
  local reset="" bold="" cyan="" yellow="" red="" dim="" green=""
  if (( color )); then
    reset=$'\e[0m'
    bold=$'\e[1m'
    cyan=$'\e[1;36m'
    yellow=$'\e[1;33m'
    red=$'\e[1;31m'
    green=$'\e[1;32m'
    dim=$'\e[2m'
  fi

  local bar="================================================================================"
  local thin="--------------------------------------------------------------------------------"
  local mode="Full audit"
  local dev_label="$SERIAL"
  if (( BENCH_MODE )); then
    mode="Benchmark tests:"
    (( DO_STORAGE_TEST )) && mode+=" storage"
    (( DO_RAM_TEST )) && mode+=" ram"
    (( DO_CPU_TEST )) && mode+=" cpu"
  else
    if (( DEEP )); then
      mode+=" + Deep"
      (( NO_BENCHMARK )) || mode+=" + Benchmark tests"
    fi
  fi
  (( REDACT )) && mode+=" + Redacted"
  (( REDACT )) && dev_label="$(redact_line "$SERIAL")"

  printf '%s\n' "${cyan}${bar}${reset}"
  printf '%s\n' "${bold} ${APP_NAME} v${VERSION} - Android device audit over ADB${reset}"
  printf '%s\n' " Generated: ${GEN_HUMAN}"
  printf '%s\n' " Device: ${dev_label}"
  printf '%s\n' " Mode: ${mode}"
  printf '%s\n' "${cyan}${bar}${reset}"

  local sec i width label value padded kind vcolor
  for sec in "${SECTION_ORDER[@]}"; do
    printf '\n%s\n' "${cyan}[${sec}]${reset}"
    printf '%s\n' "${dim}${thin}${reset}"

    width=0
    for (( i = 1; i <= ${#REC_SEC[@]}; i++ )); do
      if [[ "${REC_SEC[$i]}" == "$sec" && "${REC_KIND[$i]}" == "row" ]]; then
        if (( ${#REC_LABEL[$i]} > width )); then
          width=${#REC_LABEL[$i]}
        fi
      fi
    done
    (( width > 34 )) && width=34
    (( width < 1 )) && width=1

    for (( i = 1; i <= ${#REC_SEC[@]}; i++ )); do
      [[ "${REC_SEC[$i]}" == "$sec" ]] || continue
      kind="${REC_KIND[$i]}"
      label="${REC_LABEL[$i]}"
      value="${REC_VALUE[$i]}"
      case "$kind" in
        row)
          padded="$(printf '%-*s' "$width" "$label")"
          vcolor=""
          if [[ "$sec" == "Summary" && "$label" == "Overall Verdict" ]] && (( color )); then
            case "$value" in
              "LOOKS HEALTHY"*) vcolor="$green" ;;
              "REVIEW"*) vcolor="$yellow" ;;
              "ATTENTION NEEDED"*) vcolor="$red" ;;
            esac
          fi
          printf '  %s%s%s : %s%s%s\n' "${bold}" "$padded" "${reset}" "$vcolor" "$value" "${reset}"
          ;;
        note)
          printf '  %s* %s%s\n' "${dim}" "$value" "${reset}"
          ;;
        sub)
          printf '\n  %s-- %s --%s\n' "${bold}" "$value" "${reset}"
          ;;
        raw)
          printf '  %s\n' "$value"
          ;;
      esac
    done
  done

  printf '\n%s\n' "${dim}Generated by ${APP_NAME} v${VERSION} - audit read-only; benchmark temp files deleted; no telemetry; network only used if adb is auto-downloaded.${reset}"
  printf '%s\n' "${dim}${bar}${reset}"
}

# ---------------------------------------------------------------------------
# Rendering: JSON / CSV / HTML
# ---------------------------------------------------------------------------
json_escape() {
  printf '%s' "$1" | perl -0777 -pe '
    s/\\/\\\\/g;
    s/"/\\"/g;
    s/\r//g;
    s/\t/\\t/g;
    s/\n/\\n/g;
    s/([\x00-\x08\x0b\x0c\x0e-\x1f])/sprintf("\\u%04x", ord($1))/ge;
  '
}

_build_json() {
  local redacted_bool="false"
  (( REDACT )) && redacted_bool="true"

  printf '{\n'
  printf '  "tool": "%s",\n' "$APP_NAME"
  printf '  "version": "%s",\n' "$VERSION"
  printf '  "generated": "%s",\n' "$GEN_ISO"
  printf '  "redacted": %s,\n' "$redacted_bool"
  printf '  "verdict": "%s",\n' "$(json_escape "${VERDICT:-}")"
  printf '  "sections": [\n'

  local sec i first_sec=1 first_rec
  for sec in "${SECTION_ORDER[@]}"; do
    (( first_sec )) || printf ',\n'
    first_sec=0
    printf '    {\n'
    printf '      "title": "%s",\n' "$(json_escape "$sec")"
    printf '      "items": [\n'
    first_rec=1
    for (( i = 1; i <= ${#REC_SEC[@]}; i++ )); do
      [[ "${REC_SEC[$i]}" == "$sec" ]] || continue
      (( first_rec )) || printf ',\n'
      first_rec=0
      printf '        {"kind": "%s", "label": "%s", "value": "%s"}' \
        "$(json_escape "${REC_KIND[$i]}")" \
        "$(json_escape "${REC_LABEL[$i]}")" \
        "$(json_escape "${REC_VALUE[$i]}")"
    done
    printf '\n      ]\n'
    printf '    }'
  done
  printf '\n  ]\n'
  printf '}\n'
}

csv_escape() {
  local s="$1"
  if [[ "$s" == [=+\-@]* || "$s" == $'\t'* || "$s" == $'\r'* ]]; then
    s="'$s"
  fi
  s="${s//\"/\"\"}"
  printf '"%s"' "$s"
}

_build_csv() {
  printf 'section,kind,label,value\n'
  local sec i
  for sec in "${SECTION_ORDER[@]}"; do
    for (( i = 1; i <= ${#REC_SEC[@]}; i++ )); do
      [[ "${REC_SEC[$i]}" == "$sec" ]] || continue
      printf '%s,%s,%s,%s\n' \
        "$(csv_escape "$sec")" \
        "$(csv_escape "${REC_KIND[$i]}")" \
        "$(csv_escape "${REC_LABEL[$i]}")" \
        "$(csv_escape "${REC_VALUE[$i]}")"
    done
  done
}

html_escape() {
  printf '%s' "$1" | perl -0777 -pe '
    s/&/&amp;/g;
    s/</&lt;/g;
    s/>/&gt;/g;
    s/"/&quot;/g;
  '
}

_build_html() {
  local mode="Full audit"
  local dev_label="$SERIAL"
  if (( BENCH_MODE )); then
    mode="Benchmark tests:"
    (( DO_STORAGE_TEST )) && mode+=" storage"
    (( DO_RAM_TEST )) && mode+=" ram"
    (( DO_CPU_TEST )) && mode+=" cpu"
  else
    if (( DEEP )); then
      mode+=" + Deep"
      (( NO_BENCHMARK )) || mode+=" + Benchmark tests"
    fi
  fi
  (( REDACT )) && mode+=" + Redacted"
  (( REDACT )) && dev_label="$(redact_line "$SERIAL")"

  cat <<EOF
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${APP_NAME} report - $(html_escape "${GEN_HUMAN}")</title>
<style>
  :root { color-scheme: light dark; }
  body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif; margin: 0; padding: 24px; line-height: 1.45; }
  .wrap { max-width: 1040px; margin: 0 auto; }
  header { border-bottom: 2px solid #8884; padding-bottom: 12px; margin-bottom: 20px; }
  h1 { margin: 0 0 6px; font-size: 1.5rem; }
  .meta { font-size: 0.9rem; opacity: 0.75; }
  .verdict { display: inline-block; margin-top: 10px; padding: 4px 10px; border-radius: 999px; font-weight: 600; font-size: 0.85rem; border: 1px solid #8886; }
  section { margin: 22px 0; }
  h2 { font-size: 1.1rem; margin: 0 0 8px; border-left: 4px solid #3ddc84; padding-left: 8px; }
  table { width: 100%; border-collapse: collapse; font-size: 0.9rem; }
  td { padding: 5px 8px; border-bottom: 1px solid #8883; vertical-align: top; }
  td.label { width: 32%; font-weight: 600; white-space: normal; }
  td.value { word-break: break-word; }
  tr.note td { font-style: italic; opacity: 0.8; }
  tr.sub td { font-weight: 700; padding-top: 12px; border-bottom: none; }
  tr.raw td { opacity: 0.85; }
  footer { margin-top: 28px; padding-top: 10px; border-top: 1px solid #8884; font-size: 0.8rem; opacity: 0.7; }
</style>
</head>
<body>
<div class="wrap">
<header>
  <h1>${APP_NAME} v${VERSION} - Android device audit over ADB</h1>
  <div class="meta">Generated: $(html_escape "${GEN_HUMAN}") &middot; Device: $(html_escape "${dev_label}") &middot; Mode: $(html_escape "$mode")</div>
  <div class="verdict">Verdict: $(html_escape "${VERDICT:-N/A}")</div>
</header>
EOF

  local sec i kind label value
  for sec in "${SECTION_ORDER[@]}"; do
    printf '<section>\n<h2>%s</h2>\n<table>\n' "$(html_escape "$sec")"
    for (( i = 1; i <= ${#REC_SEC[@]}; i++ )); do
      [[ "${REC_SEC[$i]}" == "$sec" ]] || continue
      kind="${REC_KIND[$i]}"
      label="${REC_LABEL[$i]}"
      value="${REC_VALUE[$i]}"
      case "$kind" in
        row)
          printf '<tr><td class="label">%s</td><td class="value">%s</td></tr>\n' \
            "$(html_escape "$label")" "$(html_escape "$value")"
          ;;
        note)
          printf '<tr class="note"><td colspan="2">* %s</td></tr>\n' "$(html_escape "$value")"
          ;;
        sub)
          printf '<tr class="sub"><td colspan="2">-- %s --</td></tr>\n' "$(html_escape "$value")"
          ;;
        raw)
          printf '<tr class="raw"><td colspan="2">%s</td></tr>\n' "$(html_escape "$value")"
          ;;
      esac
    done
    printf '</table>\n</section>\n'
  done

  cat <<EOF
<footer>Generated by ${APP_NAME} v${VERSION} - audit read-only; benchmark temp files deleted; no telemetry; network only used if adb is auto-downloaded.</footer>
</div>
</body>
</html>
EOF
}

# ---------------------------------------------------------------------------
# Benchmark / test suite (--storage-test, --ram-test, --stress-test, --benchmark)
# ---------------------------------------------------------------------------
bench_time_sec() {
  if [[ -n "${EPOCHREALTIME:-}" ]]; then
    printf '%s\n' "$EPOCHREALTIME"
  else
    date +%s
  fi
}

remote_span_secs() {
  local span="$1" a b
  a="${span%%|*}"
  b="${span#*|}"
  if [[ ( "$a" == <-> || "$a" == <->.<-> ) && ( "$b" == <-> || "$b" == <->.<-> ) ]]; then
    awk -v a="$a" -v b="$b" 'BEGIN { d = b - a; if (d <= 0.000001) d = 0.000001; printf "%.4f", d }'
    return 0
  fi
  return 1
}

score_from_metric() {
  local metric="$1" floor="$2" cap="$3"
  awk -v m="$metric" -v f="$floor" -v c="$cap" 'BEGIN {
    if (m <= 0 || f <= 0 || c <= f) { print 0; exit }
    s = 100.0 * log(m / f) / log(c / f);
    if (s < 0) s = 0;
    if (s > 100) s = 100;
    printf "%.0f", s;
  }'
}

bench_helper_kv() {
  local text="$1" key="$2"
  printf '%s\n' "$text" | awk -v k="$key" 'index($0, k "=") == 1 { print substr($0, length(k) + 2); exit }'
}

score_label() {
  local n="${1%%.*}"
  [[ "$n" == <-> ]] || n=0
  if (( n >= 85 )); then print -r -- "Excellent"
  elif (( n >= 70 )); then print -r -- "Very Good"
  elif (( n >= 55 )); then print -r -- "Good"
  elif (( n >= 40 )); then print -r -- "Average"
  elif (( n >= 25 )); then print -r -- "Below Average"
  else print -r -- "Bad"; fi
}

score_text() {
  local score="$1"
  print -r -- "${score} / 100 ($(score_label "$score"))"
}

android_cpu_cores() {
  local n=0
  if [[ -n "$CPU_PRESENT" ]]; then
    n="$(printf '%s\n' "$CPU_PRESENT" | grep -c '^cpu[0-9][0-9]*$')"
  fi
  if [[ -z "$n" || "$n" == "0" ]]; then
    n="$(printf '%s\n' "$CPUINFO" | grep -cE '^processor[[:space:]]*:')"
  fi
  if [[ -z "$n" || "$n" == "0" ]]; then
    n=1
  fi
  print -r -- "$n"
}

probe_android_other_storage() {
  local probe="/data/local/tmp/droidwild-size-probe-$$.bin"
  BENCH_ADB_FILE="$probe"
  local out span bytes secs mbs=0
  out="$(adb_capture_to 180 -s "$SERIAL" shell "read a _ < /proc/uptime; dd if=/dev/zero of=$probe bs=1048576 count=64 2>/dev/null; sync; read b _ < /proc/uptime; echo \"\$a|\$b\"")"
  bytes="$(adb_capture_to 30 -s "$SERIAL" shell "wc -c < $probe 2>/dev/null" | tr -d '[:space:]')"
  adb_capture_to 30 -s "$SERIAL" shell "rm -f $probe" >/dev/null 2>&1 || true
  BENCH_ADB_FILE=""
  span="$(printf '%s\n' "$out" | tail -1)"
  if [[ "$bytes" == "67108864" ]] && secs="$(remote_span_secs "$span")"; then
    mbs="$(awk -v s="$secs" 'BEGIN { printf "%.0f", (64.0 * 1048576.0 / 1000000.0) / s }')"
  else
    mbs=0
    secs=0
  fi
  print -r -- "${mbs}|${secs}"
}

resolve_storage_test_size() {
  local type="$STORAGE_TYPE"
  [[ -n "$type" ]] || type="other"
  if [[ "$STORAGE_TEST_MB" != "auto" ]]; then
    RESOLVED_SIZE_MB="$STORAGE_TEST_MB"
    STORAGE_SIZE_RULE="manual override (--storage-size ${STORAGE_TEST_MB} MiB)"
    STORAGE_SIZE_PROBE=""
    return
  fi
  local default_mb
  default_mb="$(storage_type_default_mb "$type")"
  if [[ -n "$default_mb" ]]; then
    RESOLVED_SIZE_MB="$default_mb"
    STORAGE_SIZE_RULE="auto by storage type: $(storage_type_label "$type") -> ${default_mb} MiB"
    STORAGE_SIZE_PROBE=""
    return
  fi
  local probe_out probe_mbs probe_secs chosen
  probe_out="$(probe_android_other_storage)"
  probe_mbs="${probe_out%%|*}"
  probe_secs="${probe_out#*|}"
  chosen=1024
  if [[ "$probe_mbs" == <-> && "$probe_mbs" -gt 0 ]]; then
    if (( probe_mbs < 80 )); then chosen=256
    elif (( probe_mbs < 250 )); then chosen=1024
    elif (( probe_mbs < 700 )); then chosen=3072
    else chosen=5120; fi
    STORAGE_SIZE_RULE="auto by probe (other storage): write probe ${probe_mbs} MB/s -> ${chosen} MiB (fast storage gets a larger file)"
    STORAGE_SIZE_PROBE="${probe_mbs} MB/s write probe; probe file deleted"
  else
    STORAGE_SIZE_RULE="auto fallback (other storage): probe failed -> ${chosen} MiB"
    STORAGE_SIZE_PROBE="probe failed"
  fi
  RESOLVED_SIZE_MB="$chosen"
}

run_storage_test() {
  section "Storage Speed Test"

  local size_mb=0 df_line total_k avail_k need_k
  df_line="$(printf '%s\n' "$DF_DATA" | awk 'NF >= 5 { line=$0 } END { print line }')"
  avail_k="$(printf '%s\n' "$df_line" | awk '{ print $(NF-2) }')"
  [[ "$avail_k" == <-> ]] || avail_k=0
  local type_norm="${STORAGE_TYPE:-other}" type_known=0 override_given=0 skip_probe=0
  case "$type_norm" in hdd|emmc|ufs|nvme) type_known=1 ;; esac
  [[ "$STORAGE_TEST_MB" != "auto" ]] && override_given=1
  if (( ! type_known && ! override_given && avail_k < 131072 )); then
    skip_probe=1
  fi
  if (( ! skip_probe )); then
    resolve_storage_test_size
    size_mb="$RESOLVED_SIZE_MB"
  fi

  row "Storage Type" "$(storage_type_label "$STORAGE_TYPE")"
  row "Drive Model" "${STORAGE_MODEL:-N/A}"
  row "Drive Serial" "${STORAGE_SERIAL:-N/A}"
  row "NAND Maker" "${STORAGE_NAND:-N/A (not exposed)}"
  row "Drive Controller" "${STORAGE_CONTROLLER:-N/A}"
  row "Target" "/data/local/tmp"
  if (( skip_probe )); then
    row "Status" "Skipped: not enough free space for 64 MiB size probe (need at least 128 MiB free, have $((avail_k / 1024)) MiB)"
    note "No probe or temporary file was created on the phone."
    BENCH_STORAGE_SCORE=""
    BENCH_STORAGE_METRIC=""
    return
  fi
  row "Test Size" "${size_mb} MiB ($(awk -v m="$size_mb" 'BEGIN { printf "%.1f", m/1024 }') GiB)"
  row "Size Rule" "${STORAGE_SIZE_RULE:-auto}"
  if [[ -n "$STORAGE_SIZE_PROBE" ]]; then
    row "Size Probe" "$STORAGE_SIZE_PROBE"
  fi
  need_k=$(( size_mb * 1024 + 524288 ))

  if (( avail_k < need_k )); then
    row "Status" "Skipped: not enough free space on /data (need $((need_k / 1024)) MiB free, have $((avail_k / 1024)) MiB)"
    note "No temporary file was created on the phone."
    BENCH_STORAGE_SCORE=""
    BENCH_STORAGE_METRIC=""
    return
  fi

  local remote_path="/data/local/tmp/droidwild-storage-test-$$.bin"
  BENCH_ADB_FILE="$remote_path"
  local expected_bytes=$(( size_mb * 1048576 ))
  local wout rout wspan rspan bytes wsecs wmbs rsecs rmbs
  local write_ok=0 read_ok=0

  wout="$(adb_capture_to 900 -s "$SERIAL" shell "read a _ < /proc/uptime; dd if=/dev/zero of=$remote_path bs=1048576 count=$size_mb 2>/dev/null; sync; read b _ < /proc/uptime; echo \"\$a|\$b\"")"
  bytes="$(adb_capture_to 30 -s "$SERIAL" shell "wc -c < $remote_path 2>/dev/null" | tr -d '[:space:]')"
  wspan="$(printf '%s\n' "$wout" | tail -1)"
  if [[ "$bytes" == "$expected_bytes" ]] && wsecs="$(remote_span_secs "$wspan")"; then
    write_ok=1
    wmbs="$(awk -v b="$bytes" -v s="$wsecs" 'BEGIN { printf "%.0f", (b / 1000000.0) / s }')"
    row "Write Speed" "${wmbs} MB/s (${wsecs} s, dd + sync, ${bytes} bytes verified)"
  else
    wsecs="N/A"
    wmbs=""
    row "Write Speed" "Failed (incomplete temp file on /data/local/tmp: ${bytes:-0} of ${expected_bytes} bytes)"
  fi

  if (( write_ok )); then
    rout="$(adb_capture_to 900 -s "$SERIAL" shell "read a _ < /proc/uptime; dd if=$remote_path of=/dev/null bs=1048576 count=$size_mb 2>/dev/null; read b _ < /proc/uptime; echo \"\$a|\$b\"")"
    rspan="$(printf '%s\n' "$rout" | tail -1)"
    if rsecs="$(remote_span_secs "$rspan")"; then
      rmbs="$(awk -v b="$expected_bytes" -v s="$rsecs" 'BEGIN { printf "%.0f", (b / 1000000.0) / s }')"
      read_ok=1
      row "Read Speed" "${rmbs} MB/s (${rsecs} s, dd read; may include page cache)"
    else
      rsecs="N/A"
      rmbs=""
      row "Read Speed" "Failed (could not measure read time on device)"
    fi
  else
    row "Read Speed" "Skipped (write failed)"
  fi

  adb_capture_to 30 -s "$SERIAL" shell "rm -f $remote_path" >/dev/null 2>&1 || true
  BENCH_ADB_FILE=""

  if (( write_ok && read_ok )) && [[ "$wmbs" == <-> && "$rmbs" == <-> && "$wmbs" -gt 0 && "$rmbs" -gt 0 ]]; then
    local metric score
    metric="$(awk -v r="$rmbs" -v w="$wmbs" 'BEGIN { printf "%.0f", sqrt(r * w) }')"
    score="$(score_from_metric "$metric" "$STORAGE_SCORE_FLOOR" "$STORAGE_SCORE_CAP")"
    BENCH_STORAGE_METRIC="$metric"
    BENCH_STORAGE_SCORE="$score"
    row "Storage Metric" "${metric} MB/s (geometric mean of read/write)"
    row "Storage Score" "$(score_text "$score")"
  else
    row "Storage Score" "N/A (write or read pass failed)"
    BENCH_STORAGE_SCORE=""
    BENCH_STORAGE_METRIC=""
  fi

  row "I/O Mode" "dd in /data/local/tmp; temp file deleted after test"
  note "Android shell dd has no direct-I/O flag here; page cache may inflate read speed, so write speed is usually the more reliable number."
  note "Run 'dw --deep' for storage capacity, encryption and disk-free details."
}

run_ram_test() {
  section "RAM Test"

  local mem_total_kb mem_avail_kb swap_total_kb swap_free_kb
  mem_total_kb="$(printf '%s\n' "$MEMINFO" | awk '/^MemTotal:/ { print $2; exit }')"
  mem_avail_kb="$(printf '%s\n' "$MEMINFO" | awk '/^MemAvailable:/ { print $2; exit }')"
  if [[ -z "$mem_avail_kb" ]]; then
    mem_avail_kb="$(printf '%s\n' "$MEMINFO" | awk '/^MemFree:/ { print $2; exit }')"
  fi
  swap_total_kb="$(printf '%s\n' "$MEMINFO" | awk '/^SwapTotal:/ { print $2; exit }')"
  swap_free_kb="$(printf '%s\n' "$MEMINFO" | awk '/^SwapFree:/ { print $2; exit }')"

  local mem_text="N/A" swap_text="N/A"
  if [[ "$mem_total_kb" == <-> ]]; then
    if [[ "$mem_avail_kb" == <-> && "$mem_total_kb" -gt 0 ]]; then
      mem_text="$(awk -v t="$mem_total_kb" -v a="$mem_avail_kb" 'BEGIN { printf "%.1f GB total, %.1f GB available (%.0f%%)", t/1048576, a/1048576, a/t*100 }')"
    else
      mem_text="$(awk -v t="$mem_total_kb" 'BEGIN { printf "%.1f GB total", t/1048576 }')"
    fi
  fi
  if [[ "$swap_total_kb" == <-> && "$swap_free_kb" == <-> && "$swap_total_kb" -gt 0 ]]; then
    swap_text="$(awk -v t="$swap_total_kb" -v f="$swap_free_kb" 'BEGIN { printf "%.0f MB used of %.0f MB (%.0f%% free)", (t-f)/1024, t/1024, f/t*100 }')"
  fi

  row "Total RAM" "$mem_text"
  row "Memory Available" "${mem_avail_kb:+$(awk -v a="$mem_avail_kb" 'BEGIN { printf "%.1f GB", a/1048576 }')}"
  row "Swap / ZRAM" "$swap_text"

  local out span secs="" metric=0
  out="$(adb_capture_to 180 -s "$SERIAL" shell "read a _ < /proc/uptime; dd if=/dev/zero of=/dev/null bs=1048576 count=512 2>/dev/null; read b _ < /proc/uptime; echo \"\$a|\$b\"")"
  span="$(printf '%s\n' "$out" | tail -1)"
  if secs="$(remote_span_secs "$span")"; then
    metric="$(awk -v s="$secs" 'BEGIN { printf "%.0f", (512.0 * 1048576.0 / 1000000.0) / s }')"
  else
    metric=0
  fi

  if [[ "$metric" == <-> && "$metric" -gt 0 ]]; then
    row "Memory Copy Bandwidth" "${metric} MB/s (512 MiB dd zero->null proxy, on-device timed ${secs}s)"
    row "Integrity Pattern Check" "Skipped (requires root or an on-device app; not installed per policy)"
    local score
    score="$(score_from_metric "$metric" "$RAM_SCORE_FLOOR" "$RAM_SCORE_CAP")"
    BENCH_RAM_METRIC="$metric"
    BENCH_RAM_SCORE="$score"
    row "RAM Metric" "${metric} MB/s (copy bandwidth proxy)"
    row "RAM Score" "$(score_text "$score")"
  else
    row "Memory Copy Bandwidth" "Failed"
    row "Integrity Pattern Check" "Skipped"
    BENCH_RAM_METRIC=""
    BENCH_RAM_SCORE=""
  fi
  note "RAM integrity/memory-retention testing needs root or a sideloaded app; skipped without installing anything."
  note "Use 'dw --deep' for RAM total, available memory and storage; restart apps if available RAM stays very low."
}

android_hash_bench() {
  local algo="$1" cores="$2" per_mb=64
  local cmd="read a _ < /proc/uptime; i=0; while [ \$i -lt $cores ]; do (dd if=/dev/zero bs=1048576 count=$per_mb 2>/dev/null | $algo > /dev/null) & i=\$((i+1)); done; wait; read b _ < /proc/uptime; echo \"\$a|\$b\""
  local out span secs="" total_mb metric=0
  out="$(adb_capture_to 300 -s "$SERIAL" shell "$cmd")"
  span="$(printf '%s\n' "$out" | tail -1)"
  total_mb=$(( cores * per_mb ))
  if secs="$(remote_span_secs "$span")"; then
    metric="$(awk -v mb="$total_mb" -v s="$secs" 'BEGIN { printf "%.0f", (mb * 1048576.0 / 1000000.0) / s }')"
  else
    metric=0
  fi
  print -r -- "${metric}|${secs}|${algo}"
}

run_cpu_stress_test() {
  section "CPU Stress Test"

  local cores
  cores="$(android_cpu_cores)"
  local pre_out post_out pre_mbs pre_secs post_mbs post_secs algo=""
  local candidate
  for candidate in sha256sum md5sum cksum; do
    pre_out="$(android_hash_bench "$candidate" "$cores")"
    pre_mbs="${pre_out%%|*}"
    if [[ "$pre_mbs" == <-> && "$pre_mbs" -gt 0 ]]; then
      algo="$candidate"
      pre_secs="$(printf '%s' "$pre_out" | cut -d'|' -f2)"
      break
    fi
  done

  if [[ -z "$algo" ]]; then
    row "Status" "Skipped: could not run a CPU hash benchmark (sha256sum/md5sum/cksum unavailable)"
    note "CPU benchmark uses Android shell built-ins only; no app installed."
    BENCH_CPU_SCORE=""
    BENCH_CPU_METRIC=""
    return
  fi

  local pre_batt post_batt temp_before temp_after temp_before_c="N/A" temp_after_c="N/A"
  pre_batt="$(adb_shell dumpsys battery)"
  temp_before="$(kv_get "$pre_batt" "temperature")"
  if [[ "$temp_before" == <-> || "$temp_before" == -<-> ]]; then
    temp_before_c="$(awk -v t="$temp_before" 'BEGIN { printf "%.1f", t / 10 }')"
  fi

  local stress_pids="/data/local/tmp/droidwild-stress-$$.pids"
  BENCH_ADB_PIDS="$stress_pids"
  local stress_cmd="pf=$stress_pids; : > \$pf; trap 'for p in \$(cat \$pf 2>/dev/null); do kill -9 \$p 2>/dev/null; done; rm -f \$pf' EXIT HUP INT TERM; i=0; while [ \$i -lt $cores ]; do (while :; do :; done) & echo \$! >> \$pf; i=\$((i+1)); done; sleep $STRESS_SECONDS; for p in \$(cat \$pf 2>/dev/null); do kill -9 \$p 2>/dev/null; done; rm -f \$pf; trap - EXIT HUP INT TERM; wait 2>/dev/null"
  adb_capture_to $(( STRESS_SECONDS + 60 )) -s "$SERIAL" shell "$stress_cmd" >/dev/null 2>&1 || true
  BENCH_ADB_PIDS=""

  post_batt="$(adb_shell dumpsys battery)"
  temp_after="$(kv_get "$post_batt" "temperature")"
  if [[ "$temp_after" == <-> || "$temp_after" == -<-> ]]; then
    temp_after_c="$(awk -v t="$temp_after" 'BEGIN { printf "%.1f", t / 10 }')"
  fi

  post_out="$(android_hash_bench "$algo" "$cores")"
  post_mbs="${post_out%%|*}"
  post_secs="$(printf '%s' "$post_out" | cut -d'|' -f2)"
  if [[ "$post_mbs" != <-> || "$post_mbs" -le 0 ]]; then
    post_mbs=""
  fi

  row "CPU Cores Used" "$cores"
  row "Stress Duration" "${STRESS_SECONDS} s all-core busy loops"
  row "CPU Hash Benchmark" "$(printf '%s' "$algo" | tr '[:lower:]' '[:upper:]') across ${cores} cores (${cores} x 64 MiB streaming)"
  row "Throughput" "${pre_mbs} MB/s hashed (total across ${cores} cores)"
  row "Before / After Stress" "${pre_mbs} / ${post_mbs:-Failed} MB/s"
  local stability="N/A"
  if [[ "$pre_mbs" == <-> && "$pre_mbs" -gt 0 ]]; then
    if [[ "$post_mbs" == <-> && "$post_mbs" -gt 0 ]]; then
      local pct
      pct="$(awk -v a="$pre_mbs" -v b="$post_mbs" 'BEGIN { printf "%.0f", b / a * 100 }')"
      if (( pct < 80 )); then
        stability="Throttled (after/before ${pct}%)"
      elif (( pct < 90 )); then
        stability="Slight drop (after/before ${pct}%)"
      else
        stability="Stable (after/before ${pct}%)"
      fi
    else
      stability="N/A (post-stress benchmark failed)"
    fi
  fi
  row "Thermal Stability" "$stability"
  row "Battery Temp Before/After" "${temp_before_c} C -> ${temp_after_c} C"

  local score cpu_floor="$CPU_SCORE_FLOOR" cpu_cap="$CPU_SCORE_CAP"
  case "$algo" in
    md5sum) cpu_floor=150; cpu_cap=150000 ;;
    cksum) cpu_floor=300; cpu_cap=300000 ;;
  esac
  score="$(score_from_metric "$pre_mbs" "$cpu_floor" "$cpu_cap")"
  BENCH_CPU_METRIC="$pre_mbs"
  BENCH_CPU_SCORE="$score"
  row "CPU Metric" "${pre_mbs} MB/s hashed (total all-core)"
  row "CPU Score" "$(score_text "$score")"
  row "GPU Stress Test" "Skipped (no on-device app/root required; GPU not tested)"
  note "CPU stress spawns one busy loop per core for ${STRESS_SECONDS}s, then re-runs the hash benchmark to detect throttling."
  note "Battery temperature is a proxy; SoC thermal zones are generally not readable via ADB without root."
}

run_benchmark_suite() {
  if (( DO_STORAGE_TEST )); then
    run_storage_test
  fi
  if (( DO_RAM_TEST )); then
    run_ram_test
  fi
  if (( DO_CPU_TEST )); then
    run_cpu_stress_test
  fi
  cleanup
}

build_benchmark_summary() {
  section "Scorecard"

  local have_all=1
  if [[ -n "$BENCH_STORAGE_SCORE" ]]; then
    row "Storage Score" "$(score_text "$BENCH_STORAGE_SCORE")"
  else
    row "Storage Score" "Not run"
    have_all=0
  fi
  if [[ -n "$BENCH_RAM_SCORE" ]]; then
    row "RAM Score" "$(score_text "$BENCH_RAM_SCORE")"
  else
    row "RAM Score" "Not run"
    have_all=0
  fi
  if [[ -n "$BENCH_CPU_SCORE" ]]; then
    row "CPU Score" "$(score_text "$BENCH_CPU_SCORE")"
  else
    row "CPU Score" "Not run"
    have_all=0
  fi

  if (( have_all )); then
    local overall
    overall="$(awk -v s="$BENCH_STORAGE_SCORE" -v r="$BENCH_RAM_SCORE" -v c="$BENCH_CPU_SCORE" 'BEGIN {
      v = 0.40 * s + 0.25 * r + 0.35 * c;
      if (v < 0) v = 0;
      if (v > 100) v = 100;
      printf "%.0f", v;
    }')"
    BENCH_OVERALL_SCORE="$overall"
    VERDICT="$(score_label "$overall") ($overall/100)"
    row "Overall Device Score" "$(score_text "$overall")"
  else
    BENCH_OVERALL_SCORE=""
    local single=""
    if [[ -n "$BENCH_STORAGE_SCORE" ]]; then single="$BENCH_STORAGE_SCORE"
    elif [[ -n "$BENCH_RAM_SCORE" ]]; then single="$BENCH_RAM_SCORE"
    elif [[ -n "$BENCH_CPU_SCORE" ]]; then single="$BENCH_CPU_SCORE"
    fi
    if [[ -n "$single" ]]; then
      VERDICT="$(score_label "$single") ($single/100 test score)"
    else
      VERDICT="Tests Skipped"
    fi
    row "Overall Device Score" "Not calculated (run --benchmark to run all three tests)"
  fi

  local mfr mdl
  mfr="$(prop ro.product.manufacturer)"
  mdl="$(prop ro.product.model)"
  row "Device" "${mfr:-Unknown} ${mdl:-}"
  row "GPU Stress Test" "Skipped (not included; no app/root install required)"
  row "Score Scale" "85-100 Excellent | 70-84 Very Good | 55-69 Good | 40-54 Average | 25-39 Below Average | 0-24 Bad"
  row "Reference Scores" "MacBook Air M2 (8 GB): 57 (Good) | Samsung Galaxy S20 5G (Android 16): 42 (Average)"
  note "The score is a relative index calibrated against the reference devices; compare devices using the same flags/tool."
  note "Additional checks that help: dw --deep for bootloader, patch age, storage, battery health and sensors; run benchmark while charging to spot thermal throttling."
}

# ---------------------------------------------------------------------------
# Output
# ---------------------------------------------------------------------------
write_outputs() {
  [[ -n "$OUTDIR" ]] || return 0

  if ! mkdir -p -- "$OUTDIR" 2>/dev/null; then
    die "could not create output directory: $OUTDIR"
  fi

  local device_tag="REDACTED"
  if (( ! REDACT )); then
    local raw_name="${SETTINGS_DEVICE_NAME:-}"
    if [[ -z "$raw_name" || "$raw_name" == "null" ]]; then
      raw_name="$(prop ro.product.model)"
    fi
    if [[ -z "$raw_name" || "$raw_name" == "null" ]]; then
      raw_name="device"
    fi
    device_tag="$(sanitize_device_tag "$raw_name")"
  fi
  local base="${OUTDIR%/}/${device_tag}_${STAMP}"
  local log_file="${base}.log"
  local json_file="${base}.json"
  local csv_file="${base}.csv"
  local html_file="${base}.html"

  _build_text 0 > "$log_file" || die "failed writing $log_file"
  _build_json > "$json_file" || die "failed writing $json_file"
  _build_csv > "$csv_file" || die "failed writing $csv_file"
  _build_html > "$html_file" || die "failed writing $html_file"

  print ""
  print -r -- "Reports written:"
  print -r -- "  $log_file"
  print -r -- "  $json_file"
  print -r -- "  $csv_file"
  print -r -- "  $html_file"
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
main() {
  parse_args "$@"
  have perl || die "required command not found: perl (used for JSON/HTML escaping, redaction and command timeouts)."
  trap cleanup EXIT
  trap 'cleanup; exit 130' INT
  trap 'cleanup; exit 143' TERM
  find_adb

  if (( BENCH_MODE )); then
    detect_device
    collect_device_data
    run_benchmark_suite
    build_benchmark_summary
    apply_redaction
    _build_text "$COLOR_ON"
    write_outputs
    exit 0
  fi

  detect_device
  collect_device_data

  collect_identity
  collect_battery
  collect_storage
  collect_security
  collect_hardware
  collect_network
  if (( DEEP )); then
    collect_deep
    if (( ! NO_BENCHMARK )); then
      DO_STORAGE_TEST=1
      DO_RAM_TEST=1
      DO_CPU_TEST=1
      run_benchmark_suite
      build_benchmark_summary
    fi
  fi
  build_summary

  apply_redaction

  _build_text "$COLOR_ON"
  write_outputs

  if (( SUMMARY_ISSUES > 0 )); then
    exit 3
  fi
  exit 0
}

main "$@"
