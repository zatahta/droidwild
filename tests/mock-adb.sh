#!/usr/bin/env bash
# Mock adb for offline tests (zsh and PowerShell scripts).
# Emulates one authorized Android device with plausible, static output.

args=("$@")
joined="$*"

# Host command: adb devices -l
if [[ "$joined" == *"devices"* && "$joined" != *" shell"* ]]; then
  echo "List of devices attached"
  echo "R58MFAKE12345          device product:panther model:Pixel_7 device:panther transport_id:1"
  exit 0
fi

# Extract remote shell command (everything after the literal "shell" arg).
sh_cmd=""
seen=0
for a in "${args[@]}"; do
  if (( seen )); then
    if [[ -z "$sh_cmd" ]]; then sh_cmd="$a"; else sh_cmd="$sh_cmd $a"; fi
  fi
  if [[ "$a" == "shell" ]]; then seen=1; fi
done

# If mock was invoked without adb-style args (e.g. direct probe), default empty.
if (( ! seen )); then
  exit 0
fi

if [[ "$sh_cmd" == *"storage_type="* ]]; then
  cat <<'MOCK_STORAGE_EOF'
storage_type=ufs
storage_node=sda
storage_model=SAMSUNG UFS 3.1 128GB
storage_serial=UFSMOCK123456
storage_nand=SAMSUNG
storage_controller=ufshcd (1d84000.ufshc)
storage_vendor=SAMSUNG
storage_firmware=0001
MOCK_STORAGE_EOF
  exit 0
fi

case "$sh_cmd" in
  *"queue/rotational"*"device/vendor"*)
    cat <<'EOF'
queue/rotational=0
device/vendor=SAMSUNG
device/model=SAMSUNG UFS 3.1 128GB
device/name=UFS
device/serial=UFSMOCK123456
device/manfid=0x15
device/type=UFS
device/firmware_rev=0001
EOF
    ;;
  *"dd if=/dev/zero of=/data/local/tmp/droidwild-storage-test-"*)
    if [[ "$sh_cmd" =~ count=([0-9]+) ]]; then
      echo $(( ${BASH_REMATCH[1]} * 1048576 )) > "${TMPDIR:-/tmp}/droidwild-mock-storage-bytes"
    fi
    echo "100.000|100.050"
    ;;
  *"dd if=/data/local/tmp/droidwild-storage-test-"*)
    echo "100.000|100.040"
    ;;
  *"dd if=/dev/zero of=/data/local/tmp/droidwild-size-probe-"*)
    echo "100.000|100.050"
    ;;
  *"dd if=/dev/zero of=/dev/null "*)
    echo "100.000|100.020"
    ;;
  *"sha256sum"*)
    echo "100.000|100.400"
    ;;
  *"md5sum"*|*"cksum"*)
    echo "100.000|100.200"
    ;;
  "wc -c < /data/local/tmp/droidwild-storage-test-"*)
    if [[ -f "${TMPDIR:-/tmp}/droidwild-mock-storage-bytes" ]]; then
      cat "${TMPDIR:-/tmp}/droidwild-mock-storage-bytes"
    else
      echo "67108864"
    fi
    ;;
  "wc -c < /data/local/tmp/droidwild-size-probe-"*)
    echo "67108864"
    ;;
  pf=*) exit 0 ;;
  "for p in \$(cat /data/local/tmp/droidwild-stress-"*) exit 0 ;;
  "rm -f /data/local/tmp/droidwild-stress-"*) exit 0 ;;
  "getprop")
    cat <<'EOF'
[ro.product.manufacturer]: [Google]
[ro.product.brand]: [google]
[ro.product.model]: [Pixel 7]
[ro.product.device]: [panther]
[ro.build.version.release]: [15]
[ro.build.version.sdk]: [35]
[ro.build.id]: [AP3A.241105.008]
[ro.build.version.security_patch]: [2026-09-05]
[ro.build.tags]: [release-keys]
[ro.build.type]: [user]
[ro.board.platform]: [gs201]
[ro.soc.manufacturer]: [Google]
[ro.soc.model]: [Tensor G2]
[ro.boot.verifiedbootstate]: [green]
[ro.boot.flash.locked]: [1]
[ro.boot.vbmeta.device_state]: [locked]
[ro.crypto.state]: [encrypted]
[ro.crypto.type]: [file]
[ro.product.cpu.abi]: [arm64-v8a]
[ro.product.cpu.abilist]: [arm64-v8a,armeabi-v7a,armeabi]
[ro.serialno]: [R58MFAKE12345]
[ro.boot.serialno]: [R58MFAKE12345]
[ro.debuggable]: [0]
[ro.bootloader]: [slider-1.0-0001]
[gsm.version.baseband]: [g5300g-000000-000000]
[gsm.operator.alpha]: [Test Mobile]
[persist.sys.timezone]: [Asia/Dhaka]
[ro.boot.hostname]: [pixel-test-host]
EOF
    ;;
  "dumpsys battery")
    cat <<'EOF'
