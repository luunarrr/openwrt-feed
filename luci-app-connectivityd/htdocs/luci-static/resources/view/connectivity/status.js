'use strict';
'require view';
'require poll';
'require dom';
'require connectivity as conn';

/* Overview, Target x Method Matrix, Link Quality, and Transition History view
 * for connectivityd (schema 2). */

var UPLINK_COLUMNS = {
	uplink: _('Uplink'),
	device: _('Device'),
	state: _('State'),
	quality: _('Link quality'),
	families: _('IPv4 / IPv6'),
	reason: _('Reason'),
	age: _('In state / Last probe'),
	action: _('Re-check')
};

var MATRIX_COLUMNS = {
	target: _('Target'),
	state: _('State'),
	http: 'HTTP',
	https: 'HTTPS',
	dns: 'DNS',
	ping: 'Ping',
	tcp: 'TCP'
};

var HISTORY_COLUMNS = {
	time: _('Time'),
	uplink: _('Uplink'),
	transition: _('Transition'),
	duration: _('Previous duration'),
	trigger: _('Trigger'),
	reason: _('Reason & details'),
	gen: _('Gen')
};

function alertBox(cls, head, lines) {
	var children = [ E('strong', {}, [ head ]) ];

	lines.forEach(function(line) {
		children.push(E('br'));
		children.push(line);
	});

	return E('div', { 'class': 'alert-message ' + cls }, children);
}

function progress(text) {
	return E('p', {}, [ E('em', { 'class': 'spinning' }, [ text ]) ]);
}

function thrownText(e) {
	return (e != null && e.message != null) ? String(e.message) : String(e);
}

function headingRow(labels, numeric) {
	return E('tr', { 'class': 'tr table-titles' }, labels.map(function(label) {
		return E('th', { 'class': numeric.hasOwnProperty(label) ? 'th conn-num' : 'th' }, [ label ]);
	}));
}

function setRows(table, header, rows) {
	while (table.lastChild && table.lastChild !== header)
		table.removeChild(table.lastChild);

	rows.forEach(function(row) { table.appendChild(row); });
}

function led(sev) {
	return E('span', { 'class': 'conn-led conn-' + sev });
}

function stateLed(state) {
	return led(conn.severity(state));
}

function stateBadge(state, probing, probeMode) {
	var nodes = [ stateLed(state), ' ', conn.stateText(state) ];

	if (probing === true) {
		nodes.push(' · ');
		nodes.push(probeMode == 'periodic' ? _('periodic probe') : _('checking now'));
	}

	return nodes;
}

function qualityNodes(q) {
	var summary;

	if (!L.isObject(q))
		return [ conn.NOT_KNOWN ];

	summary = conn.qualitySummaryText(q);
	return [
		E('div', { 'style': 'white-space:nowrap' }, [
			led(conn.qualitySeverity(q.grade)), ' ',
			E('strong', {}, [ conn.qualityGradeText(q.grade) ])
		]),
		summary ? E('div', { 'class': 'conn-sub conn-num' }, [ summary ]) : ''
	];
}

function familyNodes(families) {
	var f = L.isObject(families) ? families : {};

	return [
		E('div', { 'class': 'conn-fam-line' }, [
			E('span', { 'class': 'conn-fam-tag' }, [ 'v4' ]), ' ',
			stateLed(f['4']), ' ', conn.stateText(f['4'])
		]),
		E('div', { 'class': 'conn-fam-line' }, [
			E('span', { 'class': 'conn-fam-tag' }, [ 'v6' ]), ' ',
			stateLed(f['6']), ' ', conn.stateText(f['6'])
		])
	];
}

function recheckResult(reply, name) {
	var started = false;

	if (!reply.ok && (reply.fault.kind == 'absent' || reply.fault.kind == 'denied'))
		return alertBox('danger', _('The re-check did not start'), [ reply.fault.text ]);

	if (!reply.ok)
		return alertBox('danger', _('No usable answer to the re-check request'), [
			reply.fault.text,
			_('It is not known if a check started; the table shows "checking now" if it did.')
		]);

	if (!reply.results.length)
		return alertBox('warning', _('Re-check request answered at %s').format(conn.clock(reply.at)), [
			name == null
				? _('connectivityd has no uplink to check.')
				: _('connectivityd does not measure an uplink named %s now.').format(name)
		]);

	reply.results.forEach(function(r) {
		if (L.isObject(r) && r.ok === true)
			started = true;
	});

	return alertBox(started ? 'info' : 'warning',
		_('Re-check request answered at %s').format(conn.clock(reply.at)),
		reply.results.map(conn.recheckText).concat(started
			? [ _('The table updates automatically when the check finishes.') ]
			: [ _('No new check started.') ]));
}

