#
# ntop n2n v3.0.0 edge —— 为 19.07.2 / mipsel_24kc / 4M flash 精简打包
#
# 源码锁定 ntop/n2n tag 3.0 的 commit（2021-10-27 发布的 3.0.0 正式版）。
# A 点 n2n 3.0-4 的二进制横幅 v.3.0.0.r54555.0bd0306b05 就是这一支：
# "3.0.0" 是主版本，".r<提交数>.<短hash>" 由 CMakeLists.txt / configure.seed
# 在 git 检出构建时自动拼接，不是另一支协议。
#
# 3.0.0 四种加密（AES / ChaCha20 / Speck / Twofish）全部内置，
# --with-openssl=no 与 -DN2N_OPTION_USE_OPENSSL=OFF 都是默认值，
# 不需要 libopenssl / libzstd / libpcap / libcap。
#
# 官方自带的 packages/openwrt/Makefile 不能原样使用：
# 它把 PKG_VERSION 写成 2.9.0_dev_git<hash>、PKG_SOURCE_VERSION 指向发布前的
# dev 快照，并且硬写 DEPENDS+=+libcap。这里改用正式版 tag + 只产 edge。
#

include $(TOPDIR)/rules.mk

PKG_NAME:=n2n
PKG_VERSION:=3.0.0
PKG_RELEASE:=1

PKG_SOURCE_PROTO:=git
PKG_SOURCE_URL:=https://github.com/ntop/n2n.git
PKG_SOURCE_VERSION:=66f557af97b9c2ad42537516101fd04df2639ef0
PKG_SOURCE:=$(PKG_NAME)-$(PKG_VERSION)-$(PKG_SOURCE_VERSION).tar.gz
PKG_SOURCE_SUBDIR:=$(PKG_NAME)-$(PKG_VERSION)
PKG_BUILD_DIR:=$(BUILD_DIR)/$(PKG_SOURCE_SUBDIR)

PKG_MAINTAINER:=n2n
PKG_LICENSE:=GPL-3.0-or-later
PKG_LICENSE_FILES:=COPYING
PKG_BUILD_PARALLEL:=1

include $(INCLUDE_DIR)/package.mk

define Package/n2n-edge
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=VPN
  TITLE:=ntop n2n v3.0.0 edge (client)
  URL:=https://github.com/ntop/n2n
  DEPENDS:=+kmod-tun
endef

define Package/n2n-edge/description
  Layer-two peer-to-peer VPN edge node, ntop n2n 3.0.0.
  Built with built-in ciphers; no OpenSSL / zstd / libpcap / libcap needed.
endef

define Package/n2n-edge/conffiles
/etc/n2n/edge.conf
endef

# 源码里只有 configure.seed，configure.ac 由 autogen.sh 生成，
# 所以不用 PKG_FIXUP:=autoreconf，改在 Configure 阶段显式跑一次。
# 下面这组 ac_cv_* 把可选库的自动检测全部关掉，
# 避免宿主机 / staging 里恰好有 libcap、libpcap 时被链进来却又没编进固件。
define Build/Configure
	( cd $(PKG_BUILD_DIR); ./autogen.sh )
	$(call Build/Configure/Default, \
		--with-openssl=no \
		--with-zstd=no \
		ac_cv_lib_cap_cap_get_proc=no \
		ac_cv_lib_pcap_pcap_open_live=no \
		ac_cv_lib_pcap_pcap_set_immediate_mode=no \
		ac_cv_lib_crypto_EVP_CIPHER_CTX_reset=no \
		ac_cv_lib_zstd_ZSTD_compress=no)
endef

# 只编 edge，不编 supernode / tools / 文档 / 测试，省编译时间也少一处报错点。
# OPENSSL_CFLAGS=1 让 Makefile.in 里的 pkg-config openssl 分支不生效，
# 防止把宿主机头文件路径混进交叉编译。
define Build/Compile
	$(MAKE) -C $(PKG_BUILD_DIR) \
		CC="$(TARGET_CC)" \
		AR="$(TARGET_AR)" \
		CFLAGS="$(TARGET_CFLAGS) $(TARGET_CPPFLAGS) -I$(PKG_BUILD_DIR)/include" \
		LDFLAGS="$(TARGET_LDFLAGS)" \
		OPENSSL_CFLAGS=1 \
		edge
endef

define Package/n2n-edge/install
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/edge $(1)/usr/bin/n2n-edge
	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/packages/openwrt/etc/init.d/edge $(1)/etc/init.d/n2n-edge
	$(SED) 's|/usr/bin/edge|/usr/bin/n2n-edge|g; s|"edge"|"n2n-edge"|g' $(1)/etc/init.d/n2n-edge
	$(INSTALL_DIR) $(1)/etc/n2n
	$(INSTALL_CONF) $(PKG_BUILD_DIR)/packages/etc/n2n/edge.conf.sample $(1)/etc/n2n/edge.conf
endef

$(eval $(call BuildPackage,n2n-edge))
