let sc = require('scenario');

let rec = {
	name: null,
	methods: null,
	notifies: [],
	events: [],
	notify_cb: null,
	remove_cb: null,
	deferred: [],
	subscribes: 0
};

let last_error = null;

// Whether the object that a call names is on the bus. The only object the
// daemon calls is netifd's, and the scenario says whether netifd is there.
// Where it is not, the error that the real module keeps for error() is set.
function lookup(object) {
	if (object == 'network.interface' && sc.netifd.present) {
		last_error = null;
		return true;
	}

	last_error = sprintf("Failed to resolve object name '%s'", object);
	return false;
}

// Call a published method as ubusd delivers a call, with the test that the
// real module makes before the handler runs: a call that carries an argument
// whose name is not in the policy of the method, or whose type is not the type
// of the policy entry, is refused and the handler does not run. Returns
// { status, reply }, where status is 'ok', 'invalid_argument' or
// 'method_not_found'.
function invoke(method, args) {
	let def = (rec.methods != null) ? rec.methods[method] : null;

	if (def == null)
		return { status: 'method_not_found', reply: null };

	for (let name in args) {
		if (def.args == null || !exists(def.args, name))
			return { status: 'invalid_argument', reply: null };
		if (type(args[name]) != type(def.args[name]))
			return { status: 'invalid_argument', reply: null };
	}

	return { status: 'ok', reply: def.call({ args: args }) };
}

// A stand-in for the ubus module, for running the daemon off a router.
//
// Nothing is sent anywhere. What the daemon publishes, notifies and broadcasts
// is recorded in rec, the callbacks it registers are kept there so that the
// scenario can call them as netifd would, and a deferred call is answered when
// the scenario decides to answer it. The one synchronous call the daemon
// makes, the interface dump at start-up, is answered from the scenario.
//
// While netifd is not on the bus, call() returns null, and defer() returns
// null and keeps no callback, which is what the real module does when the
// name of the object cannot be resolved.
function connect() {
	return {
		publish: function(name, methods) {
			rec.name = name;
			rec.methods = methods;

			return {
				notify: function(kind, data) {
					push(rec.notifies, { type: kind, data: data });
					return true;
				}
			};
		},

		call: function(object, method, args) {
			if (!lookup(object))
				return null;
			if (method == 'dump')
				return sc.dump();
			return null;
		},

		defer: function(object, method, args, cb) {
			if (!lookup(object))
				return null;

			push(rec.deferred, cb);
			return { pending: true };
		},

		subscriber: function(notify_cb, remove_cb, patterns) {
			rec.notify_cb = notify_cb;
			rec.remove_cb = remove_cb;

			return {
				subscribe: function(name) {
					rec.subscribes = rec.subscribes + 1;
					return true;
				}
			};
		},

		event: function(name, data) {
			push(rec.events, { name: name, data: data });
			return true;
		},

		listener: function(pattern, cb) {
			rec.listener_cb = cb;
			return { remove: function() { return true; } };
		}
	};
}

return {
	__rec: rec,
	__invoke: invoke,

	connect: connect,
	guard: function(cb) { return true; },
	error: function() { return last_error; }
};
