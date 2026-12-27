#!/usr/bin/ucode -R
// Exercises the classifier and the folds in files/classify.uc.
//
//   ucode -R tests/classify.uc
//
// Runs anywhere ucode does; it opens no file, forks nothing and needs no
// router. That is the reason classify.uc is a separate module at all -- the
// daemon around it can only be exercised on a device with a WAN, and the rules
// about what a router may claim regarding its own internet access are the part
// that has to be right.
//
// Several of these guard an answer that would be wrong in the expensive
// direction rather than merely imprecise:
//
//   exit 56    a reset in the middle of a response. limited, because the link
//              carried packets and the answer was destroyed on the way back.
//              Calling it unknown -- which is the fail-open value -- would have
//              every consumer read a link that was measured and found broken
//              as one nobody had looked at yet.
//   exit 45    curl could not bind to the uplink's device. That is this
//              package's own mechanism failing and says nothing about the
//              network, so it must fail open; the alternative is a router that
//              reports every uplink as limited because its curl is too old.
//   200 + wrong body      what most captive portals actually do. A probe that
//              accepted any 2xx would report full while sitting behind a hotel
//              login page.
//   private remote_ip     an interception that produces perfectly well-formed
//              HTTP. Only the address it came from gives it away.

let dir = sourcepath(0, true);
if (!dir)
	dir = '.';

// The module under test is the one in files/, not an installed copy. On a
// developer's machine there is no installed copy; on a router there might be an
// older one, and a test that silently exercised it would be worse than no test.
unshift(REQUIRE_SEARCH_PATH, dir + '/../files/*.uc');

let cl = require('classify');

let fail = 0;

function chk(what, got, want) {
	if (got == want) {
		printf("  ok   %s\n", what);
	}
	else {
		printf("  FAIL %s: got '%s' want '%s'\n", what, got, want);
		fail = fail + 1;
	}
}

// A probe spec, with the shipped Firefox one as the default shape. The status
// is null, which is what the daemon passes for a probe that sets none.
function spec(over) {
	let s = {
		name: 'test',
		url: 'http://detectportal.firefox.com/success.txt',
		expect: 'success',
		status: null,
		family: 'any'
	};

	for (let k in over)
		s[k] = over[k];

	return s;
}

// A probe result, with a good answer from a public address as the default
// shape. The address is from a documentation range.
function result(over) {
	let r = { exit: 0, status: 200, remote_ip: '198.51.100.7', body: 'success\n', location: null };

	for (let k in over)
		r[k] = over[k];

	return r;
}

// The body match is a substring match. Apple puts its word in a small HTML
// document and Microsoft appends a CRLF, so an equality test would report the
// working endpoints of the vendors as captive portals.
function test_body_check() {
	print("classify: the happy path and the body check\n");
	let v = cl.classify(spec({}), result({}));
	chk('2xx with the expected body is full', v.state, cl.FULL);
	chk('and its reason is ok', v.reason, 'ok');
	chk('and the family comes from the address reached', v.family, '4');

	v = cl.classify(spec({ expect: 'Success' }),
			result({ body: '<HTML><HEAD><TITLE>Success</TITLE></HEAD><BODY>Success</BODY></HTML>\n' }));
	chk('the body match is a substring match', v.state, cl.FULL);

	v = cl.classify(spec({}), result({ body: '<html>Please log in to continue</html>' }));
	chk('2xx with the wrong body is portal', v.state, cl.PORTAL);
	chk('and its reason names the body', v.reason, 'portal_body');

	v = cl.classify(spec({}), result({ body: null }));
	chk('2xx with no body at all is portal', v.state, cl.PORTAL);
}

test_body_check();

function test_status_probes() {
	print("classify: probes that check a status instead of a body\n");
	let s = spec({ expect: null, status: 204, url: 'http://probe.example/generate_204' });

	let v = cl.classify(s, result({ status: 204, body: null }));
	chk('204 where 204 was asked for is full', v.state, cl.FULL);

	v = cl.classify(s, result({ status: 200, body: 'hello' }));
	chk('200 where 204 was asked for is portal', v.state, cl.PORTAL);
}

test_status_probes();

