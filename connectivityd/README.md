# connectivityd

A resident ucode daemon that probes each WAN uplink with the browser vendors'
own captive-portal endpoints and publishes, per uplink, whether the internet is
reachable and whether something is intercepting.

It exists because "is the WAN up" and "does the WAN work" are different
questions, and every consumer on the router had been answering the second one by
guessing at the first. A default route says nothing about a hotel portal, a
carrier that has stopped forwarding, or a link that is dropping the return path
of every plaintext HTTP response. The answer to the second question is also not
free — it costs a probe — so it is measured once, here, and read by everyone
else.

## The states (schema 2)

| state | meaning |
| --- | --- |
| `unknown` | there is no measurement: not yet, or this daemon cannot make one |
| `none` | a probe cannot possibly succeed, so none is spent |
| `limited` | the link works, the internet does not |
| `poisoned` | DNS tampering detected (matrix `dns` cell / DNS-only target state) |
| `portal` | something is intercepting |
| `chinamainland` | global web probes failed while China mainland domestic web succeeded |
| `filtered` | global web probes succeeded, while global DNS is poisoned |
| `full` | global web probes succeeded and DNS is clean |

**`unknown` is the fail-open value, and a consumer that reports a verdict or
prefers one uplink to another must treat it as permission to proceed.** It is
what a router reports before its first cycle completes, immediately after an
interface event, when the daemon cannot measure — and, most importantly, it is
what a consumer must assume when this package is not installed at all. A
consumer that gates a decision on a positive verdict and has no rule for the
routers without this daemon will deadlock on them, which is most of them.

`unknown` has two kinds, and the `reason` beside it says which one it is:

| kind | `reason` | what follows |
| --- | --- | --- |
| a measurement is still to come | `startup`, `interface_up`, `device_changed`, `route_changed` | a verdict, when the cycle in flight completes |
| this daemon cannot measure the uplink | `curl_missing`, `bind_failed`, `no_probe`, `no_status`, `probe_unsupported`, `probe_broken`, `probe_url_malformed`, `probe_write_failed`, `probe_read_failed`, `probe_no_memory`, `probe_stalled` | nothing better, until the fault is repaired |

