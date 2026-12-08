include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-n2n-edge
PKG_VERSION:=1.0
PKG_RELEASE:=1
PKG_LICENSE:=GPL-2.0-or-later
PKG_BUILD_DIR:=$(BUILD_DIR)/$(PKG_NAME)

include $(INCLUDE_DIR)/package.mk

define Package/$(PKG_NAME)
  SECTION:=luci
  CATEGORY:=LuCI
  SUBMENU:=3. Applications
  TITLE:=N2N Edge configuration page (edge.conf backend)
  DEPENDS:=+luci-base
  PKGARCH:=all
endef

define Package/$(PKG_NAME)/description
  A LuCI page that edits /etc/n2n/edge.conf directly.
  Only -c / -k / -l / -a are managed; all other lines (-f, -r, MTU,
  custom options) are preserved verbatim on every save.
endef

define Package/$(PKG_NAME)/install
	$(CP) ./files/* $(1)/
	$(INSTALL_DIR) $(1)/usr/libexec
	$(INSTALL_BIN) ./files/usr/libexec/n2n-edge-apply $(1)/usr/libexec/n2n-edge-apply
endef

$(eval $(call BuildPackage,$(PKG_NAME)))
