#!/usr/bin/ucode
"use strict";

let fs = require("fs");
let digest = require("digest");
let uci = require("uci");

const STATE_FILE = "/var/run/buaa-login.state";

function has_arg(name) {
	for (let i = 0; i < length(ARGV); i++)
		if (ARGV[i] == name)
			return true;
	return false;
}

let VERBOSE = has_arg("--verbose") || has_arg("-v");
let SELFTEST = has_arg("--selftest");

function run(cmd) {
	let p = fs.popen(cmd, "r");
	if (!p)
		return null;
	let out = p.read("all");
	p.close();
	return out;
}

function http_get(url, insecure) {
	let verify = (insecure == true) ? " --no-check-certificate" : "";
	let cmd = "/usr/bin/wget" + verify + " --quiet -O - --timeout=8 '" + url + "' 2>&1";
	return run(cmd);
}

function sync_clock(st) {
	if (st == null)
		return false;
	let target = int(st);
	if (target <= 1700000000)
		return false;
	let now = time();
	if (now >= target - 60 && now <= target + 60)
		return false;
	run("date -u -s @" + target + " >/dev/null 2>&1");
	return true;
}

function report(state, msg) {
	let prev = fs.readfile(STATE_FILE);
	if (prev == null)
		prev = "";
	prev = trim(prev);
	state = trim(state);

	if (VERBOSE || state != prev) {
		if (msg != null && length(msg) > 0)
			print(msg + "\n");
		fs.writefile(STATE_FILE, state + "\n");
	}
}

function get_interface_ip(iface) {
	let out = run("ubus call network.interface." + iface + " status");
	if (!out || index(out, "\"up\": true") < 0)
		return null;

	let pos = index(out, "\"ipv4-address\"");
	if (pos < 0)
		return null;
	let part = substr(out, pos);
	let key = index(part, "\"address\"");
	if (key < 0)
		return null;

	let rest = substr(part, key + 9);
	let q1 = index(rest, "\"");
	if (q1 < 0)
		return null;
	rest = substr(rest, q1 + 1);
	let q2 = index(rest, "\"");
	if (q2 < 0)
		return null;

	return substr(rest, 0, q2);
}

function jsonp_body(out) {
	if (!out)
		return null;
	out = trim(out);
	let start = index(out, "(");
	if (start < 0)
		return null;
	let end = length(out) - 1;
	while (end > start && substr(out, end, 1) != ")")
		end--;
	if (end <= start)
		return null;
	return substr(out, start + 1, end - start - 1);
}

function jstr(body, key) {
	let needle = "\"" + key + "\":";
	let pos = index(body, needle);
	if (pos < 0)
		return null;

	let i = pos + length(needle);
	while (i < length(body) && ord(substr(body, i, 1)) <= 32)
		i++;
	if (i >= length(body))
		return null;

	let c = substr(body, i, 1);
	if (c != "\"") {
		if (c == "n")
			return null;
		let raw = "";
		while (i < length(body)) {
			c = substr(body, i, 1);
			if (c == "," || c == "}")
				break;
			raw += c;
			i++;
		}
		return trim(raw);
	}

	i++;
	let out = "";
	let esc = false;
	while (i < length(body)) {
		c = substr(body, i, 1);
		i++;
		if (esc) {
			out += c;
			esc = false;
			continue;
		}
		if (c == "\\") {
			esc = true;
			continue;
		}
		if (c == "\"")
			break;
		out += c;
	}
	return out;
}

function urlencode(s) {
	let out = "";
	for (let i = 0; i < length(s); i++) {
		let c = ord(substr(s, i, 1));
		if ((c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) ||
		    c == 45 || c == 95 || c == 46 || c == 126)
			out += chr(c);
		else
			out += "%" + sprintf("%02X", c);
	}
	return out;
}

function hex_to_raw(h) {
	let out = "";
	for (let i = 0; i + 1 < length(h); i += 2)
		out += chr(int(substr(h, i, 2), 16));
	return out;
}

function hmac_md5_hex(key, msg) {
	if (length(key) > 64)
		key = hex_to_raw(digest.md5(key));

	let ipad = "";
	let opad = "";
	for (let i = 0; i < 64; i++) {
		let k = (i < length(key)) ? ord(substr(key, i, 1)) : 0;
		ipad += chr(k ^ 0x36);
		opad += chr(k ^ 0x5c);
	}

	let inner = hex_to_raw(digest.md5(ipad + msg));
	return digest.md5(opad + inner);
}

function mix32(s, append_size) {
	let res = [];
	let n = length(s);
	let idx = 0;
	for (let i = 0; i < n; i += 4) {
		let a = ord(substr(s, i, 1));
		let b = (i + 1 < n) ? ord(substr(s, i + 1, 1)) : 0;
		let c = (i + 2 < n) ? ord(substr(s, i + 2, 1)) : 0;
		let d = (i + 3 < n) ? ord(substr(s, i + 3, 1)) : 0;
		res[idx++] = a | (b << 8) | (c << 16) | (d << 24);
	}
	if (append_size)
		res[idx] = n;
	return res;
}

