// The daemon itself, run from start-up to a verdict against stand-in modules.
//
//   SCENARIO=full ucode -R -L 'tests/stubs/*.uc' -L 'files/*.uc' files/connectivityd
//
// The daemon is the program and this file is not: uloop.run() in the stand-in
// uloop module calls drive() below, at the point where the real loop would
// start to dispatch events. By then the daemon has read its configuration,
// published its object, taken the interface dump and started its first cycle,
// so everything it did on the way is already recorded in the stand-ins. drive()
// then plays the events of one scenario in a fixed order -- a resolver exits, a
// curl exits, an interface goes down, a timer fires -- and checks the state
// files, the notifications and the hotplug environment after each.
//
// The scenarios are chosen with the SCENARIO variable, because one process is
// one daemon:
//
//   full          a first cycle that succeeds, with every part of its
//                 announcement, then the uplink goes down and is removed while
//                 a second cycle is in flight
//   no_probe      a configuration with no probe section
//   no_config     a configuration that cannot be read
//   auto_off      discovery off and no uplink section
//   stalled       a first cycle whose child never exits
//   curl_missing  a router with no curl
//   netifd        netifd absent at start, found by the retry, lost and found
//                 again
//   rearm         an uplink section whose interface goes down and comes up, the
//                 timers after it, and a section whose interface is absent
//   discover      a dump with a tunnel, its child, the loopback and a LAN, and
//                 an uplink that loses its default route
//   portal        a portal after full: the two results it takes, the cadence
//                 between them, the resolver cache, and the login
//   config        global options, refused values, refused probes and an uplink
//                 section with its own name
//   rundir        a write that loses its data, and a run directory that is
//                 removed under the daemon
//   no_clock      a time since boot that cannot be read while the daemon runs
//   history       the transition ring buffer, filtering, limit, eviction, and
//                 rollup-only transitions
//   signal        external connectivity change signal, debouncing, coalescing,
//                 cooldown, trigger attribution, and stable since timer
//   dns_race      device-bound UDP DNS probe catching GFW race injection and
//                 Model 2 filtered rollup
//   targets       grouped addon target registration, replacement, removal, and
//                 built-in target protection
//   periodic      ongoing ICMP ping quality window, slow periodic HTTPS,
//                 failure escalation, and stable since across re-probes
//
// Every public address is from a documentation range.

let fs = require('fs');
let cl = require('connectivity.classify');

const RUN = '/var/run/connectivity';
const UP = RUN + '/uplink';
const PROBE = RUN + '/probe';

let which = getenv('SCENARIO');
let fail = 0;
let bus = null;

const HOST = 'detectportal.firefox.com';
const INSTANCE = '4242.10000';

const WAN = {
	interface: 'wan',
	up: true,
	proto: 'dhcp',
	l3_device: 'eth0',
	device: 'eth0',
	route: [ { target: '0.0.0.0', mask: 0, nexthop: '192.0.2.1' } ],
	'dns-server': [ '192.0.2.53' ]
};

const WAN_DOWN = { interface: 'wan', up: false, proto: 'dhcp', device: 'eth0' };

const WAN6 = {
	interface: 'wan_6',
	up: true,
	proto: 'dhcpv6',
	l3_device: 'eth0',
	device: 'eth0',
	route: [ { target: '::', mask: 0, nexthop: 'fe80::1' } ],
	'dns-server': [ '2001:db8::53' ]
};

const WAN6_UNROUTED = { interface: 'wan_6', up: true, proto: 'dhcpv6', l3_device: 'eth0', device: 'eth0' };

const TUNNEL = {
	interface: 'tunnel',
	up: true,
	proto: 'hysteria',
	l3_device: 'ppp0',
	route: [ { target: '0.0.0.0', mask: 0 } ],
	'dns-server': [ '192.0.2.54' ]
};

const TUNNEL6 = {
	interface: 'tunnel_6',
	up: true,
	proto: 'dhcpv6',
	l3_device: 'ppp0',
	route: [ { target: '::', mask: 0 } ],
	'dns-server': [ '2001:db8::54' ]
};

const LOOPBACK = {
	interface: 'loopback',
	up: true,
	proto: 'static',
	l3_device: 'lo',
	device: 'lo',
	route: [ { target: '0.0.0.0', mask: 0 } ]
};

const LAN = { interface: 'lan', up: true, proto: 'static', l3_device: 'br-lan', device: 'br-lan' };

let config = { loads: true, globals: {}, probes: [], uplinks: [] };
let netifd = { present: true, interfaces: [ WAN ] };

if (which != 'no_probe')
	push(config.probes, {
		'.name': 'firefox',
		url: 'http://' + HOST + '/success.txt',
		expect: 'success',
		family: 'any',
		enabled: '1'
	});

fs.__present['/usr/bin/curl'] = true;
fs.__present['/usr/bin/nslookup'] = true;
fs.__present['/bin/ping'] = true;
fs.__present['/sbin/hotplug-call'] = true;

if (which == 'full' || which == 'rearm' || which == 'portal' || which == 'discover') {
	config.globals.interval_full = '1800';
}

if (which == 'full') {
	fs.__dirs[RUN] = true;
	fs.__dirs[UP] = true;
	fs.__files[UP + '/gone'] = "state='full'\n";
}
else if (which == 'no_config') {
	config.loads = false;
}
else if (which == 'auto_off') {
	config.globals.auto = '0';
}
else if (which == 'curl_missing') {
	delete fs.__present['/usr/bin/curl'];
}
else if (which == 'netifd') {
	netifd.present = false;
}
else if (which == 'rearm') {
	push(config.uplinks, { '.name': 'wan' }, { '.name': 'spare', interface: 'wan2' });
}
else if (which == 'discover') {
	netifd.interfaces = [ LOOPBACK, LAN, WAN, WAN6, TUNNEL, TUNNEL6 ];
}
else if (which == 'history') {
	config.globals = { history_size: '3', interval_full: '1800' };
}
else if (which == 'signal') {
	config.globals = { signal_debounce_ms: '2000', signal_debounce_max_ms: '5000', signal_cooldown: '10', interval_full: '0' };
}
else if (which == 'dns_race') {
	config.probes = [
		{ '.name': 'firefox_https', target: 'global', type: 'https', url: 'https://' + HOST + '/success.txt', expect: 'success', family: '4', enabled: '1', periodic: '1' },
		{ '.name': 'dns_gfw', target: 'global', type: 'dns', host: 'www.google.com', server: '8.8.8.8', family: '4', enabled: '1', periodic: '0' }
	];
}
else if (which == 'targets') {
	config.globals = { interval_full: '0' };
}
else if (which == 'periodic') {
	config.globals = {
		interval_full: '0',
		periodic_interval_ping: '10',
		periodic_interval_https: '600',
		ping_fail_threshold: '3'
	};
	config.probes = [
		{ '.name': 'firefox_http', target: 'global', type: 'http', url: 'http://' + HOST + '/success.txt', expect: 'success', family: '4', enabled: '1', periodic: '0' },
		{ '.name': 'firefox_https', target: 'global', type: 'https', url: 'https://' + HOST + '/success.txt', expect: 'success', family: '4', enabled: '1', periodic: '1' },
		{ '.name': 'cf_ping', target: 'global', type: 'ping', host: '1.1.1.1', family: '4', enabled: '1', periodic: '1' }
	];
}
else if (which == 'config') {
	fs.__present['/usr/bin/timeout'] = true;
	config.globals = {
		interval_full: '0',
		interval_portal: '0',
		timeout: '0',
		connect_timeout: '2',
		resolve_timeout: '4',
		recheck_min_interval: '10'
	};
	push(config.probes,
	     { '.name': 'redirect', url: 'http://probe.example/', status: '302' },
	     { '.name': 'untested', url: 'http://probe.example/' },
	     { '.name': 'unparsed', url: 'probe.example', expect: 'ok' },
	     { '.name': 'unused', url: 'http://probe.example/', expect: 'ok', enabled: '0' });
	push(config.uplinks,
	     { '.name': 'office', interface: 'wan' },
	     { '.name': 'bad name', interface: 'wan' },
	     { '.name': 'spare', interface: 'wan', enabled: '0' });
}

function chk(what, got, want) {
	if (got == want) {
		printf("  ok   %s\n", what);
	}
	else {
		printf("  FAIL %s: got '%s' want '%s'\n", what, got, want);
		fail = fail + 1;
	}
}

// The interface dump that netifd gives now. A scenario changes the list of
// interfaces to change what the next dump says.
function dump() {
	return { interface: netifd.interfaces };
}

// A published method, called as a browser session calls it: uhttpd adds the
// session id to the arguments of every call. Returns the reply, or null when
// the call was refused before the handler ran.
function ask(method, args) {
	let msg = { ubus_rpc_session: '00000000000000000000000000000000' };

	for (let k in args)
		msg[k] = args[k];

	let res = bus.__invoke(method, msg);

	return res.status == 'ok' ? res.reply : null;
}

// The times of every timer that is armed and still has its callback, in
// milliseconds, lowest first and joined with commas.
function armed(uloop) {
	let out = [];

	for (let t in uloop.__timers)
		if (t.armed && t.cb != null)
			push(out, t.ms);

	sort(out, function(a, b) { return a - b; });

	return join(',', out);
}

// The value that the script of a child passes with one option of its command,
// where the script names it as a positional parameter. The option is given
// with the character that ends it in the script: a space or an equals sign.
function option_value(p, option) {
	let m = match(p.args[1], regexp(option + '"\\$([0-9]+)"'));

	return m ? p.args[2 + int(m[1], 10)] : null;
}

