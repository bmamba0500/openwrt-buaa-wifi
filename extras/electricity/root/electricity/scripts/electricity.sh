#!/bin/sh

BASE="/root/electricity"
DATA="$BASE/data"
LOG="$BASE/logs"
TMP="/tmp/electricity"

URL="http://shsd.buaa.edu.cn/PubBuaa?id="
CONFIG="/etc/electricity/serverchan.conf"
THRESHOLD="20"

HISTORY="$DATA/history.csv"
LATEST="$DATA/latest.txt"
RUNLOG="$LOG/run.log"
LOCK="/tmp/electricity.lock"

NO_PUSH=0
FAST_MODE=0
for arg in "$@"; do
    case "$arg" in
        --no-push) NO_PUSH=1 ;;
        --fast) FAST_MODE=1 ;;
    esac
done

if [ "$FAST_MODE" -eq 1 ]; then
    WGET_TIMEOUT=6
    MAX_RETRY=2
    RETRY_SLEEP=1
else
    WGET_TIMEOUT=15
    MAX_RETRY=3
    RETRY_SLEEP=3
fi

mkdir -p "$DATA" "$LOG" "$TMP"

# 查询前先尝试确保校园网认证在线（置于文件锁外，避免占用电表数据锁时间）
if [ -x /usr/sbin/buaa-login ]; then
    /usr/sbin/buaa-login >/dev/null 2>&1 || true
fi

# 与 LuCI 的读取/清空操作共用同一把锁，避免同时改写文件
exec 9>"$LOCK"
flock -x 9

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$RUNLOG"
}

trim_runlog() {
    LINES=$(wc -l < "$RUNLOG" 2>/dev/null)
    case "$LINES" in
        ''|*[!0-9]*) return ;;
    esac

    if [ "$LINES" -gt 600 ]; then
        tail -n 600 "$RUNLOG" > "$RUNLOG.tmp" && mv "$RUNLOG.tmp" "$RUNLOG"
    fi
}

trim_history() {
    LINES=$(wc -l < "$HISTORY" 2>/dev/null)
    case "$LINES" in
        ''|*[!0-9]*) return ;;
    esac

    # 保留表头和最近 730 天（约 1460 条记录）
    if [ "$LINES" -gt 1461 ]; then
        {
            head -n 1 "$HISTORY"
            tail -n 1460 "$HISTORY"
        } > "$HISTORY.tmp" && mv "$HISTORY.tmp" "$HISTORY"
    fi
}

urlencode() {
    printf '%s' "$1" |
    hexdump -v -e '1/1 "%u "' |
    awk '{
        for (i=1; i<=NF; i++) {
            n=$i
            if ((n>=48 && n<=57) ||
                (n>=65 && n<=90) ||
                (n>=97 && n<=122) ||
                n==45 || n==46 || n==95 || n==126)
                printf "%c", n
            else
                printf "%%%02X", n
        }
    }'
}

get_value() {
    METER_ID="$1"
    HTML="$TMP/${METER_ID}.html"
    ATTEMPT=1

    while [ "$ATTEMPT" -le "$MAX_RETRY" ]; do
        if wget -q -T "$WGET_TIMEOUT" -O "$HTML" "${URL}${METER_ID}" 2>/dev/null; then
            VALUE=$(sed -n '/widget-headRemain/,/<\/text>/p' "$HTML" |
                sed -n 's/.*<tspan[^>]*>\([0-9][0-9.]*\)<\/tspan>.*/\1/p' |
                head -n 1)
            rm -f "$HTML"

            case "$VALUE" in
                ''|*[!0-9.]*)
                    ;;
                *)
                    printf '%s' "$VALUE"
                    return 0
                    ;;
            esac
        else
            rm -f "$HTML"
        fi

        if [ "$ATTEMPT" -lt "$MAX_RETRY" ]; then
            sleep "$RETRY_SLEEP"
        fi
        ATTEMPT=$((ATTEMPT + 1))
    done

    return 1
}