function splite32(v) {
	let out = "";
	for (let i = 0; i < length(v); i++) {
		let w = v[i];
		out += chr(w & 0xff);
		out += chr((w >> 8) & 0xff);
		out += chr((w >> 16) & 0xff);
		out += chr((w >> 24) & 0xff);
	}
	return out;
}

function x_encode(msg, key) {
	if (length(msg) == 0)
		return "";

	let v = mix32(msg, true);
	let k = mix32(key, false);
	let len = length(v);
	let last = len - 1;
	let right = v[last];
	let c = 0x9e3779b9;
	let d = 0;
	let count = 6 + int(52 / len);

	for (let q = 0; q < count; q++) {
		d = (d + c) & 0xffffffff;
		let e = (d >> 2) & 3;
		for (let p = 0; p < len; p++) {
			let left = v[(p + 1) % len];
			let m = ((right >> 5) ^ (left << 2)) & 0xffffffff;
			m = (m + (((left >> 3) ^ (right << 4)) ^ (d ^ left))) & 0xffffffff;
			m = (m + (k[(p & 3) ^ e] ^ right)) & 0xffffffff;
			right = (v[p] + m) & 0xffffffff;
			v[p] = right;
		}
	}

	return splite32(v);
}

function custom_b64(bytes) {
	const std = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
	const custom = "LVoJPiCN2R8G90yg+hmFHuacZ1OWMnrsSTXkYpUq/3dlbfKwv6xztjI7DeBE45QA";
	let b = b64enc(bytes);
	let out = "";
	for (let i = 0; i < length(b); i++) {
		let ch = substr(b, i, 1);
		let idx = index(std, ch);
		if (idx >= 0)
			out += substr(custom, idx, 1);
		else
			out += ch;
	}
	return out;
}

function json_escape(s) {
	let out = "";
	for (let i = 0; i < length(s); i++) {
		let c = ord(substr(s, i, 1));
		if (c == 34)
			out += "\\\"";
		else if (c == 92)
			out += "\\\\";
		else if (c < 32)
			out += sprintf("\\u%04x", c);
		else
			out += substr(s, i, 1);
	}
	return out;
}

function make_info(username, password, ip, acid, challenge) {
	let js = "{\"username\":\"" + json_escape(username) +
		"\",\"password\":\"" + json_escape(password) +
		"\",\"ip\":\"" + json_escape(ip) +
		"\",\"acid\":" + acid +
		",\"enc_ver\":\"srun_bx1\"}";
	return "{SRBX1}" + custom_b64(x_encode(js, challenge));
}

function get_acid(fallback) {
	let body = http_get("https://gw.buaa.edu.cn/");
	if (body) {
		let pos = index(body, "ac_id=");
		if (pos >= 0) {
			let s = substr(body, pos + 6);
			let out = "";
			for (let i = 0; i < length(s); i++) {
				let c = ord(substr(s, i, 1));
				if (c >= 48 && c <= 57)
					out += chr(c);
				else
					break;
			}
			if (length(out) > 0)
				return out;
		}
	}
	if (fallback != null && length(fallback) > 0)
		return fallback;
	return "76";
}

function short_error(out) {
	if (out == null)
		return "no response";
	out = trim(out);
	if (length(out) > 300)
		out = substr(out, 0, 300) + "...";
	return out;
}

function do_login(username, password, ip, acid) {
	let t = time();
	let cb = "jsonp_" + t;
	let challenge_url = "https://gw.buaa.edu.cn/cgi-bin/get_challenge?callback=" + cb +
		"&username=" + urlencode(username) +
		"&ip=" + urlencode(ip) +
		"&_=" + t;
	let resp = http_get(challenge_url);
	let body = jsonp_body(resp);
	if (!body)
		return { ok: false, msg: "challenge request failed: " + short_error(resp) };

	let challenge = jstr(body, "challenge");
	if (!challenge)
		return { ok: false, msg: "challenge missing: " + short_error(body) };

	let client_ip = jstr(body, "client_ip");
	if (client_ip && length(client_ip) > 0)
		ip = client_ip;

	let pwd_hmac = hmac_md5_hex(challenge, password);
	let info = make_info(username, password, ip, acid, challenge);
	let chkstr = challenge + username + challenge + pwd_hmac + challenge + acid +
		challenge + ip + challenge + "200" + challenge + "1" + challenge + info;
	let chksum = digest.sha1(chkstr);

	let t2 = time();
	let cb2 = "jsonp_" + t2;
	let login_url = "https://gw.buaa.edu.cn/cgi-bin/srun_portal?callback=" + cb2 +
		"&action=login" +
		"&username=" + urlencode(username) +
		"&password=" + urlencode("{MD5}" + pwd_hmac) +
		"&ac_id=" + urlencode(acid) +
		"&ip=" + urlencode(ip) +
		"&chksum=" + chksum +
		"&info=" + urlencode(info) +
		"&n=200&type=1&os=" + urlencode("Linux") +
		"&name=" + urlencode("Linux") +
		"&double_stack=0&_=" + t2;
	let resp2 = http_get(login_url);
	let body2 = jsonp_body(resp2);
	if (!body2)
		return { ok: false, msg: "login request failed: " + short_error(resp2) };

	let res = jstr(body2, "res");
	let error = jstr(body2, "error");
	let suc_msg = jstr(body2, "suc_msg");
	let error_msg = jstr(body2, "error_msg");

	if (res == "ok" && error == "ok")
		return { ok: true, msg: suc_msg };

	let detail = "";
	if (error_msg && length(error_msg) > 0)
		detail = error_msg;
	else if (error && length(error) > 0)
		detail = error;
	else
		detail = short_error(body2);
	return { ok: false, msg: "res=" + (res != null ? res : "-") + " error=" +
		(error != null ? error : "-") + (length(detail) > 0 ? " msg=" + detail : "") };
}

