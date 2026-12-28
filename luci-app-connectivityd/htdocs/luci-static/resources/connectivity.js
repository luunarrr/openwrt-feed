'use strict';
'require baseclass';
'require rpc';

/* Shared client library for luci-app-connectivityd (schema 2). */

var SCHEMA = 2;
var CALL_LIMIT_MS = 10000;
var NOT_KNOWN = '-';

var callStatus = rpc.declare({
	object: 'connectivity',
	method: 'status',
	nobatch: true
});

var callList = rpc.declare({
	object: 'connectivity',
	method: 'list',
	nobatch: true
});

var callHistory = rpc.declare({
	object: 'connectivity',
	method: 'history',
	params: [ 'uplink', 'limit' ],
	nobatch: true
});

var callTargets = rpc.declare({
	object: 'connectivity',
	method: 'targets',
	params: [ 'group' ],
	nobatch: true
});

var callRecheck = rpc.declare({
	object: 'connectivity',
	method: 'recheck',
	params: [ 'uplink', 'source' ],
	nobatch: true
});

var callSignal = rpc.declare({
	object: 'connectivity',
	method: 'signal',
	params: [ 'source', 'event', 'uplink', 'reason' ],
	nobatch: true
});

var callAccess = rpc.declare({
	object: 'session',
	method: 'access',
	params: [ 'scope', 'object', 'function' ]
});

var ABSENT_CONNECTIVITY = _('The connectivity daemon (connectivityd) does not answer on this router: it is not installed, not enabled or not running.');
var UNSUPPORTED_METHOD = _('This router is running an older connectivityd that does not support this method. Upgrade connectivityd.');

var openCalls = {};

var METHODS = [ 'http', 'https', 'dns', 'ping', 'tcp' ];
var METHOD_LABELS = {
	http: 'HTTP',
	https: 'HTTPS',
	dns: 'DNS',
	ping: 'Ping',
	tcp: 'TCP'
};

var STATES = {
	unknown: _('Unknown'),
	none: _('None'),
	limited: _('Limited'),
	poisoned: _('Poisoned'),
	portal: _('Portal'),
	chinamainland: _('China only'),
	filtered: _('Filtered'),
	full: _('Full')
};

var STATE_ORDER = [ 'full', 'filtered', 'chinamainland', 'portal', 'poisoned', 'limited', 'none', 'unknown' ];

var SEVERITY = {
	unknown: 'idle',
	none: 'bad',
	limited: 'busy',
	poisoned: 'poison',
	portal: 'busy',
	chinamainland: 'busy',
	filtered: 'poison',
	full: 'ok'
};

var ALERT_CLASS = {
	full: 'info',
	filtered: 'warning',
	chinamainland: 'warning',
	portal: 'warning',
	poisoned: 'warning',
	limited: 'warning',
	unknown: 'warning',
	none: 'danger'
};

var ADVICE = {};

var REASONS = {
	ok: _('OK'),
	startup: _('Startup'),
	interface_up: _('Interface up'),
	device_changed: _('Device changed'),
	route_changed: _('Route changed'),
	curl_missing: _('curl missing'),
	bind_failed: _('Bind failed'),
	no_probe: _('No probe'),
	no_status: _('No status'),
	probe_unsupported: _('Unsupported probe'),
	probe_broken: _('Probe error'),
	probe_url_malformed: _('Malformed URL'),
	probe_write_failed: _('Write error'),
	probe_read_failed: _('Read error'),
	probe_no_memory: _('Out of memory'),
	probe_stalled: _('Timed out'),
	interface_down: _('Interface down'),
	no_device: _('No device'),
	no_default_route: _('No default route'),
	no_uplink: _('No uplink'),
	portal_redirect: _('Portal redirect'),
	portal_auth: _('Portal auth'),
	portal_body: _('Portal body'),
	portal_address: _('Portal IP'),
	portal_oversized: _('Response too large'),
	portal_redirect_loop: _('Redirect loop'),
	dns_poisoned_race: _('DNS race injection'),
	dns_poisoned_bogon: _('DNS bogon'),
	dns_poisoned_hijack: _('DNS hijack'),
	dns_poisoned_mismatch: _('DNS IP mismatch'),
	dns_timeout: _('DNS timeout'),
	dns_failed: _('DNS error'),
	dns: _('DNS failed'),
	connect: _('Connect failed'),
	timeout: _('Timeout'),
	tls: _('TLS error'),
	reset: _('Reset'),
	empty_reply: _('Empty reply'),
	http_error: _('HTTP error'),
	ping_failed: _('Ping failed'),
	probe_failed: _('Probe failed')
};

