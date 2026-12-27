// The connectivity verdict, DNS packet codec, ping/quality analytics, and
// scheduling helpers, with no I/O around them.
//
// Loaded by the daemon as require('connectivity.classify'), and by
// tests/classify.uc and tests/verdict.uc, which point REQUIRE_SEARCH_PATH at
// the directory holding this file instead.
//
// Nothing here opens a file, opens a socket, forks, reads a clock or touches
// ubus. Every input is passed in and every output is a value so the core rules
// are 100% testable off a router.

// Vocabulary (Model 2):
//
//   unknown        no measurement yet, or the daemon cannot measure (fail-open)
//   none           no l3_device or no default route; no probe is spent
//   limited        the link works and the internet does not
//   poisoned       DNS tampering / forged reply detected (cell & DNS-only target state)
//   portal         captive-portal interception
//   chinamainland  global web probes failed while China mainland domestic web succeeded
//   filtered       global web probes succeeded, while global DNS is poisoned
//   full           global web probes succeeded and DNS is clean
const UNKNOWN       = 'unknown';
const NONE          = 'none';
const PORTAL        = 'portal';
const POISONED      = 'poisoned';
const LIMITED       = 'limited';
const CHINAMAINLAND = 'chinamainland';
const FILTERED      = 'filtered';
const FULL          = 'full';

const METHODS = [ 'http', 'https', 'dns', 'ping', 'tcp' ];
const SCOPES  = [ 'global', 'chinamainland' ];
const KINDS   = METHODS;

// Fold order (any-ok-wins):
//   full > filtered > chinamainland > portal > poisoned > limited > unknown > none
const ORDER = [ FULL, FILTERED, CHINAMAINLAND, PORTAL, POISONED, LIMITED, UNKNOWN, NONE ];

function rank(state) {
	for (let i = 0; i < length(ORDER); i++)
		if (ORDER[i] == state)
			return i;
	return length(ORDER);
}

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
		let n = int(p, 10);
		if (n > 255)
			return null;
		push(out, n);
	}

	return out;
}

// Parse an IPv6 address (with optional :: compression and embedded IPv4 tail)
// into 8 16-bit integer groups, or null if invalid.
function ipv6_groups(ip) {
	if (!ip || index(ip, ':') < 0)
		return null;

	let s = lc(ip);

	// Handle embedded IPv4 tail such as ::ffff:192.0.2.1
	if (index(s, '.') >= 0) {
		let cut = rindex(s, ':');
		let o = ipv4_octets(substr(s, cut + 1));
		if (o == null)
			return null;
		s = substr(s, 0, cut + 1) + sprintf('%x:%x', (o[0] << 8) | o[1], (o[2] << 8) | o[3]);
	}

	let halves = split(s, '::');
	if (length(halves) > 2)
		return null;

	function parse_part(part) {
		if (part == '')
			return [];
		let segs = split(part, ':');
		let out = [];
		for (let g in segs) {
			if (!match(g, /^[0-9a-f]{1,4}$/))
				return null;
			push(out, int(g, 16));
		}
		return out;
	}

	if (length(halves) == 1) {
		let groups = parse_part(halves[0]);
		return (groups != null && length(groups) == 8) ? groups : null;
	}

	let left = parse_part(halves[0]);
	let right = parse_part(halves[1]);
	if (left == null || right == null)
		return null;

	let missing = 8 - length(left) - length(right);
	if (missing < 1)
		return null;

	let out = [];
	for (let g in left)
		push(out, g);
	for (let i = 0; i < missing; i++)
		push(out, 0);
	for (let g in right)
		push(out, g);

	return out;
}

function is_valid_cidr(cidr) {
	if (type(cidr) != 'string' || cidr == '')
		return false;

	let parts = split(cidr, '/');
	if (length(parts) > 2)
		return false;

	let addr = parts[0];
	let fam = family_of(addr);
	let maxbits = (fam == '6') ? 128 : 32;

	if (fam == '6') {
		if (ipv6_groups(addr) == null)
			return false;
	}
	else {
		if (ipv4_octets(addr) == null)
			return false;
	}

	if (length(parts) == 2) {
		if (!match(parts[1], /^[0-9]{1,3}$/))
			return false;
		let bits = int(parts[1], 10);
		if (bits < 0 || bits > maxbits)
			return false;
	}

	return true;
}

// Whether an IP address falls within a CIDR (or exact IP string).
function ip_in_cidr(ip, cidr) {
	if (!ip || !cidr)
		return false;

	let parts = split(cidr, '/');
	if (length(parts) > 2)
		return false;

	let base = parts[0];
	let fam = family_of(ip);
	if (fam == null || fam != family_of(base))
		return false;

	if (fam == '4') {
		let a = ipv4_octets(ip);
		let b = ipv4_octets(base);
		if (a == null || b == null)
			return false;

		let bits = (length(parts) == 2) ? int(parts[1], 10) : 32;
		if (bits < 0 || bits > 32)
			return false;

		let rem = bits;
		for (let i = 0; i < 4 && rem > 0; i++) {
			let take = rem >= 8 ? 8 : rem;
			let mask = (0xff << (8 - take)) & 0xff;
			if ((a[i] & mask) != (b[i] & mask))
				return false;
			rem = rem - take;
		}
		return true;
	}

	let a = ipv6_groups(ip);
	let b = ipv6_groups(base);
	if (a == null || b == null)
		return false;

	let bits = (length(parts) == 2) ? int(parts[1], 10) : 128;
	if (bits < 0 || bits > 128)
		return false;

	let rem = bits;
	for (let i = 0; i < 8 && rem > 0; i++) {
		let take = rem >= 16 ? 16 : rem;
		let mask = (0xffff << (16 - take)) & 0xffff;
		if ((a[i] & mask) != (b[i] & mask))
			return false;
		rem = rem - take;
	}
	return true;
}

