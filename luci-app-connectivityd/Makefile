# SPDX-License-Identifier: MIT

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-connectivityd
# No upstream. The source is this directory, so PKG_VERSION is edited by hand
# and PKG_RELEASE is stamped to the feed workflow's run number in the copy it
# builds, just like connectivityd.
PKG_VERSION:=2.0.0
PKG_RELEASE:=1

PKG_LICENSE:=MIT
PKG_MAINTAINER:=luunarrr

include $(INCLUDE_DIR)/package.mk

# luci-mod-status owns the admin/status menu parent node. Without it the
# dispatcher builds an untitled parent node that LuCI's menu renderer skips,
# leaving Status -> Connectivity invisible in the sidebar.
define Package/luci-app-connectivityd
  SECTION:=luci
  CATEGORY:=LuCI
  SUBMENU:=3. Applications
  TITLE:=LuCI interface for connectivityd
  URL:=https://github.com/luunarrr/openwrt-feed
  PKGARCH:=all
  DEPENDS:=+luci-base +luci-mod-status +connectivityd
endef

define Package/luci-app-connectivityd/description
  LuCI status, transition history, and configuration interface for
  connectivityd.

  Adds Status -> Connectivity with live per-uplink verdicts, the 2x3 global
  and China mainland reachability matrix, on-demand re-check controls,
  filterable state transition history, and a UCI editor for
  /etc/config/connectivity.
endef

define Build/Compile
endef

define Package/luci-app-connectivityd/install
	$(INSTALL_DIR) $(1)/www/luci-static/resources
	$(INSTALL_DATA) ./htdocs/luci-static/resources/connectivity.js \
		$(1)/www/luci-static/resources/connectivity.js

	$(INSTALL_DIR) $(1)/www/luci-static/resources/view/connectivity
	$(INSTALL_DATA) ./htdocs/luci-static/resources/view/connectivity/status.js \
		$(1)/www/luci-static/resources/view/connectivity/status.js
	$(INSTALL_DATA) ./htdocs/luci-static/resources/view/connectivity/config.js \
		$(1)/www/luci-static/resources/view/connectivity/config.js

	$(INSTALL_DIR) $(1)/usr/share/luci/menu.d
	$(INSTALL_DATA) ./root/usr/share/luci/menu.d/luci-app-connectivityd.json \
		$(1)/usr/share/luci/menu.d/luci-app-connectivityd.json

	$(INSTALL_DIR) $(1)/usr/share/rpcd/acl.d
	$(INSTALL_DATA) ./root/usr/share/rpcd/acl.d/luci-app-connectivityd.json \
		$(1)/usr/share/rpcd/acl.d/luci-app-connectivityd.json
endef

$(eval $(call BuildPackage,luci-app-connectivityd))