// The decisive case is the private peer address: everything about that
// response is correct except where it came from.
function test_interception() {
	print("classify: interception\n");
	let v = cl.classify(spec({}), result({ status: 302, body: null, location: 'http://10.0.0.1/login?url=x' }));
	chk('a redirect is portal', v.state, cl.PORTAL);
	chk('and the reason says so', v.reason, 'portal_redirect');
	chk('and the portal host comes from the Location', v.portal_host, '10.0.0.1');

	v = cl.classify(spec({}), result({ status: 302, body: null, location: '/login' }));
	chk('a relative Location leaves the portal host unset', v.portal_host, null);

	v = cl.classify(spec({}), result({ status: 511, body: null }));
	chk('511 is portal', v.state, cl.PORTAL);
	chk('and is distinguished from a redirect', v.reason, 'portal_auth');

	v = cl.classify(spec({}), result({ status: 200, body: 'success\n', remote_ip: '192.168.1.1' }));
	chk('a private peer address outranks a perfect response', v.state, cl.PORTAL);
	chk('and the reason names the address', v.reason, 'portal_address');
	chk('and the interceptor is reported as the portal host', v.portal_host, '192.168.1.1');

	v = cl.classify(spec({}), result({ remote_ip: '::ffff:192.168.1.1' }));
	chk('a v4-mapped private address is caught too', v.state, cl.PORTAL);
}

test_interception();

function test_measured_failures() {
	print("classify: failures that are measurements\n");
	let v = cl.classify(spec({}), result({ exit: 56, status: 0, remote_ip: null, body: null }));
	chk('curl exit 56 is limited, not unknown', v.state, cl.LIMITED);
	chk('and is reported as a reset', v.reason, 'reset');

	v = cl.classify(spec({}), result({ exit: 6, status: 0, remote_ip: null, body: null }));
	chk('a DNS failure is limited', v.state, cl.LIMITED);
	chk('and says dns', v.reason, 'dns');
	chk('and is attributed to no family, having reached no address', v.family, null);

	v = cl.classify(spec({ family: '6' }), result({ exit: 6, status: 0, remote_ip: null, body: null }));
	chk('unless the probe pinned one', v.family, '6');

	v = cl.classify(spec({}), result({ exit: 28, status: 0, remote_ip: null, body: null }));
	chk('a timeout is limited', v.state, cl.LIMITED);

	v = cl.classify(spec({}), result({ exit: 35, status: 0, remote_ip: null, body: null }));
	chk('a TLS failure is limited', v.reason, 'tls');

	v = cl.classify(spec({}), result({ exit: 99, status: 0, remote_ip: null, body: null }));
	chk('an unlisted curl failure is still limited', v.state, cl.LIMITED);

	v = cl.classify(spec({}), result({ status: 503, body: 'gateway error' }));
	chk('a 5xx is the vendor having a bad day, not a portal', v.state, cl.LIMITED);
	chk('and is reported as an http error', v.reason, 'http_error');
}

test_measured_failures();

function test_local_faults() {
	print("classify: local faults fail open\n");
	let v = cl.classify(spec({}), result({ exit: 127, status: 0, remote_ip: null, body: null }));
	chk('a missing curl is unknown', v.state, cl.UNKNOWN);
	chk('and says which', v.reason, 'curl_missing');

	v = cl.classify(spec({}), result({ exit: 45, status: 0, remote_ip: null, body: null }));
	chk('a failed bind to the uplink device is unknown', v.state, cl.UNKNOWN);

	v = cl.classify(spec({}), result({ exit: 3, status: 0, remote_ip: null, body: null }));
	chk('a malformed URL does not blame the network', v.state, cl.UNKNOWN);

	v = cl.classify(spec({}), result({ exit: 0, status: 0, remote_ip: '198.51.100.7', body: null }));
	chk('curl succeeding with no readable status is unknown', v.state, cl.UNKNOWN);

	v = cl.classify(spec({}), result({ exit: 0, status: null, remote_ip: '198.51.100.7', body: null }));
	chk('and so is curl succeeding with no status at all', v.state, cl.UNKNOWN);
	chk('with the same reason', v.reason, 'no_status');

	v = cl.classify(spec({}), result({ exit: 126, status: null, remote_ip: null, body: null }));
	chk('a curl file that the shell cannot execute is unknown', v.state, cl.UNKNOWN);

	v = cl.classify(spec({}), result({ exit: 255, status: null, remote_ip: null, body: null }));
	chk('a child that could not start curl is unknown', v.state, cl.UNKNOWN);

	v = cl.classify(spec({}), result({ exit: null, status: null, remote_ip: null, body: null }));
	chk('a result with no exit code is unknown', v.state, cl.UNKNOWN);
	chk('with the reason probe_broken', v.reason, 'probe_broken');
	chk('and is not read as a success', v.reason != 'ok' && v.reason != 'no_status', true);
}

test_local_faults();

