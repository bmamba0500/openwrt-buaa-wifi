#!/bin/sh

TS_DIR="/tmp/ts"
TS_BIN="$TS_DIR/usr/sbin/tailscaled"
TS_STATE="/etc/tailscale-ram/tailscaled.state"
TS_SOCK="$TS_DIR/tailscaled.sock"
TS_LOG="$TS_DIR/tailscaled.log"
BOOT_LOG="$TS_DIR/boot.log"
LOCK_FILE="/tmp/ts_manage.lock"
IPK_URL="https://downloads.openwrt.org/releases/24.10.1/packages/mipsel_24kc/packages/tailscale_1.80.3-r1_mipsel_24kc.ipk"

mkdir -p "$TS_DIR/usr/sbin"

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') $1" >> "$BOOT_LOG"
}

# 与看门狗共用同一把内核文件锁，防止并发下载覆盖安装包或重复拉起进程
exec 8>"$LOCK_FILE"
if ! flock -n 8; then
    log "Another start/watchdog instance is already running, skipping."
    exit 0
fi

if pidof tailscaled >/dev/null 2>&1; then
    for p in $(pidof tailscaled); do
        echo 500 > "/proc/$p/oom_score_adj" 2>/dev/null || true
    done
    log "tailscaled already running, skipping."
    exit 0
fi

if [ ! -s "$TS_STATE" ]; then
    log "ERROR: state file missing or empty: $TS_STATE"
    exit 1
fi

if [ ! -x "$TS_BIN" ]; then
    log "Waiting for network and DNS..."
    ok=0
    i=0
    while [ "$i" -lt 60 ]; do
        if nslookup downloads.openwrt.org >/dev/null 2>&1; then
            ok=1
            break
        fi
        i=$((i + 1))
        sleep 10
    done
    if [ "$ok" -ne 1 ]; then
        log "ERROR: DNS not ready after 600s, aborting."
        exit 1
    fi

    log "Downloading tailscale ipk to $TS_DIR..."
    rm -f "$TS_DIR/tailscale.ipk" "$TS_DIR/data.tar.gz"
    if ! wget -q -T 30 -O "$TS_DIR/tailscale.ipk" "$IPK_URL"; then
        rm -f "$TS_DIR/tailscale.ipk"
        log "ERROR: wget failed."
        exit 1
    fi

    if ! tar -xzf "$TS_DIR/tailscale.ipk" -C "$TS_DIR" ./data.tar.gz; then
        rm -f "$TS_DIR/tailscale.ipk" "$TS_DIR/data.tar.gz"
        log "ERROR: failed to extract data.tar.gz."
        exit 1
    fi
    rm -f "$TS_DIR/tailscale.ipk"

    if ! tar -xzf "$TS_DIR/data.tar.gz" -C "$TS_DIR" ./usr/sbin/tailscale ./usr/sbin/tailscaled; then
        rm -f "$TS_DIR/data.tar.gz"
        log "ERROR: failed to extract binaries."
        exit 1
    fi
    rm -f "$TS_DIR/data.tar.gz"
    chmod +x "$TS_BIN"
    log "Extracted tailscaled successfully."
fi

sync
echo 3 > /proc/sys/vm/drop_caches 2>/dev/null || true

rm -f "$TS_DIR/tailscaled.pid" "$TS_SOCK"

log "Starting tailscaled (userspace-networking, GOGC=25, GOMEMLIMIT=24MiB, oom_score_adj=500)..."
TS_DEBUG_FIREWALL_MODE=nftables GOGC=25 GOMEMLIMIT=24MiB "$TS_BIN" \
    --tun=userspace-networking \
    --state="$TS_STATE" \
    --socket="$TS_SOCK" \
    --no-logs-no-support \
    >>"$TS_LOG" 2>&1 </dev/null 8>&- &
TS_PID=$!
echo "$TS_PID" > "$TS_DIR/tailscaled.pid"
echo 500 > "/proc/$TS_PID/oom_score_adj" 2>/dev/null || true
log "tailscaled started with PID $TS_PID."
