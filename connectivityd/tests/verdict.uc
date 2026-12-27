#!/usr/bin/ucode -R
// Exercises the debounce, the cadence and the jitter in files/classify.uc.
//
//   ucode -R tests/verdict.uc
//
// These are the parts that decide how a router behaves over time rather than
// what it says about one response, and each of them guards against a specific
// failure:
//
//   the asymmetric debounce   entering portal on a single result would have
//                             every router on a lossy line announce a captive
//                             portal each time one response is mangled, and
//                             portal is the state consumers act on hardest.
//                             Recovery is not debounced at all, because the
//                             moment the internet works again is the moment
//                             somebody is sitting in front of a browser.
//   the cadence               a router in the steady state must be quiet, and
//                             a router in trouble must back off rather than
//                             hammer a link that is already struggling.
//   the jitter                a thousand routers returning from one power cut
//                             boot together and seed any RNG they have from a
//                             clock that is 1970 on all of them, so the
//                             spread has to come from something that actually
//                             differs between them.

let dir = sourcepath(0, true);
if (!dir)
	dir = '.';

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

// The debounce as the daemon drives it: a record in, a measurement in, a record
// out. Nothing is stored anywhere, which is what makes a sequence of cycles a
// list of calls in a test.
function run(start, measurements) {
	let rec = { state: start, pending: null, count: 0 };
	let changes = 0;

	for (let m in measurements) {
		rec = cl.settle(rec, m);
		if (rec.changed)
			changes = changes + 1;
	}

	rec.changes = changes;
	return rec;
}

// The debounce is there for one mangled response between two good ones, which
// must leave no trace. Two portal results on each side of a limited one are
// not two consecutive portal results.
function test_portal_debounce() {
	print("debounce: entering portal takes two consecutive results\n");
	chk('two are required', cl.required_streak(cl.PORTAL), 2);

	let r = run(cl.FULL, [ cl.PORTAL ]);
	chk('one portal result does not move the state', r.state, cl.FULL);
	chk('but it is remembered as pending', r.pending, cl.PORTAL);
	chk('and nothing is announced', r.changes, 0);

	r = run(cl.FULL, [ cl.PORTAL, cl.PORTAL ]);
	chk('two in a row do move it', r.state, cl.PORTAL);
	chk('exactly once', r.changes, 1);
	chk('and the pending slot is cleared', r.pending, null);

	r = run(cl.FULL, [ cl.PORTAL, cl.FULL, cl.PORTAL ]);
	chk('an interruption resets the count', r.state, cl.FULL);
	chk('and still nothing has been announced', r.changes, 0);

	r = run(cl.FULL, [ cl.PORTAL, cl.LIMITED, cl.PORTAL ]);
	chk('a different failure in between also resets it', r.state, cl.LIMITED);
}

test_portal_debounce();

// A portal that persists is not announced as a transition on each cycle. The
// daemon announces it as a repeat, which does not advance the generation.
function test_immediate_adoption() {
	print("debounce: everything else is adopted at once\n");
	chk('one is enough for full', cl.required_streak(cl.FULL), 1);
	chk('one is enough for limited', cl.required_streak(cl.LIMITED), 1);
	chk('one is enough for none', cl.required_streak(cl.NONE), 1);

	let r = run(cl.PORTAL, [ cl.FULL ]);
	chk('recovery is immediate', r.state, cl.FULL);
	chk('and is announced', r.changes, 1);

	r = run(cl.UNKNOWN, [ cl.LIMITED ]);
	chk('so is a first failure', r.state, cl.LIMITED);

	r = run(cl.FULL, [ cl.FULL, cl.FULL, cl.FULL ]);
	chk('a state that does not change announces nothing', r.changes, 0);

	r = run(cl.PORTAL, [ cl.PORTAL, cl.PORTAL, cl.PORTAL ]);
	chk('a persistent portal announces nothing further', r.changes, 0);
	chk('and stays where it is', r.state, cl.PORTAL);
}

test_immediate_adoption();