function is_private_ip(ip) {
	if (!ip)
		return false;

	if (index(ip, ':') >= 0 && index(ip, '.') >= 0) {
		let tail = substr(ip, rindex(ip, ':') + 1);
		if (ipv4_octets(tail) != null)
			return is_private_ip(tail);
	}

	if (index(ip, ':') >= 0) {
		let g = ipv6_groups(ip);
		if (g == null) {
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

		// :: or ::1
		if (g[0] == 0 && g[1] == 0 && g[2] == 0 && g[3] == 0 &&
		    g[4] == 0 && g[5] == 0 && g[6] == 0 && (g[7] == 0 || g[7] == 1))
			return true;
		// ::ffff:0:0/96 IPv4-mapped
		if (g[0] == 0 && g[1] == 0 && g[2] == 0 && g[3] == 0 &&
		    g[4] == 0 && g[5] == 0xffff) {
			let v4 = sprintf('%d.%d.%d.%d', (g[6] >> 8) & 0xff, g[6] & 0xff, (g[7] >> 8) & 0xff, g[7] & 0xff);
			return is_private_ip(v4);
		}
		// fc00::/7 (ULA)
		if ((g[0] & 0xfe00) == 0xfc00)
			return true;
		// fe80::/10 (link-local)
		if ((g[0] & 0xffc0) == 0xfe80)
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
			port = int(substr(tail, 1), 10);
		}
	}
	else {
		cut = index(rest, ':');
		if (cut >= 0) {
			let tail = substr(rest, cut + 1);
			if (!match(tail, /^[0-9]{1,5}$/))
				return null;
			port = int(tail, 10);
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

function valid_host(h) {
	if (type(h) != 'string' || h == '' || length(h) > 253)
		return false;
	return match(h, /^[A-Za-z0-9.:_-]+$/) ? true : false;
}

// Validate a probe specification.
//
// is_addon: when true, the probe belongs to a dynamically registered addon
// target group (e.g., a Hysteria LAC). Built-in HTTP/HTTPS probes must strictly
// set expect or a 2xx status so a captive portal login page can never pass as
// full; addon HTTPS/HTTP probes may opt into accept_any_http for endpoints such
// as TLS masquerade servers that return 404/403.
function check_probe(spec, is_addon) {
	if (!spec || type(spec) != 'object')
		return 'probe must be an object';

	let kind = spec.type != null && spec.type != '' ? spec.type : spec.method;
	if (kind == null || kind == '') {
		if (spec.host && !spec.url)
			kind = 'ping';
		else if (spec.url && lc(substr(spec.url, 0, 8)) == 'https://')
			kind = 'https';
		else
			kind = 'http';
	}

	if (kind != 'http' && kind != 'https' && kind != 'dns' && kind != 'ping' && kind != 'tcp')
		return 'type must be http, https, dns, ping or tcp';

	if (!is_addon) {
		let target = (spec.target != null && spec.target != '') ? spec.target
			: ((spec.scope != null && spec.scope != '') ? spec.scope : 'global');
		if (!match('' + target, /^[A-Za-z0-9_][A-Za-z0-9_.-]*$/) || length('' + target) > 32)
			return 'target name is invalid';
	}

	let fam = (spec.family == null || spec.family == '') ? 'any' : '' + spec.family;
	if (fam != '4' && fam != '6' && fam != 'any')
		return 'family must be 4, 6 or any';

	if (kind == 'ping') {
		if (!valid_host(spec.host))
			return 'ping probe requires a valid host or IP address';
		return null;
	}

	if (kind == 'tcp') {
		if (!valid_host(spec.host))
			return 'tcp probe requires a valid host or IP address';
		let p = spec.port == null ? null : int(spec.port, 10);
		if (p == null || p < 1 || p > 65535)
			return 'tcp probe requires a port between 1 and 65535';
		return null;
	}

	if (kind == 'dns') {
		if (!valid_host(spec.host) || index(spec.host, ':') >= 0)
			return 'dns probe requires a valid domain name';
		if (spec.server != null && spec.server != '') {
			if (ipv4_octets(spec.server) == null && ipv6_groups(spec.server) == null)
				return 'dns server must be a valid IP address';
		}
		if (spec.expect_cidr != null) {
			if (type(spec.expect_cidr) != 'array')
				return 'expect_cidr must be a list of CIDRs';
			for (let c in spec.expect_cidr)
				if (!is_valid_cidr(c))
					return sprintf('invalid expect_cidr entry "%s"', c);
		}
		return null;
	}

	if (!spec.url)
		return 'no url';

	let u = parse_url(spec.url);
	if (u == null)
		return 'url is not a plain http(s) URL this can resolve out of band';

	if (u.scheme != kind)
		return sprintf('type is %s but url scheme is %s', kind, u.scheme);

	if (is_addon && spec.accept_any_http)
		return null;

	if (!spec.expect && !spec.status)
		return 'neither expect nor status is set, so nothing distinguishes a portal login page from a success';

	if (spec.status != null) {
		let st = int(spec.status, 10);
		if (is_addon) {
			if (st < 100 || st > 599)
				return sprintf('status is %d, which is not an HTTP status code', st);
		}
		else if (st < 200 || st > 299) {
			return sprintf('status is %d, and only a status from 200 to 299 can be asked for: a redirect is read as a portal and every other status as a failure', st);
		}
	}

	return null;
}

// ---------------------------------------------------------------------------
// Pure RFC 1035 DNS packet encoder & decoder (no I/O)

function bytes(arr) {
	let hex = '';
	for (let b in arr)
		hex = hex + sprintf('%02x', b & 0xff);
	return hexdec(hex);
}

function dns_build_query(host, rtype, txid) {
	let id = (txid == null ? 0x1234 : int(txid)) & 0xffff;
	let qtype = (rtype == 'AAAA') ? 28 : 1;

	// Header: ID, flags=0x0100 (RD=1), QDCOUNT=1, AN/NS/AR=0
	let pkt = bytes([
		(id >> 8) & 0xff, id & 0xff,
		0x01, 0x00,
		0x00, 0x01,
		0x00, 0x00,
		0x00, 0x00,
		0x00, 0x00
	]);

	let trimmed = host;
	if (length(trimmed) > 0 && substr(trimmed, -1) == '.')
		trimmed = substr(trimmed, 0, length(trimmed) - 1);

	let labels = split(trimmed, '.');
	for (let lbl in labels) {
		if (length(lbl) < 1 || length(lbl) > 63)
			return null;
		pkt = pkt + bytes([ length(lbl) ]) + lbl;
	}

	pkt = pkt + bytes([ 0x00, (qtype >> 8) & 0xff, qtype & 0xff, 0x00, 0x01 ]);
	return pkt;
}

// Skip a DNS domain name starting at offset off (handling compression pointers).
// Returns the next offset after the name, or -1 if malformed.
function dns_skip_name(pkt, off) {
	let len = length(pkt);
	let steps = 0;

	while (off < len) {
		if (++steps > 128)
			return -1;
		let b = ord(pkt, off);
		if (b == 0)
			return off + 1;
		if ((b & 0xc0) == 0xc0)
			return (off + 2 <= len) ? off + 2 : -1;
		if ((b & 0xc0) != 0)
			return -1;
		off = off + 1 + b;
	}

	return -1;
}

function dns_format_ipv6(pkt, off) {
	let parts = [];
	for (let i = 0; i < 16; i += 2) {
		let v = (ord(pkt, off + i) << 8) | ord(pkt, off + i + 1);
		push(parts, sprintf('%x', v));
	}
	return join(':', parts);
}

// Parse a raw UDP DNS response packet.
// Returns { txid, rcode, ips, family } or null if truncated / wrong txid / not a response.
function dns_parse_response(pkt, want_txid, want_rtype) {
	if (type(pkt) != 'string' || length(pkt) < 12)
		return null;

	let id = (ord(pkt, 0) << 8) | ord(pkt, 1);
	let flags = (ord(pkt, 2) << 8) | ord(pkt, 3);
	let qr = (flags >> 15) & 1;

	if (qr != 1)
		return null;
	if (want_txid != null && id != (int(want_txid) & 0xffff))
		return null;

	let rcode = flags & 0x0f;
	let qdcount = (ord(pkt, 4) << 8) | ord(pkt, 5);
	let ancount = (ord(pkt, 6) << 8) | ord(pkt, 7);
	let len = length(pkt);
	let off = 12;

	for (let i = 0; i < qdcount; i++) {
		off = dns_skip_name(pkt, off);
		if (off < 0 || off + 4 > len)
			return null;
		off = off + 4;
	}

	let want_type = (want_rtype == 'AAAA') ? 28 : ((want_rtype == 'A') ? 1 : null);
	let ips = [];
	let seen = {};

	for (let i = 0; i < ancount; i++) {
		off = dns_skip_name(pkt, off);
		if (off < 0 || off + 10 > len)
			break;

		let rtype = (ord(pkt, off) << 8) | ord(pkt, off + 1);
		let rclass = (ord(pkt, off + 2) << 8) | ord(pkt, off + 3);
		let rdlen = (ord(pkt, off + 8) << 8) | ord(pkt, off + 9);
		off = off + 10;

		if (off + rdlen > len)
			break;

		if (rclass == 1 && (want_type == null || rtype == want_type)) {
			let ip = null;
			if (rtype == 1 && rdlen == 4) {
				ip = sprintf('%d.%d.%d.%d',
					ord(pkt, off), ord(pkt, off + 1), ord(pkt, off + 2), ord(pkt, off + 3));
			}
			else if (rtype == 28 && rdlen == 16) {
				ip = dns_format_ipv6(pkt, off);
			}

			if (ip != null && !exists(seen, ip)) {
				seen[ip] = true;
				push(ips, ip);
			}
		}

		off = off + rdlen;
	}

	sort(ips);

	let fam = null;
	if (length(ips))
		fam = family_of(ips[0]);
	else if (want_rtype == 'AAAA')
		fam = '6';
	else if (want_rtype == 'A')
		fam = '4';

	return {
		txid: id,
		rcode: rcode,
		ips: ips,
		family: fam
	};
}

// ---------------------------------------------------------------------------
// Exit codes and local-fault classification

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

function cannot_measure(reason) {
	for (let r in CANNOT_MEASURE)
		if (r == reason)
			return true;
	return false;
}

function target_of(spec) {
	if (spec.target != null && spec.target != '')
		return spec.target;
	if (spec.scope != null && spec.scope != '')
		return spec.scope;
	return 'global';
}

function round1(v) {
	if (v == null || (type(v) != 'int' && type(v) != 'double'))
		return null;
	return int(v * 10 + 0.5) / 10.0;
}

// Parse curl --write-out timing fields (seconds as float strings) into ms.
// Expected line: "<http_code> <remote_ip> <namelookup> <connect> <appconnect> <starttransfer> <total>"
function parse_curl_meta(text, is_https) {
	if (!text)
		return { status: null, remote_ip: null, quality: null };

	let parts = split(trim(text), ' ');
	let status = null, remote = null;

	if (length(parts) > 0 && match(parts[0], /^[0-9]{3}$/))
		status = int(parts[0], 10);
	if (length(parts) > 1 && parts[1] != '' && parts[1] != '-')
		remote = parts[1];

	let quality = null;
	if (length(parts) >= 7) {
		function sec_ms(s) {
			if (!s || !match(s, /^[0-9]+(\.[0-9]+)?$/))
				return null;
			return round1((+s) * 1000.0);
		}

		let t_dns = sec_ms(parts[2]);
		let t_conn = sec_ms(parts[3]);
		let t_app = sec_ms(parts[4]);
		let t_ttfb = sec_ms(parts[5]);
		let t_tot = sec_ms(parts[6]);

		let tcp_ms = (t_conn != null && t_dns != null && t_conn >= t_dns) ? round1(t_conn - t_dns) : null;
		let tls_ms = (is_https && t_app != null && t_conn != null && t_app >= t_conn && t_app > 0) ? round1(t_app - t_conn) : null;

		if (t_tot != null && t_tot > 0) {
			quality = {
				dns_ms: t_dns,
				tcp_ms: tcp_ms,
				tls_ms: tls_ms,
				ttfb_ms: t_ttfb,
				total_ms: t_tot
			};
		}
	}

	return { status: status, remote_ip: remote, quality: quality };
}

// Parse BusyBox or iputils ping output into { tx, rx, loss_pct, rtt_ms, rtt_min_ms, rtt_max_ms, jitter_ms }.
function parse_ping_output(text) {
	if (!text)
		return null;

	let rtts = [];
	let tx = null, rx = null, loss_pct = null;
	let s_min = null, s_avg = null, s_max = null;

	for (let line in split(text, '\n')) {
		let m_time = match(line, /time[=<]([0-9]+(\.[0-9]+)?)[ \t]*ms/i);
		if (m_time) {
			push(rtts, +m_time[1]);
			continue;
		}

		let m_pkt = match(line, /([0-9]+)[ \t]+packets transmitted,[ \t]+([0-9]+)[ \t]+(packets[ \t]+)?received/i);
		if (m_pkt) {
			tx = int(m_pkt[1], 10);
			rx = int(m_pkt[2], 10);
			let m_loss = match(line, /([0-9]+(\.[0-9]+)?)%[ \t]+packet loss/i);
			if (m_loss)
				loss_pct = round1(+m_loss[1]);
			else if (tx > 0)
				loss_pct = round1(((tx - rx) * 100.0) / tx);
			continue;
		}

		let m_rtt = match(line, /(round-trip|rtt)[ \t]+min\/avg\/max(\/mdev)?[ \t]*=[ \t]*([0-9.]+)\/([0-9.]+)\/([0-9.]+)/i);
		if (m_rtt) {
			s_min = round1(+m_rtt[3]);
			s_avg = round1(+m_rtt[4]);
			s_max = round1(+m_rtt[5]);
		}
	}

	if (tx == null && !length(rtts) && s_avg == null)
		return null;

	let rtt_min = s_min, rtt_avg = s_avg, rtt_max = s_max, jitter = null;

	if (length(rtts)) {
		let sum = 0.0, lo = rtts[0], hi = rtts[0];
		for (let i = 0; i < length(rtts); i++) {
			let v = rtts[i];
			sum = sum + v;
			if (v < lo) lo = v;
			if (v > hi) hi = v;
		}
		rtt_min = round1(lo);
		rtt_avg = round1(sum / length(rtts));
		rtt_max = round1(hi);

		if (length(rtts) >= 2) {
			let dsum = 0.0;
			for (let i = 1; i < length(rtts); i++) {
				let d = rtts[i] - rtts[i - 1];
				dsum = dsum + (d < 0 ? -d : d);
			}
			jitter = round1(dsum / (length(rtts) - 1));
		}
		else {
			jitter = 0.0;
		}
	}
	else if (rtt_min != null && rtt_max != null) {
		jitter = round1(rtt_max - rtt_min);
	}

	if (loss_pct == null && tx != null && tx > 0 && rx != null)
		loss_pct = round1(((tx - rx) * 100.0) / tx);

	return {
		tx: tx,
		rx: rx,
		loss_pct: loss_pct,
		rtt_ms: rtt_avg,
		rtt_min_ms: rtt_min,
		rtt_max_ms: rtt_max,
		jitter_ms: jitter
	};
}

// Compute rolling link quality statistics over a ping sample ring buffer:
// samples = [ { ok: bool, rtt_ms: number|null }, ... ]
function compute_ping_window(samples) {
	if (type(samples) != 'array' || !length(samples))
		return null;

	let n = length(samples);
	let ok_count = 0;
	let rtts = [];

	for (let s in samples) {
		if (!s)
			continue;
		if (s.ok) {
			ok_count = ok_count + 1;
			if (s.rtt_ms != null)
				push(rtts, +s.rtt_ms);
		}
	}

	let loss_pct = round1(((n - ok_count) * 100.0) / n);
	let rtt_avg = null, rtt_min = null, rtt_max = null, jitter = null;

	if (length(rtts)) {
		let sum = 0.0, lo = rtts[0], hi = rtts[0];
		for (let i = 0; i < length(rtts); i++) {
			let v = rtts[i];
			sum = sum + v;
			if (v < lo) lo = v;
			if (v > hi) hi = v;
		}
		rtt_avg = round1(sum / length(rtts));
		rtt_min = round1(lo);
		rtt_max = round1(hi);

		if (length(rtts) >= 2) {
			let dsum = 0.0;
			for (let i = 1; i < length(rtts); i++) {
				let d = rtts[i] - rtts[i - 1];
				dsum = dsum + (d < 0 ? -d : d);
			}
			jitter = round1(dsum / (length(rtts) - 1));
		}
		else {
			jitter = 0.0;
		}
	}

	return {
		samples: n,
		tx: n,
		rx: ok_count,
		loss_pct: loss_pct,
		rtt_ms: rtt_avg,
		rtt_min_ms: rtt_min,
		rtt_max_ms: rtt_max,
		jitter_ms: jitter
	};
}

// Coarse link quality grade: "good", "fair", "poor", or "unknown".
function grade_quality(q, cfg) {
	if (!q)
		return UNKNOWN;

	let rtt = (q.rtt_ms != null) ? +q.rtt_ms : ((q.tcp_ms != null) ? +q.tcp_ms : null);
	let jitter = (q.jitter_ms != null) ? +q.jitter_ms : null;
	let loss = (q.loss_pct != null) ? +q.loss_pct : null;

	if (rtt == null && loss == null)
		return UNKNOWN;

	let good_rtt    = (cfg && cfg.quality_good_rtt_ms != null)    ? cfg.quality_good_rtt_ms    : 100;
	let fair_rtt    = (cfg && cfg.quality_fair_rtt_ms != null)    ? cfg.quality_fair_rtt_ms    : 250;
	let good_jitter = (cfg && cfg.quality_good_jitter_ms != null) ? cfg.quality_good_jitter_ms : 30;
	let fair_jitter = (cfg && cfg.quality_fair_jitter_ms != null) ? cfg.quality_fair_jitter_ms : 80;
	let fair_loss   = (cfg && cfg.quality_fair_loss_pct != null)  ? cfg.quality_fair_loss_pct  : 5;

	if ((loss != null && loss >= fair_loss) ||
	    (rtt != null && rtt >= fair_rtt) ||
	    (jitter != null && jitter >= fair_jitter))
		return 'poor';

	if ((loss != null && loss > 0) ||
	    (rtt != null && rtt >= good_rtt) ||
	    (jitter != null && jitter >= good_jitter))
		return 'fair';

	return 'good';
}

// ---------------------------------------------------------------------------
// Per-method classifiers

function classify(spec, result) {
	let fam = family_of(result.remote_ip);
	if (fam == null && (spec.family == '4' || spec.family == '6'))
		fam = spec.family;

	let kind = (spec.type != null && spec.type != '')
		? spec.type
		: ((spec.url && lc(substr(spec.url, 0, 8)) == 'https://') ? 'https' : 'http');

	let out = {
		probe: spec.name,
		target: target_of(spec),
		scope: target_of(spec),
		kind: kind,
		state: UNKNOWN,
		reason: 'unknown',
		family: fam,
		portal_host: null,
		detail: null,
		quality: result.quality || null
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

	if (!spec.allow_private && is_private_ip(result.remote_ip)) {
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

	if (spec.accept_any_http) {
		if (status >= 100 && status <= 599) {
			out.state = FULL;
			out.reason = 'ok';
			out.detail = sprintf('HTTP %d', status);
			return out;
		}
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

	if (spec.is_addon && spec.status && status == int(spec.status)) {
		out.state = FULL;
		out.reason = 'ok';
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

function classify_ping(spec, result) {
	let fam = family_of(result.remote_ip);
	if (fam == null && (spec.family == '4' || spec.family == '6'))
		fam = spec.family;

	let out = {
		probe: spec.name,
		target: target_of(spec),
		scope: target_of(spec),
		kind: 'ping',
		state: UNKNOWN,
		reason: 'unknown',
		family: fam,
		portal_host: null,
		detail: null,
		quality: result.quality || null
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

	if (!spec.allow_private && is_private_ip(result.remote_ip)) {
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

function classify_tcp(spec, result) {
	let fam = family_of(result.remote_ip);
	if (fam == null && (spec.family == '4' || spec.family == '6'))
		fam = spec.family;

	let out = {
		probe: spec.name,
		target: target_of(spec),
		scope: target_of(spec),
		kind: 'tcp',
		state: UNKNOWN,
		reason: 'unknown',
		family: fam,
		portal_host: null,
		detail: null,
		quality: result.quality || null
	};

	if (result.exit == null) {
		out.state = UNKNOWN;
		out.reason = 'probe_broken';
		out.detail = 'tcp probe ended with no exit code';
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
			out.reason = 'connect';
		}
		out.detail = sprintf('curl exit %d', code);
		return out;
	}

	if (!spec.allow_private && is_private_ip(result.remote_ip)) {
		out.state = PORTAL;
		out.reason = 'portal_address';
		out.portal_host = result.remote_ip;
		out.detail = sprintf('connected to %s', result.remote_ip);
		return out;
	}

	out.state = FULL;
	out.reason = 'ok';
	return out;
}

// Classify one DNS probe, supporting race-based on-path poisoning detection
// (two or more conflicting UDP replies for the same transaction ID within the
// listen window), bogon/private IP detection, NXDOMAIN canaries, and static
// expect_cidr verification.
//
//   spec    { name, target, host, server, family, expect_cidr, expect_nxdomain }
//   result  { exit, replies: [ { rcode, ips: [...], rtt_ms } ], dns_ms, family }
function classify_dns(spec, result) {
	let replies = (result && type(result.replies) == 'array') ? result.replies : [];
	let fam = (result && result.family != null) ? result.family : null;
	if (fam == null) {
		for (let r in replies)
			if (r && type(r.ips) == 'array' && length(r.ips)) {
				fam = family_of(r.ips[0]);
				break;
			}
	}
	if (fam == null && (spec.family == '4' || spec.family == '6'))
		fam = spec.family;

	let dns_ms = (result && result.dns_ms != null) ? round1(+result.dns_ms) : null;
	if (dns_ms == null && length(replies) && replies[0] && replies[0].rtt_ms != null)
		dns_ms = round1(+replies[0].rtt_ms);

	let out = {
		probe: spec.name,
		target: target_of(spec),
		scope: target_of(spec),
		kind: 'dns',
		state: UNKNOWN,
		reason: 'unknown',
		family: fam,
		portal_host: null,
		detail: null,
		quality: dns_ms != null ? { dns_ms: dns_ms } : null
	};

	if (!result || result.exit == null) {
		out.state = UNKNOWN;
		out.reason = 'probe_broken';
		out.detail = 'dns probe ended with no exit code';
		return out;
	}

	let code = int(result.exit);
	if (code == 45) {
		out.state = UNKNOWN;
		out.reason = 'bind_failed';
		out.detail = 'could not bind dns socket to device';
		return out;
	}
	if (code == 127) {
		out.state = UNKNOWN;
		out.reason = 'probe_unsupported';
		out.detail = 'no dns probe transport available';
		return out;
	}
	if (code == 2 || code == 126 || code == 255) {
		out.state = UNKNOWN;
		out.reason = 'probe_broken';
		out.detail = sprintf('dns probe exit %d', code);
		return out;
	}
	if (code == 28 || !length(replies)) {
		out.state = LIMITED;
		out.reason = 'dns_timeout';
		out.detail = 'no DNS reply before timeout';
		return out;
	}

	// 1. Race-based injection check: two or more replies to the same txid whose
	//    answers or rcodes disagree prove an on-path injector (e.g. GFW) raced
	//    the legitimate resolver.
	let sigs = [];
	let seen_sig = {};
	let all_ips = [];

	for (let r in replies) {
		if (!r)
			continue;
		let ips = (type(r.ips) == 'array') ? r.ips : [];
		let norm = [];
		for (let ip in ips) {
			push(norm, ip);
			push(all_ips, ip);
		}
		sort(norm);
		let sig = sprintf('%d:%s', r.rcode != null ? int(r.rcode) : 0, join(',', norm));
		if (!exists(seen_sig, sig)) {
			seen_sig[sig] = true;
			push(sigs, { rcode: r.rcode != null ? int(r.rcode) : 0, ips: norm, text: length(norm) ? join(',', norm) : sprintf('RCODE %d', r.rcode != null ? int(r.rcode) : 0) });
		}
	}

	if (length(sigs) >= 2) {
		out.state = POISONED;
		out.reason = 'dns_poisoned_race';
		out.detail = sprintf('conflicting replies: %s vs %s', sigs[0].text, sigs[1].text);
		return out;
	}

	let first = sigs[0];

	// 2. Private / bogon / loopback answer for a public hostname.
	for (let ip in first.ips) {
		if (is_private_ip(ip)) {
			out.state = POISONED;
			out.reason = 'dns_poisoned_bogon';
			out.detail = sprintf('resolved to private/bogon %s', ip);
			return out;
		}
	}

	// 3. NXDOMAIN canary (catches ISP / portal NXDOMAIN hijacking).
	if (spec.expect_nxdomain) {
		if (length(first.ips)) {
			out.state = POISONED;
			out.reason = 'dns_poisoned_hijack';
			out.detail = sprintf('hijacked to %s', join(',', first.ips));
			return out;
		}
		if (first.rcode == 3) {
			out.state = FULL;
			out.reason = 'ok';
			out.detail = 'NXDOMAIN';
			return out;
		}
		out.state = LIMITED;
		out.reason = 'dns_failed';
		out.detail = sprintf('RCODE %d', first.rcode);
		return out;
	}

	if (first.rcode != 0 || !length(first.ips)) {
		out.state = LIMITED;
		out.reason = 'dns_failed';
		out.detail = first.rcode != 0 ? sprintf('RCODE %d', first.rcode) : 'empty DNS answer';
		return out;
	}

	// 4. Optional expected CIDR verification (static names like dns.google).
	if (type(spec.expect_cidr) == 'array' && length(spec.expect_cidr)) {
		for (let ip in first.ips) {
			let matched = false;
			for (let cidr in spec.expect_cidr) {
				if (ip_in_cidr(ip, cidr)) {
					matched = true;
					break;
				}
			}
			if (!matched) {
				out.state = POISONED;
				out.reason = 'dns_poisoned_mismatch';
				out.detail = sprintf('got %s, outside expected CIDRs', ip);
				return out;
			}
		}
	}

	out.state = FULL;
	out.reason = 'ok';
	out.detail = sprintf('resolved %s', first.ips[0]);
	return out;
}

// ---------------------------------------------------------------------------
// Target & uplink verdict aggregation (Model 2)

// Fold one target's methods into a single target state.
// Web probes (http + https) govern when present; otherwise dns/tcp/ping.
function target_web_state(methods) {
	if (!methods)
		return UNKNOWN;

	let web = [];
	if (methods.http && methods.http.state != UNKNOWN && methods.http.state != NONE)
		push(web, methods.http.state);
	if (methods.https && methods.https.state != UNKNOWN && methods.https.state != NONE)
		push(web, methods.https.state);

	if (length(web))
		return fold(web);

	let other = [];
	for (let k in [ 'dns', 'tcp', 'ping' ])
		if (methods[k] && methods[k].state != UNKNOWN && methods[k].state != NONE)
			push(other, methods[k].state);

	return length(other) ? fold(other) : UNKNOWN;
}

// Summarize a list of classified probe results into per-target method cells
// and the overall Model 2 uplink verdict:
//   - full:          global web ok AND DNS not poisoned
//   - filtered:      global web ok AND DNS poisoned
//   - chinamainland: global web not ok AND chinamainland web ok
//   - portal:        captive portal interception
//   - limited:       link works, internet does not
//   - unknown:       no measurement / cannot measure
//
// Also exports summarize_matrix() for direct unit testing.
function summarize_matrix(results) {
	let buckets = {};
	let cell_pick = {};
	let has_global = false, has_cn = false;
	let hard_portal = null;
	let dns_poison_hit = null;

	for (let r in results) {
		if (!r)
			continue;

		let tgt = (r.target != null && r.target != '') ? r.target
			: ((r.scope != null && r.scope != '') ? r.scope : 'global');
		let kd = (r.kind == 'https' || r.kind == 'dns' || r.kind == 'ping' || r.kind == 'tcp') ? r.kind : 'http';

		if (!exists(buckets, tgt))
			buckets[tgt] = {};
		if (!exists(buckets[tgt], kd))
			buckets[tgt][kd] = [];

		push(buckets[tgt][kd], r);

		if (tgt == 'global')
			has_global = true;
		else if (tgt == 'chinamainland')
			has_cn = true;

		if (r.state == PORTAL && (r.reason == 'portal_address' || r.reason == 'portal_auth') && hard_portal == null)
			hard_portal = r;

		if (kd == 'dns' && r.state == POISONED && dns_poison_hit == null)
			dns_poison_hit = r;
	}

	let targets = {};
	for (let tgt in buckets) {
		targets[tgt] = {};
		for (let kd in buckets[tgt]) {
			let list = buckets[tgt][kd];
			// For DNS, ANY poisoned result wins over clean replies on other
			// probes (e.g., dns.google ok + www.google.com GFW race poisoned =>
			// DNS is poisoned). For every other method, any-ok-wins fold applies.
			let st;
			if (kd == 'dns') {
				let any_poisoned = false;
				let states = [];
				for (let r in list) {
					if (r.state == POISONED)
						any_poisoned = true;
					push(states, r.state);
				}
				st = any_poisoned ? POISONED : fold(states);
			}
			else {
				let states = [];
				for (let r in list)
					push(states, r.state);
				st = fold(states);
			}

			let chosen = list[0];
			for (let r in list) {
				if (r.state == st) {
					chosen = r;
					break;
				}
			}

			targets[tgt][kd] = {
				state: st,
				reason: chosen.reason,
				detail: chosen.detail,
				portal_host: chosen.portal_host,
				family: chosen.family,
				quality: chosen.quality
			};
		}
	}

	let g_methods = targets.global || null;
	let cn_methods = targets.chinamainland || null;
	let g_web = target_web_state(g_methods);
	let cn_web = target_web_state(cn_methods);
	let g_dns_poisoned = (g_methods && g_methods.dns && g_methods.dns.state == POISONED) ? true : false;
	let cn_dns_poisoned = (cn_methods && cn_methods.dns && cn_methods.dns.state == POISONED) ? true : false;
	let dns_poisoned = (g_dns_poisoned || cn_dns_poisoned || dns_poison_hit != null);

	let overall, reason = 'no_probe', detail = null, portal_host = null;

	function pick_from(want_tgt, want_state) {
		for (let r in results) {
			if (!r)
				continue;
			let tgt = (r.target != null && r.target != '') ? r.target : (r.scope || 'global');
			if (want_tgt != null && tgt != want_tgt)
				continue;
			if (want_state != null && r.state != want_state)
				continue;
			reason = r.reason;
			detail = r.detail;
			if (r.portal_host != null)
				portal_host = r.portal_host;
			return true;
		}
		return false;
	}

	if (hard_portal != null) {
		overall = PORTAL;
		reason = hard_portal.reason;
		detail = hard_portal.detail;
		portal_host = hard_portal.portal_host;
	}
	else if (g_web == FULL) {
		if (g_dns_poisoned || dns_poison_hit != null) {
			overall = FILTERED;
			let p = (g_methods && g_methods.dns && g_methods.dns.state == POISONED) ? g_methods.dns : dns_poison_hit;
			reason = p.reason;
			detail = p.detail;
		}
		else {
			overall = FULL;
			pick_from('global', FULL);
		}
	}
	else if (!has_cn) {
		let states = [];
		for (let r in results)
			if (r)
				push(states, r.state);
		overall = (g_web != UNKNOWN) ? g_web : fold(states);
		if (!pick_from('global', overall))
			pick_from(null, overall);
	}
	else if (g_web == PORTAL && cn_web == PORTAL) {
		overall = PORTAL;
		pick_from('global', PORTAL);
	}
	else if (cn_web == FULL && has_global) {
		overall = CHINAMAINLAND;
		if (!pick_from('global', g_web))
			pick_from('global', null);
	}
	else if (cn_web == FULL && !has_global) {
		overall = CHINAMAINLAND;
		pick_from('chinamainland', FULL);
	}
	else {
		overall = fold([ g_web, cn_web ]);
		if (!pick_from(null, overall))
			pick_from(null, null);
	}

	return {
		state: overall,
		reason: reason,
		detail: detail,
		portal_host: portal_host,
		dns_poisoned: dns_poisoned,
		targets: targets
	};
}

// ---------------------------------------------------------------------------
// Debounce, cadence and jitter

function required_streak(state) {
	return state == PORTAL ? 2 : 1;
}

function settle(prev, incoming) {
	let cur = prev && prev.state ? prev.state : UNKNOWN;

	if (incoming == cur)
		return { state: cur, pending: null, count: 0, changed: false };

	let count = (prev && prev.pending == incoming) ? prev.count + 1 : 1;

	if (count >= required_streak(incoming))
		return { state: incoming, pending: null, count: 0, changed: true };

	return { state: cur, pending: incoming, count: count, changed: false };
}

function interval_for(state, streak, cfg) {
	let base, cap;

	if (state == UNKNOWN) {
		base = cfg.interval_unknown;
		cap = cfg.interval_unknown_max;
	}
	else if (state == LIMITED || state == POISONED) {
		base = cfg.interval_limited;
		cap = cfg.interval_limited_max;
	}
	else if (state == CHINAMAINLAND) {
		base = cfg.interval_chinamainland != null ? cfg.interval_chinamainland : cfg.interval_limited;
		cap = cfg.interval_chinamainland_max != null ? cfg.interval_chinamainland_max : cfg.interval_limited_max;
	}
	else if (state == FILTERED) {
		return cfg.interval_filtered != null ? cfg.interval_filtered : 0;
	}
	else if (state == PORTAL) {
		return cfg.interval_portal;
	}
	else if (state == FULL) {
		return cfg.interval_full != null ? cfg.interval_full : 0;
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
	POISONED: POISONED,
	LIMITED: LIMITED,
	CHINAMAINLAND: CHINAMAINLAND,
	FILTERED: FILTERED,
	FULL: FULL,
	ORDER: ORDER,
	METHODS: METHODS,
	SCOPES: SCOPES,
	KINDS: KINDS,
	CANNOT_MEASURE: CANNOT_MEASURE,

	cannot_measure: cannot_measure,
	rank: rank,
	fold: fold,
	family_of: family_of,
	is_private_ip: is_private_ip,
	is_valid_cidr: is_valid_cidr,
	ip_in_cidr: ip_in_cidr,
	parse_url: parse_url,
	check_probe: check_probe,
	dns_build_query: dns_build_query,
	dns_parse_response: dns_parse_response,
	parse_curl_meta: parse_curl_meta,
	parse_ping_output: parse_ping_output,
	compute_ping_window: compute_ping_window,
	grade_quality: grade_quality,
	classify: classify,
	classify_ping: classify_ping,
	classify_tcp: classify_tcp,
	classify_dns: classify_dns,
	target_web_state: target_web_state,
	summarize_matrix: summarize_matrix,
	required_streak: required_streak,
	settle: settle,
	interval_for: interval_for,
	jitter: jitter
};
