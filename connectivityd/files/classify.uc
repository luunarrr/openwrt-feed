// The connectivity verdict, with nothing around it.
//
// Loaded by the daemon as require('connectivity.classify'), and by
// tests/classify.uc and tests/verdict.uc, which point REQUIRE_SEARCH_PATH at
// the directory holding this file instead.
//
// Nothing here opens a file, forks, reads a clock or touches ubus. Every input
// is passed in and every output is a value. That separation is the point: the
// daemon around it cannot be run anywhere but on a router with a WAN, so the
// rules that decide what a router is allowed to claim about its own internet
// access are kept where they can be tested on a laptop.

// NetworkManager's vocabulary, verbatim, because a router that invents its own
// words for this makes every consumer learn a second one. The meanings are
// NetworkManager's too:
//
//   unknown  there is no measurement. THE FAIL-OPEN VALUE -- before the first
//            cycle, immediately after an ifup, when this daemon cannot measure
//            at all (curl is missing, no probe is usable, a probe could not be
//            run), and, for a consumer, when this package is not installed. A
//            consumer that reports or prefers must treat unknown as permission
//            to proceed, or a router that cannot measure becomes a router that
//            cannot route.
//
//            The reason token beside the state says which kind of unknown it
//            is. The tokens in CANNOT_MEASURE below mean that this daemon is
//            running and is unable to measure the uplink; every other reason
//            with unknown means that a measurement is still to come. The one
//            consumer that waits for full, hysteria2-ppp's dial gate, depends
//            on that difference: it waits through the second kind and dials
//            on the first.
//   none     a probe cannot possibly succeed, so none is spent: no l3_device,
//            or no default route of the family. This is not a measurement and
//            never comes from one.
//   portal   something is intercepting.
//   limited  the link works and the internet does not.
//   full     at least one enabled probe fetched what it asked for.
const UNKNOWN       = 'unknown';
const NONE          = 'none';
const PORTAL        = 'portal';
const LIMITED       = 'limited';
const CHINAMAINLAND = 'chinamainland';
const FULL          = 'full';

const SCOPES = [ 'global', 'chinamainland' ];
const KINDS  = [ 'http', 'https', 'ping' ];

// The fold order, and the reason it is not alphabetical or severity-ordered.
//
// full first is ANY-OK-WINS, and it is a deliberate bias towards saying the
// internet works. Vendors change these endpoints without telling anyone -- a
// body string gains a full stop, a hostname starts answering from a CDN that
// serves a courtesy page -- and with several probes folded the other way round
// one such change would flip every router on the feed from full to portal at
// once. Folded this way it costs one probe's worth of confirmation and nothing
// else.
//
// portal above limited because portal is the one an operator can act on.
//
// unknown BELOW none, which is the ordering that repays thinking about. It only
// matters when the states being folded disagree, and then the question is what
// the whole should say when part of it has not been measured yet. "No route on
// any of them" is a strong claim; one uplink still coming up is enough to make
// it premature. So none wins only when everything being folded is none, and
// otherwise defers -- which for the global rollup means a router mid-boot
// reports unknown rather than announcing that it has no internet at all.
const ORDER = [ FULL, CHINAMAINLAND, PORTAL, LIMITED, UNKNOWN, NONE ];

// The position of a state in ORDER. A state that this file does not know ranks
// last, so that it can never win a fold and never make a router claim more than
// it measured.
function rank(state) {
	for (let i = 0; i < length(ORDER); i++)
		if (ORDER[i] == state)
			return i;
	return length(ORDER);
}

// Fold a list of states into one, any-ok-wins. An empty list is unknown: no
// probe ran, so nothing has been learned, and the fail-open value is the honest
// answer rather than the pessimistic one.
function fold(states) {
	let best = null;

	for (let s in states) {
		if (s == null)
			continue;
		if (best == null || rank(s) < rank(best))
			best = s;
	}

	return best == null ? UNKNOWN : best;
}

// Which family an address belongs to, from the address itself rather than from
// what the probe asked for.
//
// A probe that did not pin a family gets whichever one curl chose, and only the
// address it actually reached can say which that was. Guessing from the
// configuration would put a v4 result in the v6 column on any dual-stack
// uplink whose resolver happened to prefer AAAA -- which is exactly the case
// the families field exists to describe.
function family_of(ip) {
	if (!ip)
		return null;
	return index(ip, ':') >= 0 ? '6' : '4';
}