// The eleven reasons that release a consumer which waits for full, as that
// consumer has them: it keeps its own copy of the words, so each word is
// written out here and is not read from the module under test.
const CANNOT_MEASURE = [
	'bind_failed',
	'curl_missing',
	'no_probe',
	'no_status',
	'probe_broken',
	'probe_no_memory',
	'probe_read_failed',
	'probe_stalled',
	'probe_unsupported',
	'probe_url_malformed',
	'probe_write_failed'
];

// The curl exit codes that are local faults, each with the reason it is
// published under.
const LOCAL_FAULTS = [
	[ 1, 'probe_unsupported' ],
	[ 2, 'probe_broken' ],
	[ 3, 'probe_url_malformed' ],
	[ 4, 'probe_unsupported' ],
	[ 23, 'probe_write_failed' ],
	[ 26, 'probe_read_failed' ],
	[ 27, 'probe_no_memory' ],
	[ 45, 'bind_failed' ],
	[ 126, 'probe_broken' ],
	[ 127, 'curl_missing' ],
	[ 255, 'probe_broken' ]
];

function failed(code) {
	return cl.classify(spec({}), result({ exit: code, status: null, remote_ip: null, body: null }));
}

// The list a waiting consumer matches on. Every local fault has to be in it,
// or that consumer waits for a verdict that will never come; and no measured
// result may be in it, or that consumer proceeds on a link that was measured
// and found broken. The words are a published contract, so the list and the
// reason of each local fault are compared with literal text.
function test_cannot_measure() {
	print("cannot_measure: the reasons that mean no verdict will come\n");

	chk('the list is the eleven published words',
	    join(',', sort(slice(cl.CANNOT_MEASURE))), join(',', CANNOT_MEASURE));

	for (let word in CANNOT_MEASURE)
		chk(sprintf('%s is in the list', word), cl.cannot_measure(word), true);

	let local = [];

	for (let pair in LOCAL_FAULTS) {
		let v = failed(pair[0]);

		push(local, pair[0]);
		chk(sprintf('curl exit %d is unknown', pair[0]), v.state, cl.UNKNOWN);
		chk(sprintf('with the reason %s', pair[1]), v.reason, pair[1]);
	}

	let unknown = [];
	let mixed = [];

	for (let code = 1; code <= 255; code++) {
		let v = failed(code);

		if (v.state == cl.UNKNOWN)
			push(unknown, code);
		if (cl.cannot_measure(v.reason) != (v.state == cl.UNKNOWN))
			push(mixed, code);
	}

	chk('no other exit code is unknown', join(',', unknown), join(',', local));
	chk('a reason of the list comes with unknown and with no other state, for every exit code',
	    join(',', mixed), '');

	let v = cl.classify(spec({}), result({ exit: 0, status: 0, remote_ip: '198.51.100.7', body: null }));
	chk('an unreadable status has the reason no_status', v.reason, 'no_status');

	v = cl.classify(spec({}), result({ exit: null, status: null, remote_ip: null, body: null }));
	chk('a result with no exit code has the reason probe_broken', v.reason, 'probe_broken');

	for (let code in [ 5, 6, 7, 28, 35, 47, 52, 55, 56, 58, 59, 60, 63, 77, 91, 99 ]) {
		let m = failed(code);
		chk(sprintf('curl exit %d is a measurement', code), m.state != cl.UNKNOWN, true);
		chk(sprintf('and its reason %s is not in the list', m.reason), cl.cannot_measure(m.reason), false);
	}

	v = failed(63);
	chk('a body over the size cap is portal', v.state, cl.PORTAL);
	chk('and says so', v.reason, 'portal_oversized');

	v = failed(99);
	chk('an unlisted curl failure is named probe_failed', v.reason, 'probe_failed');

	for (let r in [ 'startup', 'interface_up', 'device_changed', 'route_changed', 'no_uplink',
			'interface_down', 'no_device', 'no_default_route' ])
		chk(sprintf('%s is not in the list', r), cl.cannot_measure(r), false);

	chk('ok is not in the list', cl.cannot_measure('ok'), false);
	chk('nothing at all is not in the list', cl.cannot_measure(null), false);
}

test_cannot_measure();

