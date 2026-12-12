#!/bin/sh
#
# 单 2.4G 射频下，双 STA 无线配置段自动切换脚本（双向对等切换版）
#
# ============================ 核心设计说明 ============================
#
# 【硬件前提与探测原则】
#   1. 本机只有一个 2.4G 射频，wifinet1 / wifinet2 两个 STA 永远只能
#      有一个处于启用状态。
#   2. 探测方式：纯 ping 阿里公共 DNS (223.5.5.5)。
#      因为默认路由必然走当前唯一 up 的 STA，能 ping 通就代表当前
#      网络正常。不需要绑定接口，也不需要判断路由表。
#
# 【双向对等切换逻辑】
#   本脚本支持 A 和 B 互相切换，遵循“谁正常停谁，谁不通切谁”的原则：
#   - 如果当前 STA 能 ping 通：保持现状。绝不主动去探测另一个 STA 
#     是否恢复（因为单频做不到，且没必要）。
#   - 如果当前 STA 连续 ping 不通：触发切换，把当前禁用，把另一个启用。
#   - 切过去之后，如果新 STA 也不通，就会再次触发切换，切回原来的 STA。
#   - 结论：如果两个 STA 都不通，脚本会以约 19 分钟为一个周期，在 A 和 B 
#     之间往复循环尝试。
#
# 【防误判三道保险】
#   1. 单次探测内部重试：一条命令连 ping 3 次，全失败才算 1 次 FAIL，
#      过滤偶发抖动。
#   2. 开机宽限期：开机后前 BOOT_GRACE 秒内只检测不记 FAIL，避开
#      系统刚启动时关联 / DHCP / 路由下发的抖动窗口。
#   3. 切换冷却期：每次切换后 COOLDOWN 秒内只检测不切换，给新启用的 
#      STA 足够时间完成关联和获取 IP。
#
# 【只切无线配置段，不动网络接口】
#   脚本只修改 /etc/config/wireless 里 wifi-iface 的 disabled 值，
#   不操作 wwan / wwan2 接口。wifi reload 后新启用的 STA 会自动关联，
#   netifd 会自动带起对应接口并重新走 DHCP 获取 IP。
#
# 【历史踩坑记录（必读）】
#   1. 射频自动休眠机制：OpenWrt 在某个射频上所有 wifi-iface 都被禁用时，
#      会自动把 radio 本身也置为 disabled。如果脚本只改 wifi-iface 而不管 
#      radio，切换后物理射频是关的，新 STA 根本起不来。
#      修复：在 switch_to 函数中，切换前无条件确保目标射频 (radio0) 启用。
#   2. 路由判断陷阱：ip route get 输出的是物理网卡名（如 wlan0），不是 
#      netifd 的逻辑接口名（wwan2）。早期版本用逻辑名去 grep 物理名，
#      导致永远匹配失败、把正常网络误判为断网。
#      修复：彻底废弃路由判断，改用纯 ping 探测。
# ==================================================================


# ========== 需要按实际环境修改的配置项 ==========

# 主 STA 的无线配置段名（对应 /etc/config/wireless 里的 config wifi-iface 名称）
MAIN_IFACE="wifinet0"

# 主 STA 对应的网络接口名（该 wifi-iface 里 option network 的值）
MAIN_NET="wwan2"

# 备用 STA 的无线配置段名
BACK_IFACE="wifinet1"

# 备用 STA 对应的网络接口名
BACK_NET="wwan"

# 目标射频设备名（两个 STA 所在的物理射频，用于防止射频自动休眠）
RADIO="radio0"

# ========== 以下一般不需要修改 ==========

# 探测目标：阿里公共 DNS
PING_TARGET="223.5.5.5"

# 状态文件，记录当前活跃 STA 和失败计数（存内存，重启自动重置）
STATE_FILE="/tmp/wifi_failover.state"

# 开机宽限期（秒）：开机后这段时间内只检测，不记 FAIL
# 取 2 个 cron 周期，覆盖 STA 关联 + DHCP + 路由下发
BOOT_GRACE=180

# 切换冷却期（秒）：每次切换后这段时间内只检测，不切换
COOLDOWN=600

# 连续失败多少次触发切换
# 配合单次探测内部 ping 3 次，实际等于连续 9 次探测全失败才切
SWITCH_THRESHOLD=3