var RECHECK_REASONS = {
	started: _('started'),
	running: _('already running'),
	no_route: _('no route'),
	not_started: _('no probe configured')
};

var QUALITY_GRADES = {
	good: _('Good'),
	fair: _('Fair'),
	poor: _('Poor'),
	unknown: NOT_KNOWN
};

var QUALITY_SEVERITY = {
	good: 'ok',
	fair: 'busy',
	poor: 'bad',
	unknown: 'idle'
};

function fault(kind, text) {
	return { kind: kind, text: text };
}

function faultOfReply(raw, object, absentText, methodNotFoundText) {
	if (L.isObject(raw))
		return null;

	if (typeof raw != 'number')
		return fault('malformed', _('The "%s" service gave an answer that is not a document.').format(object));

	switch (raw) {
	case 0:
		return fault('malformed', _('The "%s" service answered without a document.').format(object));
	case 3:
		if (methodNotFoundText)
			return fault('unsupported', methodNotFoundText);
		return fault('absent', absentText);
	case 4:
		return fault('absent', absentText);
	case 6:
		return fault('denied', _('This login has no permission to call the "%s" service.').format(object));
	case 7:
		return fault('timeout', _('The "%s" service did not answer the router in time.').format(object));
	default:
		return fault('failed', _('The call to the "%s" service failed: %s (ubus code %d).').format(object, rpc.getStatusText(raw), raw));
	}
}

function faultOfError(err, object, absentText) {
	var msg = (err != null && err.message != null) ? String(err.message) : String(err),
	    m = msg.match(/failed with error (-?\d+)/),
	    code = m ? parseInt(m[1], 10) : null;

	if (code === -32000)
		return fault('absent', absentText);

	if (code === -32002)
		return fault('denied', _('This login has no permission to call the "%s" service.').format(object));

	if (code === -32003 || /timed out/i.test(msg))
		return fault('timeout', _('The router did not answer the call to the "%s" service in time.').format(object));

	if (/aborted|NetworkError|Failed to fetch/i.test(msg))
		return fault('offline', _('The request to the router did not get through. The network connection to the router can be down.'));

	return fault('failed', _('The call to the "%s" service failed: %s').format(object, msg));
}

function ask(call, object, absentText, method, methodNotFoundText) {
	return new Promise(function(resolve) {
		var done = false, timer = null,
		    key = (method != null) ? object + ' ' + method : null;

		function finish(raw, f) {
			if (done)
				return;
			done = true;
			if (timer != null)
				clearTimeout(timer);
			resolve({ raw: raw, fault: f, at: Date.now() });
		}

		function settled() {
			if (key != null)
				delete openCalls[key];
		}

		if (key != null && openCalls.hasOwnProperty(key)) {
			finish(null, fault('timeout', _('The earlier request to the "%s" service has no answer yet, so no new request was sent.').format(object)));
			return;
		}

		timer = setTimeout(function() {
			finish(null, fault('timeout', _('No answer from the "%s" service after %d seconds.').format(object, CALL_LIMIT_MS / 1000)));
		}, CALL_LIMIT_MS);

		if (key != null)
			openCalls[key] = true;

		try {
			Promise.resolve(call()).then(function(raw) {
				var f = faultOfReply(raw, object, absentText, methodNotFoundText);
				settled();
				finish(f ? null : raw, f);
			}, function(err) {
				settled();
				finish(null, faultOfError(err, object, absentText));
			});
		}
		catch (e) {
			settled();
			finish(null, faultOfError(e, object, absentText));
		}
	});
}

