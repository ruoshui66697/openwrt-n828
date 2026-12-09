include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-n2n-edge
PKG_VERSION:=1.0
PKG_RELEASE:=1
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
	$(INSTALL_BIN)  $(PKG_BUILD_DIR)/usr/libexec/n2n-edge-apply $(1)/usr/libexec/
endef

$(eval $(call BuildPackage,luci-app-n2n-edge))
