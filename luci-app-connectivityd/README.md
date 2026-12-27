# luci-app-connectivityd

Dedicated LuCI interface for `connectivityd`, located at **Status → Connectivity**.

## Features

* **Overview** (`Status → Connectivity → Overview`):
  * Global connectivity rollup banner with reason, advice, duration in current state, daemon generation/uptime, and a one-click **Check all uplinks** action.
  * Per-uplink status table with device, state, IPv4/IPv6 verdicts, the 2×3 **Global / China mainland** HTTP/HTTPS/Ping reachability matrix, reason/detail/portal host, time in state, last probe time, and per-uplink **Check again** controls.
  * **Transition History** table showing state transitions recorded by `connectivityd`, newest first, with local timestamps derived from monotonic ages, previous state duration, global-rollup-change badges, and client-side filtering by uplink and target state.
* **Settings** (`Status → Connectivity → Settings`):
  * UCI editor for `/etc/config/connectivity` covering global options (including `history_size`), probe intervals, timeouts/DNS, explicit uplinks, and probe definitions.

## Installing

```sh
apk add luci-app-connectivityd
/etc/init.d/rpcd restart
rm -f /tmp/luci-indexcache*
```

Then log out of LuCI and back in so the new ACL grants take effect.

## Access Control

`root/usr/share/rpcd/acl.d/luci-app-connectivityd.json` separates privileges into three groups:

* `luci-app-connectivityd-status`: read-only access to `connectivity.list`, `connectivity.status`, and `connectivity.history`.
* `luci-app-connectivityd-recheck`: write access to `connectivity.recheck`.
* `luci-app-connectivityd-config`: read/write UCI access to `connectivity`.

## Testing

```sh
node --test tests/*.test.js
```
