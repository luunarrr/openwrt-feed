'use strict';

const fs = require('fs');
const path = require('path');
const fakeDom = require('./dom.js');

const REPO = path.join(__dirname, '..');
const RESOURCES = path.join(REPO, 'htdocs', 'luci-static', 'resources');

function format(fmt, args) {
	const re = /^(([^%]*)%('.|0|\x20)?(-)?(\d+)?(\.\d+)?(%|d|f|s))/;
	let str = fmt, out = '', used = 0;

	for (;;) {
		const a = re.exec(str);
		let subst, pad = ' ', minLength, param;

		if (!a)
			break;

		minLength = a[5];

		if (a[7] == '%') {
			out += a[2] + '%';
			str = str.substr(a[1].length);
			continue;
		}

		if (used < args.length)
			param = args[used++];

		if (a[3] && a[3].substr(0, 1) == "'")
			pad = a[3].substr(1, 1);
		else if (a[3])
			pad = a[3];

		if (param === undefined) {
			subst = '';
		}
		else {
			switch (a[7]) {
			case 'd':
				subst = Math.floor(+param || 0).toFixed(0);
				break;
			case 's':
				subst = param;
				break;
			case 'f':
				subst = a[6] ? (+param || 0.0).toFixed(+a[6].substring(1)) : (+param || 0.0);
				break;
			default:
				throw new Error('unsupported format conversion %' + a[7]);
			}
		}

		if (minLength) {
			subst = subst.toString();
			for (let i = subst.length; i < minLength; i++)
				subst = (a[4] == '-') ? subst + ' ' : pad + subst;
		}

		out += a[2] + subst;
		str = str.substr(a[1].length);
	}

	return out + str;
}

function installFormat() {
	Object.defineProperty(String.prototype, 'format', {
		value: function(...args) { return format(String(this), args); },
		configurable: true,
		writable: true
	});
}

function declareCall(s, options) {
	return function(...args) {
		const params = {};

		if (Array.isArray(options.params)) {
			for (let i = 0; i < options.params.length; i++)
				params[options.params[i]] = args[i];
		}

		const call = {
			object: options.object,
			method: options.method,
			args: args,
			params: JSON.parse(JSON.stringify(params)),
			nobatch: options.nobatch === true
		};

		s.calls.push(call);

		return new Promise(function(resolve) { resolve(s.answer(call)); });
	};
}

function makePoll(s) {
	return {
		add: function(fn, interval) {
			if (typeof fn != 'function')
				throw new TypeError('Invalid argument to poll.add');
			if (s.polled.indexOf(fn) > -1)
				return false;
			s.polled.push(fn);
			return true;
		},
		remove: function(fn) {
			const len = s.polled.length;
			s.polled = s.polled.filter(function(f) { return f !== fn; });
			return s.polled.length != len;
		}
	};
}

function makeForm() {
	class Option {
		constructor(name, title, description) {
			this.option = name;
			this.title = title;
			this.description = description;
			this.dependencies = [];
			this.choices = [];
		}

		value(key, label) {
			this.choices.push({ key: String(key), label: String(label != null ? label : key) });
		}

		depends(...args) {
			this.dependencies.push(args);
		}
	}

	class Flag extends Option {
		constructor(name, title, description) {
			super(name, title, description);
			this.enabled = '1';
			this.disabled = '0';
			this.default = this.disabled;
		}
	}

	class Value extends Option {}
	class ListValue extends Option {}

	class Section {
		constructor(kind, ...args) {
			this.kind = kind;
			this.args = args;
			this.tabs = [];
			this.options = {};
		}

		tab(name, title) {
			this.tabs.push({ name: name, title: title });
		}

		taboption(tab, Cls, name, ...rest) {
			const o = new Cls(name, ...rest);
			o.tab = tab;
			this.options[name] = o;
			return o;
		}

		option(Cls, name, ...rest) {
			const o = new Cls(name, ...rest);
			this.options[name] = o;
			return o;
		}
	}

	class NamedSection extends Section {
		constructor(...args) { super('NamedSection', ...args); }
	}

	class GridSection extends Section {
		constructor(...args) { super('GridSection', ...args); }
	}

	class Map {
		constructor(config, title, description) {
			this.config = config;
			this.title = title;
			this.description = description;
			this.sections = [];
		}

		section(Cls, ...args) {
			const s = new Cls(...args);
			this.sections.push(s);
			return s;
		}

		render() {
			return Promise.resolve(this);
		}
	}

	return {
		Map: Map,
		NamedSection: NamedSection,
		GridSection: GridSection,
		Flag: Flag,
		Value: Value,
		ListValue: ListValue
	};
}

function stage() {
	const s = {
		polled: [],
		calls: [],
		answer: function() { return 4; }
	};

	s.L = {
		isObject: function(v) { return (v != null && typeof v == 'object'); },
		resolveDefault: function(value, def) { return Promise.resolve(value).catch(function() { return def; }); }
	};

	s.rpc = {
		declare: function(options) { return declareCall(s, options); },
		getStatusText: function(code) { return 'status ' + code; }
	};

	s.poll = makePoll(s);
	s.baseclass = { extend: function(members) { return members; } };
	s.dom = fakeDom.makeDom();
	s.E = function(...args) { return s.dom.create(...args); };
	s.form = makeForm();

	return s;
}

function load(rel, deps) {
	const src = fs.readFileSync(path.join(RESOURCES, rel), 'utf8');
	const names = Object.keys(deps);
	const fn = new Function(...names, src);

	return fn(...names.map(function(n) { return deps[n]; }));
}

function loadShared(s) {
	return load('connectivity.js', {
		baseclass: s.baseclass,
		rpc: s.rpc,
		L: s.L,
		_: function(text) { return text; }
	});
}

function loadStatus(s, conn) {
	return load('view/connectivity/status.js', {
		view: { extend: function(members) { return members; } },
		poll: s.poll,
		dom: s.dom,
		conn: conn,
		L: s.L,
		E: s.E,
		_: function(text) { return text; }
	});
}

function loadConfig(s) {
	return load('view/connectivity/config.js', {
		view: { extend: function(members) { return members; } },
		form: s.form,
		L: s.L,
		_: function(text) { return text; }
	});
}

function filesUnder(dir) {
	const out = [];

	fs.readdirSync(path.join(REPO, dir), { withFileTypes: true }).forEach(function(entry) {
		const rel = dir + '/' + entry.name;

		if (entry.isDirectory())
			filesUnder(rel).forEach(function(f) { out.push(f); });
		else
			out.push(rel);
	});

	return out.sort();
}

function read(rel) {
	return fs.readFileSync(path.join(REPO, rel), 'utf8');
}

installFormat();

module.exports = {
	stage: stage,
	load: load,
	loadShared: loadShared,
	loadStatus: loadStatus,
	loadConfig: loadConfig,
	dom: fakeDom,
	filesUnder: filesUnder,
	read: read,
	format: format
};