function isFigure(n) {
	return typeof n == 'number' && isFinite(n);
}

function figure(n) {
	return isFigure(n) ? String(n) : NOT_KNOWN;
}

function fmtMs(v) {
	if (!isFigure(v) || v < 0)
		return null;
	if (v >= 100)
		return '%d ms'.format(Math.round(v));
	return '%.1f ms'.format(v);
}

function duration(s) {
	if (!isFigure(s) || s < 0)
		return NOT_KNOWN;
	if (s >= 86400)
		return '%dd %dh'.format(Math.floor(s / 86400), Math.floor((s % 86400) / 3600));
	if (s >= 3600)
		return '%dh %dm'.format(Math.floor(s / 3600), Math.floor((s % 3600) / 60));
	if (s >= 60)
		return '%dm %ds'.format(Math.floor(s / 60), Math.floor(s % 60));
	return '%ds'.format(Math.floor(s));
}

function clock(at) {
	return new Date(at).toLocaleTimeString();
}

function timestampFromAge(replyAt, age) {
	var then, nowDate;

	if (!isFigure(replyAt) || !isFigure(age) || age < 0)
		return null;

	then = new Date(replyAt - age * 1000);
	nowDate = new Date(replyAt);

	if (then.getFullYear() == nowDate.getFullYear() &&
	    then.getMonth() == nowDate.getMonth() &&
	    then.getDate() == nowDate.getDate())
		return then.toLocaleTimeString();

	return then.toLocaleString();
}

function stateText(state) {
	if (typeof state != 'string' || state == '')
		return NOT_KNOWN;

	return STATES.hasOwnProperty(state) ? STATES[state] : _('state "%s"').format(state);
}

function severity(state) {
	return (typeof state == 'string' && SEVERITY.hasOwnProperty(state)) ? SEVERITY[state] : 'idle';
}

function alertClass(state) {
	return (typeof state == 'string' && ALERT_CLASS.hasOwnProperty(state)) ? ALERT_CLASS[state] : 'info';
}

function advice(state) {
	return (typeof state == 'string' && ADVICE.hasOwnProperty(state)) ? ADVICE[state] : null;
}

function reasonText(reason) {
	if (typeof reason != 'string' || reason == '')
		return _('reason not known');

	return REASONS.hasOwnProperty(reason) ? REASONS[reason] : _('reason "%s"').format(reason);
}

function recheckText(r) {
	var name = (L.isObject(r) && typeof r.uplink == 'string' && r.uplink != '') ? r.uplink : _('an uplink without a name'),
	    reason = L.isObject(r) ? r.reason : null;

	if (reason == 'rate_limited')
		return isFigure(r.retry_after)
			? _('%s: too soon after the last check; try again in %d seconds').format(name, r.retry_after)
			: _('%s: too soon after the last check; the time to wait is not known').format(name);

	if (typeof reason == 'string' && RECHECK_REASONS.hasOwnProperty(reason))
		return '%s: %s'.format(name, RECHECK_REASONS[reason]);

	if (typeof reason == 'string' && reason != '')
		return _('%s: answer "%s"').format(name, reason);

	return _('%s: the daemon gave no reason').format(name);
}

function qualityGradeText(grade) {
	return (typeof grade == 'string' && QUALITY_GRADES.hasOwnProperty(grade)) ? QUALITY_GRADES[grade] : NOT_KNOWN;
}

function qualitySeverity(grade) {
	return (typeof grade == 'string' && QUALITY_SEVERITY.hasOwnProperty(grade)) ? QUALITY_SEVERITY[grade] : 'idle';
}