// Whether one line is in the state file of an uplink, as it is written.
function has_line(name, line) {
	let text = fs.__files[UP + '/' + name];

	return text != null && index('\n' + text, '\n' + line + '\n') >= 0;
}

// Remove a directory with everything under it, as rm -rf does.
function remove_tree(dir) {
	let prefix = dir + '/';
	let gone = [];

	for (let path in fs.__files)
		if (substr(path, 0, length(prefix)) == prefix)
			push(gone, path);

	for (let path in gone)
		delete fs.__files[path];

	gone = [];

	for (let path in fs.__dirs)
		if (path == dir || substr(path, 0, length(prefix)) == prefix)
			push(gone, path);

	for (let path in gone)
		delete fs.__dirs[path];
}

// The names of the events that were broadcast from a position in the record
// on, joined with commas.
function event_names(rec, from) {
	let out = [];

	for (let i = from; i < length(rec.events); i++)
		push(out, rec.events[i].name);

	return join(',', out);
}

// One value out of an uplink state file, which is key='value' lines.
function field(text, key) {
	if (text == null)
		return null;

	let prefix = key + "='";

	for (let line in split(text, '\n'))
		if (substr(line, 0, length(prefix)) == prefix)
			return substr(line, length(prefix), length(line) - length(prefix) - 1);

	return null;
}

function field_of(name, key) {
	return field(fs.__files[UP + '/' + name], key);
}

function uplink_field(key) {
	return field_of('wan', key);
}

// The first child of one kind that has not exited yet. The daemon names its
// two kinds of shell child in the third argument.
function next_proc(uloop, tag) {
	for (let p in uloop.__procs)
		if (!p.done && p.cmd == '/bin/sh' && p.args[2] == tag)
			return p;

	return null;
}

// The same for one uplink out of several. The files of a child carry the name
// of its uplink, and that is how the child is found.
function proc_for(uloop, tag, name) {
	let prefix = PROBE + '/' + name + '.';

	for (let p in uloop.__procs) {
		if (p.done || p.cmd != '/bin/sh' || p.args[2] != tag)
			continue;

		for (let a in p.args)
			if (type(a) == 'string' && substr(a, 0, length(prefix)) == prefix)
				return p;
	}

	return null;
}

function hotplug_calls(uloop) {
	let out = [];

	for (let p in uloop.__procs)
		if (p.cmd == '/sbin/hotplug-call')
			push(out, p);

	return out;
}

function arg_ending(p, suffix) {
	let n = length(suffix);

	for (let a in p.args)
		if (type(a) == 'string' && length(a) > n && substr(a, -n) == suffix)
			return a;

	return null;
}

function has_arg(p, want) {
	for (let a in p.args)
		if (a == want)
			return true;

	return false;
}

function finish(p, code) {
	p.done = true;
	p.cb(code);
}

function answer_resolver(p, addr) {
	fs.__files[arg_ending(p, '.dns')] = sprintf(
		"Server:\t\t192.0.2.53\nAddress:\t192.0.2.53:53\n\nName:\t%s\nAddress: %s\n",
		HOST, addr);
	finish(p, 0);
}

function answer_probe(p, meta, body) {
	fs.__files[arg_ending(p, '.meta')] = meta;
	fs.__files[arg_ending(p, '.body')] = body;
	finish(p, 0);
}

// A curl that got a redirect: a status, the address that answered, and the
// header file with the place the redirect points to.
function answer_redirect(p, meta, location) {
	fs.__files[arg_ending(p, '.meta')] = meta;
	fs.__files[arg_ending(p, '.head')] = sprintf("HTTP/1.1 302 Found\r\nLocation: %s\r\n\r\n", location);
	finish(p, 0);
}

// One whole cycle with a good answer: the resolver exits when the cycle asks
// it, then curl exits. Returns false when the child that the cycle needs next
// is not there.
function answer_cycle(uloop, name, addr) {
	let r = proc_for(uloop, 'connectivity-resolve', name);

	if (r != null)
		answer_resolver(r, addr);

	let c = proc_for(uloop, 'connectivity-probe', name);

	if (c == null)
		return false;

	answer_probe(c, '200 ' + addr, "success\n");
	return true;
}

function files_under(dir) {
	let prefix = dir + '/';
	let n = 0;

	for (let path in fs.__files)
		if (substr(path, 0, length(prefix)) == prefix)
			n = n + 1;

	return n;
}

// Let every timer that is armed now expire, and not the ones that an expiry
// arms. Returns the number of callbacks that ran: a timer that was cancelled
// and armed again expires and calls nothing, as on a router.
function fire_timers(uloop) {
	return uloop.__fire();
}

function status_of(name) {
	let doc = ask('status', {});

	if (doc == null || doc.uplinks == null)
		return null;

	return doc.uplinks[name];
}

function recheck(name) {
	let reply = ask('recheck', { uplink: name });

	if (reply == null || !length(reply.results))
		return null;

	return reply.results[0].reason;
}

function listed() {
	let reply = ask('list', {});

	if (reply == null || type(reply.uplinks) != 'array')
		return null;

	return join(',', reply.uplinks);
}

function last_notify(rec) {
	let n = length(rec.notifies);

	return n ? rec.notifies[n - 1].type : null;
}

// The payload of the last notification of one type.
function last_payload(rec, kind) {
	for (let i = length(rec.notifies) - 1; i >= 0; i--)
		if (rec.notifies[i].type == kind)
			return rec.notifies[i].data;

	return null;
}

// The last event of one name that carries one uplink.
function last_event(rec, name, uplink) {
	for (let i = length(rec.events) - 1; i >= 0; i--) {
		let e = rec.events[i];

		if (e.name == name && e.data != null && e.data.uplink != null && e.data.uplink.name == uplink)
			return e.data;
	}

	return null;
}

// End every hotplug call that runs, and the calls that start when one ends,
// so that none waits. Returns the number of calls that ended.
function drain_hotplug(uloop) {
	let n = 0;
	let more = true;

	while (more) {
		more = false;

		for (let p in uloop.__procs) {
			if (p.cmd == '/sbin/hotplug-call' && !p.done) {
				finish(p, 0);
				n = n + 1;
				more = true;
			}
		}
	}

	return n;
}

// The published object as the bus sees it: its name, and the argument policy
// of each method. A browser session adds ubus_rpc_session to every call, so a
// policy without that name refuses every call from a page.
function check_object(rec) {
	chk('the object is published as connectivity', rec.name, 'connectivity');

	for (let m in [ 'list', 'status', 'history', 'recheck', 'signal', 'targets', 'targets_set', 'targets_remove' ]) {
		let def = rec.methods[m];

		chk(sprintf('the method %s is published', m), def != null, true);
		if (def == null)
			continue;

		chk(sprintf('and %s takes the session id of a browser call as a string', m),
		    def.args != null ? type(def.args.ubus_rpc_session) : null, 'string');
	}

	chk('list answers a call that carries a session id',
	    bus.__invoke('list', { ubus_rpc_session: 'a' }).status, 'ok');
	chk('status answers one that also names an uplink',
	    bus.__invoke('status', { ubus_rpc_session: 'a', uplink: 'wan' }).status, 'ok');
	chk('history answers one with uplink and limit',
	    bus.__invoke('history', { ubus_rpc_session: 'a', uplink: 'wan', limit: 5 }).status, 'ok');
	chk('targets answers a read call',
	    bus.__invoke('targets', { ubus_rpc_session: 'a' }).status, 'ok');
	chk('an argument that no policy names is refused',
	    bus.__invoke('status', { colour: 'red' }).status, 'invalid_argument');
	chk('and so is an uplink that is not a string',
	    bus.__invoke('status', { uplink: 1 }).status, 'invalid_argument');
	chk('and so is a history limit that is not an integer',
	    bus.__invoke('history', { limit: 'five' }).status, 'invalid_argument');
}