record_meter() {
    METER_ID="$1"
    METER_NAME="$2"

    VALUE=$(get_value "$METER_ID")

    if [ -z "$VALUE" ]; then
        log "ERROR meter=$METER_ID name=$METER_NAME query_failed retries=$MAX_RETRY"
        FAILED=$((FAILED + 1))
        echo "$(date '+%Y-%m-%d %H:%M:%S'),$METER_ID,$METER_NAME,查询失败," >> "$LATEST"
        return
    fi

    PREVIOUS=$(awk -F, -v id="$METER_ID" '
        $2 == id && $4 ~ /^[0-9]+(\.[0-9]+)?$/ { value=$4 }
        END { print value }
    ' "$HISTORY")

    USED=""

    if [ -n "$PREVIOUS" ]; then
        USED=$(awk -v old="$PREVIOUS" -v new="$VALUE" '
            BEGIN {
                diff=old-new
                if (diff >= 0)
                    printf "%.3f", diff
            }
        ')
    fi

    NOW="$(date '+%Y-%m-%d %H:%M:%S')"

    echo "$NOW,$METER_ID,$METER_NAME,$VALUE,$USED" >> "$HISTORY"
    echo "$NOW,$METER_ID,$METER_NAME,$VALUE,$USED" >> "$LATEST"

    if awk -v value="$VALUE" -v threshold="$THRESHOLD" \
        'BEGIN { exit !(value < threshold) }'; then
        log "WARNING meter=$METER_ID name=$METER_NAME remaining=$VALUE threshold=$THRESHOLD"
    fi

    log "OK meter=$METER_ID name=$METER_NAME remaining=$VALUE used=$USED"
}

send_serverchan() {
    if [ ! -f "$CONFIG" ]; then
        log "ERROR ServerChan config_missing"
        return 1
    fi

    . "$CONFIG"

    if [ -z "$SENDKEY" ]; then
        log "ERROR ServerChan sendkey_missing"
        return 1
    fi

    AIR=$(awk -F, '$2=="10001" {print $4}' "$LATEST")
    AIR_USED=$(awk -F, '$2=="10001" {print $5}' "$LATEST")
    LIGHT=$(awk -F, '$2=="10002" {print $4}' "$LATEST")
    LIGHT_USED=$(awk -F, '$2=="10002" {print $5}' "$LATEST")
    QUERY_TIME=$(awk -F, 'NR==1 {print $1}' "$LATEST")

    [ -z "$AIR" ] && AIR="查询失败"
    [ -z "$LIGHT" ] && LIGHT="查询失败"
    [ -z "$AIR_USED" ] && AIR_USED="--"
    [ -z "$LIGHT_USED" ] && LIGHT_USED="--"

    LOW_WARN=0
    for v in "$AIR" "$LIGHT"; do
        case "$v" in
            ''|*[!0-9.]*) ;;
            *)
                if awk -v val="$v" -v th="$THRESHOLD" 'BEGIN { exit !(val < th) }'; then
                    LOW_WARN=1
                fi
                ;;
        esac
    done

    if [ "$LOW_WARN" -eq 1 ]; then
        TITLE="⚠️低电量预警｜空调${AIR}｜照明${LIGHT}"
    elif [ "$AIR" = "查询失败" ] || [ "$LIGHT" = "查询失败" ]; then
        TITLE="⚠️电表查询异常｜空调${AIR}｜照明${LIGHT}"
    else
        TITLE="空调${AIR}｜照明${LIGHT}"
    fi

    DESP="- **空调电表 (10001)**：剩余 **${AIR} kWh**（区间用电：${AIR_USED} kWh）
- **照明电表 (10002)**：剩余 **${LIGHT} kWh**（区间用电：${LIGHT_USED} kWh）
- **记录时间**：${QUERY_TIME}
- **低电量阈值**：${THRESHOLD} kWh"

    ENCODED_TITLE=$(urlencode "$TITLE")
    ENCODED_DESP=$(urlencode "$DESP")

    RESPONSE=$(wget -q -T 20 -O - \
        --header="Content-Type: application/x-www-form-urlencoded" \
        --post-data="title=${ENCODED_TITLE}&desp=${ENCODED_DESP}" \
        "https://sctapi.ftqq.com/${SENDKEY}.send" 2>/dev/null)

    if echo "$RESPONSE" | grep -q '"code"[[:space:]]*:[[:space:]]*0'; then
        log "OK ServerChan push_success low_warn=$LOW_WARN"
    else
        log "ERROR ServerChan push_failed response=$RESPONSE"
        return 1
    fi
}

: > "$LATEST"
FAILED=0

record_meter 10001 "空调电表"
record_meter 10002 "照明电表"

if [ "$NO_PUSH" -eq 1 ]; then
    log "OK manual_query skip_serverchan=1"
else
    send_serverchan
fi

trim_history
trim_runlog