function drawRecheckButton(page, holder, btnState, target, idleLabel) {
	var label;

	if (page.may === false) {
		if (btnState.button !== null || btnState.label === null) {
			btnState.button = null;
			btnState.label = _('not permitted for this login');
			dom.content(holder, [ btnState.label ]);
		}
		return;
	}

	if (btnState.button === null) {
		btnState.button = E('button', {
			'class': 'btn cbi-button cbi-button-action',
			'click': function(ev) {
				ev.preventDefault();
				startRecheck(page, target);
			}
		}, [ '' ]);
		btnState.label = null;
		dom.content(holder, [ btnState.button ]);
	}

	label = (page.busy && page.target === target) ? _('Checking…') : idleLabel;
	btnState.button.disabled = page.busy;

	if (btnState.label !== label) {
		btnState.label = label;
		dom.content(btnState.button, [ label ]);
	}
}

function startRecheck(page, name) {
	function failed(e) {
		page.busy = false;
		dom.content(page.recheckResult, [ alertBox('danger', _('The re-check failed in the code of this page'), [ thrownText(e) ]) ]);
		drawAll(page);
	}

	if (page.busy)
		return;

	try {
		page.busy = true;
		page.target = name;
		dom.content(page.recheckResult, [ progress(name == null
			? _('Asking connectivityd to run a full check on every uplink…')
			: _('Asking connectivityd to run a full check on %s…').format(name)) ]);
		drawStatus(page);

		conn.recheck(name).then(function(reply) {
			page.busy = false;
			dom.content(page.recheckResult, [ recheckResult(reply, name) ]);
			drawStatus(page);
			return page.refresh();
		}).catch(failed);
	}
	catch (e) {
		failed(e);
	}
}

function newUplinkRow(page, name) {
	var r = {
		name: name,
		uplink: E('td', { 'class': 'td', 'data-title': UPLINK_COLUMNS.uplink }),
		device: E('td', { 'class': 'td', 'data-title': UPLINK_COLUMNS.device }),
		state: E('td', { 'class': 'td', 'style': 'white-space:nowrap', 'data-title': UPLINK_COLUMNS.state }),
		quality: E('td', { 'class': 'td', 'data-title': UPLINK_COLUMNS.quality }),
		families: E('td', { 'class': 'td', 'style': 'white-space:nowrap', 'data-title': UPLINK_COLUMNS.families }),
		reason: E('td', { 'class': 'td', 'data-title': UPLINK_COLUMNS.reason }),
		age: E('td', { 'class': 'td conn-num', 'data-title': UPLINK_COLUMNS.age }),
		action: E('td', { 'class': 'td', 'data-title': UPLINK_COLUMNS.action }),
		btnState: { button: null, label: null }
	};

	r.node = E('tr', { 'class': 'tr' }, [
		r.uplink, r.device, r.state, r.quality, r.families, r.reason, r.age, r.action
	]);

	return r;
}

function updateUplinkRow(page, r, u, docUptime) {
	var uplinkNodes = [ E('code', {}, [ r.name ]) ],
	    reasonNodes = [ conn.reasonText(u.reason) ],
	    adv = conn.advice(u.state),
	    ageNodes = [ conn.duration(u.age) ],
	    probeAgo;

	if (typeof u['interface'] == 'string' && u['interface'] != '' && u['interface'] != r.name)
		uplinkNodes.push(E('div', { 'class': 'conn-sub' }, [ _('iface %s').format(u['interface']) ]));

	if (typeof u.detail == 'string' && u.detail != '')
		reasonNodes.push(' — ' + u.detail);

	if (typeof u.portal_host == 'string' && u.portal_host != '')
		reasonNodes.push(' · ' + _('portal host %s').format(u.portal_host));

	if (u.dns_poisoned === true && u.state != 'filtered' && u.state != 'poisoned')
		reasonNodes.push(E('div', { 'class': 'conn-sub' }, [
			stateLed('poisoned'), ' ', _('DNS poisoning detected on this uplink')
		]));

	if (adv) {
		reasonNodes.push(E('br'));
		reasonNodes.push(adv);
	}

	if (conn.isFigure(docUptime) && conn.isFigure(u.last_probe) && docUptime >= u.last_probe) {
		probeAgo = conn.duration(docUptime - u.last_probe);
		ageNodes.push(E('div', { 'class': 'conn-sub' }, [ _('probed %s ago').format(probeAgo) ]));
	}
	else if (u.last_probe === null) {
		ageNodes.push(E('div', { 'class': 'conn-sub' }, [ _('not probed yet') ]));
	}

	dom.content(r.uplink, uplinkNodes);
	dom.content(r.device, [ (typeof u.device == 'string' && u.device != '') ? u.device : conn.NOT_KNOWN ]);
	dom.content(r.state, stateBadge(u.state, u.probing === true, u.probe_mode));
	dom.content(r.quality, qualityNodes(u.quality));
	dom.content(r.families, familyNodes(u.families));
	dom.content(r.reason, reasonNodes);
	dom.content(r.age, ageNodes);
	drawRecheckButton(page, r.action, r.btnState, r.name, _('Check again'));
}