// none wins only when there is nothing else, so a router with one uplink that
// is still coming up does not announce that it has no internet.
function test_fold() {
	print("fold: any-ok-wins\n");
	chk('one full carries the whole', cl.fold([ cl.LIMITED, cl.FULL, cl.PORTAL ]), cl.FULL);
	chk('portal outranks limited', cl.fold([ cl.LIMITED, cl.PORTAL ]), cl.PORTAL);
	chk('limited outranks unknown', cl.fold([ cl.UNKNOWN, cl.LIMITED ]), cl.LIMITED);
	chk('unknown outranks none', cl.fold([ cl.NONE, cl.UNKNOWN ]), cl.UNKNOWN);
	chk('all none is none', cl.fold([ cl.NONE, cl.NONE ]), cl.NONE);
	chk('nothing at all is unknown', cl.fold([]), cl.UNKNOWN);
	chk('an unrecognised state can never win', cl.fold([ 'wonderful', cl.LIMITED ]), cl.LIMITED);
}

test_fold();

function test_private_addresses() {
	print("is_private_ip\n");
	chk('10/8', cl.is_private_ip('10.1.2.3'), true);
	chk('172.16/12 lower edge', cl.is_private_ip('172.16.0.1'), true);
	chk('172.31 upper edge', cl.is_private_ip('172.31.255.254'), true);
	chk('172.15 is public', cl.is_private_ip('172.15.0.1'), false);
	chk('172.32 is public', cl.is_private_ip('172.32.0.1'), false);
	chk('192.168/16', cl.is_private_ip('192.168.0.1'), true);
	chk('carrier-grade NAT', cl.is_private_ip('100.64.0.1'), true);
	chk('100.128 is public', cl.is_private_ip('100.128.0.1'), false);
	chk('link-local v4', cl.is_private_ip('169.254.1.1'), true);
	chk('a public v4 address', cl.is_private_ip('198.51.100.7'), false);
	chk('unique-local v6', cl.is_private_ip('fd00::1'), true);
	chk('link-local v6', cl.is_private_ip('fe80::1'), true);
	chk('fec0 is not link-local', cl.is_private_ip('fec0::1'), false);
	chk('a public v6 address', cl.is_private_ip('2001:db8::1'), false);
	chk('nothing at all', cl.is_private_ip(null), false);
}

test_private_addresses();

function test_parse_url() {
	print("parse_url\n");
	let u = cl.parse_url('http://detectportal.firefox.com/success.txt');
	chk('host', u.host, 'detectportal.firefox.com');
	chk('default port', u.port, 80);

	u = cl.parse_url('http://example.com:8080/x?y=1#z');
	chk('explicit port', u.port, 8080);
	chk('host without the path', u.host, 'example.com');

	u = cl.parse_url('https://example.com/');
	chk('https default port', u.port, 443);

	u = cl.parse_url('http://[2001:db8::1]:8080/x');
	chk('bracketed v6 host', u.host, '2001:db8::1');
	chk('bracketed v6 port', u.port, 8080);

	chk('a scheme this cannot probe is refused', cl.parse_url('ftp://example.com/'), null);
	chk('a bare host is refused', cl.parse_url('example.com'), null);
	chk('nothing is refused', cl.parse_url(''), null);
}

test_parse_url();

