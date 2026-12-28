'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const harness = require('./harness.js');

test('fetchStatus requires schema 2 and validates uplinks shape', async function() {
	const s = harness.stage();
	const conn = harness.loadShared(s);

	s.answer = function() {
		return {
			schema: 2,
			instance: '100.1',
			generation: 3,
			global: 'filtered',
			global_reason: 'dns_poisoned_race',
			uptime: 500,
			uplinks: { wan: { name: 'wan', state: 'filtered', dns_poisoned: true, reason: 'dns_poisoned_race' } }
		};
	};

	const ok = await conn.fetchStatus();
	assert.equal(ok.ok, true);
	assert.equal(ok.doc.global, 'filtered');
	assert.equal(s.calls[0].nobatch, true);

	s.answer = function() { return { schema: 1, uplinks: {} }; };
	const oldSchema = await conn.fetchStatus();
	assert.equal(oldSchema.ok, false);
	assert.equal(oldSchema.fault.kind, 'malformed');

	s.answer = function() { return 4; };
	const absent = await conn.fetchStatus();
	assert.equal(absent.ok, false);
	assert.equal(absent.fault.kind, 'absent');
});

test('fetchHistory, fetchTargets, and sendSignal handle schema 2 and faults', async function() {
	const s = harness.stage();
	const conn = harness.loadShared(s);

	s.answer = function(call) {
		if (call.method == 'history')
			return {
				schema: 2, instance: '100.1', generation: 4, uptime: 600, capacity: 100, total: 1,
				transitions: [ { seq: 1, generation: 4, uplink: 'wan', from: 'full', to: 'filtered', trigger: 'signal:hysteria/link_down' } ]
			};
		if (call.method == 'targets')
			return { schema: 2, groups: { builtin: { builtin: true, targets: [] } } };
		if (call.method == 'signal')
			return { schema: 2, results: [ { uplink: 'wan', accepted: true, status: 'debouncing' } ] };
		return 3;
	};

	const h = await conn.fetchHistory('wan', 25);
	assert.equal(h.ok, true);
	assert.equal(h.doc.transitions.length, 1);
	assert.deepEqual(s.calls[0].params, { uplink: 'wan', limit: 25 });

	const t = await conn.fetchTargets();
	assert.equal(t.ok, true);
	assert.ok(t.doc.groups.builtin);

	const sig = await conn.sendSignal('hysteria', 'link_down', 'wan', 'LINK_DOWN');
	assert.equal(sig.ok, true);
	assert.equal(sig.results[0].status, 'debouncing');

	s.answer = function() { return 3; };
	const unsup = await conn.fetchHistory();
	assert.equal(unsup.ok, false);
	assert.equal(unsup.fault.kind, 'unsupported');
});

test('quality helpers, concise state labels, triggers, and filterTransitions', function() {
	const conn = harness.loadShared(harness.stage());

	assert.equal(conn.stateText('full'), 'Full');
	assert.equal(conn.stateText('filtered'), 'Filtered');
	assert.equal(conn.stateText('poisoned'), 'Poisoned');
	assert.equal(conn.stateText('portal'), 'Portal');
	assert.equal(conn.stateText('chinamainland'), 'China only');
	assert.equal(conn.stateText('limited'), 'Limited');
	assert.equal(conn.stateText('none'), 'None');
	assert.equal(conn.stateText('unknown'), 'Unknown');
	assert.equal(conn.severity('poisoned'), 'poison');
	assert.equal(conn.severity('filtered'), 'poison');
	assert.equal(conn.reasonText('dns_poisoned_race'), 'DNS race injection');

	assert.equal(conn.qualityGradeText('good'), 'Good');
	assert.equal(conn.qualitySeverity('poor'), 'bad');
	assert.match(conn.qualitySummaryText({ rtt_ms: 16.4, jitter_ms: 1.3, loss_pct: 0, tls_ms: 34.5 }), /RTT 16\.4 ms.*jitter 1\.3 ms.*0% loss.*TLS 34\.5 ms/);

	assert.equal(conn.cellMetricText('dns', { state: 'poisoned' }), 'Poisoned');
	assert.equal(conn.cellMetricText('ping', { state: 'full', quality: { rtt_ms: 14.2, loss_pct: 5 } }), '14.2 ms · 5%');
	assert.equal(conn.triggerText('manual'), 'Manual');
	assert.equal(conn.triggerText('recheck:manual'), 'Manual');
	assert.equal(conn.triggerText('recheck:hysteria'), 'Re-check (hysteria)');
	assert.equal(conn.triggerText('recheck'), 'Re-check');
	assert.equal(conn.triggerText('signal:hysteria/link_down'), 'Signal (hysteria/link_down)');
	assert.equal(conn.triggerText('periodic_ping'), 'Periodic ping');

	const list = [
		{ seq: 3, uplink: null, to: 'unknown' },
		{ seq: 2, uplink: 'wan', to: 'filtered' },
		{ seq: 1, uplink: 'wwan', to: 'full' }
	];
	assert.deepEqual(conn.filterTransitions(list, '', 'filtered').map(function(x) { return x.seq; }), [ 2 ]);
	assert.deepEqual(conn.filterTransitions(list, '__global__', '').map(function(x) { return x.seq; }), [ 3 ]);
});