// The streak is a counter that only goes up, so the doubling must stay at its
// ceiling for each streak.
//
// portal is flat, because a portal ends when a person logs in, and a quick
// measurement makes their browser work while they still look at it.
//
// none arms no timer. With no route, netifd is what changes the answer, and
// the daemon subscribes to netifd. A timer would be a fork at each interval on
// a router with a spare WAN port and nothing connected to it.
function test_cadence() {
	print("cadence\n");
	let cfg = {
		interval_unknown: 5,
		interval_unknown_max: 60,
		interval_limited: 10,
		interval_limited_max: 600,
		interval_portal: 30,
		interval_full: 1800
	};

	chk('unknown starts at 5s', cl.interval_for(cl.UNKNOWN, 0, cfg), 5);
	chk('and doubles', cl.interval_for(cl.UNKNOWN, 1, cfg), 10);
	chk('and doubles again', cl.interval_for(cl.UNKNOWN, 2, cfg), 20);
	chk('and again', cl.interval_for(cl.UNKNOWN, 3, cfg), 40);
	chk('then stops at its ceiling rather than overshooting to 80',
	    cl.interval_for(cl.UNKNOWN, 4, cfg), 60);
	chk('however long it has been', cl.interval_for(cl.UNKNOWN, 4000, cfg), 60);

	chk('limited starts at 10s', cl.interval_for(cl.LIMITED, 0, cfg), 10);
	chk('and reaches its ceiling', cl.interval_for(cl.LIMITED, 20, cfg), 600);

	let cn_cfg = {
		interval_unknown: 5, interval_unknown_max: 60,
		interval_limited: 10, interval_limited_max: 600,
		interval_chinamainland: 15, interval_chinamainland_max: 300,
		interval_portal: 30, interval_full: 1800
	};
	chk('chinamainland starts at 15s', cl.interval_for(cl.CHINAMAINLAND, 0, cn_cfg), 15);
	chk('chinamainland doubles', cl.interval_for(cl.CHINAMAINLAND, 1, cn_cfg), 30);
	chk('chinamainland stops at ceiling', cl.interval_for(cl.CHINAMAINLAND, 20, cn_cfg), 300);
	chk('chinamainland falls back to limited cadence when unset', cl.interval_for(cl.CHINAMAINLAND, 0, cfg), 10);
	chk('chinamainland is adopted immediately', cl.required_streak(cl.CHINAMAINLAND), 1);
	chk('filtered is adopted immediately', cl.required_streak(cl.FILTERED), 1);
	chk('filtered defaults to 0s steady state', cl.interval_for(cl.FILTERED, 0, cfg), 0);
	chk('filtered honours explicit interval_filtered', cl.interval_for(cl.FILTERED, 0, { interval_filtered: 300 }), 300);

	chk('portal does not back off', cl.interval_for(cl.PORTAL, 0, cfg), 30);
	chk('at all', cl.interval_for(cl.PORTAL, 9, cfg), 30);

	chk('full is a heartbeat', cl.interval_for(cl.FULL, 0, cfg), 1800);
	chk('and stays one', cl.interval_for(cl.FULL, 5, cfg), 1800);

	chk('none arms no timer', cl.interval_for(cl.NONE, 0, cfg), 0);

	let quiet = {
		interval_unknown: 5, interval_unknown_max: 60,
		interval_limited: 10, interval_limited_max: 600,
		interval_portal: 30, interval_full: 0
	};
	chk('interval_full of 0 turns the heartbeat off', cl.interval_for(cl.FULL, 0, quiet), 0);
	chk('without affecting anything else', cl.interval_for(cl.LIMITED, 0, quiet), 10);
}

test_cadence();

// The lowest and the highest result over the only sources the daemon can
// supply, which are the hundred values of a hundredths field, and whether the
// results rise with the source.
function jitter_range(secs) {
	let lo = null, hi = null, last = null, rising = true;

	for (let s = 0; s < 100; s++) {
		let ms = cl.jitter(secs, s);

		if (lo == null || ms < lo)
			lo = ms;
		if (hi == null || ms > hi)
			hi = ms;
		if (last != null && ms <= last)
			rising = false;

		last = ms;
	}

	return { lo: lo, hi: hi, rising: rising };
}

// Deterministic given its entropy, because the entropy is an argument. The
// daemon passes the hundredths field of /proc/uptime, so every check of the
// spread uses sources from 0 to 99 and nothing else: a spread that only a
// wider source can reach is a spread the daemon never has.
function test_jitter() {
	print("jitter\n");
	chk('the bottom of the range', cl.jitter(5, 0), 4500);
	chk('the top', cl.jitter(5, 99), 5500);
	chk('just above the middle', cl.jitter(5, 50), 5005);
	chk('a source past the field wraps to the bottom', cl.jitter(5, 100), 4500);
	chk('and to the top', cl.jitter(5, 199), 5500);
	chk('a negative source is read by its size', cl.jitter(5, -99), 5500);
	chk('no source is the interval with no spread', cl.jitter(5, null), 5000);
	chk('for a heartbeat too', cl.jitter(1800, null), 1800000);

	let r = jitter_range(5);
	chk('the hundred sources reach the bottom of a 5s interval', r.lo, 4500);
	chk('and the top of it', r.hi, 5500);
	chk('with a different delay for each', r.rising, true);

	r = jitter_range(1800);
	chk('the hundred sources reach the bottom of a heartbeat', r.lo, 1620000);
	chk('and the top of it', r.hi, 1980000);
	chk('so a heartbeat is spread by six minutes', r.hi - r.lo, 360000);
	chk('with a different delay for each', r.rising, true);

	r = jitter_range(600);
	chk('the longest backoff is spread by two minutes', r.hi - r.lo, 120000);

	chk('no interval means no timer', cl.jitter(0, 42), 0);

	r = jitter_range(1);
	chk('there is a floor under a short interval', r.lo >= 500, true);
	chk('which still gets its tenth', r.hi, 1100);
}

test_jitter();

if (fail) {
	printf("\n%d check(s) failed\n", fail);
	exit(1);
}

print("\nall checks passed\n");