# 单次探测内部的 ping 次数（内部重试，过滤偶发抖动）
PING_COUNT=3

# 单次 ping 的等待超时（秒）
PING_TIMEOUT=3


# ---------- 读取状态 ----------
# 状态文件不存在时（如刚开机），默认认为主 STA 活跃
read_state() {
    if [ -f "$STATE_FILE" ]; then
        . "$STATE_FILE"
    else
        ACTIVE_IFACE="$MAIN_IFACE"
        ACTIVE_NET="$MAIN_NET"
        LAST_SWITCH=0
        FAIL_COUNT=0
    fi
}

# ---------- 保存状态 ----------
save_state() {
    cat > "$STATE_FILE" <<EOF
ACTIVE_IFACE="$ACTIVE_IFACE"
ACTIVE_NET="$ACTIVE_NET"
LAST_SWITCH=$LAST_SWITCH
FAIL_COUNT=$FAIL_COUNT
EOF
}

# ---------- 网络连通性探测 ----------
# 纯 ping 外网 IP，不绑定接口、不判断路由。
# 连 ping PING_COUNT 次，只要有 1 次成功即视为通。
can_ping() {
    ping -c "$PING_COUNT" -W "$PING_TIMEOUT" "$PING_TARGET" >/dev/null 2>&1
    return $?
}

# ---------- 切换无线配置段（含射频防休眠修复） ----------
# 1. 先无条件确保目标射频 (radio0) 处于启用状态，防止系统自动休眠机制
#    导致切换后物理射频关闭、新 STA 起不来。
# 2. 禁用当前 STA，启用目标 STA。
# 3. 一次性重载无线。wifi reload 会自动带起目标 STA 对应的接口并获取 IP。
switch_to() {
    local target_iface="$1"
    local target_net="$2"
    local other_iface="$3"

    # 【核心修复】：确保射频启用
    uci set wireless.${RADIO}.disabled=0

    # 切换 STA 配置段
    uci set wireless.${other_iface}.disabled=1
    uci set wireless.${target_iface}.disabled=0

    # 一次性提交并重载
    uci commit wireless
    wifi reload

    # 更新内存中的状态变量
    ACTIVE_IFACE="$target_iface"
    ACTIVE_NET="$target_net"
    LAST_SWITCH=$(date +%s)
    FAIL_COUNT=0
}


# ==================== 主逻辑 ====================

read_state

NOW=$(date +%s)

# ---------- 保险 1：开机宽限期 ----------
# 开机后前 BOOT_GRACE 秒内，网络还在初始化，
# 此时即使探测失败也不记 FAIL，避免刚开机就被误判为断网。
UPTIME=$(cut -d' ' -f1 /proc/uptime | cut -d'.' -f1)
if [ "$UPTIME" -lt "$BOOT_GRACE" ]; then
    save_state
    exit 0
fi

# ---------- 探测：能上网就清零退出 ----------
# 只要当前 STA 能 ping 通，就保持现状，绝不主动去探测另一个 STA。
if can_ping; then
    FAIL_COUNT=0
    save_state
    exit 0
fi

# ---------- 保险 2：切换冷却期 ----------
# 刚切换过，新 STA 可能还在关联 / 取 IP，
# 冷却期内只检测不切换，避免连续误切。
ELAPSED=$((NOW - LAST_SWITCH))
if [ "$ELAPSED" -lt "$COOLDOWN" ]; then
    save_state
    exit 0
fi

# ---------- 冷却期已过且不通，失败计数 +1 ----------
FAIL_COUNT=$((FAIL_COUNT + 1))

# ---------- 触发切换（双向） ----------
# 无论是主 STA 还是备用 STA，只要连续失败达到阈值，就切到另一个。
# 如果切过去之后依然不通，下次达到阈值时又会切回来，形成往复循环。
if [ "$FAIL_COUNT" -ge "$SWITCH_THRESHOLD" ]; then
    if [ "$ACTIVE_IFACE" = "$MAIN_IFACE" ]; then
        # 当前是主 STA，切到备用 STA
        switch_to "$BACK_IFACE" "$BACK_NET" "$MAIN_IFACE"
    else
        # 当前是备用 STA，切回主 STA
        switch_to "$MAIN_IFACE" "$MAIN_NET" "$BACK_IFACE"
    fi
    save_state
    exit 0
fi

save_state
