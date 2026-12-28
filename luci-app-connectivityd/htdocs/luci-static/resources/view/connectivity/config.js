'use strict';
'require view';
'require form';

return view.extend({
	render: function() {
		var m, s, o;

		m = new form.Map('connectivity', _('Connectivity'));

		/* --- Globals ------------------------------------------------------- */
		s = m.section(form.NamedSection, 'globals', 'globals', _('General Settings'));
		s.addremove = false;
		s.tab('general', _('General'));
		s.tab('periodic', _('Periodic & Ping'));
		s.tab('intervals', _('Recovery Cadence'));
		s.tab('timeouts', _('Timeouts, DNS & Signals'));
		s.tab('quality', _('Quality Thresholds'));

		o = s.taboption('general', form.Flag, 'enabled', _('Enable connectivityd'));
		o.default = o.enabled;
		o.rmempty = false;

		o = s.taboption('general', form.Flag, 'auto', _('Auto-discover uplinks'));
		o.default = o.enabled;
		o.rmempty = false;

		o = s.taboption('general', form.Value, 'history_size', _('Transition history size'));
		o.datatype = 'range(0,1000)';
		o.placeholder = '100';
		o.rmempty = true;

		/* --- Periodic & Ping ----------------------------------------------- */
		o = s.taboption('periodic', form.Value, 'periodic_interval_ping', _('Ongoing Ping interval (s)'));
		o.datatype = 'uinteger';
		o.placeholder = '10';

		o = s.taboption('periodic', form.Value, 'periodic_interval_https', _('Periodic HTTPS interval (s)'));
		o.datatype = 'uinteger';
		o.placeholder = '600';

		o = s.taboption('periodic', form.Value, 'periodic_interval_dns', _('Periodic DNS interval (s)'));
		o.datatype = 'uinteger';
		o.placeholder = '0';

		o = s.taboption('periodic', form.Value, 'periodic_interval_http', _('Periodic HTTP interval (s)'));
		o.datatype = 'uinteger';
		o.placeholder = '0';

		o = s.taboption('periodic', form.Value, 'periodic_interval_tcp', _('Periodic TCP interval (s)'));
		o.datatype = 'uinteger';
		o.placeholder = '0';

		o = s.taboption('periodic', form.Value, 'ping_count', _('Full-test ping packet count'));
		o.datatype = 'min(1)';
		o.placeholder = '3';

		o = s.taboption('periodic', form.Value, 'ping_periodic_count', _('Periodic ping packet count'));
		o.datatype = 'min(1)';
		o.placeholder = '1';

		o = s.taboption('periodic', form.Value, 'ping_window', _('Rolling ping quality window'));
		o.datatype = 'min(1)';
		o.placeholder = '20';

		o = s.taboption('periodic', form.Value, 'ping_fail_threshold', _('Ping escalation threshold'));
		o.datatype = 'min(1)';
		o.placeholder = '3';

		/* --- Recovery Cadence ---------------------------------------------- */
		o = s.taboption('intervals', form.Value, 'interval_unknown', _('Unknown initial interval (s)'));
		o.datatype = 'min(1)';
		o.placeholder = '5';

		o = s.taboption('intervals', form.Value, 'interval_unknown_max', _('Unknown maximum interval (s)'));
		o.datatype = 'min(1)';
		o.placeholder = '60';

		o = s.taboption('intervals', form.Value, 'interval_limited', _('Limited initial interval (s)'));
		o.datatype = 'min(1)';
		o.placeholder = '10';

		o = s.taboption('intervals', form.Value, 'interval_limited_max', _('Limited maximum interval (s)'));
		o.datatype = 'min(1)';
		o.placeholder = '600';

		o = s.taboption('intervals', form.Value, 'interval_chinamainland', _('China only initial interval (s)'));
		o.datatype = 'min(1)';
		o.placeholder = '15';

		o = s.taboption('intervals', form.Value, 'interval_chinamainland_max', _('China only maximum interval (s)'));
		o.datatype = 'min(1)';
		o.placeholder = '300';

		o = s.taboption('intervals', form.Value, 'interval_filtered', _('Filtered re-check interval (s)'));
		o.datatype = 'uinteger';
		o.placeholder = '0';

		o = s.taboption('intervals', form.Value, 'interval_portal', _('Portal interval (s)'));
		o.datatype = 'min(1)';
		o.placeholder = '30';

		o = s.taboption('intervals', form.Value, 'interval_full', _('Full steady-state heartbeat (s)'));
		o.datatype = 'uinteger';
		o.placeholder = '0';

		/* --- Timeouts, DNS & Signals --------------------------------------- */
		o = s.taboption('timeouts', form.Value, 'timeout', _('HTTP/HTTPS/TCP timeout (s)'));
		o.datatype = 'min(1)';
		o.placeholder = '3';

		o = s.taboption('timeouts', form.Value, 'connect_timeout', _('Connect timeout (s)'));
		o.datatype = 'min(1)';
		o.placeholder = '2';

		o = s.taboption('timeouts', form.Value, 'ping_timeout', _('ICMP ping timeout (s)'));
		o.datatype = 'min(1)';
		o.placeholder = '2';

		o = s.taboption('timeouts', form.Value, 'dns_timeout', _('DNS probe timeout (s)'));
		o.datatype = 'min(1)';
		o.placeholder = '2';

		o = s.taboption('timeouts', form.Value, 'dns_race_window_ms', _('DNS race listen window (ms)'));
		o.datatype = 'uinteger';
		o.placeholder = '500';

		o = s.taboption('timeouts', form.Flag, 'resolve', _('Out-of-band uplink DNS'));
		o.default = o.enabled;
		o.rmempty = false;

		o = s.taboption('timeouts', form.Value, 'resolve_timeout', _('DNS lookup timeout (s)'));
		o.datatype = 'min(1)';
		o.placeholder = '2';
		o.depends('resolve', '1');

		o = s.taboption('timeouts', form.Value, 'resolve_ttl', _('DNS cache TTL (s)'));
		o.datatype = 'uinteger';
		o.placeholder = '300';
		o.depends('resolve', '1');

		o = s.taboption('timeouts', form.Value, 'recheck_min_interval', _('Re-check rate limit (s)'));
		o.datatype = 'uinteger';
		o.placeholder = '10';

		o = s.taboption('timeouts', form.Value, 'signal_debounce_ms', _('Change signal debounce (ms)'));
		o.datatype = 'uinteger';
		o.placeholder = '2000';

		o = s.taboption('timeouts', form.Value, 'signal_debounce_max_ms', _('Maximum signal debounce (ms)'));
		o.datatype = 'uinteger';
		o.placeholder = '5000';

		o = s.taboption('timeouts', form.Value, 'signal_cooldown', _('Change signal cooldown (s)'));
		o.datatype = 'uinteger';
		o.placeholder = '10';

		/* --- Link Quality Thresholds --------------------------------------- */
		o = s.taboption('quality', form.Value, 'quality_good_rtt_ms', _('Good RTT threshold (ms)'));
		o.datatype = 'uinteger';
		o.placeholder = '100';

		o = s.taboption('quality', form.Value, 'quality_fair_rtt_ms', _('Fair RTT threshold (ms)'));
		o.datatype = 'uinteger';
		o.placeholder = '250';

		o = s.taboption('quality', form.Value, 'quality_good_jitter_ms', _('Good jitter threshold (ms)'));
		o.datatype = 'uinteger';
		o.placeholder = '30';

		o = s.taboption('quality', form.Value, 'quality_fair_jitter_ms', _('Fair jitter threshold (ms)'));
		o.datatype = 'uinteger';
		o.placeholder = '80';

		o = s.taboption('quality', form.Value, 'quality_fair_loss_pct', _('Poor packet loss threshold (%)'));
		o.datatype = 'uinteger';
		o.placeholder = '5';

		/* --- Global Targets ------------------------------------------------ */
		s = m.section(form.GridSection, 'target', _('Global Targets'));
		s.addremove = true;
		s.anonymous = false;

		o = s.option(form.Flag, 'enabled', _('Enabled'));
		o.default = o.enabled;
		o.editable = true;

		o = s.option(form.Value, 'label', _('Display label'));
		o.rmempty = true;

		/* --- Explicit Uplinks ---------------------------------------------- */
		s = m.section(form.GridSection, 'uplink', _('Explicit Uplinks'));
		s.addremove = true;
		s.anonymous = false;

		o = s.option(form.Flag, 'enabled', _('Enabled'));
		o.default = o.enabled;
		o.editable = true;

		o = s.option(form.Value, 'interface', _('Network interface'));
		o.rmempty = true;
		o.placeholder = 'wan';

		/* --- Probes -------------------------------------------------------- */
		s = m.section(form.GridSection, 'probe', _('Probes'));
		s.addremove = true;
		s.anonymous = false;

		o = s.option(form.Flag, 'enabled', _('Enabled'));
		o.default = o.enabled;
		o.editable = true;

		o = s.option(form.Flag, 'periodic', _('Periodic'));
		o.default = o.disabled;
		o.editable = true;

		o = s.option(form.Value, 'target', _('Target'));
		o.placeholder = 'global';

		o = s.option(form.ListValue, 'type', _('Method'));
		o.value('http', 'HTTP');
		o.value('https', 'HTTPS');
		o.value('dns', 'DNS');
		o.value('ping', 'Ping');
		o.value('tcp', 'TCP');
		o.default = 'http';

		o = s.option(form.ListValue, 'family', _('IP family'));
		o.value('any', _('Any'));
		o.value('4', 'IPv4');
		o.value('6', 'IPv6');
		o.default = 'any';

		o = s.option(form.Value, 'url', _('URL'));
		o.depends('type', 'http');
		o.depends('type', 'https');
		o.rmempty = true;

		o = s.option(form.Value, 'host', _('Host / IP'));
		o.depends('type', 'dns');
		o.depends('type', 'ping');
		o.depends('type', 'tcp');
		o.rmempty = true;

		o = s.option(form.Value, 'port', _('Port'));
		o.datatype = 'port';
		o.depends('type', 'tcp');
		o.modalonly = true;
		o.rmempty = true;

		o = s.option(form.Value, 'server', _('DNS server IP'));
		o.depends('type', 'dns');
		o.modalonly = true;
		o.rmempty = true;

		o = s.option(form.Value, 'expect', _('Expected body substring'));
		o.depends('type', 'http');
		o.depends('type', 'https');
		o.modalonly = true;
		o.rmempty = true;

		o = s.option(form.Value, 'status', _('Expected HTTP status'));
		o.datatype = 'range(200,299)';
		o.depends('type', 'http');
		o.depends('type', 'https');
		o.modalonly = true;
		o.rmempty = true;

		o = s.option(form.Value, 'expect_cidr', _('Expected IP/CIDRs'));
		o.depends('type', 'dns');
		o.modalonly = true;
		o.rmempty = true;

		o = s.option(form.Flag, 'expect_nxdomain', _('Expect NXDOMAIN'));
		o.depends('type', 'dns');
		o.modalonly = true;
		o.default = o.disabled;

		return m.render();
	}
});