function ipv4_octets(ip) {
	let parts = split(ip, '.');

	if (length(parts) != 4)
		return null;

	let out = [];
	for (let p in parts) {
		if (!match(p, /^[0-9]{1,3}$/))
			return null;
		let n = int(p);
		if (n > 255)
			return null;
		push(out, n);
	}

	return out;
}

// Whether the address curl actually connected to is one that cannot be the
// public host we asked for.
//
// This is the strongest portal signal there is, and it is worth being precise
// about why. The probe hosts are public names. If the connection landed on
// 192.168.1.1, then something on the path answered for a name it does not own,
// and no amount of correct-looking HTTP after that changes what happened. It
// is checked before the status code for the same reason.
//
// The carrier-grade NAT range is in here with the RFC 1918 ones. A public probe
// host does not live at 100.64.0.0/10 either, so an answer from there is the
// same event; the range being routable inside a carrier's network is what makes
// it a plausible place to put an interception box rather than a reason to trust
// it.
//
// Link-local v4 is included because that is where a router lands when DHCP
// failed and something on the segment is answering anyway.
//
// An IPv4-mapped or IPv4-compatible v6 address carries its v4 address in the
// tail, and the tail is tested. ::ffff:192.168.1.1 is what a v6 socket reports
// for a v4 peer, and without the test it reads as a public v6 address and the
// interception is not seen.
//
// For v6 the ranges are the loopback, the unspecified address, both halves of
// the unique-local fc00::/7, and the link-local fe80::/10. The link-local range
// is a ten-bit prefix, so the third nibble is 8, 9, a or b.
function is_private_ip(ip) {
	if (!ip)
		return false;

	if (index(ip, ':') >= 0 && index(ip, '.') >= 0) {
		let tail = substr(ip, rindex(ip, ':') + 1);
		if (ipv4_octets(tail) != null)
			return is_private_ip(tail);
	}

	if (index(ip, ':') >= 0) {
		let l = lc(ip);
		if (l == '::1' || l == '::')
			return true;
		let two = substr(l, 0, 2);
		if (two == 'fc' || two == 'fd')
			return true;
		let three = substr(l, 0, 3);
		if (three == 'fe8' || three == 'fe9' || three == 'fea' || three == 'feb')
			return true;
		return false;
	}

	let o = ipv4_octets(ip);
	if (o == null)
		return false;

	return o[0] == 0 ||
	       o[0] == 10 ||
	       o[0] == 127 ||
	       (o[0] == 100 && o[1] >= 64 && o[1] <= 127) ||
	       (o[0] == 169 && o[1] == 254) ||
	       (o[0] == 172 && o[1] >= 16 && o[1] <= 31) ||
	       (o[0] == 192 && o[1] == 168);
}

// The pieces of a URL this package needs: the host to resolve out of band, the
// port to hand --resolve, and the scheme, which decides whether a portal could
// be detected at all.
//
// The parser is local because a base ucode install has no URL module, and the
// input is an operator-written option in /etc/config/connectivity, not
// arbitrary web input. It is strict: a URL it does not understand gives null
// and the probe is refused at load, which is a line in the log at boot and not
// a probe that measures the wrong host with no message.
//
// The authority ends at the first "/", "?" or "#", and the path, the query and
// the fragment after it are cut off.
//
// Userinfo is cut off too. No probe needs it, and a credential must not be
// taken for a hostname and printed in a hotplug variable.
//
// The colons inside a bracketed literal v6 address are part of the address, so
// the port is looked for only after the closing bracket.
function parse_url(url) {
	if (!url)
		return null;

	let scheme, rest;

	if (lc(substr(url, 0, 7)) == 'http://') {
		scheme = 'http';
		rest = substr(url, 7);
	}
	else if (lc(substr(url, 0, 8)) == 'https://') {
		scheme = 'https';
		rest = substr(url, 8);
	}
	else {
		return null;
	}

	let cut = index(rest, '/');
	if (cut >= 0)
		rest = substr(rest, 0, cut);
	cut = index(rest, '?');
	if (cut >= 0)
		rest = substr(rest, 0, cut);
	cut = index(rest, '#');
	if (cut >= 0)
		rest = substr(rest, 0, cut);

	cut = rindex(rest, '@');
	if (cut >= 0)
		rest = substr(rest, cut + 1);

	if (rest == '')
		return null;

	let host, port = scheme == 'https' ? 443 : 80;

	if (substr(rest, 0, 1) == '[') {
		let end = index(rest, ']');
		if (end < 0)
			return null;
		host = substr(rest, 1, end - 1);
		let tail = substr(rest, end + 1);
		if (tail != '') {
			if (substr(tail, 0, 1) != ':' || !match(substr(tail, 1), /^[0-9]{1,5}$/))
				return null;
			port = int(substr(tail, 1));
		}
	}
	else {
		cut = index(rest, ':');
		if (cut >= 0) {
			let tail = substr(rest, cut + 1);
			if (!match(tail, /^[0-9]{1,5}$/))
				return null;
			port = int(tail);
			host = substr(rest, 0, cut);
		}
		else {
			host = rest;
		}
	}

	if (host == '' || port < 1 || port > 65535)
		return null;

	return { scheme: scheme, host: host, port: port };
}

