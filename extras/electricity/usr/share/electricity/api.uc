#!/usr/bin/ucode
'use strict';

const fs = require('fs');

const BASE = '/root/electricity';
const DATA = BASE + '/data';
const LOGS = BASE + '/logs';
const HISTORY = DATA + '/history.csv';
const LATEST = DATA + '/latest.txt';
const RUNLOG = LOGS + '/run.log';
const TMP = '/tmp/electricity';
const METER_ORDER = [ '10001', '10002' ];
const METER_NAMES = {
	'10001': '空调电表',
	'10002': '照明电表'
};
const HISTORY_HEADER = 'timestamp,meter_id,meter_name,remaining_kwh,used_kwh\n';

function read_text(path) {
	try {
		let value = fs.readfile(path);
		return value == null ? '' : value;
	}
	catch (e) {
		return '';
	}
}

function is_number(value) {
	if (value == null)
		return false;

	let text = trim(value);
	return length(text) > 0 && match(text, /^[0-9]+(\.[0-9]+)?$/) != null;
}

function parse_rows(path) {
	let lines = split(read_text(path), /\n/);
	let rows = [];

	for (let i = 0; i < length(lines); i++) {
		let line = trim(lines[i]);
		if (!length(line))
			continue;

		let parts = split(line, ',');
		if (length(parts) < 5 || trim(parts[0]) == 'timestamp')
			continue;

		let remaining = is_number(parts[3]) ? +trim(parts[3]) : null;
		let used = is_number(parts[4]) ? +trim(parts[4]) : null;

		push(rows, {
			time: trim(parts[0]),
			id: trim(parts[1]),
			name: trim(parts[2]) || METER_NAMES[trim(parts[1])] || '',
			remaining: remaining,
			used: used,
			failed: remaining == null
		});
	}

	return rows;
}

function file_size(path) {
	try {
		let stat = fs.stat(path);
		return stat && stat.size ? stat.size : 0;
	}
	catch (e) {
		return 0;
	}
}

function dir_size(path) {
	let total = 0;

	try {
		let names = fs.lsdir(path);
		for (let i = 0; i < length(names); i++) {
			let full = path + '/' + names[i];
			let stat = fs.stat(full);
			if (stat && stat.type == 'file')
				total += stat.size || 0;
		}
	}
	catch (e) {}

	return total;
}

function status() {
	let history = parse_rows(HISTORY);
	let latest_rows = parse_rows(LATEST);
	let by_id = {};

	for (let i = 0; i < length(latest_rows); i++)
		by_id[latest_rows[i].id] = latest_rows[i];

	let latest = [];
	for (let i = 0; i < length(METER_ORDER); i++) {
		let row = by_id[METER_ORDER[i]];
		if (row)
			push(latest, row);
	}

	let bytes = file_size(HISTORY) + file_size(LATEST) + dir_size(LOGS);
	let updated = '';

	for (let i = length(latest) - 1; i >= 0; i--) {
		if (latest[i].time > updated)
			updated = latest[i].time;
	}

	return {
		ok: true,
		latest: latest,
		history: history,
		storage: {
			bytes: bytes,
			history_rows: length(history),
			persistent_path: BASE,
			temporary_path: TMP
		},
		updated: updated
	};
}

function clear_logs() {
	fs.writefile(HISTORY, HISTORY_HEADER);
	fs.writefile(LATEST, '');

	try {
		let names = fs.lsdir(LOGS);
		for (let i = 0; i < length(names); i++) {
			let path = LOGS + '/' + names[i];
			try {
				fs.unlink(path);
			}
			catch (e) {}
		}
	}
	catch (e) {}

	fs.writefile(RUNLOG, '');

	try {
		let names = fs.lsdir(TMP);
		for (let i = 0; i < length(names); i++) {
			try {
				fs.unlink(TMP + '/' + names[i]);
			}
			catch (e) {}
		}
	}
	catch (e) {}

	return {
		ok: true,
		cleared: true
	};
}

let action = length(ARGV) ? ARGV[0] : 'status';
let result;
let exit_code = 0;

if (action == 'clear') {
	result = clear_logs();
}
else if (action == 'status') {
	result = status();
}
else {
	result = {
		ok: false,
		error: 'unknown action'
	};
	exit_code = 1;
}

printf('%J\n', result);
exit(exit_code);