// Every part of the announcement of the first full verdict: the hotplug call
// and its environment, the two events, the notification, the list method and
// the files.
function check_first_announcement(rec, uloop) {
	let calls = hotplug_calls(uloop);

	chk('the hotplug class ran once', length(calls), 1);
	if (length(calls) == 1) {
		let env = calls[0].env;

		chk('as the class connectivity and nothing more', join(',', calls[0].args), 'connectivity');
		chk('with the action change', env.ACTION, 'change');
		chk('the name of the uplink', env.UPLINK, 'wan');
		chk('its device', env.DEVICE, 'eth0');
		chk('its state', env.CONNECTIVITY, 'full');
		chk('the state before', env.PREVIOUS, 'unknown');
		chk('the reason', env.REASON, 'ok');
		chk('the state of each family', env.FAMILY, '4=full,6=none');
		chk('the rollup', env.GLOBAL, 'full');
		chk('the rollup before', env.GLOBAL_PREVIOUS, 'unknown');
		chk('the reason of the rollup', env.GLOBAL_REASON, 'ok');
		chk('the generation', env.GENERATION, '1');
		chk('the instance', env.INSTANCE, INSTANCE);
		chk('as a transition', env.REPEAT, '0');
		chk('and no portal host, because the verdict names none', exists(env, 'PORTAL_HOST'), false);
	}

	chk('two events went out, the change and the new state',
	    event_names(rec, 0), 'connectivity.change,connectivity.full');

	let p = last_event(rec, 'connectivity.full', 'wan');

	chk('the event carries a payload for the uplink', p != null, true);
	if (p != null) {
		chk('with the schema', p.schema, 2);
		chk('the instance', p.instance, INSTANCE);
		chk('the generation', p.generation, 1);
		chk('not as a repeat', p.repeat, false);
		chk('the rollup', p.global, 'full');
		chk('the rollup before', p.global_previous, 'unknown');
		chk('the reason of the rollup', p.global_reason, 'ok');
		chk('the fact that the rollup moved', p.global_changed, true);
		chk('the state of the uplink', p.uplink.state, 'full');
		chk('the state before', p.uplink.previous, 'unknown');
		chk('the reason', p.uplink.reason, 'ok');
		chk('the interface', p.uplink.interface, 'wan');
		chk('the device', p.uplink.device, 'eth0');
		chk('the IPv4 state', p.uplink.families['4'], 'full');
		chk('the IPv6 state of an uplink with no IPv6 route', p.uplink.families['6'], 'none');
		chk('the time of the cycle', p.uplink.last_probe, 100);
		chk('and no cycle in flight', p.uplink.probing, false);
	}

	let n = last_payload(rec, 'state');

	chk('a state notification went out', last_notify(rec), 'state');
	chk('with the same generation', n != null ? n.generation : null, 1);
	chk('the same uplink', n != null ? n.uplink.name : null, 'wan');
	chk('and the same state', n != null ? n.uplink.state : null, 'full');

	let l = ask('list', {});

	chk('list names the uplink', listed(), 'wan');
	chk('with the instance', l != null ? l.instance : null, INSTANCE);
	chk('and the generation', l != null ? l.generation : null, 1);

	chk('the instance file is the instance', fs.__files[RUN + '/instance'], INSTANCE + "\n");
	chk('the generation file is the generation', fs.__files[RUN + '/generation'], "1\n");
	chk('the file of the uplink has the state before', has_line('wan', "previous='unknown'"), true);
	chk('the interface', has_line('wan', "interface='wan'"), true);
	chk('the device', has_line('wan', "device='eth0'"), true);
	chk('the IPv4 state', has_line('wan', "family4='full'"), true);
	chk('the IPv6 state', has_line('wan', "family6='none'"), true);
	chk('the time of the transition', has_line('wan', "since='100'"), true);
	chk('the generation', has_line('wan', "generation='1'"), true);
	chk('the instance', has_line('wan', "instance='" + INSTANCE + "'"), true);
	chk('no detail, because the verdict has none', uplink_field('detail'), null);
	chk('and no portal host', uplink_field('portal_host'), null);
}

function drive_full(rec, uloop) {
	check_object(rec);

	chk('a file that an earlier process left is removed at start', exists(fs.__files, UP + '/gone'), false);
	chk('the instance file is written at start', fs.__files[RUN + '/instance'], INSTANCE + "\n");
	chk('a new uplink has a state file before its first verdict', uplink_field('state'), 'unknown');
	chk('with the reason of the event that made it', uplink_field('reason'), 'interface_up');
	chk('the rollup file says unknown', fs.__files[RUN + '/state'], "unknown\n");
	chk('and its reason says that a measurement is to come', fs.__files[RUN + '/reason'], "interface_up\n");
	chk('no generation has passed', fs.__files[RUN + '/generation'], "0\n");
	chk('nothing was announced', length(rec.events), 0);

	let r = next_proc(uloop, 'connectivity-resolve');
	chk('the first cycle starts without waiting for a timer', r != null, true);
	if (r == null)
		return;

	chk('the resolver is given its own time limit', option_value(r, '-timeout='), '2');
	chk('and the cycle serial is in its file name', arg_ending(r, '.1.dns') != null, true);
	chk('it asks the resolver of the uplink', has_arg(r, '192.0.2.53'), true);
	chk('for an IPv4 address', has_arg(r, 'A'), true);

	let st = status_of('wan');
	chk('status shows the cycle in flight', st != null && st.probing, true);
	chk('and no time of a completed cycle', st != null ? st.last_probe : 'no document', null);

	answer_resolver(r, '198.51.100.7');

	let c = next_proc(uloop, 'connectivity-probe');
	chk('curl starts when the resolver has answered', c != null, true);
	if (c == null)
		return;

	chk('bound to the device of the uplink', option_value(c, '--interface '), 'if!eth0');
	chk('and given the address the resolver of the uplink returned',
	    option_value(c, '--resolve '), HOST + ':80:198.51.100.7');
	chk('with the time limit of a probe', option_value(c, '--max-time '), '3');

	answer_probe(c, '200 198.51.100.7', "success\n");

	chk('a good answer makes the uplink full', uplink_field('state'), 'full');
	chk('with the reason ok', uplink_field('reason'), 'ok');
	chk('the rollup follows', fs.__files[RUN + '/state'], "full\n");
	chk('and so does its reason', fs.__files[RUN + '/reason'], "ok\n");
	chk('the files of the probe are removed', files_under(PROBE), 0);
	chk('the next cycle is one heartbeat away', armed(uloop), '1620000');

	check_first_announcement(rec, uloop);

	chk('recheck starts a cycle', recheck('wan'), 'started');
	chk('a second recheck finds it running', recheck('wan'), 'running');

	let stale = next_proc(uloop, 'connectivity-probe');
	chk('the forced cycle has a curl in flight', stale != null, true);
	if (stale == null)
		return;

	rec.notify_cb({ type: 'interface.down', data: { interface: 'wan' } });
	chk('an interface that goes down is none at once', uplink_field('state'), 'none');
	chk('with the reason interface_down', uplink_field('reason'), 'interface_down');
	chk('and the rollup is none', fs.__files[RUN + '/state'], "none\n");
	chk('the events say so', event_names(rec, 2), 'connectivity.change,connectivity.none');

	let calls = hotplug_calls(uloop);
	chk('the hotplug call for it waits for the call before', length(calls), 1);
	if (length(calls) != 1)
		return;

	finish(calls[0], 0);
	calls = hotplug_calls(uloop);
	chk('and starts when that call ends', length(calls), 2);
	if (length(calls) == 2) {
		chk('with the new state', calls[1].env.CONNECTIVITY, 'none');
		chk('the state before', calls[1].env.PREVIOUS, 'full');
		chk('the reason', calls[1].env.REASON, 'interface_down');
		chk('the rollup', calls[1].env.GLOBAL, 'none');
		chk('and a new generation', calls[1].env.GENERATION, '2');
	}

	chk('the interface list is asked for again', fire_timers(uloop), 1);
	chk('with a deferred call', length(rec.deferred), 1);
	if (length(rec.deferred) != 1)
		return;

	netifd.interfaces = [];
	rec.deferred[0](0, dump());
	chk('an uplink that left has no state file', exists(fs.__files, UP + '/wan'), false);
	chk('the rollup is folded again without it', fs.__files[RUN + '/state'], "unknown\n");
	chk('and says that there is no uplink', fs.__files[RUN + '/reason'], "no_uplink\n");
	chk('a move of the rollup is a new generation', fs.__files[RUN + '/generation'], "3\n");
	chk('a reload notification went out', last_notify(rec), 'reload');

	let reload = last_payload(rec, 'reload');
	chk('it names the uplink that left', reload != null ? join(',', reload.removed) : null, 'wan');
	chk('and the generation', reload != null ? reload.generation : null, 3);
	chk('list names no uplink', listed(), '');

	answer_probe(stale, '200 198.51.100.7', "success\n");
	chk('a probe that outlived its uplink does not bring the file back', exists(fs.__files, UP + '/wan'), false);
	chk('or move the rollup', fs.__files[RUN + '/state'], "unknown\n");
	chk('and its files are removed', files_under(PROBE), 0);
	chk('nothing is left to fire', fire_timers(uloop), 0);
}

function drive_no_probe(rec, uloop) {
	chk('an uplink with no probe is unknown', uplink_field('state'), 'unknown');
	chk('with the reason that says nothing can be measured', uplink_field('reason'), 'no_probe');
	chk('the rollup carries the same reason', fs.__files[RUN + '/reason'], "no_probe\n");
	chk('no child was started', next_proc(uloop, 'connectivity-probe'), null);

	let calls = hotplug_calls(uloop);
	chk('the hotplug class was told once', length(calls), 1);
	if (length(calls) == 1) {
		chk('with the reason', calls[0].env.REASON, 'no_probe');
		chk('as a repeat, because the state did not move', calls[0].env.REPEAT, '1');
	}

	let st = status_of('wan');
	chk('status shows no cycle in flight', st != null && !st.probing, true);

	chk('recheck cannot start a cycle', recheck('wan'), 'not_started');
	chk('and does not announce the same fact again', length(hotplug_calls(uloop)), 1);
	chk('no timer is armed', fire_timers(uloop), 0);
}

function drive_stalled(rec, uloop) {
	let r = next_proc(uloop, 'connectivity-resolve');
	chk('the first cycle is in flight', r != null, true);
	if (r == null)
		return;

	chk('one timer watches it', fire_timers(uloop), 1);
	chk('and leaves a young cycle alone', uplink_field('reason'), 'interface_up');

	fs.__boot.secs = fs.__boot.secs + 60;

	chk('the timer is armed again', fire_timers(uloop), 1);
	chk('a cycle past its budget is closed as unknown', uplink_field('state'), 'unknown');
	chk('with the reason probe_stalled', uplink_field('reason'), 'probe_stalled');
	chk('which the rollup carries too', fs.__files[RUN + '/reason'], "probe_stalled\n");

	let st = status_of('wan');
	chk('status shows no cycle in flight', st != null && !st.probing, true);

	answer_resolver(r, '198.51.100.7');
	chk('a child that exits after its cycle was closed starts nothing',
	    next_proc(uloop, 'connectivity-probe'), null);
	chk('and its file is removed', files_under(PROBE), 0);

	chk('the next cycle is on a timer', fire_timers(uloop), 1);

	let again = next_proc(uloop, 'connectivity-resolve');
	chk('and it starts', again != null, true);
	if (again == null)
		return;

	chk('under a new serial', arg_ending(again, '.2.dns') != null, true);
}