// Whether a probe section can be used at all, and why not when it cannot.
//
// A probe with neither an expected body nor an expected status is the one that
// has to be refused rather than defaulted, and the reason is that the obvious
// default is wrong in the dangerous direction. Accepting "any 2xx" would make
// the probe report full against a captive portal that answers 200 with its own
// login page -- which is not a corner case, it is what most of them do. A probe
// that cannot tell those apart must not be allowed to vote.
//
// An expected status outside 200 to 299 is refused too. The classifier reads
// each 3xx as a portal and gives full only inside 2xx, so a probe that asks for
// another status can never report full.
function check_probe(spec) {
	let scope = (spec.scope == null || spec.scope == '') ? 'global' : spec.scope;
	if (scope != 'global' && scope != 'chinamainland')
		return 'scope must be global or chinamainland';

	let kind = spec.type;
	if (kind == null || kind == '') {
		if (spec.host && !spec.url)
			kind = 'ping';
		else if (spec.url && lc(substr(spec.url, 0, 8)) == 'https://')
			kind = 'https';
		else
			kind = 'http';
	}

	if (kind != 'http' && kind != 'https' && kind != 'ping')
		return 'type must be http, https or ping';

	if (spec.family != '4' && spec.family != '6' && spec.family != 'any')
		return 'family must be 4, 6 or any';

	if (kind == 'ping') {
		if (!spec.host || !match('' + spec.host, /^[A-Za-z0-9.:_-]+$/))
			return 'ping probe requires a valid host or IP address';
		return null;
	}

	if (!spec.url)
		return 'no url';

	let u = parse_url(spec.url);
	if (u == null)
		return 'url is not a plain http(s) URL this can resolve out of band';

	if (u.scheme != kind)
		return sprintf('type is %s but url scheme is %s', kind, u.scheme);

	if (!spec.expect && !spec.status)
		return 'neither expect nor status is set, so nothing distinguishes a portal login page from a success';

	if (spec.status != null && (spec.status < 200 || spec.status > 299))
		return sprintf('status is %d, and only a status from 200 to 299 can be asked for: a redirect is read as a portal and every other status as a failure', spec.status);

	return null;
}