Current Battery Service state:
  AC powered: false
  USB powered: true
  Wireless powered: false
  Max charging current: 500000
  Max charging voltage: 5000000
  Charge counter: 3450000
  status: 2
  health: 2
  present: true
  level: 82
  scale: 100
  voltage: 4321
  temperature: 315
  technology: Li-ion
EOF
    ;;
  "dumpsys diskstats"*)
    cat <<'EOF'
Data lifetime writes: 1536 MB
Data lifetime writes (bytes): 1610612736
Cache: 512 MB
EOF
    ;;
  "cat /proc/meminfo")
    cat <<'EOF'
MemTotal:        7882344 kB
MemFree:         1234567 kB
MemAvailable:    3456789 kB
SwapTotal:       2097152 kB
SwapFree:        1048576 kB
EOF
    ;;
  "cat /proc/cpuinfo")
    cat <<'EOF'
processor       : 0
BogoMIPS        : 49.15
Hardware        : Google Tensor G2
processor       : 1
processor       : 2
processor       : 3
processor       : 4
processor       : 5
processor       : 6
processor       : 7
EOF
    ;;
  "ls /sys/devices/system/cpu")
    printf 'cpu0\ncpu1\ncpu2\ncpu3\ncpu4\ncpu5\ncpu6\ncpu7\ncpufreq\ncpuidle\nonline\npossible\npresent\n'
    ;;
  "cat /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq")
    echo "2850000"
    ;;
  "for c in /sys/devices/system/cpu"*)
    echo "2850000"
    ;;
  "cat /sys/class/power_supply/battery/charge_full")
    echo "4200000"
    ;;
  "cat /sys/class/power_supply/battery/charge_full_design")
    echo "5000000"
    ;;
  "cat /proc/uptime")
    echo "342145.67 123456.78"
    ;;
  "uname -r")
    echo "5.15.123-android13-8"
    ;;
  "wm size")
    echo "Physical size: 1080x2400"
    ;;
  "wm density")
    echo "Physical density: 420"
    ;;
  "dumpsys display"*)
    echo "fps=60.000004"
    echo "fps=120.00001"
    ;;
  "getenforce")
    echo "Enforcing"
    ;;
  "df -k /data")
    cat <<'EOF'
Filesystem      1K-blocks      Used Available Use% Mounted on
/dev/block/dm-5  113246208  40123456  73122752  35% /data
EOF
    ;;
  "ip addr")
    cat <<'EOF'
1: lo: <LOOPBACK,UP,LOWER_UP> mtu 65536 qdisc noqueue state UNKNOWN
    link/loopback 00:00:00:00:00:00 brd 00:00:00:00:00:00
    inet 127.0.0.1/8 scope host lo
2: rmnet_data0: <UP,LOWER_UP> mtu 1500 qdisc mq state UNKNOWN
    link/ether 12:34:56:78:9a:bc brd ff:ff:ff:ff:ff:ff
    inet 10.45.67.89/30 scope global rmnet_data0
3: wlan0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP
    link/ether aa:bb:cc:11:22:33 brd ff:ff:ff:ff:ff:ff
    inet 192.168.1.55/24 scope global wlan0
EOF
    ;;
  "ip route")
    echo "default via 192.168.1.1 dev wlan0 proto dhcp src 192.168.1.55 metric 1234"
    ;;
  "ip route get 8.8.8.8")
    echo "8.8.8.8 via 192.168.1.1 dev wlan0 table 1009 src 192.168.1.55 uid 2000"
    ;;
  "cmd wifi status")
    cat <<'EOF'
Wifi is enabled
Wifi scanning is enabled
connected to "HomeWiFiTest" via wlan0
EOF
    ;;
  "pm list features")
    cat <<'EOF'
feature:android.hardware.audio.output
feature:android.hardware.bluetooth_le
feature:android.hardware.camera
feature:android.hardware.camera.front
feature:android.hardware.camera.flash
feature:android.hardware.fingerprint
feature:android.hardware.location.gps
feature:android.hardware.nfc
feature:android.hardware.telephony
feature:android.hardware.usb.host
feature:android.hardware.wifi
EOF
    ;;
  "pm list packages -3")
    cat <<'EOF'
