'use strict';
'require view';
'require fs';
'require ui';

var SCRIPT_PATH = '/root/wake-pc.sh';

function fetchStatus() {
	return fs.exec(SCRIPT_PATH, [ '--status-json' ]).then(function(res) {
		if (res.code !== 0)
			throw new Error((res.stderr || '').trim() || _('状态查询失败'));
		return JSON.parse((res.stdout || '').trim() || '{}');
	}).catch(function(err) {
		return {
			ok: false,
			error: err && err.message ? err.message : String(err),
			ip: '192.168.1.100',
			mac: 'AA:BB:CC:DD:EE:FF',
			online: false,
			ports: '',
			standby_link: false
		};
	});
}

return view.extend({
	load: function() {
		return fetchStatus();
	},

	updateStatusUI: function(st) {
		if (!this._ui)
			return;

		var badgeText, badgeStyle;
		if (st && st.online) {
			badgeText = _('已开机在线');
			badgeStyle = 'display:inline-block;padding:3px 10px;border-radius:12px;font-weight:600;background:#e6f4ea;color:#137333;border:1px solid #ceead6';
		}
		else if (st && st.standby_link) {
			badgeText = _('关机 / 睡眠待机（可远程唤醒）');
			badgeStyle = 'display:inline-block;padding:3px 10px;border-radius:12px;font-weight:600;background:#fef7e0;color:#b06000;border:1px solid #feefc3';
		}
		else if (st && st.ports) {
			badgeText = _('网口已连接（主机未响应 Ping）');
			badgeStyle = 'display:inline-block;padding:3px 10px;border-radius:12px;font-weight:600;background:#fef7e0;color:#b06000;border:1px solid #feefc3';
		}
		else {
			badgeText = _('离线（未检测到有线网口连接）');
			badgeStyle = 'display:inline-block;padding:3px 10px;border-radius:12px;font-weight:600;background:#f1f3f4;color:#5f6368;border:1px solid #dadce0';
		}

		this._ui.badge.setAttribute('style', badgeStyle);
		this._ui.badge.textContent = badgeText;
		this._ui.ports.textContent = (st && st.ports) ? st.ports : _('无活动有线连接');
		this._ui.checked.textContent = (st && st.checked_at) ? st.checked_at + ' (UTC)' : '--';
	},

	stopPolling: function() {
		if (this._pollTimer) {
			window.clearTimeout(this._pollTimer);
			this._pollTimer = null;
		}
	},

	pollUntilOnline: function(remaining) {
		var self = this;
		this.stopPolling();
		if (remaining <= 0)
			return;

		this._pollTimer = window.setTimeout(function() {
			fetchStatus().then(function(st) {
				self.updateStatusUI(st);
				if (st && st.online) {
					ui.addNotification(null, E('p', {}, _('目标电脑已成功开机上线（192.168.1.100）！')), 'info');
					return;
				}
				self.pollUntilOnline(remaining - 1);
			});
		}, 5000);
	},

	render: function(initialStatus) {
		var self = this;

		var badge = E('span', {}, _('检测中…'));
		var portsSpan = E('span', {}, '--');
		var checkedSpan = E('span', {}, '--');

		var result = E('pre', {
			'id': 'wake-pc-result',
			'style': 'white-space:pre-wrap; margin:0; min-height:11em; padding:1em; border:1px solid rgba(128,128,128,.3); border-radius:4px; background:rgba(128,128,128,.05)'
		}, _('尚未发送唤醒包。点击“立即唤醒”后会在这里显示脚本输出，并自动检测电脑上线状态。'));

		var wakeBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-action',
			'click': function() {
				wakeBtn.disabled = true;
				self.stopPolling();
				result.textContent = _('正在发送广播与单播网络唤醒数据包，请稍候……');

				return fs.exec(SCRIPT_PATH).then(function(res) {
					var text = ((res.stdout || '') + (res.stderr || '')).trim();
					result.textContent = text ||
						(res.code === 0 ? _('唤醒数据包发送成功。') :
						_('执行失败，退出码：%d').format(res.code));

					ui.addNotification(null, E('p', {},
						res.code === 0 ? _('已发送远程唤醒包，正在后台监测电脑上线状态…') :
						_('远程唤醒执行失败')),
						res.code === 0 ? 'info' : 'error');

					return fetchStatus().then(function(st) {
						self.updateStatusUI(st);
						if (res.code === 0 && !(st && st.online))
							self.pollUntilOnline(12);
					});
				}).catch(function(err) {
					result.textContent = err.message;
					ui.addNotification(null, E('p', {}, err.message), 'error');
				}).finally(function() {
					wakeBtn.disabled = false;
				});
			}
		}, _('立即唤醒'));

		var refreshBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button',
			'click': function() {
				refreshBtn.disabled = true;
				refreshBtn.textContent = _('检测中…');
				return fetchStatus().then(function(st) {
					self.updateStatusUI(st);
				}).finally(function() {
					refreshBtn.disabled = false;
					refreshBtn.textContent = _('刷新状态');
				});
			}
		}, _('刷新状态'));

		this._ui = {
			badge: badge,
			ports: portsSpan,
			checked: checkedSpan
		};
		this.updateStatusUI(initialStatus);

		return E('div', {
			'class': 'cbi-map'
		}, [
			E('h2', {}, _('远程唤醒（wake-pc）')),
			E('div', {
				'class': 'cbi-map-descr'
			}, _('通过 br-lan 向目标台式机连续发送三轮广播 + 单播 Wake-on-LAN Magic Packet，并实时检测网口速率与主机在线状态。')),
			E('div', {
				'class': 'cbi-section'
			}, [
				E('p', { 'style': 'line-height:1.9' }, [
					E('strong', {}, _('当前状态：')),
					badge,
					E('br'),
					E('strong', {}, _('目标主机：')),
					'MY-WINDOWS-PC (192.168.1.100 / AA:BB:CC:DD:EE:FF)',
					E('br'),
					E('strong', {}, _('有线网口链路：')),
					portsSpan,
					E('span', { 'style': 'opacity:.7;margin-left:8px;font-size:.9em' }, _('（10 Mbps 通常为关机 WoL 待机，1000 Mbps 为开机运行）')),
					E('br'),
					E('strong', {}, _('状态检测时间：')),
					checkedSpan
				]),
				E('p', { 'style': 'display:flex;gap:10px;flex-wrap:wrap' }, [
					wakeBtn,
					refreshBtn
				]),
				result
			])
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