// curl exit codes, grouped by what they say about the network rather than by
// what went wrong inside curl.
//
// 56 is "failure receiving network data", which is usually a reset in the
// middle of a response: a plaintext HTTP request that is torn down in flight,
// and not a local fault. It is a measurement -- the link carried packets and
// the answer of the far end was destroyed -- so it is limited.
//
// 1, 2 and 3 are not measurements of anything. A malformed URL or a protocol
// curl was not built with is a mistake in /etc/config/connectivity, and
// reporting limited for it would blame the internet for a typo. They fail open.
//
// 45 is "interface error": curl could not bind the socket to the device of the
// uplink. That is the binding argument of this package failing -- a curl with
// no support for the "if!" prefix, or a device that went away between the dump
// and the fork -- and it says nothing about the network. It fails open, so that
// a router whose curl cannot bind does not report every uplink as limited.
//
// 126 and 127 mean that the shell could not run curl. That is not a network
// result. The dependency list of the package prevents it, but a router from
// which curl was removed by hand must fail open and not declare the WAN broken.
//
// Keys are quoted, and the lookup stringifies before indexing. This file has to
// parse under whichever ucode the SDK ships, and a parse error in a required
// module ends the daemon at startup.
const EXIT_STATE = {
	"1":   [ UNKNOWN, 'probe_unsupported' ],
	"2":   [ UNKNOWN, 'probe_broken' ],
	"3":   [ UNKNOWN, 'probe_url_malformed' ],
	"4":   [ UNKNOWN, 'probe_unsupported' ],
	"5":   [ LIMITED, 'dns' ],
	"6":   [ LIMITED, 'dns' ],
	"7":   [ LIMITED, 'connect' ],
	"23":  [ UNKNOWN, 'probe_write_failed' ],
	"26":  [ UNKNOWN, 'probe_read_failed' ],
	"27":  [ UNKNOWN, 'probe_no_memory' ],
	"28":  [ LIMITED, 'timeout' ],
	"35":  [ LIMITED, 'tls' ],
	"45":  [ UNKNOWN, 'bind_failed' ],
	"47":  [ PORTAL,  'portal_redirect_loop' ],
	"52":  [ LIMITED, 'empty_reply' ],
	"55":  [ LIMITED, 'reset' ],
	"56":  [ LIMITED, 'reset' ],
	"58":  [ LIMITED, 'tls' ],
	"59":  [ LIMITED, 'tls' ],
	"60":  [ LIMITED, 'tls' ],
	"63":  [ PORTAL,  'portal_oversized' ],
	"77":  [ LIMITED, 'tls' ],
	"91":  [ LIMITED, 'tls' ],
	"126": [ UNKNOWN, 'probe_broken' ],
	"127": [ UNKNOWN, 'curl_missing' ],
	"255": [ UNKNOWN, 'probe_broken' ]
};

const CANNOT_MEASURE = [
	'curl_missing',
	'bind_failed',
	'probe_unsupported',
	'probe_broken',
	'probe_url_malformed',
	'probe_write_failed',
	'probe_read_failed',
	'probe_no_memory',
	'no_status',
	'no_probe',
	'probe_stalled'
];

// The reason tokens that mean "this daemon is running and cannot measure this
// uplink". Each one is published with the state unknown, and none of them is
// ever published with another state.
//
// The first group is the table above: every exit code that maps to unknown is
// a local fault. The rest come from outside the table:
//
//   no_status      curl exited 0 and its status line could not be read back.
//   no_probe       a cycle ran no probe at all, because none is configured or
//                  because none matches a family the uplink has a route for.
//                  It is also the reason of the rollup when discovery is off
//                  and no uplink section is in use, so that no uplink exists
//                  and none can appear.
//   probe_stalled  a cycle did not finish inside its budget and was closed by
//                  the daemon's watchdog.
//
// A consumer that waits for full needs this list, because it is the difference
// between "wait, the answer is coming" and "no answer will come from here". A
// reason outside it that arrives with unknown -- startup, interface_up,
// device_changed, route_changed -- is the first kind.
function cannot_measure(reason) {
	for (let r in CANNOT_MEASURE)
		if (r == reason)
			return true;
	return false;
}

