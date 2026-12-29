#!/bin/sh

# ==========================================
# Windows PC 有线网络唤醒程序
# 主机网卡：Realtek PCIe 2.5GbE
# MAC：AA:BB:CC:DD:EE:FF
# 目标 IP：192.168.1.100
# 路由器接口：br-lan
# ==========================================

INTERFACE="br-lan"
MAC="aa:bb:cc:dd:ee:ff"
TARGET_IP="192.168.1.100"
ETHERWAKE="/usr/bin/etherwake"

detect_ports() {
    PORTS=""
    STANDBY=0
    HIGH_SPEED=0

    for p in lan1 lan2 lan3 lan4; do
        CARRIER="$(cat "/sys/class/net/$p/carrier" 2>/dev/null)"
        if [ "$CARRIER" = "1" ]; then
            SPEED="$(cat "/sys/class/net/$p/speed" 2>/dev/null)"
            case "$SPEED" in
                10|100)
                    STANDBY=1
                    DESC="${p} (${SPEED} Mbps)"
                    ;;
                1000|2500)
                    HIGH_SPEED=1
                    DESC="${p} (${SPEED} Mbps)"
                    ;;
                *)
                    DESC="${p}"
                    ;;
            esac
            if [ -z "$PORTS" ]; then
                PORTS="$DESC"
            else
                PORTS="$PORTS, $DESC"
            fi
        fi
    done
}

check_online() {
    if ping -c 1 -W 1 "$TARGET_IP" >/dev/null 2>&1; then
        ONLINE=1
    else
        ONLINE=0
    fi
}

if [ "$1" = "--status-json" ]; then
    detect_ports
    check_online
    NOW="$(date '+%Y-%m-%d %H:%M:%S')"
    [ "$ONLINE" -eq 1 ] && ON_BOOL="true" || ON_BOOL="false"
    [ "$STANDBY" -eq 1 ] && SB_BOOL="true" || SB_BOOL="false"
    [ "$HIGH_SPEED" -eq 1 ] && HS_BOOL="true" || HS_BOOL="false"
    printf '{"ok":true,"ip":"%s","mac":"%s","online":%s,"ports":"%s","standby_link":%s,"high_speed_link":%s,"checked_at":"%s"}\n' \
        "$TARGET_IP" "AA:BB:CC:DD:EE:FF" "$ON_BOOL" "$PORTS" "$SB_BOOL" "$HS_BOOL" "$NOW"
    exit 0
fi

echo "================================"
echo "       Windows PC WOL"
echo "================================"

if [ ! -x "$ETHERWAKE" ]; then
    echo "[错误] 未找到 etherwake"
    echo "请执行：opkg install etherwake"
    exit 1
fi

if [ ! -d "/sys/class/net/$INTERFACE" ]; then
    echo "[错误] 网络接口 $INTERFACE 不存在"
    exit 1
fi

detect_ports
echo "[信息] 目标主机：$TARGET_IP ($MAC)"
echo "[信息] 网络接口：$INTERFACE（当前活动有线口：${PORTS:-无}）"
echo "[信息] 正在发送广播与单播唤醒包..."

# 连续发送三次 Magic Packet（广播 -b + 单播双保险，防止网桥 FDB 老化丢包）
for i in 1 2 3
do
    OK_ROUND=0
    if "$ETHERWAKE" -b -i "$INTERFACE" "$MAC" 2>/dev/null; then
        OK_ROUND=1
    fi
    if "$ETHERWAKE" -i "$INTERFACE" "$MAC" 2>/dev/null; then
        OK_ROUND=1
    fi

    if [ "$OK_ROUND" -eq 1 ]; then
        echo "[成功] 第 $i 次唤醒包（广播+单播）已发送"
    else
        echo "[错误] 第 $i 次发送失败"
        exit 1
    fi

    sleep 1
done

check_online
detect_ports
echo "--------------------------------"
if [ "$ONLINE" -eq 1 ]; then
    echo "[状态] 目标电脑当前已在线 ($TARGET_IP，端口：${PORTS:-br-lan})"
else
    echo "[状态] 唤醒包发送完成，电脑正在启动中（当前端口：${PORTS:-无}）"
fi
echo "================================"

exit 0