// The most important refusal is the probe with neither test: it would report
// full against a portal that answers 200 with its own login page, which is
// what most portals do.
function test_check_probe() {
	print("check_probe\n");
	chk('neither expect nor status is refused',
	    cl.check_probe({ url: 'http://x.example/', expect: null, status: null, family: 'any' }) != null, true);
	chk('an expect alone is enough',
	    cl.check_probe({ url: 'http://x.example/', expect: 'ok', status: null, family: 'any' }), null);
	chk('a status alone is enough',
	    cl.check_probe({ url: 'http://x.example/', expect: null, status: 204, family: 'any' }), null);
	chk('both together are accepted',
	    cl.check_probe({ url: 'http://x.example/', expect: 'ok', status: 200, family: 'any' }), null);
	chk('the highest status that can be asked for is 299',
	    cl.check_probe({ url: 'http://x.example/', expect: null, status: 299, family: 'any' }), null);
	chk('a redirect status is refused, because a redirect is read as a portal',
	    cl.check_probe({ url: 'http://x.example/', expect: null, status: 302, family: 'any' }) != null, true);
	chk('a status below 200 is refused',
	    cl.check_probe({ url: 'http://x.example/', expect: null, status: 199, family: 'any' }) != null, true);
	chk('a status of 0 is refused where an expect is set too',
	    cl.check_probe({ url: 'http://x.example/', expect: 'ok', status: 0, family: 'any' }) != null, true);
	chk('an error status is refused',
	    cl.check_probe({ url: 'http://x.example/', expect: 'ok', status: 503, family: 'any' }) != null, true);
	chk('a bad family is refused',
	    cl.check_probe({ url: 'http://x.example/', expect: 'ok', status: null, family: '5' }) != null, true);
	chk('no url is refused',
	    cl.check_probe({ url: null, expect: 'ok', status: null, family: 'any' }) != null, true);
	chk('a chinamainland http probe is accepted',
	    cl.check_probe({ scope: 'chinamainland', type: 'http', url: 'http://x.example/204', expect: null, status: 204, family: 'any' }), null);
	chk('an https probe is accepted',
	    cl.check_probe({ scope: 'global', type: 'https', url: 'https://x.example/204', expect: null, status: 204, family: 'any' }), null);
	chk('a ping probe with host is accepted without url',
	    cl.check_probe({ scope: 'chinamainland', type: 'ping', host: '223.5.5.5', family: '4' }), null);
	chk('a ping probe without host is refused',
	    cl.check_probe({ scope: 'global', type: 'ping', host: null, family: '4' }) != null, true);
	chk('an unknown scope is refused',
	    cl.check_probe({ target: 'bad name!', type: 'http', url: 'http://x.example/', expect: 'ok', status: null, family: 'any' }) != null, true);
	chk('a mismatched type and url scheme is refused',
	    cl.check_probe({ scope: 'global', type: 'https', url: 'http://x.example/', expect: 'ok', status: null, family: 'any' }) != null, true);
	chk('a dns probe with host and expect_cidr is accepted',
	    cl.check_probe({ target: 'global', type: 'dns', host: 'dns.google', server: '8.8.8.8', expect_cidr: [ '8.8.8.8/32', '8.8.4.4/32' ], family: '4' }), null);
	chk('a dns probe with bad cidr is refused',
	    cl.check_probe({ target: 'global', type: 'dns', host: 'dns.google', expect_cidr: [ 'not-a-cidr' ], family: '4' }) != null, true);
	chk('a tcp probe with host and port is accepted',
	    cl.check_probe({ target: 'global', type: 'tcp', host: '1.1.1.1', port: 443, family: '4' }), null);
	chk('a tcp probe without port is refused',
	    cl.check_probe({ target: 'global', type: 'tcp', host: '1.1.1.1', family: '4' }) != null, true);
	chk('an addon https probe with accept_any_http is accepted',
	    cl.check_probe({ type: 'https', url: 'https://198.51.100.10:443/', accept_any_http: true, family: '4' }, true), null);
	chk('a built-in https probe cannot use accept_any_http without expect or status',
	    cl.check_probe({ target: 'global', type: 'https', url: 'https://x.example/', accept_any_http: true, family: 'any' }, false) != null, true);
}

test_check_probe();

