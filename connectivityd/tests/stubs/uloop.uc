let timers = [];
let procs = [];

// A stand-in for uloop timers. A timer never fires on its own: it records
// whether it is armed and for how long, and the scenario fires it.
//
// It follows the three rules of the real module that a caller can get wrong.
// A timer made with a negative time is not armed. cancel() releases the
// callback, and set() does not bring it back: a timer that was cancelled can
// be armed again and then expires without a call. A timer that expires keeps
// its callback, so set() on it works. cancel() returns true only when the
// timer was armed.
function timer(ms, cb) {
	if ((type(ms) != 'int' && type(ms) != 'double') || type(cb) != 'function')
		return null;

	let t = { ms: ms, cb: cb, armed: ms >= 0, sets: 0 };

	push(timers, t);

	return {
		set: function(next) {
			t.ms = next;
			t.armed = true;
			t.sets = t.sets + 1;
			return true;
		},

		cancel: function() {
			let was_armed = t.armed;

			t.armed = false;
			t.cb = null;
			return was_armed;
		}
	};
}

// Let every timer that is armed now expire, and not the ones that an expiry
// arms. Returns the number of callbacks that ran, which leaves out a timer
// whose callback was released by cancel(). A timer that an earlier callback of
// the same round cancelled or set again does not expire in this round.
function fire() {
	let due = [];
	let ran = 0;

	for (let t in timers)
		if (t.armed)
			push(due, { timer: t, sets: t.sets });

	for (let d in due) {
		let t = d.timer;

		if (!t.armed || t.sets != d.sets)
			continue;

		t.armed = false;

		if (t.cb != null) {
			t.cb();
			ran = ran + 1;
		}
	}

	return ran;
}

// A stand-in for uloop child processes. Nothing is forked: the command, its
// arguments and its environment are recorded, and the scenario calls the exit
// callback with the exit code it wants the daemon to see. As in the real
// module, a call whose arguments have the wrong types starts nothing and
// returns null.
function process(cmd, args, env, cb) {
	if (type(cmd) != 'string' ||
	    (args != null && type(args) != 'array') ||
	    (env != null && type(env) != 'object') ||
	    type(cb) != 'function')
		return null;

	let p = { cmd: cmd, args: args, env: env, cb: cb, done: false };

	push(procs, p);

	let pid = length(procs);

	return { pid: function() { return pid; } };
}

// The loop itself. Where the real one would block and dispatch events, this
// one hands control to the scenario, which plays the events in a fixed order
// and returns when it has checked everything.
function handle(sock, cb, events) {
	let s = sock && sock.__sock ? sock.__sock : null;
	if (s)
		s.handle_cb = cb;

	return {
		delete: function() {
			if (s)
				s.handle_cb = null;
			return true;
		}
	};
}

function run() {
	require('scenario').drive();
}

return {
	__timers: timers,
	__procs: procs,
	__fire: fire,

	ULOOP_READ: 1,
	ULOOP_WRITE: 2,

	init: function() { return true; },
	guard: function(cb) { return true; },
	timer: timer,
	process: process,
	handle: handle,
	run: run,
	done: function() { return true; }
};
