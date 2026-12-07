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

# 显式把一个带默认值的总开关写成「不选中」（kconfig 会尊重这一行）
disable_config() {
    local key="$1"
    sed -i "/^${key}=/d" "$CONFIG"
    sed -i "/^# ${key} is not set/d" "$CONFIG"
    echo "# ${key} is not set" >> "$CONFIG"
}

# ---------- 1. LuCI 重组：保留登录/系统/网络/无线/防火墙/状态，去掉软件包页 ----------
# 【第一批不动】网页管理要留着做前期调试，这一段保持原样
# 【无线扫描保留】libiwinfo-lua / rpcd-mod-iwinfo / iwinfo / wpad-basic 全部不动，
#                  LuCI 里「扫描周边 WiFi 并加入」靠它们，测试 STA 模式要用。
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

# ---------- 2. 移除 opkg（4M Flash 极限精简，LuCI 软件包页已随之禁用） ----------
echo ">>> 移除 opkg..."
disable_pkg "opkg"

# ---------- 3. 第一批：IPv6 整套关闭 ----------
# 3.1 先关总开关 CONFIG_IPV6。
#     KERNEL_IPV6 是 def_bool IPV6，跟着它走；总开关关掉后内核不再编 IPv6，
#     /proc/sys/net/ipv6 不存在，config_generate 里所有 v6 生成分支自然整段跳过。
#     19.07 里 dnsmasq 本体只依赖 +libubus，不依赖 IPV6（只有 dhcpv6 变体才 @IPV6），
#     所以分 IPv4 地址、解析域名都不受影响。
echo ">>> 关闭 IPv6 总开关（内核 IPv6 随之关闭）..."
disable_config "CONFIG_IPV6"

# 3.2 用户空间 IPv6 组件（原来只砍了这一半，这次把当初特意留的内核模块也一起关）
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

# 3.3 处理默认防火墙配置里残留的 IPv6 项
#     19.07 的 firewall.config 里 wan 区挂着 'wan6'，还有 Allow-DHCPv6 / MLD /
#     ICMPv6 一整组 family ipv6 规则。打开 disable_ipv6 让 fw3 整组跳过，
#     再删掉 wan6 引用，避免内核无 IPv6 时反复报找不到 ip6tables 的日志。
echo ">>> 清理默认防火墙配置里的 IPv6 残留..."
FW="package/network/config/firewall/files/firewall.config"
if [ -f "$FW" ]; then
    sed -i "s|^#[[:space:]]*option disable_ipv6[[:space:]]*1|	option disable_ipv6	1|" "$FW"
    sed -i "/list[[:space:]]*network[[:space:]]*'wan6'/d" "$FW"
else
    echo "  ⚠️ 未找到 firewall.config，跳过"
fi

# ---------- 4. 第一批：USB 整套断根 ----------
# 板上没有 USB 口，自己的 dts 里也没有启用 otg 节点，没有任何东西引用这套驱动。
#
# 【本次唯一改动】19.07.2 的 3g300m 套壳 profile 在 rt305x.mk 里硬写死：
#     DEVICE_PACKAGES := kmod-usb-core kmod-usb-dwc2 kmod-usb-ledtrig-usbport
# 它通过 kconfig 的 select DEFAULT_* 强制把这三个包选成 y，
# 光在 .config 里写 "is not set" 是挡不住的（上一版就是这么被拖回来的）。
# 而且 kmod-usb-ledtrig-usbport 自己 AddDepends/usb，会再把 usb-core 拉回来。
# 所以必须从 profile 源头把这行清空，再配合下面的 disable_pkg 才真的断干净。
RT305X_MK="target/linux/ramips/image/rt305x.mk"
if [ -f "$RT305X_MK" ]; then
    echo ">>> 断根：清空 3g300m profile 的 DEVICE_PACKAGES..."
    sed -i '/^define Device\/3g300m/,/^endef/ s|^[[:space:]]*DEVICE_PACKAGES.*||' "$RT305X_MK"
    echo "  >>> 断根后的 3g300m profile（应只剩 DTS / IMAGE_SIZE / UIMAGE_NAME / DEVICE_TITLE）："
    sed -n '/^define Device\/3g300m/,/^endef/p' "$RT305X_MK"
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

# ---------- 5. 第一批：把 ZeroTier 直接编进固件 ----------
# 4M Flash 装不了在线包，opkg 也已移除。写进 .config 后由 make defconfig
# 自动带出依赖（libstdcpp / libpthread / ip / libminiupnpc / libnatpmp 等）。
# 注意：19.07 官方 LuCI 应用里没有 luci-app-zerotier，编进来的只是服务本体，
#       没有 ZeroTier 专属网页，所以不占网页那部分内存；配置走命令行。
echo ">>> 编入 ZeroTier（含 TUN 支持）..."
enable_pkg "zerotier"
enable_pkg "kmod-tun"

# ---------- 6. zram / 虚拟内存：全程不启用 ----------
# 【第一批不动】32M 内存 + 324MHz 无加速，压缩换内存是净亏，保持注释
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