// The environment of the last hotplug call that was started, or null.
function last_hotplug(uloop) {
	let calls = hotplug_calls(uloop);
	let n = length(calls);

	return n ? calls[n - 1].env : null;
}

// The environment of the last hotplug call for one uplink in one state, or
// null when there was none.
function hotplug_for(uloop, uplink, state) {
	let calls = hotplug_calls(uloop);

	for (let i = length(calls) - 1; i >= 0; i--)
		if (calls[i].env.UPLINK == uplink && calls[i].env.CONNECTIVITY == state)
			return calls[i].env;

	return null;
}

function drive_auto_off(rec, uloop) {
	let doc = ask('status', {});

	chk('with discovery off and no uplink section there is no uplink', listed(), '');
	chk('and no state file of one', files_under(UP), 0);
	chk('the rollup is unknown', fs.__files[RUN + '/state'], "unknown\n");
	chk('with a reason that says nothing can be measured', fs.__files[RUN + '/reason'], "no_probe\n");
	chk('which status gives too', doc != null ? doc.global_reason : null, 'no_probe');
	chk('no child was started', length(uloop.__procs), 0);
	chk('and no timer is armed', armed(uloop), '');
}

function drive_curl_missing(rec, uloop) {
	chk('with no curl the uplink is unknown', uplink_field('state'), 'unknown');
	chk('with the reason curl_missing', uplink_field('reason'), 'curl_missing');
	chk('and the exit code that says so', has_line('wan', "detail='curl exit 127'"), true);
	chk('the rollup carries the reason', fs.__files[RUN + '/reason'], "curl_missing\n");
	chk('no resolver was started', next_proc(uloop, 'connectivity-resolve'), null);
	chk('and no curl', next_proc(uloop, 'connectivity-probe'), null);

	let st = status_of('wan');
	chk('the cycle is complete', st != null && !st.probing, true);
	chk('and has its time', st != null ? st.last_probe : null, 100);

	let env = last_hotplug(uloop);
	chk('the hotplug class was told once', length(hotplug_calls(uloop)), 1);
	chk('with the state unknown', env != null ? env.CONNECTIVITY : null, 'unknown');
	chk('the reason', env != null ? env.REASON : null, 'curl_missing');
	chk('the reason of the rollup', env != null ? env.GLOBAL_REASON : null, 'curl_missing');
	chk('as a repeat, because the state did not move', env != null ? env.REPEAT : null, '1');
	chk('a repeat has no event for a new state', event_names(rec, 0), 'connectivity.change');

	chk('the next attempt is on the cadence of unknown', armed(uloop), '9000');
	chk('its timer fires', fire_timers(uloop), 1);
	chk('and the attempt after it is further away', armed(uloop), '18000');
	chk('the state is still unknown', uplink_field('state'), 'unknown');
	chk('its hotplug call waits for the first, which has not ended', length(hotplug_calls(uloop)), 1);

	for (let i = 0; i < 40; i++)
		fire_timers(uloop);

	chk('forty more attempts start no hotplug call beside the first', length(hotplug_calls(uloop)), 1);
	chk('when it ends, the 32 newest of the calls that waited run, one after the other',
	    drain_hotplug(uloop), 33);
	chk('and no more', length(hotplug_calls(uloop)), 33);
}

function drive_netifd(rec, uloop) {
	chk('with no netifd at start there is no uplink', listed(), '');
	chk('the rollup says that one can still appear', fs.__files[RUN + '/reason'], "no_uplink\n");
	chk('the list is asked for again soon, and a retry is armed', armed(uloop), '300,2000');

	chk('both timers fire', fire_timers(uloop), 2);
	chk('no request can be sent while netifd is absent', length(rec.deferred), 0);
	chk('the retry subscribes to netifd again', rec.subscribes, 3);
	chk('and doubles its delay', armed(uloop), '300,4000');

	netifd.present = true;
	chk('both timers fire again', fire_timers(uloop), 2);
	chk('and the request is sent when netifd is there', length(rec.deferred), 1);
	if (length(rec.deferred) != 1)
		return;

	rec.deferred[0](0, dump());
	chk('the answer brings the uplink', listed(), 'wan');
	chk('with a state file', uplink_field('reason'), 'interface_up');
	chk('and a first cycle', next_proc(uloop, 'connectivity-resolve') != null, true);
	chk('an answer stops the retry', armed(uloop), '300,1000');

	chk('the list is asked for once more, beside the timer of the cycle', fire_timers(uloop), 2);
	chk('with a second request', length(rec.deferred), 2);
	if (length(rec.deferred) != 2)
		return;

	rec.deferred[1](7, null);
	chk('a request that ends with no answer starts the retry', armed(uloop), '300,1000,2000');
	chk('and the uplink is kept', uplink_field('state'), 'unknown');

	chk('the timer of the retry fires with the others', fire_timers(uloop), 3);
	chk('with a third request', length(rec.deferred), 3);
	if (length(rec.deferred) != 3)
		return;

	rec.deferred[2](0, dump());
	chk('an answer stops the retry again', armed(uloop), '300,1000');
	chk('the uplink is the same one', listed(), 'wan');

	netifd.present = false;
	chk('the next request cannot be sent', fire_timers(uloop), 2);
	chk('so none is recorded', length(rec.deferred), 3);
	chk('and that starts the retry too', armed(uloop), '300,1000,2000');
}

function drive_rearm(rec, uloop) {
	chk('the uplink sections are the uplinks', listed(), 'wan,spare');
	chk('a section whose interface netifd does not have is none', field_of('spare', 'state'), 'none');
	chk('with the reason no_device', field_of('spare', 'reason'), 'no_device');
	chk('and no device line in its file', field_of('spare', 'device'), null);

	let env = hotplug_for(uloop, 'spare', 'none');
	chk('the hotplug class is told', env != null ? env.REASON : null, 'no_device');
	chk('with no DEVICE, because the device is not known', env != null ? exists(env, 'DEVICE') : null, false);

	chk('the first cycle of the other section ends full', answer_cycle(uloop, 'wan', '198.51.100.7'), true);
	chk('and the file says so', uplink_field('state'), 'full');
	chk('the heartbeat is armed', armed(uloop), '1620000');

	rec.notify_cb({ type: 'interface.down', data: { interface: 'wan' } });
	chk('the interface goes down and the uplink is none', uplink_field('state'), 'none');
	chk('the heartbeat is stopped, and the list is asked for', armed(uloop), '300');
	chk('one timer fires', fire_timers(uloop), 1);
	chk('and sends a request', length(rec.deferred), 1);
	if (length(rec.deferred) != 1)
		return;

	netifd.interfaces = [ WAN_DOWN ];
	rec.deferred[0](0, dump());
	chk('an uplink section stays while its interface is down', listed(), 'wan,spare');
	chk('with its state file', uplink_field('state'), 'none');
	chk('and the reason of an interface that has its device', uplink_field('reason'), 'interface_down');
	chk('no timer is armed for an uplink that is none', armed(uloop), '');

	netifd.interfaces = [ { interface: 'wan', up: false, proto: 'dhcp' } ];
	rec.notify_cb({ type: 'interface.update', data: { interface: 'wan' } });
	chk('the list is asked for again', fire_timers(uloop), 1);
	chk('with a second request', length(rec.deferred), 2);
	if (length(rec.deferred) != 2)
		return;

	rec.deferred[1](0, dump());
	let st = status_of('wan');
	chk('an interface with no device is no_device in status', st != null ? st.reason : null, 'no_device');
	chk('and in the file, which follows a reason that moves alone', uplink_field('reason'), 'no_device');
	chk('the device line is absent', uplink_field('device'), null);

	netifd.interfaces = [ WAN ];
	rec.notify_cb({ type: 'interface.up', data: { interface: 'wan' } });
	chk('the interface comes up and the list is asked for', fire_timers(uloop), 1);
	chk('with a third request', length(rec.deferred), 3);
	if (length(rec.deferred) != 3)
		return;

	rec.deferred[2](0, dump());
	chk('the uplink is unknown again', uplink_field('state'), 'unknown');
	chk('with the reason interface_up', uplink_field('reason'), 'interface_up');

	let r = next_proc(uloop, 'connectivity-resolve');
	chk('a new cycle starts at once', r != null && arg_ending(r, '.2.dns') != null, true);
	chk('and its timer fires, although the timer before it was stopped', fire_timers(uloop), 1);

	chk('the cycle ends full', answer_cycle(uloop, 'wan', '198.51.100.7'), true);
	chk('and the file says so', uplink_field('state'), 'full');
	chk('the heartbeat is armed again', armed(uloop), '1620000');
	chk('it fires', fire_timers(uloop), 1);

	let c = next_proc(uloop, 'connectivity-probe');
	chk('and starts the next cycle', c != null && arg_ending(c, '.3.meta') != null, true);
}

