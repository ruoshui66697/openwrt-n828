include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-n2n-edge
PKG_VERSION:=1.0
PKG_RELEASE:=3
PKG_LICENSE:=MIT

include $(INCLUDE_DIR)/package.mk

define Package/luci-app-n2n-edge
  SECTION:=luci
  CATEGORY:=LuCI
  SUBMENU:=3. Applications
  TITLE:=N2N Edge Web UI
  DEPENDS:=+luci-base +n2n-edge
  PKGARCH:=all
endef

define Package/luci-app-n2n-edge/description
  LuCI page for /etc/n2n/edge.conf: community, key, supernode, tunnel IP.
  -f and -r are kept as fixed options; save restarts the edge.
endef

define Package/luci-app-n2n-edge/conffiles
/etc/n2n/failover.conf
/etc/crontabs/root
/etc/config/wifi_failover
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
	$(CP) ./files/* $(PKG_BUILD_DIR)/
endef

define Build/Configure
endef

define Build/Compile
endef

define Package/luci-app-n2n-edge/install
	$(INSTALL_DIR) $(1)/usr/lib/lua/luci/controller
	$(INSTALL_DIR) $(1)/usr/lib/lua/luci/view/n2nedge
	$(INSTALL_DIR) $(1)/usr/libexec
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/usr/lib/lua/luci/controller/n2nedge.lua $(1)/usr/lib/lua/luci/controller/
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/usr/lib/lua/luci/view/n2nedge/edit.htm $(1)/usr/lib/lua/luci/view/n2nedge/
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/usr/lib/lua/luci/view/n2nedge/wififailover.htm $(1)/usr/lib/lua/luci/view/n2nedge/
	$(INSTALL_BIN)  $(PKG_BUILD_DIR)/usr/libexec/n2n-edge-apply $(1)/usr/libexec/
	$(INSTALL_BIN)  $(PKG_BUILD_DIR)/usr/libexec/wifi-failover-apply $(1)/usr/libexec/
	$(INSTALL_DIR) $(1)/etc/n2n
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/etc/n2n/failover.conf $(1)/etc/n2n/
	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/etc/config/wifi_failover $(1)/etc/config/
	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN)  $(PKG_BUILD_DIR)/etc/init.d/wifi_failover $(1)/etc/init.d/
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN)  $(PKG_BUILD_DIR)/usr/bin/n2n-sn-watch.sh $(1)/usr/bin/
	$(INSTALL_DIR) $(1)/usr/share/n2n
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/usr/bin/n2n-sn-watch.sh $(1)/usr/share/n2n/n2n-sn-watch.sh.tpl
	$(INSTALL_DIR) $(1)/root
	$(INSTALL_BIN)  $(PKG_BUILD_DIR)/root/wifi_failover.sh $(1)/root/
	$(INSTALL_DIR) $(1)/etc/crontabs
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/etc/crontabs/root $(1)/etc/crontabs/
	$(INSTALL_DIR) $(1)/etc/uci-defaults; echo '#!/bin/sh' > $(1)/etc/uci-defaults/99-n2n-sn-watch

	echo 'mkdir -p /etc/crontabs' >> $(1)/etc/uci-defaults/99-n2n-sn-watch
	echo "grep -qF '0,10,30,40 * * * * /usr/bin/n2n-sn-watch.sh' /etc/crontabs/root 2>/dev/null || echo '0,10,30,40 * * * * /usr/bin/n2n-sn-watch.sh' >> /etc/crontabs/root" >> $(1)/etc/uci-defaults/99-n2n-sn-watch
	echo 'if [ -f /usr/share/n2n/n2n-sn-watch.sh.tpl ]; then' >> $(1)/etc/uci-defaults/99-n2n-sn-watch
	echo 'grep -q "FO_CONF=/etc/n2n/failover.conf" /usr/bin/n2n-sn-watch.sh 2>/dev/null || { cat /usr/share/n2n/n2n-sn-watch.sh.tpl > /usr/bin/n2n-sn-watch.sh; chmod 755 /usr/bin/n2n-sn-watch.sh; }' >> $(1)/etc/uci-defaults/99-n2n-sn-watch
	echo 'fi' >> $(1)/etc/uci-defaults/99-n2n-sn-watch
	echo '/etc/init.d/cron enable >/dev/null 2>&1' >> $(1)/etc/uci-defaults/99-n2n-sn-watch
	echo '/etc/init.d/cron restart >/dev/null 2>&1' >> $(1)/etc/uci-defaults/99-n2n-sn-watch
	echo 'exit 0' >> $(1)/etc/uci-defaults/99-n2n-sn-watch
	chmod 755 $(1)/etc/uci-defaults/99-n2n-sn-watch
endef

define Package/luci-app-n2n-edge/postinst
#!/bin/sh
mkdir -p /etc/crontabs
grep -qF '0,10,30,40 * * * * /usr/bin/n2n-sn-watch.sh' /etc/crontabs/root 2>/dev/null || echo '0,10,30,40 * * * * /usr/bin/n2n-sn-watch.sh' >> /etc/crontabs/root
if [ -f /usr/share/n2n/n2n-sn-watch.sh.tpl ]; then
    grep -q 'FO_CONF=/etc/n2n/failover.conf' /usr/bin/n2n-sn-watch.sh 2>/dev/null || { cat /usr/share/n2n/n2n-sn-watch.sh.tpl > /usr/bin/n2n-sn-watch.sh; chmod 755 /usr/bin/n2n-sn-watch.sh; }
fi
/etc/init.d/cron enable >/dev/null 2>&1
/etc/init.d/cron restart >/dev/null 2>&1
exit 0
endef

$(eval $(call BuildPackage,luci-app-n2n-edge))
