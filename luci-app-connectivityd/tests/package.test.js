'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const harness = require('./harness.js');

function target(rel) {
	if (rel.indexOf('htdocs/') == 0)
		return '$(1)/www/' + rel.substring('htdocs/'.length);

	return '$(1)/' + rel.substring('root/'.length);
}

test('every shipped file has an install line in the Makefile and vice versa', function() {
	const makefile = harness.read('Makefile');
	const shipped = harness.filesUnder('htdocs').concat(harness.filesUnder('root'));

	assert.ok(shipped.length > 0);

	shipped.forEach(function(rel) {
		assert.ok(makefile.indexOf('./' + rel + ' ') > -1 || makefile.indexOf('./' + rel + '\t') > -1 || makefile.indexOf('./' + rel + '\n') > -1,
			'no install source for ' + rel);
		assert.ok(makefile.indexOf(target(rel) + '\n') > -1, 'no install target for ' + rel);
	});

	const mentioned = [];
	const re = /\.\/((?:htdocs|root)\/[A-Za-z0-9._\/-]+)/g;
	let m;
	while ((m = re.exec(makefile)) !== null)
		mentioned.push(m[1]);

	assert.deepEqual(mentioned.sort(), shipped.slice().sort());
});

test('every member of connectivity.js that status.js uses exists', function() {
	const conn = harness.loadShared(harness.stage());
	const src = harness.read('htdocs/luci-static/resources/view/connectivity/status.js');
	const used = new Set();
	const pattern = /\bconn\.([A-Za-z_][A-Za-z0-9_]*)/g;
	let m;

	while ((m = pattern.exec(src)) !== null)
		used.add(m[1]);

	assert.ok(used.size > 0);

	used.forEach(function(name) {
		assert.ok(Object.prototype.hasOwnProperty.call(conn, name), 'status.js uses conn.' + name + ', which connectivity.js does not export');
	});
});

test('ACL separates read-only status/history/targets, write recheck/signal, and UCI config', function() {
	const acl = JSON.parse(harness.read('root/usr/share/rpcd/acl.d/luci-app-connectivityd.json'));
	const status = acl['luci-app-connectivityd-status'];
	const recheck = acl['luci-app-connectivityd-recheck'];
	const config = acl['luci-app-connectivityd-config'];

	assert.deepEqual(status.read.ubus.connectivity, [ 'list', 'status', 'history', 'targets' ]);
	assert.equal(status.write, undefined);
	assert.deepEqual(recheck.write.ubus.connectivity, [ 'recheck', 'signal' ]);
	assert.equal(recheck.read, undefined);
	assert.deepEqual(config.read.uci, [ 'connectivity' ]);
	assert.deepEqual(config.write.uci, [ 'connectivity' ]);
});

test('menu exposes separate Status and Network config pages with distinct ACLs', function() {
	const menu = JSON.parse(harness.read('root/usr/share/luci/menu.d/luci-app-connectivityd.json'));

	assert.equal(menu['admin/status/connectivity'].action.path, 'connectivity/status');
	assert.deepEqual(menu['admin/status/connectivity'].depends.acl, [ 'luci-app-connectivityd-status' ]);
	assert.equal(menu['admin/network/connectivity'].action.path, 'connectivity/config');
	assert.deepEqual(menu['admin/network/connectivity'].depends.acl, [ 'luci-app-connectivityd-config' ]);
});
