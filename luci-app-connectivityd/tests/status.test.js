'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const harness = require('./harness.js');

const dom = harness.dom;

function settle() {
	return new Promise(function(resolve) { setImmediate(resolve); }).then(function() {
		return new Promise(function(resolve) { setImmediate(resolve); });
	});
}

function noAnswer() {
	return new Promise(function() {});
}

function sampleStatus(over) {
	return Object.assign({
		schema: 2,
		instance: '4242.10000',
		generation: 4,
		global: 'filtered',
		global_previous: 'full',
		global_reason: 'dns_poisoned_race',
		global_since: 200,
		global_age: 45,
		uptime: 245,
		uplinks: {
			wan: {
				name: 'wan',
				interface: 'wan',
				device: 'eth0',
				state: 'filtered',
				previous: 'full',
				dns_poisoned: true,
				reason: 'dns_poisoned_race',
				detail: 'conflicting replies: 31.13.73.1 vs 142.250.190.4',
				portal_host: null,
				since: 200,
				age: 45,
				last_probe: 240,
				probing: false,
				probe_mode: null,
				up: true,
				families: { '4': 'filtered', '6': 'none' },
				quality: {
					grade: 'good',
					rtt_ms: 14.5,
					rtt_min_ms: 12.0,
					rtt_max_ms: 18.0,
					jitter_ms: 1.8,
					loss_pct: 0,
					samples: 20,
					dns_ms: 11.2,
					tcp_ms: 16.0,
					tls_ms: 31.0,
					ttfb_ms: 68.0
				},
				matrix: {
					global: {
						group: 'builtin',
						label: 'Global',
						builtin: true,
						state: 'filtered',
						methods: {
							http:  { state: 'full', reason: 'ok', measured_at: 210, quality: { ttfb_ms: 41.0 } },
							https: { state: 'full', reason: 'ok', measured_at: 240, quality: { ttfb_ms: 68.0, tls_ms: 31.0 } },
							dns:   { state: 'poisoned', reason: 'dns_poisoned_race', detail: 'conflicting replies: 31.13.73.1 vs 142.250.190.4', measured_at: 210, quality: { dns_ms: 11.2 } },
							ping:  { state: 'full', reason: 'ok', measured_at: 240, quality: { rtt_ms: 14.5, jitter_ms: 1.8, loss_pct: 0, samples: 20 } }
						}
					},
					'hysteria:hy/lac-1': {
						group: 'hysteria:hy',
						label: 'LAC US1',
						builtin: false,
						state: 'full',
						methods: {
							https: { state: 'full', reason: 'ok', measured_at: 230, quality: { ttfb_ms: 92.0 } },
							ping:  { state: 'full', reason: 'ok', measured_at: 240, quality: { rtt_ms: 85.0, loss_pct: 0, samples: 10 } }
						}
					}
				}
			}
		}
	}, over);
}

function sampleHistory(over) {
	return Object.assign({
		schema: 2,
		instance: '4242.10000',
		generation: 4,
		uptime: 245,
		capacity: 100,
		total: 2,
		transitions: [
			{
				seq: 2,
				generation: 4,
				at: 200,
				age: 45,
				uplink: 'wan',
				interface: 'wan',
				device: 'eth0',
				from: 'full',
				to: 'filtered',
				duration: 90,
				trigger: 'signal:hysteria/link_down',
				reason: 'dns_poisoned_race',
				detail: 'conflicting replies: 31.13.73.1 vs 142.250.190.4',
				portal_host: null,
				dns_poisoned: true,
				families: { '4': 'filtered', '6': 'none' },
				quality: { rtt_ms: 14.5, loss_pct: 0 },
				global: 'filtered',
				global_previous: 'full',
				global_changed: true
			},
			{
				seq: 1,
				generation: 3,
				at: 110,
				age: 135,
				uplink: null,
				interface: null,
				device: null,
				from: 'none',
				to: 'unknown',
				duration: 10,
				trigger: 'netifd',
				reason: 'no_uplink',
				detail: null,
				portal_host: null,
				families: null,
				global: 'unknown',
				global_previous: 'none',
				global_changed: true
			}
		]
	}, over);
}

