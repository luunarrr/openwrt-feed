'use strict';
'require view';
'require form';

/* UCI configuration view for /etc/config/connectivity (schema 2). */

return view.extend({
	render: function() {
		var m, s, o;

		m = new form.Map('connectivity', _('Connectivity Settings'),
			_('Configure connectivityd periodic probe intervals per method, ongoing ICMP quality measurement, DNS poisoning race window, external change signal debounce, built-in targets, and probes. Addon target groups (such as Hysteria LACs) are managed dynamically over ubus and cannot modify built-in targets.'));

		/* --- Globals ------------------------------------------------------- */
		s = m.section(form.NamedSection, 'globals', 'globals', _('General Settings'));
		s.addremove = false;
		s.tab('general', _('General'));
		s.tab('periodic', _('Periodic & Ping'));
		s.tab('intervals', _('Recovery Cadence'));
		s.tab('timeouts', _('Timeouts, DNS & Signals'));
		s.tab('quality', _('Quality Thresholds'));

		o = s.taboption('general', form.Flag, 'enabled', _('Enable connectivityd'),
			_('Run per-uplink connectivity probing. Disabling this also disarms any consumer that gates on connectivityd.'));
		o.default = o.enabled;
		o.rmempty = false;

		o = s.taboption('general', form.Flag, 'auto', _('Auto-discover uplinks'),
			_('Discover active WAN interfaces from netifd automatically whenever no explicit uplink section is configured below.'));
		o.default = o.enabled;
		o.rmempty = false;

		o = s.taboption('general', form.Flag, 'hotplug', _('Run hotplug scripts'),
			_('Invoke /etc/hotplug.d/connectivity/* on each connectivity announcement.'));
		o.default = o.enabled;
		o.rmempty = false;

		o = s.taboption('general', form.Value, 'history_size', _('Transition history size'),
			_('Maximum number of state transitions kept in memory (0 disables history; maximum 1000).'));
		o.datatype = 'range(0,1000)';
		o.placeholder = '100';
		o.rmempty = true;

		/* --- Periodic & Ongoing Ping (Option B) ---------------------------- */
		o = s.taboption('periodic', form.Value, 'periodic_interval_ping', _('Ongoing Ping interval (s)'),
			_('Constant ICMP ping interval for probes marked periodic (0 disables; default 10s).'));
		o.datatype = 'uinteger';
		o.placeholder = '10';

		o = s.taboption('periodic', form.Value, 'periodic_interval_https', _('Periodic HTTPS interval (s)'),
			_('Slow-paced steady-state HTTPS interval for probes marked periodic (0 disables; default 600s).'));
		o.datatype = 'uinteger';
		o.placeholder = '600';

		o = s.taboption('periodic', form.Value, 'periodic_interval_dns', _('Periodic DNS interval (s)'),
			_('Steady-state DNS probe interval for probes marked periodic (0 disables; runs on full tests).'));
		o.datatype = 'uinteger';
		o.placeholder = '0';

		o = s.taboption('periodic', form.Value, 'periodic_interval_http', _('Periodic HTTP interval (s)'),
			_('Steady-state HTTP probe interval for probes marked periodic (0 disables; runs on full tests).'));
		o.datatype = 'uinteger';
		o.placeholder = '0';

		o = s.taboption('periodic', form.Value, 'periodic_interval_tcp', _('Periodic TCP interval (s)'),
			_('Steady-state TCP connect interval for probes marked periodic (0 disables; runs on full tests).'));
		o.datatype = 'uinteger';
		o.placeholder = '0';

		o = s.taboption('periodic', form.Value, 'ping_count', _('Full-test ping packet count'),
			_('Number of ICMP echo packets sent per ping probe during a full matrix test.'));
		o.datatype = 'min(1)';
		o.placeholder = '3';

		o = s.taboption('periodic', form.Value, 'ping_periodic_count', _('Periodic ping packet count'),
			_('Number of ICMP echo packets sent on each ongoing periodic ping tick.'));
		o.datatype = 'min(1)';
		o.placeholder = '1';

		o = s.taboption('periodic', form.Value, 'ping_window', _('Rolling ping quality window'),
			_('Number of recent ping samples used to compute rolling RTT, jitter, and packet loss.'));
		o.datatype = 'min(1)';
		o.placeholder = '20';

		o = s.taboption('periodic', form.Value, 'ping_fail_threshold', _('Ping escalation threshold'),
			_('Consecutive periodic ping failures before escalating to a full matrix test.'));
		o.datatype = 'min(1)';
		o.placeholder = '3';

		/* --- Recovery Cadences --------------------------------------------- */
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

		o = s.taboption('intervals', form.Value, 'interval_chinamainland', _('China mainland initial interval (s)'));
		o.datatype = 'min(1)';
		o.placeholder = '15';

		o = s.taboption('intervals', form.Value, 'interval_chinamainland_max', _('China mainland maximum interval (s)'));
		o.datatype = 'min(1)';
		o.placeholder = '300';

		o = s.taboption('intervals', form.Value, 'interval_filtered', _('Filtered state re-check interval (s)'),
			_('Full-matrix re-check interval while global web works and DNS is poisoned (0 uses periodic timers only).'));
		o.datatype = 'uinteger';
		o.placeholder = '0';

		o = s.taboption('intervals', form.Value, 'interval_portal', _('Captive portal interval (s)'));
		o.datatype = 'min(1)';
		o.placeholder = '30';

		o = s.taboption('intervals', form.Value, 'interval_full', _('Full-matrix steady-state heartbeat (s)'),
			_('Optional full-matrix steady-state timer (0 disables; per-method periodic timers handle steady state).'));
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

		o = s.taboption('timeouts', form.Value, 'dns_race_window_ms', _('DNS race listen window (ms)'),
			_('Time to keep listening after the first DNS reply to catch conflicting on-path injected replies (GFW poisoning detection).'));
		o.datatype = 'uinteger';
		o.placeholder = '500';

		o = s.taboption('timeouts', form.Flag, 'resolve', _('Out-of-band uplink DNS'),
			_('Resolve HTTP/HTTPS/TCP probe hostnames against each uplink\'s own DNS servers from netifd.'));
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

		o = s.taboption('timeouts', form.Value, 'recheck_min_interval', _('Manual re-check rate limit (s)'));
		o.datatype = 'uinteger';
		o.placeholder = '10';

		o = s.taboption('timeouts', form.Value, 'signal_debounce_ms', _('Change signal debounce (ms)'),
			_('Debounce window for coalescing external ubus change signals before triggering a full matrix test.'));
		o.datatype = 'uinteger';
		o.placeholder = '2000';

		o = s.taboption('timeouts', form.Value, 'signal_debounce_max_ms', _('Maximum signal debounce (ms)'));
		o.datatype = 'uinteger';
		o.placeholder = '5000';

		o = s.taboption('timeouts', form.Value, 'signal_cooldown', _('Change signal cooldown (s)'),
			_('Minimum interval between signal-triggered full matrix tests per uplink.'));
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

		/* --- Built-in Targets ---------------------------------------------- */
		s = m.section(form.GridSection, 'target', _('Built-in Targets'),
			_('Static target rows owned by connectivityd (protected from addon modifications).'));
		s.addremove = true;
		s.anonymous = false;

		o = s.option(form.Flag, 'enabled', _('Enabled'));
		o.default = o.enabled;
		o.editable = true;

		o = s.option(form.Value, 'label', _('Display label'));
		o.rmempty = true;

		/* --- Explicit Uplinks ---------------------------------------------- */
		s = m.section(form.GridSection, 'uplink', _('Explicit Uplinks'),
			_('Optional. Leave empty to auto-discover WAN interfaces from netifd.'));
		s.addremove = true;
		s.anonymous = false;

		o = s.option(form.Flag, 'enabled', _('Enabled'));
		o.default = o.enabled;
		o.editable = true;

		o = s.option(form.Value, 'interface', _('Network interface'));
		o.rmempty = true;
		o.placeholder = 'wan';

		/* --- Probes -------------------------------------------------------- */
		s = m.section(form.GridSection, 'probe', _('Built-in Probes'),
			_('Probes that populate the built-in Targets × Methods matrix. Mark "Periodic" on individual probes that should run on their method\'s steady-state periodic timer.'));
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

		o = s.option(form.Value, 'server', _('DNS server IP'),
			_('Optional resolver IP for DNS probe (omit to query the uplink\'s own DNS server).'));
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

		o = s.option(form.Value, 'expect_cidr', _('Expected IP/CIDRs'),
			_('Optional space-separated IP/CIDR allowlist for DNS probes (answers outside are flagged as poisoned).'));
		o.depends('type', 'dns');
		o.modalonly = true;
		o.rmempty = true;

		o = s.option(form.Flag, 'expect_nxdomain', _('Expect NXDOMAIN'),
			_('Flag any IP answer as DNS hijacking (for .invalid canary domains).'));
		o.depends('type', 'dns');
		o.modalonly = true;
		o.default = o.disabled;

		return m.render();
	}
});