function drive_discover(rec, uloop) {
	chk('the tunnel, its child, the loopback and the LAN are not uplinks', listed(), 'wan,wan_6');
	chk('the tunnel has no state file', exists(fs.__files, UP + '/tunnel'), false);
	chk('and its child has none', exists(fs.__files, UP + '/tunnel_6'), false);

	let r6 = proc_for(uloop, 'connectivity-resolve', 'wan_6');
	chk('the IPv6 child of the WAN has a cycle of its own', r6 != null, true);
	if (r6 == null)
		return;

	chk('an uplink with only an IPv6 route asks for an IPv6 address', has_arg(r6, 'AAAA'), true);
	chk('at its own resolver', has_arg(r6, '2001:db8::53'), true);

	answer_resolver(r6, '2001:db8::7');

	let c6 = proc_for(uloop, 'connectivity-probe', 'wan_6');
	chk('curl starts for it', c6 != null, true);
	if (c6 == null)
		return;

	chk('with the IPv6 address in brackets', option_value(c6, '--resolve '), HOST + ':80:[2001:db8::7]');

	answer_probe(c6, '200 2001:db8::7', "success\n");
	chk('a good answer makes it full', field_of('wan_6', 'state'), 'full');
	chk('for IPv6', has_line('wan_6', "family6='full'"), true);
	chk('and none for IPv4, which it has no route for', has_line('wan_6', "family4='none'"), true);
	chk('one full uplink carries the rollup', fs.__files[RUN + '/state'], "full\n");
	chk('while the other is not measured yet', uplink_field('state'), 'unknown');

	chk('the IPv4 uplink ends full too', answer_cycle(uloop, 'wan', '198.51.100.7'), true);
	chk('two transitions are two generations', fs.__files[RUN + '/generation'], "2\n");

	netifd.interfaces = [ LOOPBACK, LAN, WAN, WAN6_UNROUTED, TUNNEL, TUNNEL6 ];
	rec.notify_cb({ type: 'interface.update', data: { interface: 'wan_6' } });
	fire_timers(uloop);
	chk('the list is asked for when an interface changes', length(rec.deferred), 1);
	if (length(rec.deferred) != 1)
		return;

	rec.deferred[0](0, dump());

	let e = last_event(rec, 'connectivity.none', 'wan_6');
	chk('an uplink that loses its default route leaves with a last announcement', e != null, true);
	chk('whose reason is no_default_route', e != null ? e.uplink.reason : null, 'no_default_route');
	chk('whose state before is full', e != null ? e.uplink.previous : null, 'full');
	chk('with the routes that the interface has now', e != null ? e.uplink.families_routed['6'] : null, false);
	chk('and a new generation', e != null ? e.generation : null, 3);

	drain_hotplug(uloop);

	let env = hotplug_for(uloop, 'wan_6', 'none');
	chk('the hotplug class gets that announcement', env != null ? env.REASON : null, 'no_default_route');
	chk('the state file of the uplink is removed', exists(fs.__files, UP + '/wan_6'), false);
	chk('the list has one uplink', listed(), 'wan');

	let reload = last_payload(rec, 'reload');
	chk('the reload notification names the one that left', reload != null ? join(',', reload.removed) : null, 'wan_6');
	chk('the rollup stays full on the other uplink', fs.__files[RUN + '/state'], "full\n");
	chk('so the reload is no new generation', fs.__files[RUN + '/generation'], "3\n");

	let late = proc_for(uloop, 'connectivity-probe', 'wan_6');
	chk('a cycle of the uplink that left still has its child', late != null, true);
	if (late == null)
		return;

	answer_probe(late, '200 2001:db8::7', "success\n");
	chk('a child that outlives the uplink does not bring the file back', exists(fs.__files, UP + '/wan_6'), false);
	chk('or its uplink', listed(), 'wan');
}

function drive_portal(rec, uloop) {
	chk('the first cycle ends full', answer_cycle(uloop, 'wan', '198.51.100.7'), true);
	chk('and the file says so', uplink_field('state'), 'full');
	drain_hotplug(uloop);

	chk('the heartbeat fires', fire_timers(uloop), 1);

	let c = next_proc(uloop, 'connectivity-probe');
	chk('the next cycle of a full uplink does not ask the resolver again',
	    c != null && next_proc(uloop, 'connectivity-resolve') == null, true);
	if (c == null)
		return;

	chk('it uses the address that it has', option_value(c, '--resolve '), HOST + ':80:198.51.100.7');

	answer_redirect(c, '302 198.51.100.7', 'http://login.example/start');
	chk('one portal result does not move a full uplink', uplink_field('state'), 'full');
	chk('the reason stays the reason of the state', uplink_field('reason'), 'ok');
	let st = status_of('wan');
	chk('in status too', st != null ? st.reason : null, 'ok');
	chk('no portal host is published beside full', st != null ? st.portal_host : 'no document', null);
	chk('the file is written with the family state of the cycle', has_line('wan', "family4='portal'"), true);
	chk('nothing is announced', length(hotplug_calls(uloop)), 1);
	chk('the confirming cycle is one portal interval away, not one heartbeat', armed(uloop), '27000');

	chk('that timer fires', fire_timers(uloop), 1);

	let r = next_proc(uloop, 'connectivity-resolve');
	chk('after a cycle that was not full the resolver is asked again', r != null, true);
	if (r == null)
		return;

	answer_resolver(r, '203.0.113.9');
	c = next_proc(uloop, 'connectivity-probe');
	chk('curl gets the new answer', c != null ? option_value(c, '--resolve ') : null, HOST + ':80:203.0.113.9');
	if (c == null)
		return;

	answer_redirect(c, '302 203.0.113.9', "http://it's.portal.example/login?next=x");
	chk('the second portal result in a row moves the uplink', uplink_field('state'), 'portal');
	chk('with the reason portal_redirect', uplink_field('reason'), 'portal_redirect');
	chk('the status that said so', has_line('wan', "detail='HTTP 302'"), true);
	chk('and the host of the redirect, quoted for a shell',
	    has_line('wan', "portal_host='it'\\''s.portal.example'"), true);
	chk('the rollup is portal', fs.__files[RUN + '/state'], "portal\n");

	let p = last_event(rec, 'connectivity.portal', 'wan');
	chk('the event for the new state carries the host', p != null ? p.uplink.portal_host : null, "it's.portal.example");

	let env = last_hotplug(uloop);
	chk('the hotplug class is told', env != null ? env.CONNECTIVITY : null, 'portal');
	chk('the state before', env != null ? env.PREVIOUS : null, 'full');
	chk('the host as it is', env != null ? env.PORTAL_HOST : null, "it's.portal.example");
	chk('as a transition', env != null ? env.REPEAT : null, '0');
	chk('with a new generation', env != null ? env.GENERATION : null, '2');
	chk('a portal is looked at every portal interval', armed(uloop), '27000');
	drain_hotplug(uloop);

	chk('that timer fires', fire_timers(uloop), 1);
	r = next_proc(uloop, 'connectivity-resolve');
	chk('a portal cycle makes the next one ask the resolver again', r != null, true);
	if (r == null)
		return;

	answer_resolver(r, '203.0.113.9');
	c = next_proc(uloop, 'connectivity-probe');
	chk('and curl starts', c != null, true);
	if (c == null)
		return;

	answer_redirect(c, '302 203.0.113.9', "http://it's.portal.example/login?next=x");
	env = last_hotplug(uloop);
	chk('a portal that stays is announced again', length(hotplug_calls(uloop)), 3);
	chk('as a repeat', env != null ? env.REPEAT : null, '1');
	chk('in the same generation', env != null ? env.GENERATION : null, '2');
	drain_hotplug(uloop);

	chk('the timer fires after the login', fire_timers(uloop), 1);
	r = next_proc(uloop, 'connectivity-resolve');
	chk('and the resolver is asked again', r != null, true);
	if (r == null)
		return;

	answer_resolver(r, '198.51.100.7');
	c = next_proc(uloop, 'connectivity-probe');
	chk('the probe does not go to the address that the portal gave',
	    c != null ? option_value(c, '--resolve ') : null, HOST + ':80:198.51.100.7');
	if (c == null)
		return;

	answer_probe(c, '200 198.51.100.7', "success\n");
	chk('one good answer ends the portal', uplink_field('state'), 'full');
	chk('the state before is portal', has_line('wan', "previous='portal'"), true);
	chk('the portal host goes with the portal', uplink_field('portal_host'), null);

	env = last_hotplug(uloop);
	chk('the hotplug class is told', env != null ? env.CONNECTIVITY : null, 'full');
	chk('with no portal host', env != null ? exists(env, 'PORTAL_HOST') : null, false);
	chk('the heartbeat is back', armed(uloop), '1620000');
}