function qualitySummaryText(q) {
	var parts = [];

	if (!L.isObject(q))
		return '';

	if (isFigure(q.rtt_ms))
		parts.push('RTT ' + fmtMs(q.rtt_ms));
	else if (isFigure(q.tcp_ms))
		parts.push('TCP ' + fmtMs(q.tcp_ms));

	if (isFigure(q.jitter_ms))
		parts.push(_('jitter %s').format(fmtMs(q.jitter_ms)));

	if (isFigure(q.loss_pct))
		parts.push(_('%s%% loss').format(String(q.loss_pct)));

	if (isFigure(q.tls_ms))
		parts.push('TLS ' + fmtMs(q.tls_ms));

	return parts.join(' · ');
}

function cellMetricText(method, cell) {
	var q = L.isObject(cell) && L.isObject(cell.quality) ? cell.quality : null;

	if (!L.isObject(cell))
		return '—';

	if (cell.state == 'poisoned')
		return _('Poisoned');
	if (cell.state == 'portal')
		return _('Portal');
	if (cell.state == 'limited')
		return _('Failed');
	if (cell.state == 'none')
		return _('No route');
	if (cell.state == 'unknown')
		return '?';

	if (q) {
		if (method == 'ping' && isFigure(q.rtt_ms)) {
			if (isFigure(q.loss_pct) && q.loss_pct > 0)
				return '%s · %s%%'.format(fmtMs(q.rtt_ms), String(q.loss_pct));
			return fmtMs(q.rtt_ms);
		}
		if (method == 'https' && isFigure(q.ttfb_ms))
			return fmtMs(q.ttfb_ms);
		if (method == 'http' && isFigure(q.ttfb_ms))
			return fmtMs(q.ttfb_ms);
		if (method == 'dns' && isFigure(q.dns_ms))
			return fmtMs(q.dns_ms);
		if (method == 'tcp' && isFigure(q.tcp_ms))
			return fmtMs(q.tcp_ms);
	}

	return _('OK');
}

function cellTooltip(label, method, cell, uptime) {
	var lines = [], q;

	if (!L.isObject(cell))
		return '';

	lines.push('%s · %s: %s (%s)'.format(
		label,
		METHOD_LABELS[method] || method,
		stateText(cell.state),
		reasonText(cell.reason)
	));

	if (typeof cell.detail == 'string' && cell.detail != '')
		lines.push(cell.detail);

	if (typeof cell.portal_host == 'string' && cell.portal_host != '')
		lines.push(_('Portal host: %s').format(cell.portal_host));

	q = L.isObject(cell.quality) ? cell.quality : null;
	if (q) {
		if (isFigure(q.rtt_ms))
			lines.push(_('RTT avg/min/max: %s / %s / %s').format(
				fmtMs(q.rtt_ms) || '-', fmtMs(q.rtt_min_ms) || '-', fmtMs(q.rtt_max_ms) || '-'));
		if (isFigure(q.jitter_ms))
			lines.push(_('Jitter: %s').format(fmtMs(q.jitter_ms)));
		if (isFigure(q.loss_pct))
			lines.push(_('Loss: %s%% (%s samples)').format(String(q.loss_pct), figure(q.samples != null ? q.samples : q.tx)));
		if (isFigure(q.dns_ms))
			lines.push(_('DNS: %s').format(fmtMs(q.dns_ms)));
		if (isFigure(q.tcp_ms))
			lines.push(_('TCP: %s').format(fmtMs(q.tcp_ms)));
		if (isFigure(q.tls_ms))
			lines.push(_('TLS: %s').format(fmtMs(q.tls_ms)));
		if (isFigure(q.ttfb_ms))
			lines.push(_('TTFB: %s').format(fmtMs(q.ttfb_ms)));
	}

	if (isFigure(uptime) && isFigure(cell.measured_at) && uptime >= cell.measured_at)
		lines.push(_('Measured %s ago').format(duration(uptime - cell.measured_at)));

	return lines.join('\n');
}