function sortTargetKeys(matrix) {
	return Object.keys(matrix).filter(function(k) {
		return L.isObject(matrix[k]);
	}).sort(function(a, b) {
		var ra = matrix[a], rb = matrix[b];
		if (ra.builtin !== rb.builtin)
			return ra.builtin ? -1 : 1;
		if (a == 'global') return -1;
		if (b == 'global') return 1;
		if (a == 'chinamainland') return -1;
		if (b == 'chinamainland') return 1;
		return a < b ? -1 : (a > b ? 1 : 0);
	});
}

function matrixCardForUplink(uname, u, docUptime) {
	var matrix = L.isObject(u.matrix) ? u.matrix : {},
	    keys = sortTargetKeys(matrix),
	    header = headingRow([
	    	MATRIX_COLUMNS.target, MATRIX_COLUMNS.state,
	    	MATRIX_COLUMNS.http, MATRIX_COLUMNS.https,
	    	MATRIX_COLUMNS.dns, MATRIX_COLUMNS.ping, MATRIX_COLUMNS.tcp
	    ], {}),
	    rows;

	if (!keys.length) {
		return E('div', { 'class': 'conn-matrix-block' }, [
			E('h4', {}, [ E('code', {}, [ uname ]), ' ', E('small', { 'class': 'conn-sub' }, [ _('— no probe matrix yet') ]) ])
		]);
	}

	rows = keys.map(function(tkey) {
		var row = matrix[tkey],
		    label = (typeof row.label == 'string' && row.label != '') ? row.label : tkey,
		    methods = L.isObject(row.methods) ? row.methods : {},
		    groupBadge = row.builtin
		    	? E('span', { 'class': 'conn-badge' }, [ _('built-in') ])
		    	: E('span', { 'class': 'conn-badge conn-badge-addon' }, [ row.group || _('addon') ]),
		    cells = [
		    	E('td', { 'class': 'td', 'data-title': MATRIX_COLUMNS.target }, [
		    		E('strong', {}, [ label ]), ' ', groupBadge,
		    		(label != tkey) ? E('div', { 'class': 'conn-sub' }, [ tkey ]) : ''
		    	]),
		    	E('td', { 'class': 'td', 'style': 'white-space:nowrap', 'data-title': MATRIX_COLUMNS.state }, [
		    		stateLed(row.state), ' ', conn.stateText(row.state)
		    	])
		    ];

		conn.METHODS.forEach(function(m) {
			var cell = L.isObject(methods[m]) ? methods[m] : null;

			if (!cell) {
				cells.push(E('td', {
					'class': 'td conn-cell-empty',
					'data-title': MATRIX_COLUMNS[m]
				}, [ '—' ]));
				return;
			}

			cells.push(E('td', {
				'class': 'td conn-num',
				'style': 'white-space:nowrap',
				'title': conn.cellTooltip(label, m, cell, docUptime),
				'data-title': MATRIX_COLUMNS[m]
			}, [
				E('span', { 'class': 'conn-pill' }, [
					stateLed(cell.state), ' ', conn.cellMetricText(m, cell)
				])
			]));
		});

		return E('tr', { 'class': 'tr' }, cells);
	});

	return E('div', { 'class': 'conn-matrix-block' }, [
		E('h4', {}, [
			E('code', {}, [ uname ]),
			(typeof u.device == 'string' && u.device != '') ? ' — ' + u.device : ''
		]),
		E('div', { 'style': 'overflow-x:auto' }, [
			E('table', { 'class': 'table' }, [ header ].concat(rows))
		])
	]);
}

