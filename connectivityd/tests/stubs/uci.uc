let sc = require('scenario');

// A stand-in for the uci module, for running the daemon off a router.
//
// The configuration is the one the scenario defines: an object of global
// options, a list of probe sections and a list of uplink sections, each
// section carrying its name under '.name' as the real module gives it.
//
// A scenario whose configuration has loads set to false is a router on which
// the file cannot be read. The real module then returns null from load(), from
// get() and from foreach(), and foreach() calls nothing.
function cursor() {
	let config = sc.config;

	return {
		load: function(name) {
			return config.loads ? true : null;
		},

		get: function(pkg, section, option) {
			if (!config.loads)
				return null;
			if (section == 'globals' && exists(config.globals, option))
				return config.globals[option];
			return null;
		},

		foreach: function(pkg, stype, cb) {
			if (!config.loads)
				return null;

			let list = [];

			if (stype == 'probe')
				list = config.probes;
			else if (stype == 'uplink')
				list = config.uplinks;
			else if (stype == 'target' && config.targets)
				list = config.targets;

			for (let s in list)
				cb(s);

			return true;
		}
	};
}

return {
	cursor: cursor
};
