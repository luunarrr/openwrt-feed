// A stand-in for the fs module, for running the daemon off a router.
//
// It is a filesystem held in memory: files is path to contents, dirs is the
// set of directories that exist, present is the set of paths that only answer
// stat (the binaries the daemon looks for), and boot is what /proc/uptime
// reads. The scenario reaches them through the double underscore names and
// moves the clock by hand, so a run takes no real time and touches nothing
// outside the process. The directories above the run directory exist from the
// start, as they do on a router.
//
// fault.lose_data makes writefile behave as the real one does on a filesystem
// with no space left: the call reports every byte as written and the file is
// empty. fault.no_uptime makes a read of /proc/uptime fail.

let files = {};
let dirs = { '/': true, '/var': true, '/var/run': true };
let present = {};
let boot = { secs: 100, cs: 0 };
let fault = { lose_data: false, no_uptime: false };
let last_error = null;

function parent_of(path) {
	let cut = rindex(path, '/');

	return cut > 0 ? substr(path, 0, cut) : '/';
}

function readfile(path, limit) {
	if (path == '/proc/uptime') {
		if (fault.no_uptime) {
			last_error = 'No such file or directory';
			return null;
		}

		return sprintf('%d.%02d %d.%02d\n', boot.secs, boot.cs, boot.secs, boot.cs);
	}

	if (!exists(files, path)) {
		last_error = 'No such file or directory';
		return null;
	}

	let data = files[path];

	if (limit != null && length(data) > limit)
		return substr(data, 0, limit);

	return data;
}

function writefile(path, data) {
	if (!exists(dirs, parent_of(path))) {
		last_error = 'No such file or directory';
		return null;
	}

	let text = '' + data;

	files[path] = fault.lose_data ? '' : text;
	return length(text);
}

function unlink(path) {
	if (!exists(files, path)) {
		last_error = 'No such file or directory';
		return null;
	}

	delete files[path];
	return true;
}

function rename(src, dst) {
	if (!exists(files, src) || !exists(dirs, parent_of(dst))) {
		last_error = 'No such file or directory';
		return null;
	}

	files[dst] = files[src];
	delete files[src];
	return true;
}

// One level, as mkdir(2) makes it: the call fails where the path exists and
// where its parent does not.
function mkdir(path, mode) {
	if (exists(dirs, path) || exists(files, path)) {
		last_error = 'File exists';
		return null;
	}

	if (!exists(dirs, parent_of(path))) {
		last_error = 'No such file or directory';
		return null;
	}

	dirs[path] = true;
	return true;
}

// The type of a path, and for a file the size of its contents in bytes. A path
// of the present set is a file whose size this stand-in does not know.
function stat(path) {
	if (exists(files, path))
		return { type: 'file', size: length(files[path]) };
	if (exists(dirs, path))
		return { type: 'directory' };
	if (exists(present, path))
		return { type: 'file' };

	last_error = 'No such file or directory';
	return null;
}

function chmod(path, mode) {
	return exists(files, path) ? true : null;
}

function lsdir(path) {
	if (!exists(dirs, path)) {
		last_error = 'No such file or directory';
		return null;
	}

	let out = [];

	for (let p in files)
		if (parent_of(p) == path)
			push(out, substr(p, length(path) + 1));

	return out;
}

function readlink(path) {
	return path == '/proc/self' ? '4242' : null;
}

return {
	__files: files,
	__dirs: dirs,
	__present: present,
	__boot: boot,
	__fault: fault,

	readfile: readfile,
	writefile: writefile,
	unlink: unlink,
	rename: rename,
	mkdir: mkdir,
	stat: stat,
	chmod: chmod,
	lsdir: lsdir,
	readlink: readlink,
	error: function() { return last_error; }
};