function drawSummary(page, doc, names) {
	var okCount = 0, poisonedNames = [], metaParts = [], lines = [], adv = conn.advice(doc.global), head;

	names.forEach(function(n) {
		var u = doc.uplinks[n];
		if (u.state == 'full' || u.state == 'filtered')
			okCount++;
		if (u.dns_poisoned === true)
			poisonedNames.push(n);
	});

	if (!names.length)
		head = '%s — %s'.format(conn.stateText(doc.global), _('no active uplinks'));
	else if (names.length == 1)
		head = '%s — %s'.format(conn.stateText(doc.global), _('1 uplink monitored'));
	else
		head = '%s — %d of %d uplinks reaching global web'.format(conn.stateText(doc.global), okCount, names.length);

	lines.push(_('Reason: %s.').format(conn.reasonText(doc.global_reason)));

	if (poisonedNames.length)
		lines.push(_('DNS poisoning active on: %s.').format(poisonedNames.join(', ')));

	if (adv)
		lines.push(adv);

	if (conn.isFigure(doc.global_age))
		metaParts.push(_('In this state for %s').format(conn.duration(doc.global_age)));
	if (conn.isFigure(doc.generation))
		metaParts.push(_('Generation #%d').format(doc.generation));
	if (conn.isFigure(doc.uptime))
		metaParts.push(_('Router uptime %s').format(conn.duration(doc.uptime)));
	if (typeof doc.instance == 'string' && doc.instance != '')
		metaParts.push(_('Instance %s').format(doc.instance));

	dom.content(page.summaryBanner, [ alertBox(conn.alertClass(doc.global), head, lines) ]);
	dom.content(page.summaryMeta, metaParts.length ? [ metaParts.join(' · ') ] : []);
	drawRecheckButton(page, page.summaryAction, page.summaryBtn, null, _('Check all uplinks'));
	page.summaryBar.style.display = '';
}

function drawStatus(page) {
	var cur = page.statusCurrent, doc, names, rows = [], key;

	if (cur === null)
		return;

	if (!cur.ok && cur.fault.kind == 'absent') {
		page.statusLast = null;
		page.uplinkRows = {};
		page.uplinkKeys = null;
		setRows(page.uplinkTable, page.uplinkHeader, []);
		page.uplinkWrap.style.display = 'none';
		page.summaryBar.style.display = 'none';
		dom.content(page.summaryBanner, [ alertBox('info', _('connectivityd is not running'), [ cur.fault.text ]) ]);
		dom.content(page.uplinkNotice, []);
		dom.content(page.matrixHolder, []);
		return;
	}

	if (cur.ok) {
		page.statusLast = cur;
		dom.content(page.uplinkNotice, []);
	}
	else {
		dom.content(page.uplinkNotice, [ alertBox('warning', _('The connectivity status could not be read'), [
			conn.staleText(cur.fault, page.statusLast ? page.statusLast.at : null)
		]) ]);
	}

	if (!page.statusLast) {
		page.uplinkWrap.style.display = 'none';
		page.summaryBar.style.display = 'none';
		dom.content(page.summaryBanner, []);
		dom.content(page.matrixHolder, []);
		return;
	}

	doc = page.statusLast.doc;
	names = Object.keys(doc.uplinks).filter(function(n) { return L.isObject(doc.uplinks[n]); }).sort();
	key = names.join('\n');

	drawSummary(page, doc, names);

	Object.keys(page.uplinkRows).forEach(function(n) {
		if (names.indexOf(n) < 0)
			delete page.uplinkRows[n];
	});

	if (!names.length) {
		page.uplinkKeys = null;
		setRows(page.uplinkTable, page.uplinkHeader, []);
		page.uplinkWrap.style.display = 'none';
		dom.content(page.matrixHolder, [ E('p', {}, [ _('No uplink matrix available.') ]) ]);
		if (cur.ok)
			dom.content(page.uplinkNotice, [ E('p', {}, [ _('connectivityd is running and currently reports no uplink.') ]) ]);
		return;
	}

	names.forEach(function(n) {
		if (!page.uplinkRows.hasOwnProperty(n))
			page.uplinkRows[n] = newUplinkRow(page, n);

		updateUplinkRow(page, page.uplinkRows[n], doc.uplinks[n], doc.uptime);
		rows.push(page.uplinkRows[n].node);
	});

	if (page.uplinkKeys !== key) {
		setRows(page.uplinkTable, page.uplinkHeader, rows);
		page.uplinkKeys = key;
	}

	page.uplinkWrap.style.display = '';
	dom.content(page.matrixHolder, names.map(function(n) {
		return matrixCardForUplink(n, doc.uplinks[n], doc.uptime);
	}));
}