function drive_config(rec, uloop) {
	chk('only the uplink section that is in use is an uplink', listed(), 'office');
	chk('it measures the interface that it names', has_line('office', "interface='wan'"), true);
	chk('and the interface has no file under its own name', exists(fs.__files, UP + '/wan'), false);

	let r = proc_for(uloop, 'connectivity-resolve', 'office');
	chk('its first cycle starts', r != null, true);
	if (r == null)
		return;

	chk('the resolver runs under the timeout applet where there is one', r.args[3], '/usr/bin/timeout');
	chk('with the configured time limit', option_value(r, '-timeout='), '4');

	answer_resolver(r, '198.51.100.7');

	let c = proc_for(uloop, 'connectivity-probe', 'office');
	chk('curl starts', c != null, true);
	if (c == null)
		return;

	chk('a time limit of 0 is refused and the built-in value is used', option_value(c, '--max-time '), '3');
	chk('the connect time limit is the configured one', option_value(c, '--connect-timeout '), '2');

	answer_probe(c, '200 198.51.100.7', "success\n");
	chk('the one usable probe makes the uplink full', field_of('office', 'state'), 'full');
	chk('the refused and the disabled probes do not run',
	    next_proc(uloop, 'connectivity-probe') == null && next_proc(uloop, 'connectivity-resolve') == null, true);
	chk('hotplug always runs on announcement', length(hotplug_calls(uloop)), 1);
	drain_hotplug(uloop);
	chk('the events go out all the same', last_event(rec, 'connectivity.full', 'office') != null, true);
	chk('interval_full 0 arms no heartbeat', armed(uloop), '');

	chk('recheck starts a cycle', recheck('office'), 'started');
	chk('whose timer fires, although the timer before it was stopped', fire_timers(uloop), 1);
	chk('the cycle ends', answer_cycle(uloop, 'office', '198.51.100.7'), true);
	chk('a second recheck in the same seconds is refused', recheck('office'), 'rate_limited');

	fs.__boot.secs = fs.__boot.secs + 10;
	chk('and accepted when the interval has passed', recheck('office'), 'started');
}

function drive_rundir(rec, uloop) {
	chk('the first cycle ends full', answer_cycle(uloop, 'wan', '198.51.100.7'), true);
	chk('and the rollup file says so', fs.__files[RUN + '/state'], "full\n");

	fs.__fault.lose_data = true;
	fs.__boot.secs = fs.__boot.secs + 20;
	chk('a cycle runs while writes lose their data', recheck('wan'), 'started');
	chk('and ends', answer_cycle(uloop, 'wan', '198.51.100.7'), true);
	chk('a write that is not complete does not replace the rollup file', fs.__files[RUN + '/state'], "full\n");
	chk('or the file of the uplink', uplink_field('state'), 'full');
	chk('and leaves no temporary file', files_under(RUN + '/.tmp'), 0);
	fs.__fault.lose_data = false;

	remove_tree(RUN);
	chk('the run directory is removed under the daemon', exists(fs.__dirs, RUN) || files_under(RUN) > 0, false);

	fs.__boot.secs = fs.__boot.secs + 20;
	chk('a cycle runs', recheck('wan'), 'started');
	chk('and ends', answer_cycle(uloop, 'wan', '198.51.100.7'), true);
	chk('the run directory is made again', exists(fs.__dirs, RUN), true);
	chk('with the directory for probes', exists(fs.__dirs, PROBE), true);
	chk('the file of the uplink is written again', uplink_field('state'), 'full');
	chk('and so are the instance file', fs.__files[RUN + '/instance'], INSTANCE + "\n");
	chk('the rollup', fs.__files[RUN + '/state'], "full\n");
	chk('its reason', fs.__files[RUN + '/reason'], "ok\n");
	chk('and the generation', fs.__files[RUN + '/generation'], "1\n");
}

function drive_no_clock(rec, uloop) {
	chk('the first cycle ends full', answer_cycle(uloop, 'wan', '198.51.100.7'), true);

	fs.__fault.no_uptime = true;

	let doc = ask('status', {});
	let st = (doc != null && doc.uplinks != null) ? doc.uplinks.wan : null;

	chk('status answers while the time since boot cannot be read', st != null, true);
	chk('with no time', doc != null ? doc.uptime : 'no document', null);
	chk('no age for the uplink', st != null ? st.age : 'no document', null);
	chk('and the time of its transition as it was read', st != null ? st.since : null, 100);

	chk('recheck starts a cycle', recheck('wan'), 'started');
	chk('an address whose age cannot be read is not used, so the resolver is asked',
	    next_proc(uloop, 'connectivity-resolve') != null, true);
	chk('the timer of the cycle fires', fire_timers(uloop), 1);

	st = status_of('wan');
	chk('and leaves a cycle whose age cannot be read', st != null && st.probing, true);

	fs.__fault.no_uptime = false;
	fs.__boot.secs = fs.__boot.secs + 60;
	chk('the timer fires when the time can be read again', fire_timers(uloop), 1);

	st = status_of('wan');
	chk('the cycle counts its age from that time', st != null && st.probing, true);

	fs.__boot.secs = fs.__boot.secs + 60;
	chk('the timer fires past the budget of the cycle', fire_timers(uloop), 1);
	chk('and the cycle is closed', uplink_field('reason'), 'probe_stalled');
	chk('with a transition time', uplink_field('since'), '220');

	fs.__fault.no_uptime = true;
	rec.notify_cb({ type: 'interface.down', data: { interface: 'wan' } });
	chk('a transition at a time that cannot be read is published', uplink_field('state'), 'none');
	chk('with no since line in the file', uplink_field('since'), null);

	st = status_of('wan');
	chk('and no time in status', st != null ? st.since : 'no document', null);
}

function drive_history(rec, uloop) {
	let h = ask('history', {});

	chk('history starts empty', h != null && length(h.transitions) == 0, true);
	chk('with the configured capacity', h != null ? h.capacity : null, 3);
	chk('and zero total transitions', h != null ? h.total : null, 0);

	// 1. unknown -> full at t=115 (was unknown since t=100, duration 15s)
	fs.__boot.secs = 115;
	chk('first cycle ends full', answer_cycle(uloop, 'wan', '198.51.100.7'), true);
	drain_hotplug(uloop);

	h = ask('history', {});
	chk('one transition recorded', h != null ? length(h.transitions) : null, 1);
	if (h != null && length(h.transitions) == 1) {
		let e = h.transitions[0];
		chk('with seq 1', e.seq, 1);
		chk('generation 1', e.generation, 1);
		chk('uplink wan', e.uplink, 'wan');
		chk('device eth0', e.device, 'eth0');
		chk('from unknown', e.from, 'unknown');
		chk('to full', e.to, 'full');
		chk('previous duration 15s', e.duration, 15);
		chk('at 115', e.at, 115);
		chk('age 0', e.age, 0);
		chk('reason ok', e.reason, 'ok');
		chk('global changed', e.global_changed, true);
		chk('global is full', e.global, 'full');
		chk('families v4 full', e.families != null ? e.families['4'] : null, 'full');
	}

	// Single debounced portal result must NOT add a history entry.
	fs.__boot.secs = 130;
	fire_timers(uloop);
	let c = next_proc(uloop, 'connectivity-probe');
	chk('confirming probe started', c != null, true);
	if (c == null)
		return;
	answer_redirect(c, '302 198.51.100.7', 'http://login.example/start');

	h = ask('history', {});
	chk('debounced portal adds no transition', h != null ? h.total : null, 1);

	// 2. Second portal result transitions full -> portal at t=160 (was full for 45s).
	fs.__boot.secs = 160;
	fire_timers(uloop);
	let r = next_proc(uloop, 'connectivity-resolve');
	if (r != null)
		answer_resolver(r, '203.0.113.9');
	c = next_proc(uloop, 'connectivity-probe');
	chk('second portal probe started', c != null, true);
	if (c == null)
		return;
	answer_redirect(c, '302 203.0.113.9', 'http://portal.example/login');
	drain_hotplug(uloop);

	// Repeat portal measurement must NOT add a transition.
	fs.__boot.secs = 190;
	fire_timers(uloop);
	r = next_proc(uloop, 'connectivity-resolve');
	if (r != null)
		answer_resolver(r, '203.0.113.9');
	c = next_proc(uloop, 'connectivity-probe');
	if (c != null)
		answer_redirect(c, '302 203.0.113.9', 'http://portal.example/login');
	drain_hotplug(uloop);

	h = ask('history', {});
	chk('portal repeat adds no transition', h != null ? h.total : null, 2);
	chk('newest transition is first', h != null && length(h.transitions) == 2 ? h.transitions[0].to : null, 'portal');
	chk('with portal_host recorded', h != null && length(h.transitions) == 2 ? h.transitions[0].portal_host : null, 'portal.example');
	chk('and age reflects current uptime', h != null && length(h.transitions) == 2 ? h.transitions[0].age : null, 30);
	chk('and duration in full was 45s', h != null && length(h.transitions) == 2 ? h.transitions[0].duration : null, 45);

	// Test limit and uplink filter.
	let lim = ask('history', { limit: 1 });
	chk('limit caps returned transitions', lim != null ? length(lim.transitions) : null, 1);
	chk('and returns the newest one', lim != null && length(lim.transitions) == 1 ? lim.transitions[0].seq : null, 2);

	let miss = ask('history', { uplink: 'nope' });
	chk('unknown uplink filter returns empty list', miss != null ? length(miss.transitions) : null, 0);

	// 3. interface.down transitions portal -> none at t=200.
	fs.__boot.secs = 200;
	rec.notify_cb({ type: 'interface.down', data: { interface: 'wan' } });
	drain_hotplug(uloop);

	// 4. Uplink leaves on netifd dump -> rollup-only transition none -> unknown at t=210.
	// With capacity=3, seq 1 is evicted and seqs 4, 3, 2 remain.
	fs.__boot.secs = 210;
	fire_timers(uloop);
	chk('dump requested', length(rec.deferred), 1);
	if (length(rec.deferred) != 1)
		return;
	netifd.interfaces = [];
	rec.deferred[0](0, dump());

	h = ask('history', {});
	chk('ring buffer caps entries at capacity', h != null ? length(h.transitions) : null, 3);
	chk('total keeps full count across evictions', h != null ? h.total : null, 4);
	if (h != null && length(h.transitions) == 3) {
		chk('newest entry is rollup-only transition', h.transitions[0].uplink, null);
		chk('rollup transitioned from none', h.transitions[0].from, 'none');
		chk('rollup transitioned to unknown', h.transitions[0].to, 'unknown');
		chk('rollup reason is no_uplink', h.transitions[0].reason, 'no_uplink');
		chk('rollup duration was 10s', h.transitions[0].duration, 10);
		chk('second entry is wan -> none', h.transitions[1].to, 'none');
		chk('oldest kept entry is seq 2 (seq 1 evicted)', h.transitions[2].seq, 2);
	}

	let wan_only = ask('history', { uplink: 'wan' });
	chk('uplink filter excludes rollup-only entries', wan_only != null ? length(wan_only.transitions) : null, 2);
}