package:com.example.notes
package:org.mozilla.firefox
package:com.whatsapp
EOF
    ;;
  "pm list packages -s | wc -l")
    echo "142"
    ;;
  "pm list packages -d")
    cat <<'EOF'
package:com.example.bloat
package:com.other.disabled
EOF
    ;;
  "dumpsys device_policy")
    cat <<'EOF'
Current Device Policy Manager state:
  Device Owner: null
  Profile Owner (User 0): null
  Active Admins:
    Admin: ComponentInfo{com.example.findmyphone/.AdminReceiver}
EOF
    ;;
  "settings get secure android_id")
    echo "a1b2c3d4e5f60718"
    ;;
  "settings get global adb_enabled")
    echo "1"
    ;;
  "settings get global development_settings_enabled")
    echo "1"
    ;;
  "settings get global device_name")
    echo "Pixel 7 Test Phone"
    ;;
  "settings get secure lockscreen.disabled")
    echo "0"
    ;;
  "locksettings get-disabled")
    echo "false"
    ;;
  "settings get secure enabled_accessibility_services")
    echo "com.example.auto/.AccessibilityService:com.other.svc/.Svc"
    ;;
  "settings get secure bluetooth_address")
    echo "11:22:33:44:55:66"
    ;;
  "dumpsys package com.google.android.gms"*)
    echo "    versionName=24.45.32 (260400-000000000)"
    ;;
  "dumpsys package com.android.vending"*)
    echo "    versionName=41.2.31-000000000"
    ;;
  "cmd package resolve-activity --brief"*)
    echo "com.google.android.apps.nexuslauncher/.NexusLauncherActivity"
    ;;
  "dumpsys sensorservice"*)
    cat <<'EOF'
android.sensor.accelerometer
android.sensor.gyroscope
android.sensor.magnetometer
android.sensor.proximity
EOF
    ;;
  "getprop ro.boot.bootdevice")
    echo "1d84000.ufshc"
    exit 0
    ;;
  "ls /sys/block 2>/dev/null"|"ls /sys/block")
    echo "sda"
    exit 0
    ;;
  "cat /sys/block/sda/queue/rotational 2>/dev/null"|"cat /sys/block/sda/queue/rotational")
    echo "0"
    exit 0
    ;;
  "cat /sys/block/sda/device/vendor 2>/dev/null")
    echo "SAMSUNG"
    exit 0
    ;;
  "cat /sys/block/sda/device/model 2>/dev/null")
    echo "SAMSUNG UFS 3.1 128GB"
    exit 0
    ;;
  "cat /sys/block/sda/device/name 2>/dev/null")
    echo ""
    exit 0
    ;;
  "cat /sys/block/sda/device/serial 2>/dev/null")
    echo "UFSMOCK123456"
    exit 0
    ;;
  "cat /sys/block/sda/device/manfid 2>/dev/null")
    echo ""
    exit 0
    ;;
  "cat /sys/block/sda/device/type 2>/dev/null")
    echo ""
    exit 0
    ;;
  "cat /sys/block/sda/device/firmware_rev 2>/dev/null")
    echo "0001"
    exit 0
    ;;
  "cat /sys/class/scsi_host/host*/proc_name 2>/dev/null")
    echo "ufshcd"
    exit 0
    ;;
  "ls /sys/class/ufs 2>/dev/null")
    echo "1d84000.ufshc"
    exit 0
    ;;
  "ls /sys/class/nvme 2>/dev/null")
    echo ""
    exit 0
    ;;
  "command -v su"*)
    # No root indicators in mock.
    exit 0
    ;;
  "dd if=/dev/zero of=/data/local/tmp/droidwild-storage-test-"*)
    sleep 0.05
    exit 0
    ;;
  "dd if=/dev/zero of=/data/local/tmp/droidwild-size-probe-"*)
    sleep 0.05
    exit 0
    ;;
  "rm -f /data/local/tmp/droidwild-size-probe-"*)
    exit 0
    ;;
  "test -f /data/local/tmp/droidwild-storage-test-"*)
    echo "yes"
    exit 0
    ;;
  "dd if=/data/local/tmp/droidwild-storage-test-"*)
    sleep 0.05
    exit 0
    ;;
  "rm -f /data/local/tmp/droidwild-storage-test-"*|"sync")
    exit 0
    ;;
  "dd if=/dev/zero of=/dev/null "*) 
    sleep 0.05
    exit 0
    ;;
  i=0*sha256sum*)
    sleep 0.2
    exit 0
    ;;
  i=0*md5sum*|i=0*cksum*)
    exit 0
    ;;
  pids=*)
    sleep 0.1
    exit 0
    ;;
  *)
    # Unknown shell command: return empty successfully.
    exit 0
    ;;
esac
exit 0
