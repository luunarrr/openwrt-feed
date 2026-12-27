// Stand-in for ucode-mod-socket so offline daemon scenarios can exercise
// device-bound UDP DNS probing and on-path race-poisoning detection.

let sockets = [];

function create(domain, stype, proto) {
	let s = {
		domain: domain,
		stype: stype,
		proto: proto,
		opts: {},
		sent: [],
		rx_queue: [],
		closed: false,
		handle_cb: null
	};

	let obj = {
		__sock: s,
		setopt: function(level, opt, val) {
			s.opts[opt] = val;
			return true;
		},
		sendto: function(data, dst) {
			if (s.closed)
				return null;
			push(s.sent, { data: data, dst: dst });
			return length(data);
		},
		recv: function(max) {
			if (s.closed || !length(s.rx_queue))
				return null;
			return shift(s.rx_queue);
		},
		close: function() {
			s.closed = true;
			return true;
		}
	};

	push(sockets, s);
	return obj;
}

function deliver(sock_rec, pkt) {
	if (sock_rec.closed)
		return false;
	push(sock_rec.rx_queue, pkt);
	if (sock_rec.handle_cb != null)
		sock_rec.handle_cb(1);
	return true;
}

return {
	__sockets: sockets,
	__deliver: deliver,

	AF_INET: 2,
	AF_INET6: 10,
	SOCK_DGRAM: 2,
	SOCK_NONBLOCK: 2048,
	SOL_SOCKET: 1,
	SO_BINDTODEVICE: 25,

	create: create
};
