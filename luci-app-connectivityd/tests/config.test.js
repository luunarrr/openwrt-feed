'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const harness = require('./harness.js');

test('config view builds schema-2 Map with per-method periodic intervals, DNS race window, signals, quality thresholds, targets, uplinks, and probes', async function() {
	const s = harness.stage();
	const view = harness.loadConfig(s);
	const map = await view.render();

	assert.equal(map.config, 'connectivity');
	assert.equal(map.sections.length, 4); // globals, target, uplink, probe

	const globals = map.sections[0];
	assert.deepEqual(globals.tabs.map(function(t) { return t.name; }),
		[ 'general', 'periodic', 'intervals', 'timeouts', 'quality' ]);
	assert.ok(globals.options.periodic_interval_ping);
	assert.ok(globals.options.periodic_interval_https);
	assert.ok(globals.options.periodic_interval_dns);
	assert.ok(globals.options.periodic_interval_http);
	assert.ok(globals.options.periodic_interval_tcp);
	assert.ok(globals.options.dns_race_window_ms);
	assert.ok(globals.options.signal_debounce_ms);
	assert.ok(globals.options.quality_good_rtt_ms);
	assert.ok(globals.options.history_size);
	assert.equal(globals.options.hotplug, undefined);

	assert.equal(map.sections[1].args[1], 'Global Targets');
	assert.equal(map.sections[3].args[1], 'Probes');

	const probes = map.sections[3];
	assert.ok(probes.options.periodic);
	assert.ok(probes.options.target);
	assert.deepEqual(probes.options.type.choices.map(function(c) { return c.key; }),
		[ 'http', 'https', 'dns', 'ping', 'tcp' ]);
	assert.deepEqual(probes.options.expect_cidr.dependencies, [ [ 'type', 'dns' ] ]);
	assert.deepEqual(probes.options.expect_nxdomain.dependencies, [ [ 'type', 'dns' ] ]);
	assert.deepEqual(probes.options.port.dependencies, [ [ 'type', 'tcp' ] ]);
});