function selftest() {
	let mac = hmac_md5_hex("Jefe", "what do ya want for nothing?");
	print("hmac_md5=" + mac + "\n");
	let challenge = "365829139286be124c54608fae7f82f90b1aceed296776624dfc36d294449925";
	let pwd_hmac = hmac_md5_hex(challenge, "testpass");
	let info = make_info("testuser", "testpass", "10.34.38.104", "76", challenge);
	print("info=" + info + "\n");
	let chk = challenge + "testuser" + challenge + pwd_hmac + challenge + "76" +
		challenge + "10.34.38.104" + challenge + "200" + challenge + "1" +
		challenge + info;
	print("pwd_hmac=" + pwd_hmac + "\n");
	print("chksum=" + digest.sha1(chk) + "\n");
}

function main() {
	if (SELFTEST) {
		selftest();
		return 0;
	}

	let cursor = uci.cursor();
	let username = cursor.get("buaa-login", "main", "username");
	let password = cursor.get("buaa-login", "main", "password");
	let iface = cursor.get("buaa-login", "main", "interface");
	let acid_fallback = cursor.get("buaa-login", "main", "acid");

	if (iface == null || length(iface) == 0)
		iface = "wwan";

	if (username == null || length(username) == 0 || password == null || length(password) == 0) {
		report("not_configured", "");
		return 0;
	}

	let ip = get_interface_ip(iface);
	if (!ip) {
		report("no_ip:" + iface, "[wait] interface " + iface + " has no IPv4 address", false);
		return 0;
	}

	let t = time();
	let cb = "jsonp_" + t;
	let status_url = "https://gw.buaa.edu.cn/cgi-bin/rad_user_info?callback=" + cb + "&_=" + t;
	let status_out = http_get(status_url, false);
	let status_body = jsonp_body(status_out);

	if (!status_body) {
		// The router clock may be wrong before NTP is reachable. Bootstrap it
		// from the portal timestamp with a request that carries no credentials.
		let boot_out = http_get(status_url, true);
		let boot_body = jsonp_body(boot_out);
		if (!boot_body) {
			report("portal_error", "[error] portal status request failed: " + short_error(boot_out));
			return 1;
		}
		sync_clock(jstr(boot_body, "st"));
		t = time();
		cb = "jsonp_" + t;
		status_url = "https://gw.buaa.edu.cn/cgi-bin/rad_user_info?callback=" + cb + "&_=" + t;
		status_out = http_get(status_url, false);
		status_body = jsonp_body(status_out);
		if (!status_body) {
			report("tls_error", "[error] HTTPS verification failed after clock sync: " + short_error(status_out));
			return 1;
		}
	}

	sync_clock(jstr(status_body, "st"));

	let status_error = jstr(status_body, "error");
	let online_ip = jstr(status_body, "online_ip");
	if (status_error == "ok" && (online_ip == null || online_ip == ip)) {
		report("online:" + ip, "[ok] online: user=" + username + " ip=" + ip);
		return 0;
	}

	let acid = get_acid(acid_fallback);
	let result = do_login(username, password, ip, acid);
	if (!result.ok && (index(result.msg, "challenge_expire") >= 0 || index(result.msg, "sign_error") >= 0)) {
		run("sleep 2");
		result = do_login(username, password, ip, acid);
	}
	if (result.ok) {
		report("online:" + ip, "[ok] login succeeded: user=" + username + " ip=" + ip + " ac_id=" + acid);
		return 0;
	}

	report("login_error:" + result.msg, "[error] login failed: " + result.msg);
	return 1;
}

exit(main());