function test_ping_and_matrix() {
	print("classify_ping and summarize_matrix\n");

	let ps = { name: 'p1', scope: 'chinamainland', type: 'ping', host: '223.5.5.5', family: '4' };
	let pv = cl.classify_ping(ps, { exit: 0, remote_ip: '223.5.5.5' });
	chk('ping exit 0 is full', pv.state, cl.FULL);
	chk('ping keeps scope', pv.scope, 'chinamainland');
	chk('ping keeps kind', pv.kind, 'ping');

	pv = cl.classify_ping(ps, { exit: 1, remote_ip: '223.5.5.5' });
	chk('ping exit 1 is limited', pv.state, cl.LIMITED);
	chk('ping exit 1 reason is ping_failed', pv.reason, 'ping_failed');

	pv = cl.classify_ping(ps, { exit: 0, remote_ip: '192.168.1.1' });
	chk('ping to private ip is portal_address', pv.state, cl.PORTAL);
	chk('ping private ip reason', pv.reason, 'portal_address');

	pv = cl.classify_ping(ps, { exit: 127, remote_ip: null });
	chk('missing ping binary fails open as unknown', pv.state, cl.UNKNOWN);
	chk('missing ping reason is in cannot_measure', cl.cannot_measure(pv.reason), true);

	// Scenario: China mainland OK, global HTTP/HTTPS/ping all broken -> chinamainland
	let s1 = cl.summarize_matrix([
		{ scope: 'global', kind: 'http', state: cl.LIMITED, reason: 'timeout', detail: 'curl exit 28', portal_host: null },
		{ scope: 'global', kind: 'https', state: cl.LIMITED, reason: 'timeout', detail: 'curl exit 28', portal_host: null },
		{ scope: 'global', kind: 'ping', state: cl.LIMITED, reason: 'ping_failed', detail: 'ping exit 1', portal_host: null },
		{ scope: 'chinamainland', kind: 'http', state: cl.FULL, reason: 'ok', detail: null, portal_host: null },
		{ scope: 'chinamainland', kind: 'https', state: cl.FULL, reason: 'ok', detail: null, portal_host: null },
		{ scope: 'chinamainland', kind: 'ping', state: cl.FULL, reason: 'ok', detail: null, portal_host: null }
	]);
	chk('CN ok + global dead -> chinamainland', s1.state, cl.CHINAMAINLAND);
	chk('chinamainland keeps global failure reason', s1.reason, 'timeout');
	chk('targets global.http is limited', s1.targets.global.http.state, cl.LIMITED);
	chk('targets chinamainland.https is full', s1.targets.chinamainland.https.state, cl.FULL);

	// Scenario: global HTTP blocked, global HTTPS works -> full (targets still shows http=limited)
	let s2 = cl.summarize_matrix([
		{ scope: 'global', kind: 'http', state: cl.LIMITED, reason: 'reset', detail: null, portal_host: null },
		{ scope: 'global', kind: 'https', state: cl.FULL, reason: 'ok', detail: null, portal_host: null },
		{ scope: 'global', kind: 'ping', state: cl.LIMITED, reason: 'ping_failed', detail: null, portal_host: null },
		{ scope: 'chinamainland', kind: 'http', state: cl.FULL, reason: 'ok', detail: null, portal_host: null },
		{ scope: 'chinamainland', kind: 'https', state: cl.FULL, reason: 'ok', detail: null, portal_host: null },
		{ scope: 'chinamainland', kind: 'ping', state: cl.FULL, reason: 'ok', detail: null, portal_host: null }
	]);
	chk('global HTTPS ok carries overall to full', s2.state, cl.FULL);
	chk('targets preserves global.http=limited', s2.targets.global.http.state, cl.LIMITED);
	chk('targets preserves global.https=full', s2.targets.global.https.state, cl.FULL);

	// Scenario: captive portal allowing ICMP ping -> still portal, never full
	let s3 = cl.summarize_matrix([
		{ scope: 'global', kind: 'http', state: cl.PORTAL, reason: 'portal_redirect', detail: 'HTTP 302', portal_host: '10.0.0.1' },
		{ scope: 'global', kind: 'https', state: cl.LIMITED, reason: 'tls', detail: null, portal_host: null },
		{ scope: 'global', kind: 'ping', state: cl.FULL, reason: 'ok', detail: null, portal_host: null },
		{ scope: 'chinamainland', kind: 'http', state: cl.PORTAL, reason: 'portal_redirect', detail: 'HTTP 302', portal_host: '10.0.0.1' },
		{ scope: 'chinamainland', kind: 'https', state: cl.LIMITED, reason: 'tls', detail: null, portal_host: null },
		{ scope: 'chinamainland', kind: 'ping', state: cl.FULL, reason: 'ok', detail: null, portal_host: null }
	]);
	chk('portal with open ICMP stays portal', s3.state, cl.PORTAL);
	chk('portal keeps portal_host', s3.portal_host, '10.0.0.1');

	// Scenario: CN ok + global ping ok + global HTTP/HTTPS dead -> chinamainland (ping alone is not global full)
	let s4 = cl.summarize_matrix([
		{ scope: 'global', kind: 'http', state: cl.LIMITED, reason: 'timeout', detail: null, portal_host: null },
		{ scope: 'global', kind: 'https', state: cl.LIMITED, reason: 'timeout', detail: null, portal_host: null },
		{ scope: 'global', kind: 'ping', state: cl.FULL, reason: 'ok', detail: null, portal_host: null },
		{ scope: 'chinamainland', kind: 'http', state: cl.FULL, reason: 'ok', detail: null, portal_host: null }
	]);
	chk('global ping alone does not promote chinamainland to full', s4.state, cl.CHINAMAINLAND);
	chk('targets records global.ping=full concretely', s4.targets.global.ping.state, cl.FULL);

	// Scenario (Model 2): global HTTPS ok + global DNS poisoned -> filtered
	let s5 = cl.summarize_matrix([
		{ target: 'global', kind: 'https', state: cl.FULL, reason: 'ok', detail: null, portal_host: null },
		{ target: 'global', kind: 'dns', state: cl.FULL, reason: 'ok', detail: 'resolved 8.8.8.8', portal_host: null },
		{ target: 'global', kind: 'dns', state: cl.POISONED, reason: 'dns_poisoned_race', detail: 'conflicting replies: 31.13.73.1 vs 142.250.190.4', portal_host: null },
		{ target: 'chinamainland', kind: 'https', state: cl.FULL, reason: 'ok', detail: null, portal_host: null }
	]);
	chk('global web ok + dns poisoned -> filtered', s5.state, cl.FILTERED);
	chk('filtered flags dns_poisoned', s5.dns_poisoned, true);
	chk('filtered keeps dns poison reason', s5.reason, 'dns_poisoned_race');
	chk('dns cell poisoned outranks clean dns probe', s5.targets.global.dns.state, cl.POISONED);

	// Scenario: fold ordering places full > filtered > chinamainland > portal > poisoned > limited
	chk('full outranks filtered', cl.fold([ cl.FILTERED, cl.FULL ]), cl.FULL);
	chk('filtered outranks chinamainland', cl.fold([ cl.CHINAMAINLAND, cl.FILTERED ]), cl.FILTERED);
	chk('chinamainland outranks portal and limited', cl.fold([ cl.LIMITED, cl.PORTAL, cl.CHINAMAINLAND ]), cl.CHINAMAINLAND);
}