function triggerText(trigger) {
	if (typeof trigger != 'string' || trigger == '')
		return _('Probe');
	if (trigger == 'manual' || trigger == 'recheck:manual')
		return _('Manual');
	if (trigger.indexOf('recheck:') == 0)
		return _('Re-check (%s)').format(trigger.substring(8));
	if (trigger == 'recheck')
		return _('Re-check');
	if (trigger.indexOf('signal:') == 0)
		return _('Signal (%s)').format(trigger.substring(7));
	if (trigger == 'periodic_ping')
		return _('Periodic ping');
	if (trigger == 'periodic_https')
		return _('Periodic HTTPS');
	if (trigger.indexOf('periodic_') == 0)
		return _('Periodic %s').format(trigger.substring(9));
	if (trigger == 'interface_up' || trigger == 'netifd' || trigger == 'route_changed' || trigger == 'device_changed')
		return _('Interface');
	if (trigger == 'timer')
		return _('Retry');
	return trigger;
}

function staleText(f, lastGood) {
	return isFigure(lastGood)
		? _('%s (last good: %s)').format(f.text, clock(lastGood))
		: f.text;
}

function guarded(work, report) {
	function failed(e) {
		var msg = (e != null && e.message != null) ? String(e.message) : String(e);

		try {
			report(_('This page failed in its own code while drawing: %s. Reload the page; if this persists, report it.').format(msg));
		}
		catch (e2) {
			console.error(e, e2);
		}
	}

	return function() {
		try {
			return Promise.resolve(work()).then(function() { report(null); }).catch(failed);
		}
		catch (e) {
			failed(e);
			return Promise.resolve();
		}
	};
}

function filterTransitions(transitions, uplinkFilter, stateFilter) {
	if (!Array.isArray(transitions))
		return [];

	return transitions.filter(function(tr) {
		if (!L.isObject(tr))
			return false;

		if (uplinkFilter == '__global__') {
			if (tr.uplink != null)
				return false;
		}
		else if (uplinkFilter && tr.uplink !== uplinkFilter) {
			return false;
		}

		if (stateFilter && tr.to !== stateFilter)
			return false;

		return true;
	});
}