function collectKnownUplinks(page) {
	var seen = {};

	if (page.statusLast && L.isObject(page.statusLast.doc.uplinks)) {
		Object.keys(page.statusLast.doc.uplinks).forEach(function(n) {
			if (n)
				seen[n] = true;
		});
	}

	if (page.historyLast && Array.isArray(page.historyLast.doc.transitions)) {
		page.historyLast.doc.transitions.forEach(function(tr) {
			if (L.isObject(tr) && typeof tr.uplink == 'string' && tr.uplink != '')
				seen[tr.uplink] = true;
		});
	}

	return Object.keys(seen).sort();
}

function syncUplinkFilter(page) {
	var names = collectKnownUplinks(page),
	    sig = names.join('\n'),
	    opts;

	if (page.filterNamesSig === sig)
		return;

	page.filterNamesSig = sig;
	opts = [
		E('option', { 'value': '' }, [ _('All uplinks & rollup') ]),
		E('option', { 'value': '__global__' }, [ _('Global rollup only') ])
	];

	names.forEach(function(n) {
		opts.push(E('option', { 'value': n }, [ n ]));
	});

	dom.content(page.uplinkSelect, opts);

	if (page.uplinkFilter && page.uplinkFilter != '__global__' && names.indexOf(page.uplinkFilter) < 0)
		page.uplinkFilter = '';

	page.uplinkSelect.value = page.uplinkFilter;
}

function historyRow(tr, replyAt) {
	var ts = conn.timestampFromAge(replyAt, tr.age),
	    timeNodes = [],
	    timeTitle = '',
	    uplinkNodes = [],
	    transNodes = [],
	    reasonNodes = [ conn.reasonText(tr.reason) ],
	    qSummary, fams;

	if (ts != null) {
		timeNodes.push(ts);
		if (conn.isFigure(tr.age))
			timeNodes.push(E('div', { 'class': 'conn-sub' }, [ _('%s ago').format(conn.duration(tr.age)) ]));
	}
	else if (conn.isFigure(tr.age)) {
		timeNodes.push(_('%s ago').format(conn.duration(tr.age)));
	}
	else {
		timeNodes.push(conn.NOT_KNOWN);
	}

	if (conn.isFigure(tr.at))
		timeTitle = _('Router boot +%s').format(conn.duration(tr.at));

	if (typeof tr.uplink == 'string' && tr.uplink != '') {
		uplinkNodes.push(E('code', {}, [ tr.uplink ]));
		if (typeof tr.device == 'string' && tr.device != '')
			uplinkNodes.push(E('div', { 'class': 'conn-sub' }, [ tr.device ]));
	}
	else {
		uplinkNodes.push(E('strong', {}, [ _('All uplinks') ]));
		uplinkNodes.push(E('div', { 'class': 'conn-sub' }, [ _('global rollup') ]));
	}

	transNodes.push(stateLed(tr.from));
	transNodes.push(' ');
	transNodes.push(conn.stateText(tr.from));
	transNodes.push(E('span', { 'class': 'conn-arrow' }, [ ' → ' ]));
	transNodes.push(stateLed(tr.to));
	transNodes.push(' ');
	transNodes.push(conn.stateText(tr.to));

	if (tr.global_changed === true && tr.uplink != null) {
		transNodes.push(' ');
		transNodes.push(E('span', {
			'class': 'conn-badge',
			'title': _('This transition changed the global connectivity state to %s.').format(conn.stateText(tr.global))
		}, [ _('global') ]));
	}

	if (typeof tr.detail == 'string' && tr.detail != '')
		reasonNodes.push(' — ' + tr.detail);

	if (typeof tr.portal_host == 'string' && tr.portal_host != '')
		reasonNodes.push(' · ' + _('portal host %s').format(tr.portal_host));

	qSummary = L.isObject(tr.quality) ? conn.qualitySummaryText(tr.quality) : '';
	if (qSummary)
		reasonNodes.push(E('div', { 'class': 'conn-sub conn-num' }, [ qSummary ]));

	if (L.isObject(tr.families)) {
		fams = tr.families;
		reasonNodes.push(E('div', { 'class': 'conn-sub' }, [
			'IPv4: %s · IPv6: %s'.format(conn.stateText(fams['4']), conn.stateText(fams['6']))
		]));
	}

	return E('tr', { 'class': 'tr' }, [
		E('td', { 'class': 'td conn-num', 'title': timeTitle, 'data-title': HISTORY_COLUMNS.time }, timeNodes),
		E('td', { 'class': 'td', 'data-title': HISTORY_COLUMNS.uplink }, uplinkNodes),
		E('td', { 'class': 'td', 'style': 'white-space:nowrap', 'data-title': HISTORY_COLUMNS.transition }, transNodes),
		E('td', { 'class': 'td conn-num', 'data-title': HISTORY_COLUMNS.duration }, [ conn.duration(tr.duration) ]),
		E('td', { 'class': 'td', 'data-title': HISTORY_COLUMNS.trigger }, [ conn.triggerText(tr.trigger) ]),
		E('td', { 'class': 'td', 'data-title': HISTORY_COLUMNS.reason }, reasonNodes),
		E('td', { 'class': 'td conn-num', 'data-title': HISTORY_COLUMNS.gen }, [ '#' + conn.figure(tr.generation) ])
	]);
}