test_ping_and_matrix();

function raw_bytes(arr) {
	let hex = '';
	for (let b in arr)
		hex = hex + sprintf('%02x', b & 0xff);
	return hexdec(hex);
}

function make_dns_reply(txid, host, rcode, ip_bytes_list) {
	let q = cl.dns_build_query(host, 'A', txid);
	// Replace flags (bytes 2..3) with QR=1, RD=1, RA=1, rcode; ANCOUNT = length(ip_bytes_list)
	let an = length(ip_bytes_list);
	let hdr = raw_bytes([
		(txid >> 8) & 0xff, txid & 0xff,
		0x81, 0x80 | (rcode & 0x0f),
		0x00, 0x01,
		(an >> 8) & 0xff, an & 0xff,
		0x00, 0x00,
		0x00, 0x00
	]);
	let pkt = hdr + substr(q, 12);
	for (let b in ip_bytes_list) {
		// Pointer 0xc00c to question name, TYPE=A (1), CLASS=IN (1), TTL=60, RDLEN=4
		pkt = pkt + raw_bytes([ 0xc0, 0x0c, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00, 0x00, 0x3c, 0x00, 0x04, b[0], b[1], b[2], b[3] ]);
	}
	return pkt;
}

function test_dns_codec_and_poisoning() {
	print("dns codec and classify_dns\n");

	let q = cl.dns_build_query('www.google.com', 'A', 0x4242);
	chk('dns query builds non-empty packet', length(q) > 12, true);

	let r1 = make_dns_reply(0x4242, 'www.google.com', 0, [ [ 31, 13, 73, 1 ] ]);
	let r2 = make_dns_reply(0x4242, 'www.google.com', 0, [ [ 142, 250, 190, 4 ] ]);
	let p1 = cl.dns_parse_response(r1, 0x4242, 'A');
	let p2 = cl.dns_parse_response(r2, 0x4242, 'A');

	chk('dns response 1 parsed', p1 != null && join(',', p1.ips), '31.13.73.1');
	chk('dns response 2 parsed', p2 != null && join(',', p2.ips), '142.250.190.4');
	chk('wrong txid is rejected', cl.dns_parse_response(r1, 0x9999, 'A'), null);

	let dspec = { name: 'gfw', target: 'global', type: 'dns', host: 'www.google.com', server: '8.8.8.8', family: '4' };
	let dv = cl.classify_dns(dspec, { exit: 0, replies: [ p1, p2 ], dns_ms: 14, family: '4' });
	chk('two conflicting replies for same txid -> poisoned', dv.state, cl.POISONED);
	chk('with reason dns_poisoned_race', dv.reason, 'dns_poisoned_race');

	// Duplicate identical reply is not poisoned
	dv = cl.classify_dns(dspec, { exit: 0, replies: [ p2, p2 ], dns_ms: 40, family: '4' });
	chk('duplicate identical reply is full', dv.state, cl.FULL);

	// Private/bogon answer -> poisoned
	let rbog = make_dns_reply(0x4242, 'www.google.com', 0, [ [ 127, 0, 0, 1 ] ]);
	dv = cl.classify_dns(dspec, { exit: 0, replies: [ cl.dns_parse_response(rbog, 0x4242, 'A') ], dns_ms: 5, family: '4' });
	chk('loopback reply is poisoned', dv.state, cl.POISONED);
	chk('with reason dns_poisoned_bogon', dv.reason, 'dns_poisoned_bogon');

	// NXDOMAIN canary
	let nxspec = { name: 'nx', target: 'global', type: 'dns', host: 'probe.invalid', expect_nxdomain: true, family: '4' };
	let rnx = make_dns_reply(0x4242, 'probe.invalid', 3, []);
	dv = cl.classify_dns(nxspec, { exit: 0, replies: [ cl.dns_parse_response(rnx, 0x4242, 'A') ], dns_ms: 10, family: '4' });
	chk('NXDOMAIN on canary is full', dv.state, cl.FULL);

	let rhijack = make_dns_reply(0x4242, 'probe.invalid', 0, [ [ 198, 51, 100, 99 ] ]);
	dv = cl.classify_dns(nxspec, { exit: 0, replies: [ cl.dns_parse_response(rhijack, 0x4242, 'A') ], dns_ms: 10, family: '4' });
	chk('IP answer on NXDOMAIN canary is poisoned', dv.state, cl.POISONED);
	chk('with reason dns_poisoned_hijack', dv.reason, 'dns_poisoned_hijack');

	// Static CIDR check
	let cspec = { name: 'dg', target: 'global', type: 'dns', host: 'dns.google', expect_cidr: [ '8.8.8.8/32', '8.8.4.4/32' ], family: '4' };
	let rgood = make_dns_reply(0x4242, 'dns.google', 0, [ [ 8, 8, 8, 8 ] ]);
	dv = cl.classify_dns(cspec, { exit: 0, replies: [ cl.dns_parse_response(rgood, 0x4242, 'A') ], dns_ms: 8, family: '4' });
	chk('matching CIDR is full', dv.state, cl.FULL);

	dv = cl.classify_dns(cspec, { exit: 0, replies: [ p1 ], dns_ms: 8, family: '4' });
	chk('IP outside expect_cidr is poisoned', dv.state, cl.POISONED);
	chk('with reason dns_poisoned_mismatch', dv.reason, 'dns_poisoned_mismatch');

	chk('ip_in_cidr v4 match', cl.ip_in_cidr('142.250.190.4', '142.250.0.0/15'), true);
	chk('ip_in_cidr v4 miss', cl.ip_in_cidr('31.13.73.1', '142.250.0.0/15'), false);
	chk('ip_in_cidr v6 match', cl.ip_in_cidr('2001:4860:4860::8888', '2001:4860:4860::/48'), true);
}