// Classify one finished probe.
//
//   spec    { name, url, expect, status, family }  as configured
//   result  { exit, status, remote_ip, body, location }  as measured
//
// Returns { state, reason, family, portal_host, detail }. family is the family
// the probe actually used where that could be established, and null where it
// could not -- a DNS failure never reached an address, so attributing it to a
// family would be an invention.
//
// A result with no exit code is unknown with the reason probe_broken. A result
// of exit 0 with no status, or with the status 000 that curl writes when it has
// no response code, is unknown with the reason no_status.
//
// A failure whose exit code is not in EXIT_STATE is still a failure on the
// wire. It is limited and not unknown, and the number is kept in the detail, so
// that a code that belongs in the table shows in the log.
//
// The interception tests come in the order in which a positive answer is
// decisive:
//
//   - The address. The address of the interceptor is the most useful thing for
//     an operator: it is the box to look at, and on a hotel or airport network
//     it is usually also the login page. So it becomes portal_host.
//   - A status that could not be read after exit 0. That is a fault of the
//     plumbing of this daemon and not of the network, so it fails open.
//   - 511 and each 3xx. 511 is Network Authentication Required, the status
//     that a portal is specified to use. portal_host is the host of the
//     Location header, which is the address a person opens to log in. With no
//     Location it stays null: the host of the probe is the endpoint that is
//     blocked, and it would send an operator to the wrong place.
//   - A 2xx that is not the status asked for. A probe that asked for 204 and
//     got 200 was answered by something other than the endpoint, and a
//     generate_204 endpoint returns no body to examine.
//   - The body, as a substring and not as an equality, because of the
//     endpoints: Firefox answers "success\n", Microsoft "Microsoft Connect
//     Test" with a trailing CRLF, and Apple puts its word in a small HTML
//     document. Equality would fail all three and report a working internet as
//     a captive portal. The cost is that a portal page which contains the word
//     reads as full. "Microsoft Connect Test" is not on a page by accident, and
//     for the one-word bodies the address and status tests come first.
//
// Each other status -- a 4xx that is not 511, and each 5xx -- is limited. The
// endpoint answered and the answer was not an interception, so the fault is at
// the vendor. limited is also the safe reading: with the fold, one healthy
// probe still carries the uplink to full, so a vendor outage makes the verdict
// worse and does not invert it.
function classify(spec, result) {
	let fam = family_of(result.remote_ip);
	if (fam == null && (spec.family == '4' || spec.family == '6'))
		fam = spec.family;

	let out = {
		probe: spec.name,
		scope: (spec.scope == null || spec.scope == '') ? 'global' : spec.scope,
		kind: (spec.type == null || spec.type == '')
			? ((spec.url && lc(substr(spec.url, 0, 8)) == 'https://') ? 'https' : 'http')
			: spec.type,
		state: UNKNOWN,
		reason: 'unknown',
		family: fam,
		portal_host: null,
		detail: null
	};

	if (result.exit == null) {
		out.state = UNKNOWN;
		out.reason = 'probe_broken';
		out.detail = 'curl ended with no exit code';
		return out;
	}

	let code = int(result.exit);

	if (code != 0) {
		let m = EXIT_STATE[sprintf('%d', code)];
		if (m) {
			out.state = m[0];
			out.reason = m[1];
		}
		else {
			out.state = LIMITED;
			out.reason = 'probe_failed';
		}
		out.detail = sprintf('curl exit %d', code);
		return out;
	}

	if (is_private_ip(result.remote_ip)) {
		out.state = PORTAL;
		out.reason = 'portal_address';
		out.portal_host = result.remote_ip;
		out.detail = sprintf('answered from %s', result.remote_ip);
		return out;
	}

	let status = result.status == null ? null : int(result.status);

	if (status == null || status == 0) {
		out.state = UNKNOWN;
		out.reason = 'no_status';
		return out;
	}

	if (status == 511 || (status >= 300 && status <= 399)) {
		out.state = PORTAL;
		out.reason = status == 511 ? 'portal_auth' : 'portal_redirect';
		out.detail = sprintf('HTTP %d', status);
		if (result.location) {
			let u = parse_url(result.location);
			if (u != null)
				out.portal_host = u.host;
		}
		return out;
	}

	if (status >= 200 && status <= 299) {
		if (spec.status && status != int(spec.status)) {
			out.state = PORTAL;
			out.reason = 'portal_body';
			out.detail = sprintf('HTTP %d, expected %d', status, int(spec.status));
			return out;
		}

		if (spec.expect) {
			if (index(result.body != null ? result.body : '', spec.expect) < 0) {
				out.state = PORTAL;
				out.reason = 'portal_body';
				out.detail = sprintf('HTTP %d without the expected body', status);
				return out;
			}
		}

		out.state = FULL;
		out.reason = 'ok';
		return out;
	}

	out.state = LIMITED;
	out.reason = 'http_error';
	out.detail = sprintf('HTTP %d', status);
	return out;
}