return baseclass.extend({
	SCHEMA: SCHEMA,
	NOT_KNOWN: NOT_KNOWN,
	METHODS: METHODS,
	METHOD_LABELS: METHOD_LABELS,
	STATES: STATES,
	STATE_ORDER: STATE_ORDER,

	fetchStatus: function() {
		return ask(function() { return callStatus(); }, 'connectivity', ABSENT_CONNECTIVITY, 'status').then(function(a) {
			var names, bad;

			if (a.fault)
				return { ok: false, at: a.at, fault: a.fault };

			if (a.raw.schema !== SCHEMA)
				return { ok: false, at: a.at, fault: fault('malformed', _('connectivityd answers in schema %s; this page requires schema %d.').format(figure(a.raw.schema), SCHEMA)) };

			if (!L.isObject(a.raw.uplinks))
				return { ok: false, at: a.at, fault: fault('malformed', _('connectivityd answered without a list of uplinks.')) };

			names = Object.keys(a.raw.uplinks);
			bad = names.filter(function(n) { return !L.isObject(a.raw.uplinks[n]); }).length;

			if (bad > 0)
				return { ok: false, at: a.at, fault: fault('malformed', _('connectivityd gave a list in which %d of %d entries are not uplink documents.').format(bad, names.length)) };

			return { ok: true, at: a.at, doc: a.raw };
		});
	},

	fetchList: function() {
		return ask(function() { return callList(); }, 'connectivity', ABSENT_CONNECTIVITY, 'list').then(function(a) {
			if (a.fault)
				return { ok: false, at: a.at, fault: a.fault };

			if (!Array.isArray(a.raw.uplinks))
				return { ok: false, at: a.at, fault: fault('malformed', _('connectivityd answered without a list of uplinks.')) };

			return {
				ok: true,
				at: a.at,
				names: a.raw.uplinks.filter(function(n) { return typeof n == 'string' && n != ''; })
			};
		});
	},

	fetchHistory: function(uplink, limit) {
		return ask(function() {
			return callHistory(
				uplink == null ? undefined : uplink,
				limit == null ? undefined : limit
			);
		}, 'connectivity', ABSENT_CONNECTIVITY, 'history', UNSUPPORTED_METHOD).then(function(a) {
			if (a.fault)
				return { ok: false, at: a.at, fault: a.fault };

			if (a.raw.schema !== SCHEMA)
				return { ok: false, at: a.at, fault: fault('malformed', _('connectivityd answers in schema %s; this page requires schema %d.').format(figure(a.raw.schema), SCHEMA)) };

			if (!Array.isArray(a.raw.transitions))
				return { ok: false, at: a.at, fault: fault('malformed', _('connectivityd answered without a transition list.')) };

			return { ok: true, at: a.at, doc: a.raw };
		});
	},

	fetchTargets: function(group) {
		return ask(function() {
			return callTargets(group == null ? undefined : group);
		}, 'connectivity', ABSENT_CONNECTIVITY, 'targets', UNSUPPORTED_METHOD).then(function(a) {
			if (a.fault)
				return { ok: false, at: a.at, fault: a.fault };

			if (!L.isObject(a.raw.groups))
				return { ok: false, at: a.at, fault: fault('malformed', _('connectivityd answered without a target groups map.')) };

			return { ok: true, at: a.at, doc: a.raw };
		});
	},

	recheck: function(uplink) {
		return ask(function() {
			return callRecheck(uplink == null ? undefined : uplink, 'manual');
		}, 'connectivity', ABSENT_CONNECTIVITY, null).then(function(a) {
			if (a.fault)
				return { ok: false, at: a.at, fault: a.fault };

			if (!Array.isArray(a.raw.results))
				return { ok: false, at: a.at, fault: fault('malformed', _('connectivityd answered the re-check request without a list of results.')) };

			return { ok: true, at: a.at, results: a.raw.results };
		});
	},

	sendSignal: function(source, event, uplink, reason) {
		return ask(function() {
			return callSignal(source, event, uplink == null ? undefined : uplink, reason == null ? undefined : reason);
		}, 'connectivity', ABSENT_CONNECTIVITY, null, UNSUPPORTED_METHOD).then(function(a) {
			if (a.fault)
				return { ok: false, at: a.at, fault: a.fault };

			return { ok: true, at: a.at, results: Array.isArray(a.raw.results) ? a.raw.results : [] };
		});
	},

	mayRecheck: function() {
		return ask(function() {
			return callAccess('ubus', 'connectivity', 'recheck');
		}, 'session', _('The router has no session service.'), 'access').then(function(a) {
			return (!a.fault && typeof a.raw.access == 'boolean') ? a.raw.access : null;
		});
	},

	isFigure: isFigure,
	figure: figure,
	fmtMs: fmtMs,
	duration: duration,
	clock: clock,
	timestampFromAge: timestampFromAge,
	stateText: stateText,
	severity: severity,
	alertClass: alertClass,
	advice: advice,
	reasonText: reasonText,
	recheckText: recheckText,
	qualityGradeText: qualityGradeText,
	qualitySeverity: qualitySeverity,
	qualitySummaryText: qualitySummaryText,
	cellMetricText: cellMetricText,
	cellTooltip: cellTooltip,
	triggerText: triggerText,
	staleText: staleText,
	guarded: guarded,
	filterTransitions: filterTransitions,
	faultOfReply: faultOfReply,
	faultOfError: faultOfError
});
