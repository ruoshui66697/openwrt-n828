#!/bin/sh
# B 端 n2n 主备切换守护（由固件 cron 0,10,30,40 调用）
#
# 目标只由复探那一分钟的分钟数决定，不看历史、不看状态里存过什么：
#   :00 / :30  首探对端隧道 IP；通 -> 保持，不通 -> 记 pending
#   :10        复探；仍不通 -> 目标 = 主节点
#   :40        复探；仍不通 -> 目标 = 备用节点
# 连续两次不通才动作；目标已是当前节点则不改配置、不重启。
# 配置全部来自 /etc/n2n/failover.conf，脚本内不写死任何地址。

CONF=/etc/n2n/edge.conf
FO_CONF=/etc/n2n/failover.conf
STATE=/etc/n2n/sn-watch.state
LOCK=/tmp/n2n-sn-watch.lock
LOGF=/tmp/n2n-sn-watch.log
INIT=/etc/init.d/n2n-edge

log() {
    logger -t n2n-sn-watch "$*" 2>/dev/null
    printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOGF" 2>/dev/null
}

# ---------- 配置 ----------
[ -r "$FO_CONF" ] || exit 0
get() {
    sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\(.*\)$/\1/p" "$FO_CONF" \
        | head -1 | tr -d '\r' | sed 's/[[:space:]]*$//'
}
FO=$(get failover)
MAIN=$(get main)
BACKUP=$(get backup)
PEER=$(get peer)

case "$FO" in
    1|on|yes|true) ON=1 ;;
    *) ON=0 ;;
esac

# ---------- 状态 ----------
PENDING=0
LAST=""
TS=""
if [ -r "$STATE" ]; then
    P=$(sed -n 's/^PENDING=//p' "$STATE" | head -1)
    case "$P" in 1) PENDING=1 ;; *) PENDING=0 ;; esac
    LAST=$(sed -n "s/^LAST='\(.*\)'$/\1/p" "$STATE" | head -1)
    TS=$(sed -n "s/^TS='\(.*\)'$/\1/p" "$STATE" | head -1)
fi
LAST=$(printf '%s' "$LAST" | tr -d "'")

save_state() {
    T=$(mktemp /tmp/n2n-sw.XXXXXX) || return 1
    {
        printf 'PENDING=%s\n' "$PENDING"
        printf "LAST='%s'\n" "$LAST"
        printf "TS='%s'\n" "$TS"
    } > "$T" || { rm -f "$T"; return 1; }
    cat "$T" > "$STATE" 2>/dev/null || { rm -f "$T"; return 1; }
    chmod 644 "$STATE" 2>/dev/null
    rm -f "$T"
}

# ---------- 未启用：退出前清掉 pending，防下次勾选后误切 ----------
if [ "$ON" != "1" ]; then
    if [ "$PENDING" != "0" ]; then
        PENDING=0
        save_state
    fi
    exit 0
fi

# ---------- 锁 ----------
if [ -e "$LOCK" ]; then
    LP=$(cat "$LOCK" 2>/dev/null)
    if [ -n "$LP" ] && kill -0 "$LP" 2>/dev/null; then exit 0; fi
    rm -f "$LOCK"
fi
printf '%s\n' "$$" > "$LOCK" 2>/dev/null
trap 'rm -f "$LOCK"' EXIT HUP INT TERM

# ---------- 角色 ----------
MIN=$(date +%M)
ARG="$1"
case "$ARG" in
    status)
        CUR=$(sed -n 's/^[[:space:]]*-l[[:space:]][[:space:]]*//p' "$CONF" | head -1)
        printf 'failover=%s\nmain=%s\nbackup=%s\npeer=%s\ncurrent=%s\npending=%s\nlast=%s\nts=%s\n' \
            "$ON" "$MAIN" "$BACKUP" "$PEER" "$CUR" "$PENDING" "$LAST" "$TS"
        pidof n2n-edge 2>/dev/null
        tail -n 10 "$LOGF" 2>/dev/null
        exit 0 ;;
    probe)
        if [ -n "$PEER" ] && ping -c 2 -W 2 "$PEER" >/dev/null 2>&1; then
            echo "OK: $PEER reachable"; exit 0
        else
            echo "FAIL: $PEER unreachable"; exit 1
        fi ;;
    first) ROLE=first ;;
    retry) ROLE=retry; TARGET="$MAIN" ;;
    switch)
        ROLE=retry
        case "$2" in
            backup|bk) TARGET="$BACKUP" ;;
            *) TARGET="$MAIN" ;;
        esac ;;
    "")
        case "$MIN" in
            00|30) ROLE=first ;;
            10) ROLE=retry; TARGET="$MAIN" ;;
            40) ROLE=retry; TARGET="$BACKUP" ;;
            *) exit 0 ;;
        esac ;;
    *)
        echo "usage: $0 [status|probe|first|retry|switch main|switch backup]" >&2
        exit 1 ;;
