#!/bin/sh
#
# Tests for nbar. Runs nbar.sh against stub commands and a fake /proc and
# /sys, once as NetBSD and once as Linux. Usage: sh test.sh [script]

script=${1:-$(dirname "$0")/nbar.sh}
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
fails=0

stub() { { echo '#!/bin/sh'; cat; } >"$tmp/bin/$1"; chmod +x "$tmp/bin/$1"; }
put() { mkdir -p "$tmp/$(dirname "$1")"; printf '%s\n' "$2" >"$tmp/$1"; }

check()	# name, expected substring
{
	case "$out" in
	*"$2"*) echo "ok   $os $1" ;;
	*) echo "FAIL $os $1: wanted '$2' in: $out"; fails=$((fails + 1)) ;;
	esac
}

# The second line is printed because CPU load needs two samples.
bar() { out=$(TICK=$tmp/tick sh "$tmp/nbar" -c "$tmp/rc" "$@" 2>&1 |
    sed 's/%{[^}]*}//g'); rm -f "$tmp/tick"; }

sed -e "s|^PATH=/bin:|PATH=$tmp/bin:/bin:|" -e "s|/proc/|$tmp/proc/|g" \
    -e "s|/sys/|$tmp/sys/|g" "$script" >"$tmp/nbar"
echo 'TITLELEN=10' >"$tmp/rc"

stub uname <<'EOF'
echo "$FAKE_OS"
EOF
stub lemonbar <<'EOF'
sed -n '2{p;q;}'
EOF
stub xdpyinfo <<'EOF'
echo '  dimensions:    1920x1080 pixels'
EOF
stub xprop <<'EOF'
case "$*" in
*_NET_ACTIVE_WINDOW*) echo '_NET_ACTIVE_WINDOW: window id # 0x1a' ;;
*_NET_CURRENT_DESKTOP*) echo '_NET_CURRENT_DESKTOP = 3' ;;
*_NET_WM_NAME*) echo '_NET_WM_NAME(UTF8_STRING) = "ééééééééééé"' ;;
esac
EOF
stub ps <<'EOF'
echo "$FAKE_WM"
EOF
export FAKE_OS FAKE_WM

# --- NetBSD ---
os=NetBSD FAKE_OS=NetBSD FAKE_WM=fvwm3
stub sysctl <<'EOF'
case "$2" in
kern.cp_time)
	if [ -e "$TICK" ]; then
		echo 'user = 150, nice = 0, sys = 100, intr = 0, idle = 850'
	else
		: >"$TICK"
		echo 'user = 100, nice = 0, sys = 100, intr = 0, idle = 800'
	fi ;;
hw.physmem64) echo 8589934592 ;;
hw.pagesize) echo 4096 ;;
machdep.dmi.system-vendor) echo LENOVO ;;
machdep.dmi.system-version) echo 'ThinkPad T480' ;;
esac
EOF
stub vmstat <<'EOF'
printf '%s\n' '262144 pages active' '131072 pages wired' '131072 pages paging'
EOF
stub envstat <<'EOF'
printf '%s\n' '[acpiacad0]' '  connected: TRUE' '[acpibat0]' \
    '  present: TRUE' '  charge: 40.0 50.0 Wh (80.00%)' '  charging: TRUE' \
    '[coretemp0]' '  cpu0 temperature: 45.000 degC'
EOF
stub route <<'EOF'
echo '  interface: wm0'
EOF
stub ifconfig <<'EOF'
echo '  inet 10.0.0.5/24 broadcast 10.0.0.255'
EOF
stub mixerctl <<'EOF'
echo 255,255
EOF
bar
check host 'LENOVO ThinkPad T480'
check wm ' fvwm3 '
check title '[3] [ééééééé...]'
check cpu '50%% (45°C)'
check mem '2.0G/8.0G'
check net 'wm0 10.0.0.5'
check batt '(0) 80%% CHG'
check vol 'VOL 100%'

# --- Linux ---
os=Linux FAKE_OS=Linux FAKE_WM=xmonad
for c in sysctl vmstat envstat route ifconfig mixerctl; do
	stub "$c" <<'EOF'
echo "NetBSD command called: $0" >&2; exit 1
EOF
done
stub ip <<'EOF'
case "$*" in
*route*) echo 'default via 10.0.0.1 dev wlan0 proto dhcp metric 600' ;;
*addr*) echo '3: wlan0    inet 10.0.0.7/24 brd 10.0.0.255 scope global wlan0' ;;
esac
EOF
# Advance /proc/stat between samples; counters exceed 2^31 on purpose.
stub sleep <<EOF
echo 'cpu  3000000050 0 100 5000000040 10 0 0 0 0 0' >"$tmp/proc/stat"
EOF
put proc/stat 'cpu  3000000000 0 100 5000000000 0 0 0 0 0 0'
put proc/meminfo 'MemTotal:       16777216 kB
MemFree:         1048576 kB
MemAvailable:   12582912 kB'
put sys/class/dmi/id/sys_vendor LENOVO
put sys/class/dmi/id/product_version 'ThinkPad T480'
put sys/class/hwmon/hwmon0/name nvme
put sys/class/hwmon/hwmon0/temp1_input 99000
put sys/class/hwmon/hwmon1/name coretemp
put sys/class/hwmon/hwmon1/temp1_input 51000
put sys/class/hwmon/hwmon1/temp2_input 48000
ps=sys/class/power_supply
put $ps/AC/type Mains
put $ps/AC/online 0
for n in 0 1; do
	put $ps/BAT$n/type Battery
	put $ps/BAT$n/present 1
	put $ps/BAT$n/status Discharging
	put $ps/BAT$n/capacity 6$n
done
bar
check host 'LENOVO ThinkPad T480'
check wm ' xmonad '
check title '[3] [ééééééé...]'
check cpu '50%% (51°C)'
check mem '4.0G/16.0G'
check net 'wlan0 10.0.0.7'
check batt '(0) 60%% DIS (1) 61%% DIS'
case "$out" in
*VOL*|*"NetBSD command"*) echo "FAIL Linux: $out"; fails=$((fails + 1)) ;;
*) echo 'ok   Linux no volume, no NetBSD commands' ;;
esac

put $ps/AC/online 1
put $ps/BAT0/status Charging
put $ps/BAT1/status 'Not charging'
bar -p batt
check batt-ac '(0) 60%% CHG (1) 61%% AC'

echo 'BATTERIES=bat1' >"$tmp/rc"
bar -p batt
check batt-select 'BAT (1) 61%% AC'

rm -rf "$tmp/sys"
put proc/stat 'cpu  1 0 1 1 0 0 0 0 0 0'
bar -p host,cpu,batt,clock
check no-sensors 'unknown'

[ "$fails" -eq 0 ]