// Classify one finished ICMP ping probe.
//
//   spec    { name, scope, type: 'ping', host, family }
//   result  { exit, remote_ip }
//
// A private resolved address is reported as portal_address just like HTTP.
// Exit 0 is full for this matrix cell; non-zero exit is limited (ping_failed),
// except missing binary / exec errors which fail open as unknown.
function classify_ping(spec, result) {
	let fam = family_of(result.remote_ip);
	if (fam == null && (spec.family == '4' || spec.family == '6'))
		fam = spec.family;

	let out = {
		probe: spec.name,
		scope: (spec.scope == null || spec.scope == '') ? 'global' : spec.scope,
		kind: 'ping',
		state: UNKNOWN,
		reason: 'unknown',
		family: fam,
		portal_host: null,
		detail: null
	};

	if (result.exit == null) {
		out.state = UNKNOWN;
		out.reason = 'probe_broken';
		out.detail = 'ping ended with no exit code';
		return out;
	}

	let code = int(result.exit);

	if (code == 126 || code == 255) {
		out.state = UNKNOWN;
		out.reason = 'probe_broken';
		out.detail = sprintf('ping exit %d', code);
		return out;
	}

	if (code == 127) {
		out.state = UNKNOWN;
		out.reason = 'probe_unsupported';
		out.detail = 'ping binary not found';
		return out;
	}

	if (is_private_ip(result.remote_ip)) {
		out.state = PORTAL;
		out.reason = 'portal_address';
		out.portal_host = result.remote_ip;
		out.detail = sprintf('resolved to %s', result.remote_ip);
		return out;
	}

	if (code == 0) {
		out.state = FULL;
		out.reason = 'ok';
		return out;
	}

	out.state = LIMITED;
	out.reason = 'ping_failed';
	out.detail = sprintf('ping exit %d', code);
	return out;
}

// Fold one scope's web probes (http + https) into a scope state. Ping alone
// never promotes an uplink to full or chinamainland when web probes ran,
// because captive portals commonly permit ICMP before login.
function scope_web_state(cells) {
	let web = [];

	if (cells.http != UNKNOWN && cells.http != NONE)
		push(web, cells.http);
	if (cells.https != UNKNOWN && cells.https != NONE)
		push(web, cells.https);

	if (length(web))
		return fold(web);

	if (cells.ping != UNKNOWN && cells.ping != NONE)
		return cells.ping;

	return UNKNOWN;
}