function answer_ping(p, code, text) {
	let f = arg_ending(p, '.ping');
	if (f != null && text != null)
		fs.__files[f] = text;
	finish(p, code);
}

function raw_bytes(arr) {
	let hex = '';
	for (let b in arr)
		hex = hex + sprintf('%02x', b & 0xff);
	return hexdec(hex);
}

function make_dns_reply_pkt(txid, host, rcode, ip_bytes_list) {
	let q = cl.dns_build_query(host, 'A', txid);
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
	for (let b in ip_bytes_list)
		pkt = pkt + raw_bytes([ 0xc0, 0x0c, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00, 0x00, 0x3c, 0x00, 0x04, b[0], b[1], b[2], b[3] ]);
	return pkt;
}

function drive_signal(rec, uloop) {
	fs.__boot.secs = 100;
	chk('initial cycle reaches full', answer_cycle(uloop, 'wan', '198.51.100.7'), true);
	drain_hotplug(uloop);

	let st = status_of('wan');
	chk('since is 100 after reaching full', st != null ? st.since : null, 100);

	// Two signals arrive close together -> second coalesces into first debounce timer.
	fs.__boot.secs = 150;
	let s1 = ask('signal', { source: 'hysteria', event: 'link_down', uplink: 'wan', reason: 'LINK_DOWN' });
	chk('first signal debounces', s1 != null && length(s1.results) == 1 ? s1.results[0].status : null, 'debouncing');
	chk('signal does not reset state to unknown', status_of('wan').state, 'full');
	chk('signal does not reset since', status_of('wan').since, 100);

	let s2 = ask('signal', { source: 'hysteria', event: 'link_down', uplink: 'wan', reason: 'PEER_DEAD' });
	chk('second signal coalesces', s2 != null && length(s2.results) == 1 ? s2.results[0].status : null, 'coalesced');

	// Debounce timer fires -> full test starts.
	fs.__boot.secs = 152;
	chk('debounce timer fires', fire_timers(uloop), 1);
	let c = next_proc(uloop, 'connectivity-probe');
	chk('full test started after debounce', c != null, true);
	if (c == null)
		return;

	// If link is still full, since MUST remain 100!
	answer_probe(c, '200 198.51.100.7 0.004 0.020 0.000 0.045 0.048', "success\n");
	st = status_of('wan');
	chk('re-probe confirming full keeps since=100 stable', st.since, 100);
	chk('re-probe updates last_probe to 152', st.last_probe, 152);
	chk('no extra history entry on unchanged state', ask('history', {}).total, 1);

	// Signal within cooldown is rejected with cooldown.
	fs.__boot.secs = 155;
	let s3 = ask('signal', { source: 'hysteria', event: 'link_down', uplink: 'wan' });
	chk('signal within cooldown returns cooldown', s3 != null && length(s3.results) == 1 ? s3.results[0].status : null, 'cooldown');

	// After cooldown, signal triggers full test that finds limited -> transition recorded with signal trigger.
	fs.__boot.secs = 170;
	let s4 = ask('signal', { source: 'hysteria', event: 'link_down', uplink: 'wan' });
	chk('signal after cooldown debounces', s4 != null && length(s4.results) == 1 ? s4.results[0].status : null, 'debouncing');
	fire_timers(uloop);
	c = next_proc(uloop, 'connectivity-probe');
	chk('probe started', c != null, true);
	if (c == null)
		return;
	finish(c, 28);
	drain_hotplug(uloop);

	st = status_of('wan');
	chk('uplink transitioned to limited', st.state, 'limited');
	chk('since updated on actual transition', st.since, 170);

	let h = ask('history', {});
	chk('transition recorded with signal trigger',
	    h != null && length(h.transitions) >= 1 ? h.transitions[0].trigger : null, 'signal:hysteria/link_down');
}

function drive_dns_race(rec, uloop) {
	let sock_mod = require('socket');

	let r = next_proc(uloop, 'connectivity-resolve');
	if (r != null)
		answer_resolver(r, '198.51.100.7');
	let c = next_proc(uloop, 'connectivity-probe');
	chk('https probe started', c != null, true);
	if (c == null)
		return;
	answer_probe(c, '200 198.51.100.7 0.005 0.025 0.060 0.090 0.095', "success\n");

	chk('bound UDP dns socket created', length(sock_mod.__sockets), 1);
	if (length(sock_mod.__sockets) != 1)
		return;
	let s = sock_mod.__sockets[0];
	chk('socket bound to eth0', s.opts[sock_mod.SO_BINDTODEVICE], 'eth0');
	chk('query sent to 8.8.8.8:53', length(s.sent) == 1 && s.sent[0].dst.address == '8.8.8.8' && s.sent[0].dst.port == 53, true);

	let q = s.sent[0].data;
	let txid = (ord(q, 0) << 8) | ord(q, 1);

	let forged = make_dns_reply_pkt(txid, 'www.google.com', 0, [ [ 31, 13, 73, 1 ] ]);
	let real = make_dns_reply_pkt(txid, 'www.google.com', 0, [ [ 142, 250, 190, 4 ] ]);
	sock_mod.__deliver(s, forged);
	sock_mod.__deliver(s, real);

	let st = status_of('wan');
	chk('Model 2 verdict is filtered when global https ok and dns poisoned', st != null ? st.state : null, 'filtered');
	chk('dns_poisoned flag is true', st != null ? st.dns_poisoned : null, true);
	chk('reason is dns_poisoned_race', st != null ? st.reason : null, 'dns_poisoned_race');
	chk('matrix global dns cell is poisoned', st != null && st.matrix.global && st.matrix.global.methods.dns ? st.matrix.global.methods.dns.state : null, 'poisoned');
	chk('matrix global https cell is full', st != null && st.matrix.global && st.matrix.global.methods.https ? st.matrix.global.methods.https.state : null, 'full');
}