test_dns_codec_and_poisoning();

function test_quality_parsers() {
	print("quality parsers and grading\n");

	let cm = cl.parse_curl_meta('200 198.51.100.7 0.005000 0.025000 0.065000 0.095000 0.100000', true);
	chk('curl meta status', cm.status, 200);
	chk('curl meta dns_ms', cm.quality.dns_ms, 5);
	chk('curl meta tcp_ms', cm.quality.tcp_ms, 20);
	chk('curl meta tls_ms', cm.quality.tls_ms, 40);
	chk('curl meta ttfb_ms', cm.quality.ttfb_ms, 95);

	let po = cl.parse_ping_output(
		"PING 1.1.1.1 (1.1.1.1): 56 data bytes\n" +
		"64 bytes from 1.1.1.1: seq=0 ttl=57 time=10.0 ms\n" +
		"64 bytes from 1.1.1.1: seq=1 ttl=57 time=14.0 ms\n" +
		"64 bytes from 1.1.1.1: seq=2 ttl=57 time=12.0 ms\n" +
		"--- 1.1.1.1 ping statistics ---\n" +
		"3 packets transmitted, 3 packets received, 0% packet loss\n" +
		"round-trip min/avg/max = 10.0/12.0/14.0 ms\n"
	);
	chk('ping parsed tx', po.tx, 3);
	chk('ping parsed rx', po.rx, 3);
	chk('ping parsed loss', po.loss_pct, 0);
	chk('ping parsed avg rtt', po.rtt_ms, 12);
	chk('ping parsed jitter (mean |d|)', po.jitter_ms, 3);

	let w = cl.compute_ping_window([
		{ ok: true, rtt_ms: 10 },
		{ ok: true, rtt_ms: 20 },
		{ ok: false, rtt_ms: null },
		{ ok: true, rtt_ms: 16 }
	]);
	chk('window loss_pct', w.loss_pct, 25);
	chk('window avg rtt', w.rtt_ms, 15.3);
	chk('window grade with 25% loss is poor', cl.grade_quality(w, null), 'poor');
	chk('good quality grade', cl.grade_quality({ rtt_ms: 15, jitter_ms: 2, loss_pct: 0 }, null), 'good');
	chk('fair quality grade on 120ms rtt', cl.grade_quality({ rtt_ms: 120, jitter_ms: 5, loss_pct: 0 }, null), 'fair');
}

test_quality_parsers();

if (fail) {
	printf("\n%d check(s) failed\n", fail);
	exit(1);
}

print("\nall checks passed\n");