// Build the 2x3 reachability matrix (global / chinamainland x http / https / ping)
// and derive the overall verdict from a list of classified probe results.
//
// Rules:
//   1. Any global web probe (http or https) succeeded -> full.
//   2. Local interception (portal_address or portal_auth) -> portal, even if a
//      domestic site was whitelisted.
//   3. Global web probes failed (not full) while at least one chinamainland web
//      probe succeeded -> chinamainland (keeping the global failure reason).
//   4. Otherwise fold global and chinamainland web states (portal > limited > unknown).
//   5. When no chinamainland probes ran at all, this reduces to the original
//      5-state fold.
function summarize_matrix(results) {
	let matrix = {
		global:        { http: UNKNOWN, https: UNKNOWN, ping: UNKNOWN },
		chinamainland: { http: UNKNOWN, https: UNKNOWN, ping: UNKNOWN }
	};
	let buckets = {
		global:        { http: [], https: [], ping: [] },
		chinamainland: { http: [], https: [], ping: [] }
	};
	let has_global = false, has_cn = false;
	let hard_portal = null;

	for (let r in results) {
		if (!r)
			continue;
		let sc = (r.scope == 'chinamainland') ? 'chinamainland' : 'global';
		let kd = (r.kind == 'https' || r.kind == 'ping') ? r.kind : 'http';
		push(buckets[sc][kd], r.state);
		if (sc == 'global')
			has_global = true;
		else
			has_cn = true;
		if (r.state == PORTAL && (r.reason == 'portal_address' || r.reason == 'portal_auth') && hard_portal == null)
			hard_portal = r;
	}

	for (let sc in SCOPES)
		for (let kd in KINDS)
			if (length(buckets[sc][kd]))
				matrix[sc][kd] = fold(buckets[sc][kd]);

	let g_web = scope_web_state(matrix.global);
	let cn_web = scope_web_state(matrix.chinamainland);

	// Backward-compatible path when no chinamainland probes ran.
	if (!has_cn) {
		let states = [];
		for (let r in results)
			if (r)
				push(states, r.state);
		let overall = (g_web != UNKNOWN) ? g_web : fold(states);
		let reason = 'no_probe', detail = null, portal_host = null;
		for (let r in results) {
			if (r && r.state == overall) {
				reason = r.reason;
				detail = r.detail;
				if (r.portal_host != null)
					portal_host = r.portal_host;
				break;
			}
		}
		return { state: overall, reason: reason, detail: detail, portal_host: portal_host, matrix: matrix };
	}

	let overall, pick_scope = null, pick_state = null;

	if (g_web == FULL) {
		overall = FULL;
		pick_scope = 'global';
		pick_state = FULL;
	}
	else if (hard_portal != null) {
		overall = PORTAL;
		return {
			state: PORTAL,
			reason: hard_portal.reason,
			detail: hard_portal.detail,
			portal_host: hard_portal.portal_host,
			matrix: matrix
		};
	}
	else if (g_web == PORTAL && cn_web == PORTAL) {
		overall = PORTAL;
		pick_scope = 'global';
		pick_state = PORTAL;
	}
	else if (cn_web == FULL && has_global) {
		overall = CHINAMAINLAND;
		pick_scope = 'global';
		pick_state = g_web;
	}
	else if (cn_web == FULL && !has_global) {
		overall = CHINAMAINLAND;
		pick_scope = 'chinamainland';
		pick_state = FULL;
	}
	else {
		overall = fold([ g_web, cn_web ]);
		pick_state = overall;
	}

	let reason = 'no_probe', detail = null, portal_host = null;

	for (let r in results) {
		if (!r)
			continue;
		let sc = (r.scope == 'chinamainland') ? 'chinamainland' : 'global';
		if (pick_scope != null && sc != pick_scope)
			continue;
		if (pick_state != null && r.state != pick_state)
			continue;
		reason = r.reason;
		detail = r.detail;
		if (r.portal_host != null)
			portal_host = r.portal_host;
		break;
	}

	if (reason == 'no_probe' && length(results)) {
		for (let r in results) {
			if (!r)
				continue;
			if (pick_scope == null || ((r.scope == 'chinamainland') ? 'chinamainland' : 'global') == pick_scope) {
				reason = r.reason;
				detail = r.detail;
				if (r.portal_host != null)
					portal_host = r.portal_host;
				break;
			}
		}
	}

	return { state: overall, reason: reason, detail: detail, portal_host: portal_host, matrix: matrix };
}

// How many consecutive identical results it takes to adopt a state.
//
// Asymmetric on purpose. Entering portal on one result would have every router
// on a flaky uplink announce a captive portal each time a single response is
// mangled in flight, and "portal" is the state consumers act on most sharply --
// it is the one that pops a notification or holds a tunnel down. Two results
// costs one extra cadence and removes the whole class of single-packet false
// alarms.
//
// Everything else takes effect at once, and full most of all: the moment the
// internet works again, every consumer waiting on it should be told. Making
// recovery as slow as the failure would be symmetry for its own sake, paid for
// by the user sitting in front of a browser.
function required_streak(state) {
	return state == PORTAL ? 2 : 1;
}

// The debounce, as a pure step.
//
//   prev      { state, pending, count }  the record carried between cycles
//   incoming  the state this cycle measured
//
// Returns a new record plus "changed", which is true only where the announced
// state actually moved. The caller keeps the record; nothing here is stored.
function settle(prev, incoming) {
	let cur = prev && prev.state ? prev.state : UNKNOWN;

	if (incoming == cur)
		return { state: cur, pending: null, count: 0, changed: false };

	let count = (prev && prev.pending == incoming) ? prev.count + 1 : 1;

	if (count >= required_streak(incoming))
		return { state: incoming, pending: null, count: 0, changed: true };

	return { state: cur, pending: incoming, count: count, changed: false };
}