function drive_targets(rec, uloop) {
	fs.__boot.secs = 100;
	chk('initial cycle reaches full', answer_cycle(uloop, 'wan', '198.51.100.7'), true);
	drain_hotplug(uloop);
	chk('initial since is 100', status_of('wan').since, 100);

	let bad1 = ask('targets_set', { group: 'builtin', targets: [] });
	chk('targets_set refuses builtin group', bad1 != null ? bad1.ok : null, false);
	let bad2 = ask('targets_remove', { group: 'builtin' });
	chk('targets_remove refuses builtin group', bad2 != null ? bad2.ok : null, false);
	let bad3 = ask('targets_set', {
		group: 'hysteria:hy',
		targets: [ { id: 'global', probes: [ { method: 'ping', host: '198.51.100.10', family: '4' } ] } ]
	});
	chk('targets_set refuses target id colliding with built-in', bad3 != null ? bad3.ok : null, false);

	fs.__boot.secs = 130;
	let ok1 = ask('targets_set', {
		group: 'hysteria:hy',
		targets: [
			{
				id: 'lac-1',
				label: 'LAC US1',
				probes: [
					{ method: 'https', url: 'https://198.51.100.10:443/', accept_any_http: true, family: '4' },
					{ method: 'ping', host: '198.51.100.10', family: '4', periodic: true }
				]
			}
		]
	});
	chk('targets_set accepts hysteria:hy group', ok1 != null && ok1.ok && ok1.count == 1, true);

	let c = next_proc(uloop, 'connectivity-probe');
	chk('LAC https probe started', c != null, true);
	if (c != null)
		answer_probe(c, '404 198.51.100.10 0.001 0.015 0.040 0.055 0.060', 'Not Found');
	let p = next_proc(uloop, 'connectivity-ping');
	chk('LAC ping probe started', p != null, true);
	if (p != null)
		answer_ping(p, 0, "64 bytes from 198.51.100.10: seq=0 time=15.0 ms\n1 packets transmitted, 1 packets received, 0% packet loss\n");

	let st = status_of('wan');
	chk('addon target appears in matrix', st.matrix['hysteria:hy/lac-1'] != null, true);
	chk('addon target marked builtin=false', st.matrix['hysteria:hy/lac-1'].builtin, false);
	chk('addon https accept_any_http marks 404 as full', st.matrix['hysteria:hy/lac-1'].methods.https.state, 'full');
	chk('addon ping cell recorded', st.matrix['hysteria:hy/lac-1'].methods.ping.state, 'full');
	chk('targets_set never resets uplink since', st.since, 100);

	let ok2 = ask('targets_set', {
		group: 'hysteria:hy',
		targets: [ { id: 'lac-2', label: 'LAC JP1', probes: [ { method: 'ping', host: '198.51.100.20', family: '4' } ] } ]
	});
	chk('targets_set replaces group atomically', ok2 != null && ok2.ok, true);
	p = next_proc(uloop, 'connectivity-ping');
	if (p != null)
		answer_ping(p, 1, "1 packets transmitted, 0 packets received, 100% packet loss\n");

	st = status_of('wan');
	chk('old lac-1 removed from matrix', st.matrix['hysteria:hy/lac-1'] == null, true);
	chk('new lac-2 present in matrix', st.matrix['hysteria:hy/lac-2'] != null, true);
	chk('failed addon LAC does not mark WAN limited', st.state, 'full');
	chk('and still keeps since=100', st.since, 100);

	let rm = ask('targets_remove', { group: 'hysteria:hy' });
	chk('targets_remove succeeds', rm != null && rm.ok && rm.removed, true);
	chk('lac-2 removed from matrix', status_of('wan').matrix['hysteria:hy/lac-2'] == null, true);

	// Mid-cycle replacement must NOT resurrect removed targets as builtin ghosts,
	// must skip remaining stale probes, and must probe the new targets once the
	// in-flight cycle completes.
	let ok3 = ask('targets_set', {
		group: 'hysteria:hy',
		targets: [
			{ id: 'lac-old-a', label: 'LAC Old A', probes: [ { method: 'ping', host: '198.51.100.31', family: '4' } ] },
			{ id: 'lac-old-b', label: 'LAC Old B', probes: [ { method: 'ping', host: '198.51.100.32', family: '4' } ] },
			{ id: 'lac-old-c', label: 'LAC Old C', probes: [ { method: 'ping', host: '198.51.100.33', family: '4' } ] }
		]
	});
	chk('mid-cycle setup targets_set succeeds', ok3 != null && ok3.ok && ok3.count == 3, true);

	p = next_proc(uloop, 'connectivity-ping');
	chk('lac-old-a ping started', p != null, true);
	if (p != null)
		answer_ping(p, 1, "1 packets transmitted, 0 packets received, 100% packet loss\n");

	let p_inflight = next_proc(uloop, 'connectivity-ping');
	chk('lac-old-b ping in flight', p_inflight != null, true);

	// Replace the group while lac-old-a is already in cyc.results, lac-old-b is
	// in flight, and lac-old-c is still queued.
	let ok4 = ask('targets_set', {
		group: 'hysteria:hy',
		targets: [
			{ id: 'lac-new-1', label: 'LAC New 1', probes: [ { method: 'ping', host: '198.51.100.41', family: '4' } ] }
		]
	});
	chk('mid-cycle replacement targets_set succeeds', ok4 != null && ok4.ok && ok4.count == 1, true);

	if (p_inflight != null)
		answer_ping(p_inflight, 1, "1 packets transmitted, 0 packets received, 100% packet loss\n");

	// lac-old-c must be skipped; the queued refresh for lac-new-1 starts instead.
	let p_new = next_proc(uloop, 'connectivity-ping');
	chk('queued replacement target cycle started after old cycle', p_new != null, true);
	chk('queued probe targets lac-new-1 (not stale lac-old-c)', p_new != null && has_arg(p_new, '198.51.100.41'), true);
	if (p_new != null)
		answer_ping(p_new, 0, "64 bytes from 198.51.100.41: seq=0 time=18.0 ms\n1 packets transmitted, 1 packets received, 0% packet loss\n");

	st = status_of('wan');
	chk('lac-old-a not resurrected', st.matrix['hysteria:hy/lac-old-a'] == null, true);
	chk('lac-old-b not resurrected', st.matrix['hysteria:hy/lac-old-b'] == null, true);
	chk('lac-old-c not resurrected', st.matrix['hysteria:hy/lac-old-c'] == null, true);
	chk('lac-new-1 present', st.matrix['hysteria:hy/lac-new-1'] != null, true);
	chk('lac-new-1 keeps addon metadata', st.matrix['hysteria:hy/lac-new-1'].builtin == false && st.matrix['hysteria:hy/lac-new-1'].group == 'hysteria:hy' && st.matrix['hysteria:hy/lac-new-1'].label == 'LAC New 1', true);
	chk('lac-new-1 ping measured full', st.matrix['hysteria:hy/lac-new-1'].methods.ping != null ? st.matrix['hysteria:hy/lac-new-1'].methods.ping.state : null, 'full');

	// Mid-cycle targets_remove must also leave no resurrected ghost rows.
	let ok5 = ask('targets_set', {
		group: 'hysteria:hy',
		targets: [
			{ id: 'lac-rm-a', label: 'LAC RM A', probes: [ { method: 'ping', host: '198.51.100.51', family: '4' } ] },
			{ id: 'lac-rm-b', label: 'LAC RM B', probes: [ { method: 'ping', host: '198.51.100.52', family: '4' } ] }
		]
	});
	chk('mid-cycle remove setup succeeds', ok5 != null && ok5.ok, true);
	p = next_proc(uloop, 'connectivity-ping');
	if (p != null)
		answer_ping(p, 1, "1 packets transmitted, 0 packets received, 100% packet loss\n");
	let p_rm = next_proc(uloop, 'connectivity-ping');
	let rm2 = ask('targets_remove', { group: 'hysteria:hy' });
	chk('mid-cycle targets_remove succeeds', rm2 != null && rm2.ok && rm2.removed, true);
	if (p_rm != null)
		answer_ping(p_rm, 1, "1 packets transmitted, 0 packets received, 100% packet loss\n");

	st = status_of('wan');
	chk('lac-rm-a not resurrected after mid-cycle remove', st.matrix['hysteria:hy/lac-rm-a'] == null, true);
	chk('lac-rm-b not resurrected after mid-cycle remove', st.matrix['hysteria:hy/lac-rm-b'] == null, true);
}

function drive_periodic(rec, uloop) {
	fs.__boot.secs = 100;

	let r = next_proc(uloop, 'connectivity-resolve');
	if (r != null)
		answer_resolver(r, '198.51.100.7');
	let c = next_proc(uloop, 'connectivity-probe');
	if (c != null)
		answer_probe(c, '200 198.51.100.7 0.004 0.018 0.000 0.040 0.042', "success\n");
	c = next_proc(uloop, 'connectivity-probe');
	if (c != null)
		answer_probe(c, '200 198.51.100.7 0.004 0.018 0.032 0.070 0.072', "success\n");
	let p = next_proc(uloop, 'connectivity-ping');
	chk('initial ping probe ran', p != null, true);
	if (p != null)
		answer_ping(p, 0, "64 bytes from 1.1.1.1: seq=0 time=12.0 ms\n64 bytes from 1.1.1.1: seq=1 time=16.0 ms\n2 packets transmitted, 2 packets received, 0% packet loss\n");
	drain_hotplug(uloop);

	let st = status_of('wan');
	chk('initial state is full', st.state, 'full');
	chk('initial since is 100', st.since, 100);
	chk('quality grade is good', st.quality != null ? st.quality.grade : null, 'good');
	chk('quality rtt_ms recorded', st.quality != null ? st.quality.rtt_ms : null, 14);
	chk('per-method periodic timers armed (ping + https only)', armed(uloop), '9000,540000');

	// Soft netifd route_changed while still up: MUST NOT reset since or flip state to unknown!
	fs.__boot.secs = 140;
	netifd.interfaces = [ {
		interface: 'wan', up: true, proto: 'dhcp', l3_device: 'eth0', device: 'eth0',
		route: [ { target: '0.0.0.0', mask: 0 }, { target: '::', mask: 0 } ],
		'dns-server': [ '192.0.2.53' ]
	} ];
	rec.notify_cb({ type: 'interface.update', data: { interface: 'wan' } });
	let dump_fired = false;
	for (let t in uloop.__timers) {
		if (t.armed && t.ms == 300) {
			t.armed = false;
			t.cb();
			dump_fired = true;
			break;
		}
	}
	chk('refresh debounce fired', dump_fired, true);
	chk('deferred dump requested', length(rec.deferred), 1);
	if (length(rec.deferred) == 1)
		rec.deferred[0](0, dump());

	chk('soft route_changed keeps state full while re-probing', status_of('wan').state, 'full');
	chk('soft route_changed keeps since=100 intact', status_of('wan').since, 100);
}

const SCENARIOS = {
	full: drive_full,
	no_probe: drive_no_probe,
	no_config: drive_no_probe,
	auto_off: drive_auto_off,
	stalled: drive_stalled,
	curl_missing: drive_curl_missing,
	netifd: drive_netifd,
	rearm: drive_rearm,
	discover: drive_discover,
	portal: drive_portal,
	config: drive_config,
	rundir: drive_rundir,
	no_clock: drive_no_clock,
	history: drive_history,
	signal: drive_signal,
	dns_race: drive_dns_race,
	targets: drive_targets,
	periodic: drive_periodic
};

function drive() {
	let uloop = require('uloop');

	bus = require('ubus');

	let rec = bus.__rec;

	printf("scenario %s\n", which);

	if (rec.methods == null) {
		printf("  FAIL the daemon published no object\n");
		exit(1);
	}

	if (!exists(SCENARIOS, which)) {
		printf("  FAIL there is no scenario of that name\n");
		exit(1);
	}

	SCENARIOS[which](rec, uloop);

	if (fail) {
		printf("\nscenario %s: %d check(s) failed\n", which, fail);
		exit(1);
	}

	printf("\nscenario %s: all checks passed\n", which);
}

return {
	config: config,
	netifd: netifd,
	dump: dump,
	drive: drive
};
