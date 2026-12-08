#!/bin/bash
set -euo pipefail

echo "=========================================="
echo " [customize.sh] 开始应用 N828 自定义配置"
echo "=========================================="

CONFIG=".config"
[ -f "$CONFIG" ] || { echo "❌ .config 不存在，当前目录：$(pwd)"; exit 1; }

# ---------- 工具函数 ----------
disable_pkg() {
    local pkg="$1"
    sed -i "/^CONFIG_PACKAGE_${pkg}=/d" "$CONFIG"
    grep -q "^# CONFIG_PACKAGE_${pkg} is not set" "$CONFIG" || \
        echo "# CONFIG_PACKAGE_${pkg} is not set" >> "$CONFIG"
}

enable_pkg() {
    local pkg="$1"
    sed -i "/^# CONFIG_PACKAGE_${pkg} is not set/d" "$CONFIG"
    sed -i "/^CONFIG_PACKAGE_${pkg}=m/d" "$CONFIG"
    grep -q "^CONFIG_PACKAGE_${pkg}=y" "$CONFIG" || \
        echo "CONFIG_PACKAGE_${pkg}=y" >> "$CONFIG"
}

set_config() {
    local key="$1" val="$2"
    sed -i "/^${key}=/d" "$CONFIG"
    echo "${key}=${val}" >> "$CONFIG"
}

# 显式把一个带默认值的总开关写成「不选中」
disable_config() {
    local key="$1"
    sed -i "/^${key}=/d" "$CONFIG"
    sed -i "/^# ${key} is not set/d" "$CONFIG"
    echo "# ${key} is not set" >> "$CONFIG"
}

# ---------- 0. 注入 N2N 网页端包（edge.conf 后端，不改现有 n2n 包）----------
WS0="${GITHUB_WORKSPACE:-$(pwd)}"
if [ -d "${WS0}/luci-app-n2n-edge" ]; then
    mkdir -p package/luci-app-n2n-edge
    cp -r "${WS0}/luci-app-n2n-edge/." package/luci-app-n2n-edge/
    echo ">>> N2N 网页端包已注入"
else
    echo "❌ 仓库根目录缺少 luci-app-n2n-edge/，编译中止" >&2
    exit 1
fi

# ---------- 1. LuCI 重组：保留登录/系统/网络/无线/防火墙/状态，去掉软件包页 ----------
echo ">>> 重组 LuCI：拆分元包，保留核心管理界面..."
disable_pkg "luci-mod-admin-full"
disable_pkg "luci-app-opkg"
disable_pkg "luci-proto-ipv6"
disable_pkg "luci-proto-ppp"

enable_pkg "luci-base"
enable_pkg "luci-theme-bootstrap"
enable_pkg "luci-mod-system"
enable_pkg "luci-mod-network"
enable_pkg "luci-mod-status"
enable_pkg "luci-app-firewall"
enable_pkg "luci-compat"
enable_pkg "luci-app-n2n-edge"

# ---------- 2. 移除 opkg（4M Flash 极限精简，LuCI 软件包页已随之禁用） ----------
echo ">>> 移除 opkg..."
disable_pkg "opkg"

# ---------- 3. IPv6 整套关闭（相对 main 只做减法） ----------
echo ">>> 关闭 IPv6 总开关..."
disable_config "CONFIG_IPV6"

echo ">>> 移除用户空间与内核的 IPv6 组件..."
disable_pkg "odhcp6c"
disable_pkg "odhcpd"
disable_pkg "odhcpd-ipv6only"
disable_pkg "ip6tables"
disable_pkg "6relayd"
disable_pkg "kmod-ipv6"
disable_pkg "kmod-ip6tables"
disable_pkg "kmod-nf-ipt6"
disable_pkg "kmod-nf-conntrack6"

# ---------- 4. USB 整套断根（相对 main 只做减法） ----------
# 3g300m 套壳 profile 在 rt305x.mk 里用 select 硬拉三个 USB 包，
# 光在 .config 里写 "is not set" 会被 make defconfig 拽回来，必须从 profile 源头清空。
RT305X_MK="target/linux/ramips/image/rt305x.mk"
if [ -f "$RT305X_MK" ]; then
    echo ">>> 断根：清空 3g300m profile 的 DEVICE_PACKAGES..."
    sed -i '/^define Device\/3g300m/,/^endef/ s|^[[:space:]]*DEVICE_PACKAGES.*||' "$RT305X_MK"
else
    echo "  ⚠️ 未找到 rt305x.mk，跳过 profile 断根"
fi

echo ">>> 移除 USB 全套驱动..."
disable_pkg "kmod-usb-core"
disable_pkg "kmod-usb-ohci"
disable_pkg "kmod-usb2"
disable_pkg "kmod-usb-dwc2"
disable_pkg "kmod-usb-ledtrig-usbport"
disable_pkg "kmod-usb-storage"
disable_pkg "kmod-usb-serial"
disable_pkg "kmod-usb-serial-option"
disable_pkg "usb-modeswitch"
disable_pkg "comgt"
disable_pkg "b43-firmware"
disable_pkg "zd1211-firmware"

# ---------- 5. 不编入任何组网组件 ----------
# 保持 main 基线，本节不新增任何包，也不新增任何 =y。

# ---------- 6. 可选：zram-swap（32M 内存按需开启，4M Flash 下谨慎） ----------
# enable_pkg "zram-swap"
# enable_pkg "kmod-zram"

# ---------- 7. 编译优化（不覆盖 TARGET_OPTIMIZATION，RT3052F 为 24KEc） ----------
echo ">>> 追加编译优化配置..."
set_config "CONFIG_STRIP_KERNEL_EXPORTS" "y"
set_config "CONFIG_USE_MKLIBS" "y"

# ---------- 8. 应用额外补丁（仓库根目录 extra-patches/） ----------
WS="${GITHUB_WORKSPACE:-$(pwd)}"
if [ -d "${WS}/extra-patches" ]; then
    echo ">>> 应用额外补丁..."
    for p in "${WS}"/extra-patches/*.patch; do
        [ -f "$p" ] || continue
        echo "  应用: $(basename "$p")"
        patch -p1 < "$p" || echo "  ⚠️ 补丁失败，跳过"
    done
fi

# ---------- 9. 修改默认系统参数 ----------
echo ">>> 修改默认系统参数..."
# hostname 必须改 config_generate，否则首次启动会被覆盖
if [ -f "package/base-files/files/bin/config_generate" ]; then
    sed -i "s/hostname='OpenWrt'/hostname='N828'/" package/base-files/files/bin/config_generate
else
    echo "  ⚠️ 未找到 config_generate，跳过 hostname 修改"
fi
# 时区兜底改 files/etc/config/system
if [ -f "package/base-files/files/etc/config/system" ]; then
    sed -i "s/option zonename 'UTC'/option zonename 'Asia\/Shanghai'/" \
        package/base-files/files/etc/config/system 2>/dev/null || true
fi

echo "=========================================="
echo " [customize.sh] 配置应用完成"
echo "=========================================="