function drawHistory(page) {
	var cur = page.historyCurrent, doc, filtered, meta;

	if (cur === null)
		return;

	if (!cur.ok && cur.fault.kind == 'absent') {
		page.historyLast = null;
		setRows(page.historyTable, page.historyHeader, []);
		page.historyControls.style.display = 'none';
		page.historyWrap.style.display = 'none';
		dom.content(page.historyNotice, []);
		return;
	}

	if (!cur.ok && cur.fault.kind == 'unsupported') {
		page.historyLast = null;
		setRows(page.historyTable, page.historyHeader, []);
		page.historyControls.style.display = 'none';
		page.historyWrap.style.display = 'none';
		dom.content(page.historyNotice, [ alertBox('info', _('Transition history is not available'), [ cur.fault.text ]) ]);
		return;
	}

	if (cur.ok) {
		page.historyLast = cur;
		dom.content(page.historyNotice, []);
	}
	else {
		dom.content(page.historyNotice, [ alertBox('warning', _('The transition history could not be read'), [
			conn.staleText(cur.fault, page.historyLast ? page.historyLast.at : null)
		]) ]);
	}

	if (!page.historyLast) {
		page.historyControls.style.display = 'none';
		page.historyWrap.style.display = 'none';
		return;
	}

	doc = page.historyLast.doc;
	syncUplinkFilter(page);

	if (doc.capacity === 0) {
		setRows(page.historyTable, page.historyHeader, []);
		page.historyControls.style.display = 'none';
		page.historyWrap.style.display = 'none';
		if (cur.ok)
			dom.content(page.historyNotice, [ E('p', {}, [
				_('Transition history is disabled (history_size is 0 in Settings).')
			]) ]);
		return;
	}

	filtered = conn.filterTransitions(doc.transitions, page.uplinkFilter, page.stateFilter);
	page.historyControls.style.display = '';

	if (conn.isFigure(doc.total) && conn.isFigure(doc.capacity)) {
		if (doc.total > doc.transitions.length)
			meta = _('Showing %d of %d retained transitions (%d total since daemon start; buffer holds %d).').format(
				filtered.length, doc.transitions.length, doc.total, doc.capacity);
		else
			meta = _('Showing %d of %d transitions since daemon start (buffer holds %d).').format(
				filtered.length, doc.transitions.length, doc.capacity);
	}
	else {
		meta = _('Showing %d transitions.').format(filtered.length);
	}

	dom.content(page.historyMeta, [ meta ]);

	if (!filtered.length) {
		setRows(page.historyTable, page.historyHeader, []);
		page.historyWrap.style.display = 'none';
		if (cur.ok)
			dom.content(page.historyNotice, [ E('p', {}, [
				doc.transitions.length
					? _('No transitions match the selected filter.')
					: _('No state transitions have been recorded since connectivityd started.')
			]) ]);
		return;
	}

	setRows(page.historyTable, page.historyHeader, filtered.map(function(tr) {
		return historyRow(tr, page.historyLast.at);
	}));
	page.historyWrap.style.display = '';
}

