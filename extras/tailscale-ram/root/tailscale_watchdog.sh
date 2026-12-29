#!/bin/sh

TS_DIR="/tmp/ts"
TS_BIN="$TS_DIR/usr/sbin/tailscaled"
TS_STATE="/etc/tailscale-ram/tailscaled.state"
TS_SOCK="$TS_DIR/tailscaled.sock"
TS_LOG="$TS_DIR/tailscaled.log"
INIT_SCRIPT="/etc/tailscale-ram/start.sh"
LOG_FILE="/tmp/ts_watchdog.log"
LOCK_FILE="/tmp/ts_manage.lock"
BOOT_GRACE_SEC=600

# 限制日志大小，防止日志撑爆 /tmp 内存
if [ -f "$LOG_FILE" ] && [ "$(wc -l < "$LOG_FILE")" -gt 50 ]; then
    : > "$LOG_FILE"
fi
if [ -f "$TS_LOG" ] && [ "$(wc -c < "$TS_LOG")" -gt 204800 ]; then
    : > "$TS_LOG"
fi

# 路由器启动未满 10 分钟（600 秒）时由开机自启脚本负责，看门狗暂不介入检测
UPTIME_SEC="$(awk '{print int($1)}' /proc/uptime 2>/dev/null)"
case "$UPTIME_SEC" in
    ''|*[!0-9]*) ;;
    *)
        if [ "$UPTIME_SEC" -lt "$BOOT_GRACE_SEC" ]; then
            exit 0
        fi
        ;;
esac

# 检查 tailscaled 进程是否正在运行
if pidof tailscaled >/dev/null 2>&1; then
    for p in $(pidof tailscaled); do
        if [ "$(cat "/proc/$p/oom_score_adj" 2>/dev/null)" != "500" ]; then
            echo 500 > "/proc/$p/oom_score_adj" 2>/dev/null || true
        fi
    done
    exit 0
fi

# 与 start.sh 共用同一把 flock 锁，防止下载/启动期间并发重复执行
exec 8>"$LOCK_FILE"
flock -n 8 || exit 0

# 拿到锁后再次确认进程状态
if pidof tailscaled >/dev/null 2>&1; then
    exit 0
fi

echo "[$(date '+%Y-%m-%d %H:%M:%S')] tailscaled 未运行（已开机 ${UPTIME_SEC}s），尝试恢复..." >> "$LOG_FILE"

# 如果二进制文件不存在，交由 start.sh 同步完成下载并拉起（先释放本进程锁句柄给 start.sh 接管）
if [ ! -x "$TS_BIN" ]; then
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] 二进制文件不存在，调用 $INIT_SCRIPT..." >> "$LOG_FILE"
    exec 8>&-
    exec sh "$INIT_SCRIPT" >> "$LOG_FILE" 2>&1
fi

if [ ! -s "$TS_STATE" ]; then
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] ERROR: 状态文件缺失或为空: $TS_STATE" >> "$LOG_FILE"
    exit 1
fi

# 清理残留 pid/sock 文件
rm -f "$TS_DIR/tailscaled.pid" "$TS_SOCK"

# 释放内核缓存，腾出可用内存
sync
echo 3 > /proc/sys/vm/drop_caches 2>/dev/null || true

# 以低内存模式后台重启 tailscaled（与 start.sh 启动参数一致，关闭锁句柄避免子进程继承）
TS_DEBUG_FIREWALL_MODE=nftables GOGC=25 GOMEMLIMIT=24MiB "$TS_BIN" \
    --tun=userspace-networking \
    --state="$TS_STATE" \
    --socket="$TS_SOCK" \
    --no-logs-no-support \
    >>"$TS_LOG" 2>&1 </dev/null 8>&- &
TS_PID=$!
echo "$TS_PID" > "$TS_DIR/tailscaled.pid"
echo 500 > "/proc/$TS_PID/oom_score_adj" 2>/dev/null || true

echo "[$(date '+%Y-%m-%d %H:%M:%S')] 已重新拉起 tailscaled (PID=$TS_PID, oom_score_adj=500)" >> "$LOG_FILE"