esac

probe_peer() {
    [ -n "$PEER" ] || return 1
    ping -c 2 -W 2 "$PEER" >/dev/null 2>&1
}

# ---------- 前置校验 ----------
if [ -z "$MAIN" ] || [ -z "$BACKUP" ] || [ -z "$PEER" ] || [ ! -r "$CONF" ] || [ ! -x "$INIT" ]; then
    log "配置不全（main/backup/peer/conf/init），本轮不动作"
    PENDING=0
    save_state
    exit 0
fi

now_ts() { date '+%Y-%m-%d %H:%M:%S'; }

# ---------- 切换 ----------
switch_to() {
    TGT="$1"
    [ -n "$TGT" ] || { log "目标为空，跳过"; return 1; }

    N=$(grep -cE '^[[:space:]]*-l([[:space:]]|=|$)' "$CONF" 2>/dev/null)
    [ "$N" = "1" ] || { log "拒绝切换：$CONF 的 -l 行数=${N:-0}（必须恰好 1）"; return 1; }

    CUR=$(sed -n 's/^[[:space:]]*-l[[:space:]][[:space:]]*//p' "$CONF" | head -1 | tr -d '\r')

    if [ "$CUR" = "$TGT" ]; then
        LAST="${MIN} 同步完成：目标已是当前节点 ${TGT}，未重启"
        TS=$(now_ts)
        save_state
        log "$LAST"
        return 0
    fi

    TMP=$(mktemp /tmp/n2n-sw-conf.XXXXXX) || { log "临时文件创建失败"; return 1; }
    awk -v t="$TGT" '
        /^[[:space:]]*-l([[:space:]]|=|$)/ { print "-l " t; next }
        { print }
    ' "$CONF" > "$TMP" 2>/dev/null

    V=$(sed -n 's/^[[:space:]]*-l[[:space:]][[:space:]]*//p' "$TMP" | head -1 | tr -d '\r')
    if [ "$V" != "$TGT" ]; then
        rm -f "$TMP"
        log "改写回读校验失败，未动 conf、未重启"
        return 1
    fi

    cp "$CONF" /tmp/n2n-edge.conf.bak 2>/dev/null
    cat "$TMP" > "$CONF" 2>/dev/null || { rm -f "$TMP"; log "写入 conf 失败"; return 1; }
    chmod 644 "$CONF" 2>/dev/null
    rm -f "$TMP"

    V=$(sed -n 's/^[[:space:]]*-l[[:space:]][[:space:]]*//p' "$CONF" | head -1 | tr -d '\r')
    if [ "$V" != "$TGT" ]; then
        cat /tmp/n2n-edge.conf.bak > "$CONF" 2>/dev/null
        log "写入后校验失败，已还原，未重启"
        return 1
    fi

    # 走 init 停起，不裸 killall：procd 带 respawn，裸杀会被补一个实例
    "$INIT" stop >/dev/null 2>&1
    sleep 1
    "$INIT" start >/dev/null 2>&1

    LAST="${MIN} 切换：${CUR} -> ${TGT}（已重启 edge）"
    TS=$(now_ts)
    save_state
    log "$LAST"
    return 0
}

# ---------- 状态机 ----------
if [ "$ROLE" = "first" ]; then
    if probe_peer; then
        PENDING=0
        save_state
        log "首探 ${MIN}：对端 ${PEER} 可达，保持当前节点"
        exit 0
    fi
    PENDING=1
    save_state
    log "首探 ${MIN}：对端 ${PEER} 不可达，等待复探"
    exit 0
fi

# retry：只有首探失败留下的 pending 才继续
if [ "$PENDING" != "1" ]; then
    exit 0
fi
PENDING=0
save_state
if probe_peer; then
    log "复探 ${MIN}：对端 ${PEER} 恢复可达，保持、不切换"
    exit 0
fi
switch_to "$TARGET"
exit 0
