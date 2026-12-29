2use strict2;
2require view2;
2require form2;
2require uci2;
2require fs2;
2require ui2;

return view.extend({
	load: function() {
		return uci.load(2buaa-login2);
	},

	render: function() {
		var m, s, o;

		m = new form.Map(2buaa-login2,
			_(2BUAA-WiFi 自动登录2),
			_(2填写学号和校园网密码后点击“保存并应用”。凭据保存在路由器本机，只有 root 可读。掉线后 cron 会自动尝试重新登录。2));

		s = m.section(form.NamedSection, 2main2, 2login2, _(2账号设置2));
		s.addremove = false;

		o = s.option(form.Value, 2username2, _(2学号 / Student ID2));
		o.rmempty = false;
		o.placeholder = _('例如：20XXXXXX');

		o = s.option(form.Value, 2password2, _(2校园网密码 / BUAA Password2));
		o.password = true;
		o.rmempty = false;
		o.placeholder = _(2请输入 BUAA-WiFi 登录密码2);

		o = s.option(form.Button, 2_run_login2, _(2立即登录2));
		o.inputtitle = _(2立即登录（需先保存并应用）2);
		o.inputstyle = 2action2;
		o.rmempty = true;
		o.write = function() {};
		o.onclick = function() {
			var out = document.getElementById(2buaa-login-result2);
			if (out)
				out.textContent = _(2正在执行...2);

			return fs.exec(2/usr/sbin/buaa-login2, [2--verbose2]).then(function(res) {
				var text = ((res.stdout || 22) + (res.stderr || 22)).trim();
				if (!text)
					text = res.code == 0 ? _(2执行完成2) : _(2执行失败，退出码 %d2).format(res.code);
				if (out)
					out.textContent = text;
				ui.addNotification(null, E(2p2, {}, res.code == 0 ? _(2执行完成2) : _(2执行失败2)),
					res.code == 0 ? 2info2 : 2error2);
			}).catch(function(err) {
				if (out)
					out.textContent = err.message;
				ui.addNotification(null, E(2p2, {}, err.message), 2error2);
			});
		};

		o = s.option(form.DummyValue, 2_result2, _(2运行结果 / Result2));
		o.write = function() {};
		o.cfgvalue = function() {
			return _(2尚未运行2);
		};
		o.renderWidget = function(section_id, option_id, cfgvalue) {
			return E(2pre2, {
				2id2: 2buaa-login-result2,
				2style2: 2white-space:pre-wrap; margin:0; min-height:1.5em2
			}, cfgvalue || 22);
		};

		return m.render();
	}
});