The second list is the whole of it, and a reason that is not in it is of the
first kind. Each of those tokens is published only with `unknown`, and every
path on which the daemon knows that it cannot probe an
uplink publishes one of them in that uplink's state file. Most consumers do not
need the difference. One does — a consumer that waits for `full`, which must
wait through the first kind and must not wait through the second. The
[hysteria dial gate](#the-hysteria-dial-gate) is that consumer, and it is the
one documented exception to "`unknown` means proceed".

`none` is not a measurement and never comes from one. It means there is no
l3 device, or no default route of that family, so there is nothing to probe.
Nothing is sent and no timer is armed: netifd is what will change that answer,
and netifd is subscribed to.

`portal` has four causes, and every other measured result that is not a success
folds to `limited`:

* a 3xx, or a 511 (Network Authentication Required),
* a 2xx whose body is not the expected string, or whose status is not the one
  the probe asked for,
* a peer address in a private range — RFC 1918, carrier-grade NAT, link-local,
  unique-local, or a v4-mapped form of any of them,
* a response body larger than the 64 KiB cap that every probe carries
  (`portal_oversized`). Every real probe body is under thirty bytes, so a body
  that large is a login page.

The classifier also maps curl's "too many redirects" exit to `portal`
(`portal_redirect_loop`). The daemon's own command line never follows a
redirect, so it does not produce that exit; the mapping is there for the exit
code and not for a fifth cause.

The third is the strongest signal there is. The probe hosts are public names; a
response from `192.168.1.1` means something on the path answered for a name it
does not own, and no amount of correct-looking HTTP after that changes what
happened. It is therefore checked before the status code, so a portal that
proxies a perfect `200 success` is still caught.

Every other non-2xx — a 4xx that is not 511, any 5xx — is the vendor having a
bad day, not an interception, and reports `limited`.

## Why the binding is the whole correctness argument

**Transport.** Every probe runs `curl --interface 'if!<l3_device>'`. Without
that, a probe measures whatever the main routing table currently prefers, and
once a tunnel is up that is the tunnel — so every uplink reports the tunnel's
connectivity, and anything gating the tunnel on the answer is asking the tunnel
whether it should exist. `uclient-fetch`, which the router already has, offers
neither `--interface` nor `--bind-address`; that is the entire reason this
package depends on curl. The `if!` prefix is not optional either: without it
curl first tries the value as a host name, and a device called `wan` on a
network whose search domain resolves it becomes a bind to somebody else's
address.

**Resolution.** Hostnames are resolved out of band, against the uplink's own DNS
servers taken from the netifd status payload, on a short budget of their own;
the result is handed to curl as `--resolve host:80:ADDR`. When the system
resolver is reached through a tunnel and the tunnel is down, a probe that used
it would spend its whole budget on a resolver that it cannot reach, and every
uplink would report `limited` for a reason that has nothing to do with the
uplink.

Two limits of that lookup are worth knowing:

* **The query is addressed to the uplink's server but is not bound to the
  uplink's device.** It leaves by whatever route the main table has for that
  server's address. For a server on the uplink's own network that is the
  uplink; for a public server address on a router whose default route is a
  tunnel, it is the tunnel. The probe itself is always bound, so the verdict
  still describes the uplink — a lookup that took another path only supplies
  the address.
* **A probe that pins no family asks for an A record**, except on an uplink
  that has only a v6 default route, where it asks for AAAA so that the address
  is one the uplink can reach.

The lookup has `resolve_timeout` seconds in total. That limit is passed to
`nslookup` itself, and to the `timeout` applet as well where the image has one.

**An answer is kept only while the uplink is `full`**, for `resolve_ttl`
seconds (300 by default). An answer learned on an uplink that is not `full` can
be the address of a captive portal that answers every query before the login,
and a probe sent to that address after the login would still report the portal.
So the cache of an uplink is emptied on each interface event and after each
cycle that is not `full`, and the next cycle asks the resolver again. When no
answer comes, curl resolves the name itself rather than the probe being
skipped: without a resolver we know nothing, and with the system one we at
least know what the system knows.

## The probes

All plaintext HTTP, by necessity. A captive portal that intercepts a TLS
connection produces a certificate error, which is indistinguishable from every
other TLS failure — a portal simply cannot be detected over https.

| probe | endpoint | test | default |
| --- | --- | --- | --- |
| `firefox` | `http://detectportal.firefox.com/success.txt` | body contains `success` | enabled |
| `microsoft4` | `http://www.msftconnecttest.com/connecttest.txt` | body contains `Microsoft Connect Test` | enabled |
| `microsoft6` | `http://ipv6.msftconnecttest.com/connecttest.txt` | body contains `Microsoft Connect Test` | enabled |
| `apple` | `http://captive.apple.com/hotspot-detect.html` | body contains `Success` | disabled |
| `xiaomi` | `http://connect.rom.miui.com/generate_204` | status is 204 | disabled |

**The list is short on purpose.** A probe that fails for a reason that has
nothing to do with the uplink is worse than no probe: it reports `limited` on a
link that works. Add an endpoint only when it answers from every network that
the router is used on. The two disabled probes are there for a network on which
the enabled ones are not reliable; they ship disabled because each is one more
vendor's server, which is a thing an operator should choose rather than
inherit.

The body test is a substring match, because Firefox answers `success\n`,
Microsoft appends a CRLF and Apple wraps its word in a small HTML document.
Requiring equality would report all three working endpoints as captive portals.

A probe section with an empty `expect` and no `status` is refused at load and
the refusal is logged. The obvious default — accept any 2xx — is wrong in the
dangerous direction: it reports `full` against a portal answering 200 with its
own login page, which is what most of them do. A `status` outside 200 to 299 is
refused in the same way, because the classifier reads every 3xx as a portal and
gives `full` only inside 2xx, so such a probe could never report `full`.

The fold across probes is **any-ok-wins**: one success carries the uplink. That
is a deliberate bias towards saying the internet works. Vendors change these
endpoints without telling anyone, and folded the other way one such change would
flip every router on the feed to `portal` at once; folded this way it costs one
probe's worth of confirmation and nothing else.

## The ubus contract

Object **`connectivity`**, published by the daemon itself — not an rpcd plugin,
so it appears when the daemon starts and disappears when it stops.

Every reply and every notification carries:

* **`schema`** — an integer, currently `2`. Fields are only ever added within a
  schema version. A consumer that does not recognise the number should fail
  open rather than guess.
* **`instance`** — an opaque per-process id. Only ever compared for equality.

### Methods

Each method also accepts a string argument `ubus_rpc_session` and does not read
it. uhttpd adds that argument to every call that a LuCI session makes, and a
method whose policy did not name it would refuse the call. Any other argument
name is refused with "Invalid argument".

#### `list` — `{}`

```json
{ "schema": 1, "instance": "1873.41250", "generation": 7,
  "uplinks": [ "wan", "wwan" ] }
```

#### `status` — `{ "uplink": "wan" }`, or `{}` for all of them

The reply shape is identical either way; naming an uplink filters the `uplinks`
object rather than changing the document, so a consumer needs one parser. A name
that does not resolve yields an empty `uplinks` object and **not** an error: an
uplink can legitimately disappear between a page loading and its next poll, and
a consumer that has to distinguish "gone" from "broken" from an error code will
get it wrong.

```json
{
  "schema": 1,
  "instance": "1873.41250",
  "generation": 7,
  "global": "full",
  "global_previous": "limited",
  "global_reason": "ok",
  "global_since": 341,
  "global_age": 8071,
  "uptime": 8412,
  "uplinks": {
    "wan": {
      "name": "wan",
      "interface": "wan",
      "device": "eth0",
      "state": "full",
      "previous": "unknown",
      "families": { "4": "full", "6": "none" },
      "families_routed": { "4": true, "6": false },
      "reason": "ok",
      "detail": null,
      "portal_host": null,
      "since": 341,
      "age": 8071,
      "last_probe": 8402,
      "probing": false,
      "up": true
    }
  }
}
```

`global` is the same any-ok-wins fold applied across uplinks, with one
refinement: `none` wins only when every uplink is `none`, so a router with one
uplink still coming up reports `unknown` rather than announcing that it has no
internet at all. The fold is made again whenever the set of uplinks changes, so
an uplink that leaves takes its state out of the rollup at once.

**`global_reason`** is the reason token that belongs to the rollup: the reason
of the first uplink whose state is the rollup's. While the rollup is `unknown`
it is chosen with one rule more — an uplink whose measurement is still to come
takes precedence over one that cannot be measured — so a "cannot measure" token
here means that it is true of every uplink that holds the rollup at `unknown`.
With no uplink at all it is `no_uplink`, which says that an uplink can still
appear. The exception is a configuration with `option auto '0'` and no `uplink`
section in use: no uplink can appear there, so the daemon logs an error and the
token is `no_probe`, which is in the "cannot measure" list.

**`since`, `age`, `last_probe` and `uptime` are all seconds against
`/proc/uptime`, never wall-clock time.** A router with no RTC is in 1970 until
NTP lands and then jumps five decades in one step, and the moment that happens
is exactly when the WAN has just come up.

**A value that is not known is `null`, never 0 and never an empty string.**
`last_probe` is `null` until the first cycle of the uplink is complete.
`device` is `null` while the interface has none, and `detail` and `portal_host`
are `null` when the verdict has none. `since`, `age` and `uptime` are `null`
when `/proc/uptime` could not be read at that moment; the daemon does not start
without a first reading of it.

**`families`** is an additive schema-1 field and consumers should use it.
Behind a CLAT, an uplink whose v6 works and whose v4 does not is materially
different from one where both work, and the any-uplink-full rollup would
otherwise tell a v4-only consumer that everything is fine on a router where
nothing it can do will work. A family with no default route reads `none` rather
than `unknown` — we know why we did not look.

A family can read `unknown` while the uplink itself has a verdict, and that is
not a bug: it means no result this cycle could be attributed to that family. A
probe that fails at DNS never reached an address, so unless it pinned a family
in its configuration there is nothing to attribute it to — the failure still
counts towards the uplink's own state, because it certainly happened. Enable
`microsoft4` and `microsoft6`, which pin theirs, and both columns stay
populated through a failure.

#### `history` — `{ "uplink": "wan", "limit": 50 }`, or `{}` for all recorded transitions

Returns recent state transitions kept in the daemon's in-memory ring buffer,
newest first. Both `uplink` and `limit` are optional; naming an uplink that has
no recorded transition yields an empty `transitions` array rather than an error.
The ring buffer holds up to `history_size` entries (`100` by default, `0` to
disable, capped at `1000`). Only real transitions — changes of an uplink's state
or rollup-only moves when an uplink leaves the set — are recorded; repeated
announcements of an unchanged state are not.

```json
{
  "schema": 1,
  "instance": "1873.41250",
  "generation": 7,
  "uptime": 8412,
  "capacity": 100,
  "total": 4,
  "transitions": [
    {
      "seq": 4,
      "generation": 7,
      "at": 8400,
      "age": 12,
      "uplink": "wan",
      "interface": "wan",
      "device": "eth0",
      "from": "portal",
      "to": "full",
      "duration": 145,
      "reason": "ok",
      "detail": null,
      "portal_host": null,
      "families": { "4": "full", "6": "none" },
      "matrix": {
        "global": { "http": "full", "https": "full", "ping": "full" },
        "chinamainland": { "http": "full", "https": "full", "ping": "full" }
      },
      "global": "full",
      "global_previous": "portal",
      "global_changed": true
    }
  ]
}
```

`at`, `age` and `duration` are seconds against `/proc/uptime` (or `null` when
the uptime clock could not be read). `duration` is how long the uplink (or the
rollup, for a rollup-only entry whose `uplink` is `null`) spent in `from`
before moving to `to`. `total` counts every transition since this process
started, including entries already evicted from the ring buffer.

#### `signal` — `{ "source": "hysteria", "event": "link_down", "uplink": "wan", "reason": "LINK_DOWN" }`

Informs `connectivityd` of a possible link status change. Signals are debounced
per uplink (`signal_debounce_ms`, default 2000 ms, capped at `signal_debounce_max_ms`)
and rate-limited by `signal_cooldown` (default 10 s), then trigger a full matrix
test without resetting `state` or `since`. The same fields may also be broadcast
as the ubus event `connectivity.signal`.

#### `targets` — `{ "group": "hysteria:hy" }`, or `{}` for all groups

Lists built-in and dynamically registered addon target groups and their probes.

#### `targets_set` — `{ "group": "hysteria:hy", "targets": [...], "ttl": 0 }`

Atomically creates or replaces all targets in a named addon group (such as a
Hysteria interface's LAC servers). Refuses reserved names (`builtin`, `system`,
`default`) and any target ID colliding with a built-in target. Addon targets
appear in the uplink's `matrix` under `<group>/<id>` and are probed without
affecting the built-in WAN verdict or resetting `since`.

#### `targets_remove` — `{ "group": "hysteria:hy" }`

Removes a dynamically registered addon target group and its matrix rows. Refuses
reserved/built-in group names.

#### `recheck` — `{ "uplink": "wan" }`, or `{}` for all of them

Forces a cycle now and resets that uplink's backoff. Rate limited per uplink
(`recheck_min_interval`, 10s by default), because this method is reachable from
a LuCI session and a page polling it in a loop would turn a browser tab into a
packet generator aimed at somebody else's server.

This is the method for a consumer that waits for `full`. An uplink that stays
`limited` is probed less and less often, down to once in `interval_limited_max`
seconds, and nothing but a state change, an interface event or this method
brings the cadence back. A consumer that is waiting can therefore ask at its own
pace: a call that is too early costs nothing and is answered `rate_limited` with
the seconds left in `retry_after`, and a call while a cycle is in flight is
answered `running` and does not count against the limit.

```json
{ "schema": 1, "instance": "1873.41250", "generation": 7,
  "results": [ { "uplink": "wan", "ok": true, "reason": "started" },
               { "uplink": "wwan", "ok": false, "reason": "rate_limited",
                 "retry_after": 6 } ] }
```

`reason` is one of `started`, `running`, `rate_limited`, `no_route`,
`not_started`. `no_route` is an uplink that is down or has no default route;
`not_started` is an uplink for which no probe is configured.

### Notifications

Delivered with `obj.notify()` to anything subscribed to `connectivity`.

**`state`** — one per announced per-uplink transition, and one per completed
probe while the uplink is **not** `full`. The second kind exists so that a
consumer watching a portal can tell a current document from a stale one without
polling; an uplink that is `full` says nothing at all until it stops being
`full`, which is what keeps a healthy router quiet.

```json
{
  "schema": 1,
  "instance": "1873.41250",
  "generation": 8,
  "repeat": false,
  "global": "portal",
  "global_previous": "full",
  "global_reason": "portal_redirect",
  "global_changed": true,
  "uplink": { "...": "the same per-uplink object status returns" }
}
```

* **`generation`** advances only on a real transition: a change of an uplink's
  state, or a move of the rollup when the set of uplinks changes. A `repeat`
  announcement carries the same generation as the transition before it.
* **`repeat`** is `true` for a re-announcement that is not a transition.
* **`global_changed`** says whether the rollup moved in this announcement, so a
  procd trigger with a condition can match on it without parsing two fields.

**`reload`** — the set of uplinks changed.

```json
{ "schema": 1, "instance": "1873.41250", "generation": 8,
  "uplinks": [ "wan" ], "added": [], "removed": [ "wwan" ] }
```

An uplink that leaves the set because its interface is down, has no device or
has no default route gets a last `state` notification first, as `none` with the
reason `interface_down`, `no_device` or `no_default_route`, unless `none` is the
state that it has already. That announcement is a transition like any other: it
has its own generation, its events and its hotplug call. When the rollup moves
because the set changed, the generation advances once more before `reload` is
sent.

### Events

The same payload, broadcast with `conn.event()`:

* **`connectivity.change`** — on every announcement, repeats included.
* **`connectivity.<state>`** — `connectivity.full`, `connectivity.portal` and so
  on, named for the **uplink's** new state, on transitions only.

Events exist alongside notifications because procd triggers listen for ubus
events and cannot subscribe to an object. There is no substitute; a service that
wants to be started when the WAN comes back has no other mechanism. A consumer
that can subscribe should, since a subscription cannot be missed the way a
broadcast can.

### Restart semantics

**`generation` resets to 0 on restart, so it is not a restart detector.
`instance` is.**

A consumer that keeps state should record `instance` alongside it. If
`instance` changes, discard the cache and re-read `status` — every generation
number, every `previous` value and every `since` belongs to the process that
produced it.

**There is deliberately no "going away" notification.** Removing the object
delivers `ubus.object.remove`, which is a subscriber's `remove_cb`, and that
cannot be lost the way a final broadcast sent during shutdown can. A consumer
whose `remove_cb` fires should treat every uplink as `unknown` — fail open —
rather than as its last known value.

## Other surfaces

### State files

Under `/var/run/connectivity`, written temp-plus-rename, mode 644, and **written
before any notification, event or hotplug call leaves the process.** A script
woken by an edge therefore reads the state that woke it, rather than racing the
writer and reading the previous verdict.

| path | contents |
| --- | --- |
| `state` | the global rollup, one bare word and a newline |
| `reason` | the rollup's reason token (`global_reason` above), one bare word and a newline |
| `generation` | the current generation |
| `instance` | this process's opaque id |
| `uplink/<name>` | `key='value'` lines, safe to source from a POSIX shell |

The keys of an uplink file are `state`, `previous`, `reason`, `detail`,
`portal_host`, `interface`, `device`, `family4`, `family6`, `since`,
`generation` and `instance`. `reason` there is the same token the hotplug
class gets as `REASON`, and it is kept current: when an interface event changes
the reason and not the state, the file is rewritten although nothing is
announced, and every completed cycle writes the file, also on an uplink that
stays `full` and announces nothing.

**A key whose value is not known is left out of the file.** `detail` and
`portal_host` are absent when the verdict has none, `device` is absent while
the interface has none, and `since` is absent when `/proc/uptime` could not be
read. A shell that sources the file must set those names to nothing first, or a
key that is absent keeps the value that the shell had before:

```sh
detail= portal_host= device= since=
. /var/run/connectivity/uplink/wan
```

Every write is checked on disk before it is renamed into place, so a file is
never installed empty when the filesystem is full; the failure is logged and
the next completed cycle writes the file again. When the run directory or one
of its directories has been removed while the daemon runs, the next write makes
it again and every state file is then written again.

An uplink's file exists from the moment the uplink is known, with `unknown`
until the first cycle completes, and is removed when the uplink is. The daemon
also empties `uplink/` when it starts, so a file is never the verdict of a
process that has gone — `instance` in the file names the process that wrote it.

**`uplink/` holds exactly one file per uplink and nothing else**, so listing it
is a supported way to get the list of uplinks without forking ubus. Temporaries
are written in `.tmp/` and renamed into place — deliberately not beside their
target, because `uplink/wan.tmp` is caught by any glob of that directory and
read as an uplink named `wan.tmp`, a phantom that appears and vanishes with
every write. Nothing consuming this needs to filter for one; the guarantee is
that there is nothing to filter.

`state` is a bare word because the overwhelmingly common reader is a shell
asking one question; the per-uplink files are `key=value` because there several
answers are wanted at once and sourcing the file gets all of them. Their values
are shell-quoted: `portal_host` is a string chosen by whatever is intercepting
the connection.

### Hotplug

`/etc/hotplug.d/connectivity/*`, run through `/sbin/hotplug-call`, one call per
announcement. The environment is `ACTION` (always `change`), `CONNECTIVITY`,
`PREVIOUS`, `UPLINK`, `DEVICE`, `FAMILY` (as `4=<state>,6=<state>`), `REASON`,
`PORTAL_HOST`, `GLOBAL`, `GLOBAL_PREVIOUS`, `GLOBAL_REASON`, `GENERATION`,
`INSTANCE` and `REPEAT`. `DEVICE` is not set when the interface has no device,
and `PORTAL_HOST` is not set when the verdict names no portal host. The
`00-README` installed in that directory has the details — and is written
entirely in comments, because `hotplug-call` sources every file it finds there.

The calls run one at a time and in the order of the announcements: the call for
an announcement starts when the call before it has ended, so a script never
sees two announcements out of order. A script that does not return holds every
later call. At most 32 calls wait; when one more arrives, the oldest call that
waits is dropped and the daemon logs it. The state files do not wait for a
script.

`REASON` is a short token, and the set of them grows within a schema version.

| with state | tokens |
| --- | --- |
| `unknown`, a measurement is still to come | `startup`, `interface_up`, `device_changed`, `route_changed` |
| `unknown`, the daemon cannot measure | `curl_missing`, `bind_failed`, `no_probe`, `no_status`, `probe_unsupported`, `probe_broken`, `probe_url_malformed`, `probe_write_failed`, `probe_read_failed`, `probe_no_memory`, `probe_stalled` |
| `none` | `interface_down`, `no_device`, `no_default_route` |
| `portal` | `portal_redirect`, `portal_auth`, `portal_body`, `portal_address`, `portal_oversized`, `portal_redirect_loop` |
| `limited` | `dns`, `connect`, `timeout`, `tls`, `reset`, `empty_reply`, `http_error`, `probe_failed` |
| `full` | `ok` |

`probe_failed` is a curl failure that the classifier has no name for; it
happened on the wire, so it is `limited`, and `detail` carries the exit code.
`probe_stalled` is a cycle that did not finish inside the sum of its probes'
budgets and was closed by the daemon. `no_probe` is a cycle that ran no probe,
because none is configured or none matches a family the uplink has a route for.
`probe_broken` is a probe that could not be run: curl could not initialise, the
shell could not execute the curl file (exit 126), the child could not be
started (exit 255), or the child ended with no exit code. `probe_unsupported`
is a curl that was built without the protocol or without a feature that the
probe needs (exit 1 and exit 4).
`GLOBAL_REASON` uses the same tokens, plus `no_uplink`.

A reason always belongs to the state beside it. The first of the two results
that `portal` needs leaves the state, the reason, the detail and the portal
host as they were. Match the tokens you care about and treat the rest as "some
other reason".

### Command line

```
connectivity-status [-j] [-H] [uplink ...]
```

Prints a table; `-H` prints the transition history instead of current state.
Exits 0 if every uplink is `full`, 1 if the router has internet
but not on every uplink, 2 if no uplink is `full` — which includes "nothing is
known yet", because a script using the exit status is asking whether it can rely
on this router's internet right now.

## Consuming it

### Shell

Read the file when you were woken by an edge; ask ubus when you need a fresh
answer.

```sh
# In /etc/hotplug.d/connectivity/50-mything -- sourced, so return, never exit.
[ "$REPEAT" = 0 ] || return 0

case "$CONNECTIVITY" in
portal)
	logger -t mything "$UPLINK is behind a portal${PORTAL_HOST:+ at $PORTAL_HOST}"
	;;
full)
	/etc/init.d/mything start
	;;
esac
```

```sh
# Anywhere else, for a consumer that prefers a working uplink and does not
# need one. Note the fallback: no object means that the daemon is not installed
# or not running, and that is unknown, which is permission to proceed.
state=$(ubus call connectivity status '{"uplink":"wan"}' 2>/dev/null |
	jsonfilter -q -e '@.uplinks["wan"].state')
[ -n "$state" ] || state=unknown

case "$state" in
full | unknown) : ;;   # go ahead
*)              exit 0 ;;
esac
```

That is the rule for every consumer except one that has to wait for `full`.
Such a consumer cannot proceed on every `unknown`, because `unknown` is also
what an uplink reports in the seconds before its first verdict; it has to tell
the two kinds of `unknown` apart by the reason, and it needs its own test for a
daemon that is absent. [The hysteria dial gate](#the-hysteria-dial-gate) below
is the worked example.

A procd service can be started by the event rather than polled:

```sh
service_triggers() {
	procd_add_raw_trigger "connectivity.full" 1000 /etc/init.d/mything start
}
```

### ucode

```js
'use strict';

let ubus = require('ubus');
let uloop = require('uloop');

uloop.init();

let conn = ubus.connect();      // never pass 0 as the timeout
let cached = { instance: null, global: 'unknown' };

let sub = conn.subscriber(function(notify) {
	let d = notify.data;

	if (!d || d.schema != 1)
		return;                 // a schema we do not know: fail open

	// The restart check. generation resets to 0, so it cannot do this job.
	if (cached.instance != d.instance) {
		cached.instance = d.instance;
		cached.global = 'unknown';
		// Re-read status here with conn.defer(), never conn.call():
		// a synchronous call after uloop.run() blocks the loop.
	}

	if (notify.type == 'state')
		cached.global = d.global;
}, function(remove) {
	// The object went away. Everything is unknown again, which is the
	// fail-open value rather than the last thing we were told.
	cached.instance = null;
	cached.global = 'unknown';
}, [ 'connectivity' ]);

// Also explicitly: the pattern list is only honoured where ucode was built
// with HAVE_UBUS_NEW_OBJ_CB, and subscribe() is idempotent.
sub.subscribe('connectivity');

uloop.run();
uloop.done();
```

### C

```c
#include <libubus.h>

enum { S_SCHEMA, S_INSTANCE, S_GLOBAL, __S_MAX };

static const struct blobmsg_policy pol[__S_MAX] = {
	/* UNSPEC, not INT32. blobmsg picks an integer width from the value, and
	 * which width ucode emits is not part of this contract -- a policy that
	 * pins one silently yields NULL for the other, and a NULL schema read as
	 * "no schema" would make a working daemon look like a missing one. */
	[S_SCHEMA]   = { .name = "schema",   .type = BLOBMSG_TYPE_UNSPEC },
	[S_INSTANCE] = { .name = "instance", .type = BLOBMSG_TYPE_STRING },
	[S_GLOBAL]   = { .name = "global",   .type = BLOBMSG_TYPE_STRING },
};

static bool schema_is(struct blob_attr *a, uint64_t want)
{
	if (!a)
		return false;

	switch (blobmsg_type(a)) {
	case BLOBMSG_TYPE_INT32: return blobmsg_get_u32(a) == want;
	case BLOBMSG_TYPE_INT64: return blobmsg_get_u64(a) == want;
	default:                 return false;
	}
}

static void status_cb(struct ubus_request *req, int type, struct blob_attr *msg)
{
	struct blob_attr *tb[__S_MAX];
	char **out = req->priv;

	blobmsg_parse(pol, __S_MAX, tb, blob_data(msg), blob_len(msg));

	if (!schema_is(tb[S_SCHEMA], 1) || !tb[S_GLOBAL])
		return;

	*out = strdup(blobmsg_get_string(tb[S_GLOBAL]));
}

/* Returns "unknown" for every failure, including the daemon not being
 * installed. That is the contract's fail-open value and the only safe default:
 * a caller that treats a missing daemon as "no internet" breaks on every
 * router that does not have this package. */
char *connectivity_global(struct ubus_context *ctx)
{
	char *state = NULL;
	uint32_t id;

	if (ubus_lookup_id(ctx, "connectivity", &id))
		return strdup("unknown");

	if (ubus_invoke(ctx, id, "status", NULL, status_cb, &state, 3000))
		return strdup("unknown");

	return state ? state : strdup("unknown");
}
```

To follow it rather than poll it, register a `struct ubus_subscriber` and
`ubus_subscribe(ctx, &sub, id)`. Its `remove_cb` is the daemon going away, and
the correct response there is to go back to `unknown`.

### The hysteria dial gate

The one consumer in this feed that acts on a verdict rather than reporting it,
and the reason the option below is documented here: it belongs to
`hysteria2-ppp`, but an operator reading about captive-portal handling arrives
at this page.

`hysteria2-ppp` depends on this package, and a Hysteria interface does not dial
until the WAN it is built on has been confirmed working -- otherwise it is a link
that redials into a login page again and again and reports nothing anyone can
act on. **This is on by default.** The option below chooses which uplink is
watched or turns the feature off. It goes on the Hysteria interface in
`/etc/config/network`, not in `/etc/config/connectivity`:

| option | default | meaning |
| --- | --- | --- |
| `connectivity_gate` | unset, meaning **on**, watching the rollup | the name of the uplink whose verdict gates this interface. `1`, `yes`, `on`, `true`, `auto` and unset mean "any uplink": the interface follows the global rollup, which is the right answer on a single-WAN router. `0`, `no`, `off`, `false` and `disabled` turn the whole thing off. |

```sh
uci set network.hy.connectivity_gate='wan'
uci commit network
```

In "any uplink" mode both halves of the gate follow the rollup: the wait that
the protocol handler makes when the interface is set up, and the hold that a
hotplug announcement places or lifts afterwards. Neither follows the uplink that
happened to announce.

What holds an interface, where "the verdict" is the named uplink's or, in "any
uplink" mode, the rollup's:

| the verdict | the interface |
| --- | --- |
| `full` | dials |
| `portal`, `limited`, `none` | waits, until the verdict is `full` |
| `unknown`, and a measurement is still to come | waits, until the verdict is `full` |
| nothing published yet by a daemon that is running | waits, until the verdict is `full` |
| `unknown`, and the daemon says that it cannot measure | dials |

Four things worth knowing:

- **Only `full` is confirmation.** `limited` is not, and an `unknown` that a
  measurement will replace is not either.
- **The wait has no deadline.** While this daemon is installed, enabled, running
  and able to measure, the interface waits for `full` however long that takes.
  There is no timer that releases it, because dialling is a QUIC handshake
  across the same WAN the verdict describes: a WAN that has not been confirmed
  working is one the dial cannot succeed over, and waiting a while first does
  not change that. The LAN side of the router is not part of this; the gate only
  ever delays the tunnel.
- **The interface dials without `full` in these cases**, each of which means
  that no verdict worth waiting for will come:
  - the operator sets `connectivity_gate '0'` on the interface;
  - the interface has `option unnumbered`, which the gate does not cover;
  - `connectivity_gate` names an uplink that is not published by this daemon,
    is not a section in `/etc/config/network` and is not an `uplink` section in
    `/etc/config/connectivity`; the gate logs that name together with the names
    this daemon publishes, and does not hold the interface;
  - `connectivity_gate` holds a value that cannot be an uplink name at all; the
    gate is then off for that interface;
  - this daemon is **absent** — the package is not installed;
  - this daemon is **disabled** — `option enabled '0'` below, or
    `/etc/init.d/connectivityd disable`;
  - this daemon is **not running** — it was stopped, or it is not staying up;
  - this daemon **says that it cannot measure** — the verdict is `unknown` with
    one of the reasons in the second row of the table under
    [The states](#the-states): curl is missing, no probe is usable, or a probe
    could not be run;
  - the gate cannot make its own checks when the set-up starts —
    `/etc/config/network` cannot be read at that moment, or the library of the
    gate is not installed.

  What the log says depends on when the case becomes true. A case that is
  already true when the set-up starts causes no wait, and the gate then writes
  no line; the uplink name that is not known is the exception, and is logged
  each time. A wait that started and ends without `full` writes one line: that
  the gate no longer applies to the interface, or which fact about this daemon
  ended the wait. A hold that a hotplug announcement placed is
  released, with one line in the log, when the gate is turned off, when
  `connectivity_gate` is changed to a value or a name the gate cannot use, and
  when this daemon is absent, disabled, not running or not able to measure.
- **Naming the uplink is deliberate and nothing guesses it.** A router with two
  WANs would otherwise hold a tunnel built on one of them because the other is
  behind a hotel portal.

This is the one consumer for which `unknown` is not simply permission to
proceed, and the reason is the window at the start: netifd is rc.d slot 20 and
this daemon is slot 21, so at the first interface set-up of a cold boot the
daemon has not started yet, and for some seconds after that every uplink is
`unknown` because its first cycle is in flight. A gate that dialled on every
`unknown`, or on a daemon that is merely not up yet, would be open in exactly
the window it exists for. So it waits through those, and it dials on the cases
in the list above, where waiting has nothing to wait for.

What this daemon does for that list: every path on which it knows that it cannot
probe an uplink publishes `unknown` with a reason that says so, in the uplink's
state file and in `reason` beside `state` for the rollup; a new uplink is
measured at once and not after its first interval; and when the daemon starts it
removes every uplink file a previous process left, so that the verdict of a
process that died is not read as a current one. A service that was stopped
leaves no `/var/run/connectivity` behind, because the init script removes it,
and the `connectivity` ubus object exists exactly as long as the process does.
The `recheck` method is there for the interface that is waiting while the
uplink's cadence has backed off.

Setting `enabled 0` here, or `/etc/init.d/connectivityd disable`, therefore turns
every Hysteria dial gate on the router off as well. The gate's own rules, its
tests for an absent, disabled or stopped daemon, its state files and its sweeper
live in `hysteria2-ppp`; nothing here knows it exists.

## Cadence, debounce and jitter

One `uloop` timer per uplink and one current cycle per uplink, with at most one
curl in flight per cycle — the next probe is started from the previous one's
exit callback, which is what enforces that without a lock.

The first cycle of an uplink does not wait for a timer. It starts when the
uplink is discovered and again after every interface event that changes its
path. The table is the distance from one completed cycle to the next:

| state | next cycle |
| --- | --- |
| `unknown` | 5s, doubling to 60s |
| `none` | no timer at all; netifd drives it |
| `limited` | 10s, doubling to 600s |
| `portal` | 30s flat |
| `full` | `interval_full`, 1800s by default; 0 disables the heartbeat |

`portal` does not back off because a portal ends when a human logs in, and the
reward for noticing quickly is that their browser starts working while they are
still looking at it.

Only `interval_full` takes 0. A 0 in `interval_unknown`, `interval_unknown_max`,
`interval_limited`, `interval_limited_max`, `interval_portal` or `timeout` would
stop the measurement of an uplink, so the daemon refuses it: it logs a warning
that names the option and the value, and uses the built-in value, which the
warning also names. A numeric option that does not hold a whole number of at
most nine digits is refused in the same way. So is a boolean option that holds
a word other than `1`, `on`, `true`, `yes`, `enabled`, `0`, `off`, `false`, `no`
and `disabled`, which is the rule of `config_get_bool`; the case is
significant.

The debounce is asymmetric: **two consecutive results to enter `portal`, one to
enter anything else.** Entering `portal` on a single result would have every
router on a lossy line announce a captive portal each time one response is
mangled in flight, and `portal` is the state consumers act on most sharply.
Recovery is not debounced at all — the moment the internet works again is the
moment somebody is sitting in front of a browser.

A cycle has a budget: the sum of its probes' own limits plus a margin. A cycle
that is still in flight when the budget is spent is closed by the daemon, logged,
and published as `unknown` with the reason `probe_stalled` unless an earlier
probe of the same cycle had already succeeded. The next cycle then starts on the
ordinary cadence, so one stalled cycle cannot stop an uplink from being measured.

Every timer is jittered by ±10%, derived from the hundredths field of
`/proc/uptime` rather than from a seeded RNG. The hundred values of that field
are scaled across the whole ±10%. A thousand identical routers
returning from one power cut boot within a second of each other and seed any RNG
they have from a clock that is still 1970 on all of them, so a "random" delay is
the same delay everywhere and the endpoints see the whole fleet arrive in one
burst. Time-since-boot at centisecond resolution actually differs between
machines that were switched on together.

## Which interfaces get probed

By default the daemon asks netifd and takes every interface that is up, has an
l3 device and has a default route. Write any `config uplink` section and that
list is the whole list instead — one or the other, never a merge, because an
operator who writes a list has said which uplinks matter. With `option auto '0'`
and no `uplink` section in use, no interface is probed and none can be: the
daemon logs an error and publishes the rollup as `unknown` with the reason
`no_probe`, so that a consumer that waits for `full` is not held.

**Interfaces running the `hysteria` protocol are never auto-discovered, and
neither are their `<name>_6` and `<name>_6_4` children.** A Hysteria transport
that cannot connect is set up again and again, and each attempt is an ifdown
followed by an ifup, so an auto-discovered tunnel would announce at each attempt
for as long as it stayed down — a notification storm that would drown the real
uplinks in the same stream. It is also the wrong question: a consumer asking
whether the WAN works is asking about the path the tunnel is built on. An
operator who writes an explicit section for one is obeyed; the storm is theirs
to want.

Obeyed, and worth one warning, because `hysteria2-ppp` holds an interface down
until its uplink is confirmed. Write `config uplink 'hyena'` for the tunnel
*and* point that interface's `connectivity_gate` at itself, and the gate is
asking the tunnel whether the tunnel should exist: an interface that is down
reports `none`, which is not `full`, so it holds -- and nothing ever lifts it,
because the only thing that could report `full` is the interface the hold is
stopping. Point the gate at the WAN underneath instead, or set
`connectivity_gate '0'` on that interface.

Interface events come from a netifd subscription rather than a hotplug hook.
`interface.down` sends that uplink to `none` at once and announces it without
debounce — netifd saying an interface is down is not a measurement that might be
wrong next time. `interface.update` with the interface up sends it to `unknown`,
**not** back to its old verdict: the path changed, and the old verdict described
a path that no longer exists. Backoff and the resolution cache are reset with
it, a cycle that was in flight on the old path is abandoned and its result
discarded, and the first cycle on the new path starts at once.

## Installing

```sh
apk add connectivityd
```

That is the whole of it. There is no postinst here, so OpenWrt's default one
applies, and it enables and starts every init script a package installs. The
daemon is therefore probing before the shell prompt comes back; `logread -e
connectivityd` shows what it found. It logs one line for each change of an
uplink's state and one for each change of the reason behind an unchanged state
— uplink, old and new state, reason, detail and portal host — and nothing for a
cycle that confirms what was already known. `connectivity-status` shows the
current verdicts. To have it installed but quiet:

```sh
/etc/init.d/connectivityd stop
/etc/init.d/connectivityd disable
```

or set `option enabled '0'` in `/etc/config/connectivity`, which the init script
honours and which survives an upgrade because that file is a conffile.

The LuCI ACL is installed as data that rpcd reads if it happens to be there —
`rpc_login_setup_acls()` globs `/usr/share/rpcd/acl.d/*.json` on every login, so
the grant appears at the next login with nothing restarted. That is why this
package does not depend on rpcd and has no postinst.

`connectivity-read` grants `list`, `status` and `history`; `connectivity-recheck` grants
`recheck` as a write, because it sends packets.

## Testing

The classifier, the folds, the debounce, the cadence and the jitter are a
separate module with no I/O in it, `files/classify.uc`, precisely so they can be
exercised off a router:

```sh
ucode -R tests/classify.uc
ucode -R tests/verdict.uc
```

The feed workflow runs both of them, and compiles the daemon, before it builds
anything — see the `check` job in `.github/workflows/feed.yml`. The interpreter
it builds for that is the ucode commit that the OpenWrt release named in the
workflow packages, so the check runs on the language the router has. The build
is gated on the job, because that workflow is the only thing that publishes
this package.

A push to this repository does not start the workflow. It runs on a dispatch
from a source repository, on a manual `workflow_dispatch` and once a week, so a
change here is checked and published by the next of those; start one by hand to
publish it sooner. Every run stamps the package with a new release number, so a
router with an older build upgrades.

The daemon around them can only measure anything on a device with a WAN. The
compile step proves that it parses and cannot prove more, because a call to a
name that does not exist is a run-time error in ucode. So the workflow also runs
the daemon itself, with stand-ins for the four modules that need a router:

```sh
for s in full no_probe no_config auto_off stalled curl_missing netifd rearm \
	discover portal config rundir no_clock history signal dns_race targets periodic; do
	SCENARIO=$s ucode -R -L 'tests/stubs/*.uc' -L 'files/*.uc' files/connectivityd
done
```

`tests/stubs/` holds an in-memory `fs`, a `uci` that serves a fixed
configuration, a `ubus` that records what is published and a `uloop` whose
timers and children fire only when told to. `tests/stubs/scenario.uc` plays one
scenario through them and checks the state files, the notifications and the
hotplug environment after each event. Between them the scenarios cover a first
cycle that succeeds and an uplink that leaves while a second cycle is in
flight; a configuration with no probe, no configuration file, and discovery
turned off with no uplink section; a cycle whose child never exits; a router
with no `curl`; netifd that is not on the bus when the daemon asks; an uplink
that goes down and comes back; an uplink that loses its default route; a
captive portal and the login that ends it; option values that the daemon
refuses; a state directory that is removed while the daemon runs; and an uptime
clock that cannot be read. The workflow step fails when its list of scenarios
and the table in that file differ. The scenarios prove that the daemon's own
paths run; they say nothing about the real modules or a real network, which
only a router can.

The rules about what a router is allowed to claim regarding its own internet
access are the part that has to be right, and they are all in the file the
offline suites cover.
