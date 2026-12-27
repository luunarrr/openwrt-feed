# openwrt-feed

An OpenWrt package feed carrying the packages a router needs to run a Hysteria2
PPP link, and the connectivity daemon that lives alongside them:

| package | source | what it is |
| --- | --- | --- |
| `hysteria2-ppp` | [luunarrr/hysteria](https://github.com/luunarrr/hysteria) | the client, its init script and the netifd protocol handler |
| `luci-proto-hysteria` | [luunarrr/luci-proto-hysteria](https://github.com/luunarrr/luci-proto-hysteria) | the LuCI protocol page |
| `ppp-multilink` | this repository | OpenWrt's own `ppp`, rebuilt with one patch (see [`ppp-multilink/`](ppp-multilink/)) |
| `connectivityd` | this repository | per-uplink connectivity and captive-portal state on ubus (see [`connectivityd/`](connectivityd/)) |
| `luci-app-connectivityd` | this repository | LuCI status, transition history, and configuration interface for `connectivityd` (see [`luci-app-connectivityd/`](luci-app-connectivityd/)) |

Nothing is built in the source repositories for the feed. They build and test
their own code and publish their own release artifacts; this repository is the
only place any of them is packaged for a router. The two that have no upstream
have their source here as well.

That is not tidiness. apk verifies a single binary index — `packages.adb` — per
repository line, and an index covers whatever was in the directory when it was
written. Separately-built indexes cannot be merged by copying files into one
place, and regenerating one by hand needs apk-tools v3, which no runner image
carries. Building them all in one SDK invocation produces the combined directory
and its index as a side effect of the build.

## Installing on a router

Pick **one** channel and add it as the only line:

```sh
echo 'https://openwrt-feed.77997.work/release/aarch64_cortex-a53/packages.adb' \
    > /etc/apk/repositories.d/hysteria.list
wget -O /etc/apk/keys/luunarrr-feed.pem \
    https://openwrt-feed.77997.work/key/luunarrr-feed.pem
apk update
apk add hysteria2-ppp luci-proto-hysteria ppp-multilink connectivityd luci-app-connectivityd
```

Substitute your own architecture — `apk --print-arch` will tell you, and it must
be one of the seven the feed builds.

**The line ends at `packages.adb`, not at the architecture directory.** That is
the format OpenWrt writes for its own feeds — see `FeedSourcesAppendAPK` in
`include/feeds.mk`, every entry of which is a full path to an index file. Given a
bare directory, apk falls back to the Alpine layout and asks for
`<arch>/APKINDEX.tar.gz`, which this feed does not publish; the symptom is

	ERROR: wget: exited with error 8
	WARNING: ... <arch>/<arch>/APKINDEX.tar.gz: unexpected end of file

with the architecture appearing twice, which is the giveaway.

`github.io` URLs still work but 301-redirect here, and until HTTPS is enforced on
the Pages site the redirect target is plaintext `http`. Point routers at this
domain directly rather than relying on a package manager to follow a redirect.

`apk add` never upgrades a package that is already installed — it sees the
constraint satisfied and stops, which looks like success. To move an existing
router onto a newer build, name them explicitly:

```sh
apk add --upgrade hysteria2-ppp luci-proto-hysteria ppp-multilink connectivityd luci-app-connectivityd
```

Not a bare `apk upgrade`: that pulls every package on the router. And
`--force-reinstall` does not help either, because it reinstalls the version you
already have and the feed only ever carries the current one — the result is
`[APK unavailable, skipped]`.

The ubus status object and its LuCI ACL are read by rpcd only at startup, so
until it is restarted `ubus call hysteria status` answers nothing and the
**Status → Hysteria 2 Links** menu entry is hidden rather than broken:

```sh
/etc/init.d/rpcd restart
rm -f /tmp/luci-indexcache*
```

Then log out of LuCI and back in — a session's ACL set is resolved at login.

`ppp-multilink` replaces `ppp`. The two ship the same `/usr/sbin/pppd` and
declare no conflict, so the swap has to be explicit; without it a member link
can never join a Multilink PPP bundle.

## Channels

| channel | built from | version looks like |
| --- | --- | --- |
| `release` | the latest release of each source repository | `2.10.0.1` |
| `master` | each repository's master tip | `2.10.0.1_git412~6553958` |

`master` exists so that master is installable without cutting a release in
either source repository.

`ppp-multilink`, `connectivityd` and `luci-app-connectivityd` are not versioned by this scheme, because
none of them is built from a source repository whose refs there is anything to
resolve: the first takes OpenWrt's own `ppp` version with `PKG_RELEASE` raised
by 100 plus the workflow run number (so it always outranks OpenWrt's published
release feed as well as earlier builds here), and the other two carry a version
written by hand in their Makefiles. Both channels therefore ship an identical build
of each, and switching channel is a no-op for them.

`connectivityd` and `luci-app-connectivityd`'s `PKG_RELEASE` are not written by hand. The workflow sets them to
its run number in the copy it builds, so each package reads `1.0.0-r412` and
every run publishes a release that outranks the last. apk upgrades on
version-release order, so a rebuild that kept its release would be the version
the router already has, and `apk add --upgrade` would report success having
installed nothing. The price is that a run which changed nothing in
`connectivityd` still publishes a new release of it.

The number after `_git` is the feed workflow's run number, and it is what makes
one master build newer than the last. The commit sha alone cannot do that job:
apk compares the token after `~` as text, so `9fbc198` sorts below `b1277c1` and
a router carrying the second reads the first as a downgrade — `apk add
--upgrade` then reports success having installed nothing. A commit count would
not help either, since amending the tip leaves it unchanged. Builds published
before this existed have a bare `_git`, which apk reads as `_git0`, so any
router still on one of those upgrades on its next `apk add --upgrade`.

**Do not enable both lines at once.** apk sorts a `_git` suffix above a bare
version, so a router listing both would take `master` every time and the
`release` line would be decorative. Switching channel means editing the one
line.

## Rebuilding

The workflow runs on `repository_dispatch` from either source repository, on
`workflow_dispatch`, and weekly — the last so a dropped dispatch cannot leave
the master channel pinned to whatever it last saw with nothing saying so.

A push to this repository does not start the workflow. A change to
`connectivityd` or to `ppp-multilink` is built by the next dispatch or the
weekly run; start the workflow by hand to publish it sooner.

Every run starts with `check` over `connectivityd` (both offline suites, a
compile of the daemon and the classifier, a run of the daemon against stand-in
modules, and the Makefile's install list against `files/` in both directions)
and `check-luci-connectivityd` over `luci-app-connectivityd` (JS/JSON syntax
checks, install-list verification, and the Node test suite). The interpreter for
`connectivityd` is built from the
ucode commit that the pinned OpenWrt release packages, so the check runs on the
router's language and not on whatever ucode's main branch is that day. The build
matrix is gated on it, because a package whose source is in this repository has
no other CI to fail in — the two that come from elsewhere are tested where they
are written.

Before the SDK starts, each build job also checks the dependencies between the
feed's own packages: when one of them depends on another that only this feed
can supply, that package has to be in the assembled feed, or the run stops
there. Without that check the result is a signed index with a package no router
can install.

Both channels are rebuilt on every run, whichever dispatch arrived. Deploying
Pages replaces the whole site in one shot, so publishing a run that rebuilt only
one channel would delete the other.

The refs are resolved once, centrally, rather than taken from the dispatch
payload: master can move while a run is in flight, and a feed whose packages
came from different commits is worse than a stale one. `manifest.json` at the
root of the site records exactly what each channel was built from.

## Setting this repository up

Three things, none of which can be done from a workflow:

1. **Pages** — Settings → Pages → Source: **GitHub Actions**.

2. **A signing key.** Without one the SDK signs each index with a key it
   generated for itself and threw away, which no router can be told to trust,
   and every install needs `--allow-untrusted`.

   It must be **EC prime256v1**. OpenWrt derives the public half with
   `openssl ec -in private-key.pem -pubout` (`package/Makefile`), which fails on
   an RSA key with `expecting a ec key` — after the SDK has finished setting
   itself up, so the wrong key type costs a full build to discover.

   ```sh
   openssl ecparam -name prime256v1 -genkey -noout -out feed.pem
   openssl ec -in feed.pem -pubout -out feed.pub.pem
   ```

   Store `feed.pem` as a repository **secret** named `FEED_SIGNING_KEY`, and
   `feed.pub.pem` as the `FEED_SIGNING_PUBKEY` variable — that one is public by
   definition, so a variable is right for it.

   The private half has to be a secret rather than a variable, and the reason is
   specific rather than general: a variable is not masked until some step
   registers it with the runner, and a step's `env:` block is printed *before*
   its body runs. So whichever step receives the variable first publishes the key
   in the clear, and on a public repository that log is world-readable. There is
   no ordering that avoids it — an `::add-mask::` step cannot protect its own
   env. A secret is masked from injection, which is the whole difference.

   Keep `feed.pem` somewhere you can find it again — replacing it means every
   router that already trusts the old one has to be touched by hand.

3. **A dispatch token.** `GITHUB_TOKEN` cannot dispatch across repositories, so
   both source repositories need a fine-grained PAT with `contents: write` on
   this repository, stored as `FEED_DISPATCH_TOKEN`.

The first run will say which of these is missing rather than publishing
something half-formed.
