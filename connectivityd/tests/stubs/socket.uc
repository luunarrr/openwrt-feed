// Stand-in for ucode-mod-socket so offline daemon scenarios can exercise
// device-bound UDP DNS probing (with sock.send) and non-blocking TCP probes.

let sockets = [];
let last_err = 0;

function create(domain, stype, proto) {
	let s = {
		domain: domain,
		stype: stype,
		proto: proto,
		opts: {},
		sent: [],
		rx_queue: [],
		connected: null,
		so_error: 0,
		closed: false,
		handle_cb: null
	};

	let obj = {
		__sock: s,
		setopt: function(level, opt, val) {
			s.opts[opt] = val;
			return true;
		},
		getopt: function(level, opt) {
			if (opt == 4)
				return s.so_error;
			return s.opts[opt];
		},
		connect: function(dst) {
			if (s.closed) {
				last_err = 9;
				return null;
			}
			s.connected = dst;
			last_err = 115;
			return null;
		},
		send: function(data, flags, dst) {
			if (s.closed)
				return null;
			push(s.sent, { data: data, flags: flags, dst: dst });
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

function error(numeric) {
	if (numeric)
		return last_err;
	return last_err == 115 ? 'Operation in progress' : '';
}

return {
	__sockets: sockets,
	__deliver: deliver,

	AF_INET: 2,
	AF_INET6: 10,
	SOCK_STREAM: 1,
	SOCK_DGRAM: 2,
	SOCK_NONBLOCK: 2048,
	SOL_SOCKET: 1,
	SO_ERROR: 4,
	SO_BINDTODEVICE: 25,

	create: create,
	error: error
};