function drawAll(page) {
	drawStatus(page);
	drawHistory(page);
}

return view.extend({
	render: function() {
		var uplinkNum = {}, historyNum = {}, page, running = null, tick,
		    stateOpts, uplinkSelect, stateSelect;

		uplinkNum[UPLINK_COLUMNS.age] = true;
		historyNum[HISTORY_COLUMNS.time] = true;
		historyNum[HISTORY_COLUMNS.duration] = true;
		historyNum[HISTORY_COLUMNS.gen] = true;

		uplinkSelect = E('select', {
			'class': 'cbi-input-select',
			'aria-label': _('Filter transitions by uplink'),
			'change': function(ev) {
				page.uplinkFilter = (ev && ev.target) ? ev.target.value : uplinkSelect.value;
				drawHistory(page);
			}
		}, [
			E('option', { 'value': '' }, [ _('All uplinks & rollup') ]),
			E('option', { 'value': '__global__' }, [ _('Global rollup only') ])
		]);

		stateOpts = [ E('option', { 'value': '' }, [ _('All target states') ]) ];
		conn.STATE_ORDER.forEach(function(st) {
			stateOpts.push(E('option', { 'value': st }, [ conn.stateText(st) ]));
		});

		stateSelect = E('select', {
			'class': 'cbi-input-select',
			'aria-label': _('Filter transitions by state'),
			'change': function(ev) {
				page.stateFilter = (ev && ev.target) ? ev.target.value : stateSelect.value;
				drawHistory(page);
			}
		}, stateOpts);

		page = {
			fault: E('div'),
			summaryBanner: E('div', {}, [ progress(_('Loading connectivity status…')) ]),
			summaryMeta: E('div', { 'class': 'conn-summary-meta' }),
			summaryAction: E('div', { 'class': 'conn-summary-action' }),
			summaryBtn: { button: null, label: null },
			uplinkNotice: E('div'),
			uplinkHeader: headingRow([
				UPLINK_COLUMNS.uplink, UPLINK_COLUMNS.device, UPLINK_COLUMNS.state,
				UPLINK_COLUMNS.quality, UPLINK_COLUMNS.families, UPLINK_COLUMNS.reason,
				UPLINK_COLUMNS.age, UPLINK_COLUMNS.action
			], uplinkNum),
			uplinkRows: {},
			uplinkKeys: null,
			recheckResult: E('div'),
			matrixHolder: E('div'),
			historyNotice: E('div', {}, [ progress(_('Loading transition history…')) ]),
			historyMeta: E('span', { 'class': 'conn-history-meta' }),
			historyHeader: headingRow([
				HISTORY_COLUMNS.time, HISTORY_COLUMNS.uplink, HISTORY_COLUMNS.transition,
				HISTORY_COLUMNS.duration, HISTORY_COLUMNS.trigger, HISTORY_COLUMNS.reason,
				HISTORY_COLUMNS.gen
			], historyNum),
			uplinkSelect: uplinkSelect,
			stateSelect: stateSelect,
			uplinkFilter: '',
			stateFilter: '',
			filterNamesSig: null,
			statusCurrent: null,
			statusLast: null,
			historyCurrent: null,
			historyLast: null,
			may: null,
			busy: false,
			target: null,
			refresh: function() { return Promise.resolve(); }
		};

		page.summaryBar = E('div', { 'class': 'conn-summary-bar', 'style': 'display:none' }, [
			page.summaryMeta,
			page.summaryAction
		]);

		page.uplinkTable = E('table', { 'class': 'table' }, [ page.uplinkHeader ]);
		page.uplinkWrap = E('div', { 'style': 'overflow-x:auto;display:none' }, [ page.uplinkTable ]);

		page.historyControls = E('div', { 'class': 'conn-filters', 'style': 'display:none' }, [
			E('label', { 'class': 'conn-filter-item' }, [ _('Uplink'), ' ', uplinkSelect ]),
			E('label', { 'class': 'conn-filter-item' }, [ _('New state'), ' ', stateSelect ]),
			page.historyMeta
		]);

		page.historyTable = E('table', { 'class': 'table' }, [ page.historyHeader ]);
		page.historyWrap = E('div', { 'style': 'overflow-x:auto;display:none' }, [ page.historyTable ]);

		function report(text) {
			dom.content(page.fault, text ? [ alertBox('danger', _('This page has a fault'), [ text ]) ] : []);
		}

		tick = conn.guarded(function() {
			return Promise.all([ conn.fetchStatus(), conn.fetchHistory() ]).then(function(answers) {
				var thrown = [];

				page.statusCurrent = answers[0];
				page.historyCurrent = answers[1];

				try {
					drawStatus(page);
				}
				catch (e) {
					thrown.push(e);
				}

				try {
					drawHistory(page);
				}
				catch (e) {
					thrown.push(e);
				}

				if (thrown.length)
					throw thrown[0];
			});
		}, report);

		function refresh() {
			if (running === null)
				running = tick().then(function() { running = null; });

			return running;
		}

		page.refresh = refresh;

		conn.guarded(function() {
			return conn.mayRecheck().then(function(may) {
				page.may = may;
				drawStatus(page);
			});
		}, function(text) {
			if (text)
				report(text);
		})();

		refresh();
		poll.add(refresh, 3);

		return E('div', {}, [
			E('style', {}, [
				'.conn-num{font-variant-numeric:tabular-nums;white-space:nowrap}' +
				'.conn-led{display:inline-block;width:9px;height:9px;border-radius:2px;vertical-align:baseline}' +
				'.conn-ok{background:#2e7d45}' +
				'.conn-busy{background:#96650c}' +
				'.conn-poison{background:#7e3af2}' +
				'.conn-bad{background:#a6322d}' +
				'.conn-idle{background:transparent;border:1px solid currentColor;opacity:0.5}' +
				'.conn-sub{font-size:0.88em;opacity:0.72;margin-top:2px}' +
				'.conn-summary-bar{display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px;margin-top:6px}' +
				'.conn-summary-meta{font-size:0.9em;opacity:0.8}' +
				'.conn-fam-line{line-height:1.5}' +
				'.conn-fam-tag{display:inline-block;min-width:1.6em;font-weight:600;opacity:0.75}' +
				'.conn-matrix-block{margin-bottom:14px}' +
				'.conn-matrix-block h4{margin:6px 0 6px 0}' +
				'.conn-pill{display:inline-flex;align-items:center;gap:5px;padding:1px 7px;border-radius:3px;font-size:0.86em;border:1px solid rgba(128,128,128,0.35)}' +
				'.conn-cell-empty{opacity:0.45;text-align:center}' +
				'.conn-arrow{opacity:0.65;padding:0 2px}' +
				'.conn-badge{display:inline-block;padding:0 5px;border-radius:3px;font-size:0.78em;border:1px solid currentColor;opacity:0.75;vertical-align:middle}' +
				'.conn-badge-addon{border-style:dashed}' +
				'.conn-filters{display:flex;flex-wrap:wrap;align-items:center;gap:12px;margin:8px 0 10px 0}' +
				'.conn-filter-item{display:inline-flex;align-items:center;gap:6px;margin:0}' +
				'.conn-history-meta{font-size:0.9em;opacity:0.75;margin-left:auto}'
			]),
			E('h2', {}, [ _('Connectivity') ]),
			E('div', { 'class': 'cbi-map-descr' }, [
				_('Live per-uplink connectivity, ongoing link quality, Target × Method probe matrix (built-in and addon groups), and state transition history. Updates every 3 seconds.')
			]),
			page.fault,
			E('div', { 'class': 'cbi-section' }, [
				page.summaryBanner,
				page.summaryBar
			]),
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, [ _('Uplinks & Link Quality') ]),
				page.uplinkNotice,
				page.uplinkWrap,
				page.recheckResult
			]),
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, [ _('Targets × Methods Matrix') ]),
				E('div', { 'class': 'cbi-section-descr' }, [
					_('Built-in targets and dynamically registered addon target groups across HTTP, HTTPS, DNS (including poisoning detection), Ping, and TCP. Hover any cell for detailed timing and loss breakdown.')
				]),
				page.matrixHolder
			]),
			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, [ _('Transition History') ]),
				E('div', { 'class': 'cbi-section-descr' }, [
					_('State transitions recorded in memory by connectivityd since the daemon started, newest first. Stable timers never reset on periodic re-probes that keep the same state.')
				]),
				page.historyControls,
				page.historyNotice,
				page.historyWrap
			])
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