// The cadence for a state, in seconds, with 0 meaning "do not arm a timer".
//
//   unknown  5s doubling to 60. We have not measured yet, and the first
//            measurement is the one somebody is waiting for.
//   none     no timer. There is no default route, so a probe cannot even be
//            attempted, and nothing that could change that would go unnoticed:
//            netifd is what brings a route back and netifd is subscribed to.
//            Polling here would be a fork every few seconds forever on a
//            router with a spare WAN port and nothing plugged into it.
//   limited  10s doubling to 600. Something is wrong; back off rather than
//            hammer a link that is already struggling, and 10 minutes is short
//            enough that an unattended router recovers on its own.
//   portal   30s flat, no backoff. A portal ends when a human logs in, and the
//            reward for noticing quickly is that everything waiting on the WAN
//            starts working while they are still looking at the screen.
//   full     interval_full, a heartbeat rather than a poll, and 0 turns it off
//            entirely for an operator who would rather spend nothing at all in
//            the steady state. The heartbeat exists so a link that silently
//            stops working is eventually noticed; nothing else depends on it.
//
// streak is the number of consecutive cycles already spent in this state, so
// the first cycle of a state is the base interval.
//
// The doubling has a limit on its count and on its value. streak is a counter
// that only goes up, and an uplink that stays limited for a month would without
// the limit run a long loop here on each cycle.
function interval_for(state, streak, cfg) {
	let base, cap;

	if (state == UNKNOWN) {
		base = cfg.interval_unknown;
		cap = cfg.interval_unknown_max;
	}
	else if (state == LIMITED) {
		base = cfg.interval_limited;
		cap = cfg.interval_limited_max;
	}
	else if (state == CHINAMAINLAND) {
		base = cfg.interval_chinamainland != null ? cfg.interval_chinamainland : cfg.interval_limited;
		cap = cfg.interval_chinamainland_max != null ? cfg.interval_chinamainland_max : cfg.interval_limited_max;
	}
	else if (state == PORTAL) {
		return cfg.interval_portal;
	}
	else if (state == FULL) {
		return cfg.interval_full;
	}
	else {
		return 0;
	}

	if (base <= 0)
		return 0;

	let v = base;
	let n = streak > 24 ? 24 : streak;
	for (let i = 0; i < n; i++) {
		v = v * 2;
		if (v >= cap)
			return cap;
	}

	return v > cap ? cap : v;
}

// Spread the next timer, in milliseconds, using entropy the caller supplies.
//
// The caller passes the hundredths field of /proc/uptime, and it has to be
// something like that rather than a seeded random number generator. A thousand
// identical routers coming back from one power cut boot within a second of each
// other and seed any RNG they have from a clock that is still 1970 on all of
// them, so a "random" delay is the same delay everywhere and the probe
// endpoints see the whole fleet arrive in one burst. Time-since-boot at
// centisecond resolution differs between machines that were switched on
// together, because their kernels did not finish booting in lockstep.
//
// Plus or minus ten percent. Enough to break up a fleet, small enough that the
// documented cadence is still the cadence.
//
// The source is a hundredths field, so it has one hundred values, 0 to 99, and
// those are scaled across the whole spread: 0 is the bottom of the range and 99
// is the top. The scale is necessary because the spread of every interval here
// is wider than the source: the unscaled value covers only the lowest hundred
// milliseconds of the spread.
//
// With no source there is nothing to spread with, and the interval is returned
// as it is.
function jitter(secs, source) {
	if (secs <= 0)
		return 0;

	let ms = secs * 1000;
	let spread = int(ms / 10);
	if (spread < 1)
		return ms;

	if (source == null)
		return ms;

	let s = int(source);
	if (s < 0)
		s = -s;

	let offset = int(((s % 100) * 2 * spread) / 99) - spread;
	let out = ms + offset;

	return out < 500 ? 500 : out;
}

return {
	UNKNOWN: UNKNOWN,
	NONE: NONE,
	PORTAL: PORTAL,
	LIMITED: LIMITED,
	CHINAMAINLAND: CHINAMAINLAND,
	FULL: FULL,
	ORDER: ORDER,
	SCOPES: SCOPES,
	KINDS: KINDS,
	CANNOT_MEASURE: CANNOT_MEASURE,

	cannot_measure: cannot_measure,
	rank: rank,
	fold: fold,
	family_of: family_of,
	is_private_ip: is_private_ip,
	parse_url: parse_url,
	check_probe: check_probe,
	classify: classify,
	classify_ping: classify_ping,
	summarize_matrix: summarize_matrix,
	required_streak: required_streak,
	settle: settle,
	interval_for: interval_for,
	jitter: jitter
};