function open(answers) {
	const s = harness.stage();
	const conn = harness.loadShared(s);
	const map = Object.assign({
		'connectivity.status': sampleStatus(),
		'connectivity.history': sampleHistory(),
		'connectivity.recheck': { schema: 2, results: [ { uplink: 'wan', ok: true, reason: 'started' } ] },
		'session.access': { access: true }
	}, answers);

	s.answer = function(call) {
		const key = call.object + '.' + call.method;
		const a = map[key];
		if (!Object.prototype.hasOwnProperty.call(map, key))
			throw new Error('no answer for ' + key);
		if (a instanceof Error)
			throw a;
		return (typeof a == 'function') ? a(call) : a;
	};

	const root = harness.loadStatus(s, conn).render();
	const selects = dom.byTag(root, 'select');

	return {
		s: s,
		conn: conn,
		answers: map,
		root: root,
		uplinkSelect: selects[0],
		stateSelect: selects[1]
	};
}

function bodyRows(table) {
	return dom.byTag(table, 'tr').slice(1).map(function(tr) {
		return dom.byTag(tr, 'td').map(function(td) { return dom.visibleText(td).trim(); });
	});
}

test('renders schema 2 summary, split IPv4/IPv6 without Reason column, matrix without built-in badge, and transition history without descriptive prose', async function() {
	const hostile = '<img src=x onerror=alert(1)>';
	const st = sampleStatus();
	st.uplinks.wan.matrix['hysteria:hy/lac-1'].label = hostile;

	const p = open({ 'connectivity.status': st });
	await settle();

	const txt = dom.visibleText(p.root);
	assert.match(txt, /Filtered/);
	assert.match(txt, /DNS poisoned: wan/);
	assert.doesNotMatch(txt, /Live per-uplink connectivity|Updates every 3 seconds|Internet confirmed|built-in/);

	const tables = dom.byTag(p.root, 'table');
	assert.equal(tables.length, 3); // uplinks + wan matrix + history

	const uHeaders = dom.byTag(dom.byTag(tables[0], 'tr')[0], 'th').map(function(th) { return dom.visibleText(th).trim(); });
	assert.deepEqual(uHeaders, [ 'Uplink', 'Device', 'State', 'Link quality', 'IPv4', 'IPv6', 'Age', 'Re-check' ]);

	const uRows = bodyRows(tables[0]);
	assert.equal(uRows.length, 1);
	assert.match(uRows[0][3], /Good.*RTT 14\.5 ms/);
	assert.equal(uRows[0][4], 'Filtered');
	assert.equal(uRows[0][5], 'None');

	const mRows = bodyRows(tables[1]);
	assert.equal(mRows.length, 2); // Global first, then addon LAC
	assert.equal(mRows[0][0], 'Globalglobal');
	assert.match(mRows[0][4], /Poisoned/);
	assert.match(mRows[0][5], /14\.5 ms/);
	assert.match(mRows[1][0], /<img src=x onerror=alert\(1\)>.*hysteria:hy/);

	const hRows = bodyRows(tables[2]);
	assert.equal(hRows.length, 2);
	assert.match(hRows[0][2], /Full →\s+Filtered.*global/);
	assert.equal(hRows[0][4], 'Signal (hysteria/link_down)');
	assert.equal(hRows[0][6], '#4');

	assert.equal(dom.withMarkup(p.root).length, 0);
});

test('transition history filters by uplink and filtered state', async function() {
	const p = open();
	await settle();

	const histTable = dom.byTag(p.root, 'table')[2];
	assert.equal(bodyRows(histTable).length, 2);

	p.stateSelect.change('filtered');
	assert.equal(bodyRows(histTable).length, 1);
	assert.match(bodyRows(histTable)[0][1], /wan/);

	p.uplinkSelect.change('__global__');
	assert.equal(bodyRows(histTable).length, 0);
	assert.match(dom.visibleText(p.root), /No matching transitions/);
});

test('handles loading timeout, absent daemon, and recheck ACL cleanly', async function(t) {
	t.mock.timers.enable({ apis: [ 'setTimeout' ] });

	const hang = open({
		'connectivity.status': noAnswer,
		'connectivity.history': noAnswer,
		'session.access': noAnswer
	});
	assert.match(dom.visibleText(hang.root), /Loading/);
	t.mock.timers.tick(10000);
	await settle();
	assert.match(dom.visibleText(hang.root), /Status unavailable/);

	const denied = open({ 'session.access': { access: false } });
	await settle();
	assert.equal(dom.byTag(denied.root, 'button').length, 0);
	assert.match(dom.visibleText(denied.root), /Not permitted/);
});
