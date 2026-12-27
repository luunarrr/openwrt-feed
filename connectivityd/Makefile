# SPDX-License-Identifier: MIT

include $(TOPDIR)/rules.mk

PKG_NAME:=connectivityd
# No upstream. The source is this directory, so PKG_VERSION is edited by hand
# rather than resolved by the feed workflow the way hysteria2-ppp's and
# luci-proto-hysteria's are -- and both channels therefore carry an identical
# build of this package, which makes switching channel a no-op for it.
#
# PKG_RELEASE is not edited by hand. The feed workflow replaces the value below
# with its run number in the copy it builds, so every published build outranks
# the one before it. apk upgrades on version-release order: a rebuilt package
# that carried the same release would be the one the router already has, and
# "apk add --upgrade" would find its constraint satisfied and report success
# having installed nothing. The value here is what a build outside the workflow
# gets.
PKG_VERSION:=2.0.0
PKG_RELEASE:=1

PKG_LICENSE:=MIT
PKG_MAINTAINER:=luunarrr

include $(INCLUDE_DIR)/package.mk

# PKGARCH is all: the package is ucode and shell with no compiled code, so one
# build serves every architecture in the matrix.
#
# Each ucode binding is its own package and none of them is pulled in by the
# interpreter, so a missing one is not a build error -- it is "require()
# failed" at startup on a router, once, in syslog. They are listed individually
# for that reason.
#
# curl is the dependency that binds a probe to the device of its uplink, with
# --interface. An unbound probe measures whatever the main routing table says.
# Once a tunnel is up that is the tunnel, so every uplink would report the
# tunnel's connectivity and anything gating the tunnel on the answer would be
# asking the tunnel whether it should exist. The binding is the whole
# correctness argument of this package, and uclient-fetch has neither
# --interface nor --bind-address.
#
# rpcd is not a dependency. The ACL file that the install step puts in place is
# data that rpcd reads if it is there, not a plugin: rpc_login_setup_acls()
# globs /usr/share/rpcd/acl.d/*.json on every login, so the grant appears the
# next time somebody logs in, with no reload and no restart. On a router
# without rpcd the file is never read, and nothing else here needs it -- the
# ubus object is published by the daemon itself.
#
# nslookup is not listed either. It comes from BusyBox, which is not a package
# anything can depend on, and the daemon lets curl resolve the name when
# nslookup is absent.
define Package/connectivityd
  SECTION:=net
  CATEGORY:=Network
  TITLE:=Per-uplink connectivity and captive-portal state on ubus
  URL:=https://github.com/luunarrr/openwrt-feed
  PKGARCH:=all
  DEPENDS:=+ucode +ucode-mod-ubus +ucode-mod-uloop +ucode-mod-fs +ucode-mod-uci +ucode-mod-socket +curl
endef

define Package/connectivityd/description
  A resident daemon that probes each WAN uplink with the browser vendors' own
  captive-portal endpoints and publishes what it finds on ubus as the object
  "connectivity".

  Each uplink gets one of NetworkManager's five states -- unknown, none,
  portal, limited or full -- plus the same verdict per address family, so that
  a v6-working and v4-broken uplink behind a CLAT is distinguishable from one
  where both work. Other packages consume it through ubus notifications, ubus
  events, /etc/hotplug.d/connectivity or the state files under
  /var/run/connectivity.

  Every probe is bound to its uplink's own device, so the answer describes the
  uplink rather than whatever the main routing table currently prefers. That
  is what makes it usable as a gate on a tunnel: an unbound check would measure
  the tunnel it is being asked about. The hostname of a probe is looked up at
  the uplink's own DNS servers. That query is addressed to those servers and
  is not bound to the device, so it leaves by the route that the main table
  has for the server's address; it only supplies the address that the bound
  probe connects to.

  unknown is the fail-open value. It is what a router reports before its first
  probe completes, after an interface event and when the daemon cannot measure,
  and it is what a consumer must assume when this package is not installed at
  all. A consumer that reports a verdict or prefers one uplink treats unknown as
  permission to proceed. The one exception is the hysteria2-ppp dial gate,
  which waits for full with no deadline while this daemon is installed,
  enabled, running and able to measure, and dials when the daemon is absent,
  disabled, not running, or publishes unknown with a reason that says it cannot
  measure.
endef

define Package/connectivityd/conffiles
/etc/config/connectivity
endef

# There is no postinst, and that is worth one line rather than none.
#
# hysteria2-ppp needs one because netifd globs its protocol directory exactly
# once at startup, so a handler dropped into a running system is invisible until
# something restarts netifd. Nothing here has that shape: the ubus object is
# published by this package's own daemon when procd starts it, and the ACL file
# is re-globbed by rpcd on every login. Installing this package therefore
# disturbs nothing that is already running, and the operator has nothing to be
# told.
#
# The classifier goes where ucode's require() looks for it: REQUIRE_SEARCH_PATH
# turns a dotted module name into a path under /usr/share/ucode, so
# "connectivity.classify" resolves to that file. It is installed with
# INSTALL_DATA, because it is imported and never executed, which is the same
# treatment hysteria2-ppp gives its sourced libraries.
#
# The ACL file is the grant that lets a LuCI session read the object: read for
# list and status, write for recheck, because recheck sends packets.
#
# The hotplug class is installed with its documentation as the first file in
# it. The directory has to exist in the package: hotplug-call over a missing
# directory is silent, so a consumer that puts a script into a path that does
# not exist cannot tell that from a script that ran and did nothing.
define Package/connectivityd/install
	$(INSTALL_DIR) $(1)/usr/sbin
	$(INSTALL_BIN) ./files/connectivityd $(1)/usr/sbin/connectivityd

	$(INSTALL_DIR) $(1)/usr/share/ucode/connectivity
	$(INSTALL_DATA) ./files/classify.uc $(1)/usr/share/ucode/connectivity/classify.uc

	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) ./files/connectivity.config $(1)/etc/config/connectivity

	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) ./files/connectivityd.init $(1)/etc/init.d/connectivityd

	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) ./files/connectivity-status $(1)/usr/bin/connectivity-status

	$(INSTALL_DIR) $(1)/usr/share/rpcd/acl.d
	$(INSTALL_DATA) ./files/connectivity-acl.json $(1)/usr/share/rpcd/acl.d/connectivity.json

	$(INSTALL_DIR) $(1)/etc/hotplug.d/connectivity
	$(INSTALL_DATA) ./files/hotplug-README $(1)/etc/hotplug.d/connectivity/00-README
endef

define Build/Compile
endef

$(eval $(call BuildPackage,connectivityd))
