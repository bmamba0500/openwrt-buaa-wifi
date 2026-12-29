'use strict';
'require view';
'require fs';
'require ui';

var API_PATH = '/usr/libexec/electricity-api';
var METER_ORDER = [ '10001', '10002' ];
var METER_NAMES = {
	'10001': '空调电表',
	'10002': '照明电表'
};
var METER_COLORS = {
	'10001': '#2f78c4',
	'10002': '#e79b2f'
};
var MAX_DAYS = 14;

function isValidNumber(value) {
	return typeof value === 'number' && isFinite(value);
}

function formatNumber(value, digits) {
	if (!isValidNumber(value))
		return '--';
	return value.toFixed(digits == null ? 2 : digits);
}

function formatBytes(value) {
	if (!isValidNumber(value))
		return '--';
	if (value < 1024)
		return value + ' B';
	return (value / 1024).toFixed(1) + ' KB';
}

function shiftDate(dateKey, offset) {
	var parts = dateKey.split('-');
	var date = new Date(+parts[0], +parts[1] - 1, +parts[2] + offset);
	var month = String(date.getMonth() + 1);
	var day = String(date.getDate());

	if (month.length < 2)
		month = '0' + month;
	if (day.length < 2)
		day = '0' + day;

	return date.getFullYear() + '-' + month + '-' + day;
}

function buildDailySeries(history, range) {
	var grouped = {};
	var rows = Array.isArray(history) ? history : [];
	var showAll = range === 'all';

	for (var i = 0; i < rows.length; i++) {
		var row = rows[i] || {};
		var date = String(row.time || '').slice(0, 10);
		var meterId = String(row.id || '');

		if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || METER_ORDER.indexOf(meterId) < 0)
			continue;

		var day = grouped[date] || (grouped[date] = {});
		var meter = day[meterId] || (day[meterId] = {
			used: 0,
			hasUsed: false,
			remaining: null,
			hasRemaining: false
		});

		if (isValidNumber(row.used)) {
			meter.used += row.used;
			meter.hasUsed = true;
		}

		if (isValidNumber(row.remaining)) {
			meter.remaining = row.remaining;
			meter.hasRemaining = true;
		}
	}

	var dates = Object.keys(grouped).sort();
	if (!dates.length)
		return [];

	var end = dates[dates.length - 1];
	var start = showAll ? dates[0] : shiftDate(end, -(MAX_DAYS - 1));
	if (!showAll && start < dates[0])
		start = dates[0];

	var result = [];
	var cursor = start;
	while (cursor <= end) {
		result.push({
			date: cursor,
			meters: grouped[cursor] || {}
		});
		cursor = shiftDate(cursor, 1);
	}

	return showAll ? result : result.slice(-MAX_DAYS);
}

function niceScale(maxValue) {
	var maximum = maxValue > 0 ? maxValue : 1;
	var rough = maximum / 4;
	var power = Math.pow(10, Math.floor(Math.log(rough) / Math.LN10));
	var normalized = rough / power;
	var factor = normalized <= 1 ? 1 :
		normalized <= 2 ? 2 :
		normalized <= 2.5 ? 2.5 :
		normalized <= 5 ? 5 : 10;
	var step = factor * power;

	return {
		max: Math.ceil(maximum / step) * step,
		step: step
	};
}

function tickDigits(step) {
	if (step >= 1)
		return 0;
	if (step >= 0.1)
		return 1;
	if (step >= 0.01)
		return 2;
	if (step >= 0.001)
		return 3;
	return Math.min(6, Math.ceil(-Math.log(step) / Math.LN10) + 1);
}

function canvasContext(canvas) {
	var dpr = Math.min(window.devicePixelRatio || 1, 2);
	var width = Math.max(canvas.clientWidth || 0, 240);
	var height = 230;

	canvas.width = Math.round(width * dpr);
	canvas.height = Math.round(height * dpr);
	canvas.style.height = height + 'px';

	var ctx = canvas.getContext('2d');
	ctx.setTransform(dpr, 0, 0, dpr, 0, 0);

	var css = window.getComputedStyle(canvas);
	return {
		ctx: ctx,
		width: width,
		height: height,
		color: css.color || '#555'
	};
}

function drawEmptyChart(canvas, message) {
	var board = canvasContext(canvas);
	var ctx = board.ctx;

	ctx.clearRect(0, 0, board.width, board.height);
	ctx.globalAlpha = 0.65;
	ctx.fillStyle = board.color;
	ctx.font = '14px sans-serif';
	ctx.textAlign = 'center';
	ctx.textBaseline = 'middle';
	ctx.fillText(message, board.width / 2, board.height / 2);
	ctx.globalAlpha = 1;
}

function drawAxes(ctx, board, days, scale) {
	var left = 48;
	var right = 12;
	var top = 12;
	var bottom = 34;
	var plotWidth = board.width - left - right;
	var plotHeight = board.height - top - bottom;
	var ticks = Math.max(1, Math.round(scale.max / scale.step));
	var digits = tickDigits(scale.step);

	ctx.strokeStyle = board.color;
	ctx.fillStyle = board.color;
	ctx.lineWidth = 1;
	ctx.font = '11px sans-serif';
	ctx.textBaseline = 'middle';
	ctx.textAlign = 'right';

	for (var i = 0; i <= ticks; i++) {
		var y = top + plotHeight - (plotHeight * i / ticks);
		var value = scale.step * i;

		ctx.globalAlpha = 0.16;
		ctx.beginPath();
		ctx.moveTo(left, y);
		ctx.lineTo(left + plotWidth, y);
		ctx.stroke();

		ctx.globalAlpha = 0.7;
		ctx.fillText(value.toFixed(digits), left - 7, y);
	}

	ctx.globalAlpha = 0.7;
	ctx.textAlign = 'left';
	ctx.textBaseline = 'alphabetic';
	ctx.fillText('kWh', 4, 11);

	var slotWidth = plotWidth / days.length;
	var labelEvery = Math.max(1, Math.ceil(days.length / Math.max(1, plotWidth / 48)));
	ctx.textAlign = 'center';
	ctx.textBaseline = 'top';

	for (var j = 0; j < days.length; j += labelEvery) {
		var x = left + slotWidth * (j + 0.5);
		ctx.fillText(days[j].date.slice(5), x, top + plotHeight + 9);
	}

	return {
		left: left,
		top: top,
		plotWidth: plotWidth,
		plotHeight: plotHeight,
		slotWidth: slotWidth
	};
}

function drawUsageChart(canvas, days) {
	var hasData = false;
	var maximum = 0;

	for (var i = 0; i < days.length; i++) {
		for (var m = 0; m < METER_ORDER.length; m++) {
			var meter = days[i].meters[METER_ORDER[m]];
			if (meter && meter.hasUsed) {
				hasData = true;
				maximum = Math.max(maximum, meter.used);
			}
		}
	}

	if (!days.length || !hasData) {
		drawEmptyChart(canvas, _('暂无可计算的每日用电量'));
		return;
	}

	var board = canvasContext(canvas);
	var ctx = board.ctx;
	var scale = niceScale(maximum);

	ctx.clearRect(0, 0, board.width, board.height);
	var area = drawAxes(ctx, board, days, scale);
	var barGap = area.slotWidth >= 6 ? 2 : 0.2;
	var barWidth = Math.min(16, Math.max(0.3, (area.slotWidth - barGap) / 2));

	for (var d = 0; d < days.length; d++) {
		var center = area.left + area.slotWidth * (d + 0.5);

		for (var k = 0; k < METER_ORDER.length; k++) {
			var id = METER_ORDER[k];
			var item = days[d].meters[id];
			if (!item || !item.hasUsed)
				continue;

			var height = area.plotHeight * item.used / scale.max;
			var x = center - barWidth - barGap / 2 + k * (barWidth + barGap);
			var y = area.top + area.plotHeight - height;

			ctx.globalAlpha = 0.92;
			ctx.fillStyle = METER_COLORS[id];
			ctx.fillRect(x, y, barWidth, height);
		}
	}

	ctx.globalAlpha = 1;
}

function drawRemainingChart(canvas, days) {
	var hasData = false;
	var maximum = 0;

	for (var i = 0; i < days.length; i++) {
		for (var m = 0; m < METER_ORDER.length; m++) {
			var meter = days[i].meters[METER_ORDER[m]];
			if (meter && meter.hasRemaining) {
				hasData = true;
				maximum = Math.max(maximum, meter.remaining);
			}
		}
	}

	if (!days.length || !hasData) {
		drawEmptyChart(canvas, _('暂无剩余电量记录'));
		return;
	}

	var board = canvasContext(canvas);
	var ctx = board.ctx;
	var scale = niceScale(maximum);

	ctx.clearRect(0, 0, board.width, board.height);
	var area = drawAxes(ctx, board, days, scale);

	for (var k = 0; k < METER_ORDER.length; k++) {
		var id = METER_ORDER[k];
		var started = false;

		ctx.beginPath();
		ctx.strokeStyle = METER_COLORS[id];
		ctx.lineWidth = 2;
		ctx.lineJoin = 'round';
		ctx.lineCap = 'round';

		for (var d = 0; d < days.length; d++) {
			var item = days[d].meters[id];
			if (!item || !item.hasRemaining) {
				started = false;
				continue;
			}

			var x = area.left + area.slotWidth * (d + 0.5);
			var y = area.top + area.plotHeight -
				(area.plotHeight * item.remaining / scale.max);

			if (!started) {
				ctx.moveTo(x, y);
				started = true;
			}
			else {
				ctx.lineTo(x, y);
			}
		}

		ctx.stroke();
		ctx.fillStyle = METER_COLORS[id];

		if (area.slotWidth < 2)
			continue;

		for (var p = 0; p < days.length; p++) {
			var point = days[p].meters[id];
			if (!point || !point.hasRemaining)
				continue;

			var px = area.left + area.slotWidth * (p + 0.5);
			var py = area.top + area.plotHeight -
				(area.plotHeight * point.remaining / scale.max);

			ctx.beginPath();
			ctx.arc(px, py, area.slotWidth >= 8 ? 3.2 : 1.5, 0, Math.PI * 2);
			ctx.fill();
		}
	}

	ctx.globalAlpha = 1;
}

function legend() {
	return E('div', {
		'class': 'electricity-legend'
	}, METER_ORDER.map(function(id) {
		return E('span', {}, [
			E('span', {
				'class': 'electricity-dot',
				'style': 'background:' + METER_COLORS[id]
			}),
			_(METER_NAMES[id])
		]);
	}));
}

return view.extend({
	loadData: function() {
		return fs.exec(API_PATH, [ 'status' ]).then(function(res) {
			if (res.code !== 0)
				throw new Error((res.stderr || '').trim() || _('电量接口执行失败'));

			var data = JSON.parse((res.stdout || '').trim() || '{}');
			if (!data.ok)
				throw new Error(data.error || _('电量数据无效'));

			return data;
		});
	},

	load: function() {
		return this.loadData().catch(function(err) {
			return {
				ok: false,
				error: err && err.message ? err.message : String(err),
				latest: [],
				history: [],
				storage: {
					bytes: 0,
					history_rows: 0
				},
				updated: ''
			};
		});
	},

	createCard: function(id) {
		var value = E('div', {
			'class': 'electricity-card-value'
		}, '-- kWh');
		var used = E('div', {
			'class': 'electricity-card-meta'
		}, _('上次查询区间用电：-- kWh'));
		var time = E('div', {
			'class': 'electricity-card-meta'
		}, _('查询时间：--'));

		var node = E('div', {
			'class': 'electricity-card'
		}, [
			E('div', {
				'class': 'electricity-card-title'
			}, [
				E('strong', {}, _(METER_NAMES[id])),
				E('span', {
					'class': 'electricity-dot',
					'style': 'background:' + METER_COLORS[id]
				})
			]),
			value,
			used,
			time
		]);

		return {
			node: node,
			value: value,
			used: used,
			time: time
		};
	},

	updateCard: function(card, row) {
		if (!row) {
			card.value.textContent = '-- kWh';
			card.used.textContent = _('上次查询区间用电：-- kWh');
			card.time.textContent = _('查询时间：--');
			return;
		}

		if (row.failed || !isValidNumber(row.remaining)) {
			card.value.textContent = _('查询失败');
			card.used.textContent = _('上次查询区间用电：-- kWh');
		}
		else {
			card.value.textContent = formatNumber(row.remaining, 2) + ' kWh';
			card.used.textContent = _('上次查询区间用电：') +
				(isValidNumber(row.used) ? formatNumber(row.used, 3) + ' kWh' : '-- kWh');
		}

		card.time.textContent = _('查询时间：') + (row.time || '--');
	},

	applyData: function(data) {
		var state = this._state;
		var latest = {};
		var rows = Array.isArray(data.latest) ? data.latest : [];

		for (var i = 0; i < rows.length; i++)
			latest[String(rows[i].id)] = rows[i];

		for (var m = 0; m < METER_ORDER.length; m++) {
			var id = METER_ORDER[m];
			this.updateCard(state.cards[id], latest[id]);
		}

		var storage = data.storage || {};
		state.storage.textContent = _('%s（历史记录 %s 条）').format(
			formatBytes(storage.bytes),
			isValidNumber(storage.history_rows) ? storage.history_rows : 0
		);
		state.updated.textContent = _('最近更新：') + (data.updated || '--');

		if (data.ok) {
			state.error.style.display = 'none';
			state.error.textContent = '';
		}
		else {
			state.error.style.display = '';
			state.error.textContent = _('读取电量数据失败：') + (data.error || _('未知错误'));
		}

		state.history = Array.isArray(data.history) ? data.history : [];
		state.days = buildDailySeries(state.history, state.range);
	},

	selectChartRange: function(range) {
		var state = this._state;
		if (!state || (range !== 'recent' && range !== 'all'))
			return;

		state.range = range;
		state.days = buildDailySeries(state.history, range);

		for (var key in state.rangeButtons) {
			if (!state.rangeButtons.hasOwnProperty(key))
				continue;

			var active = key === range;
			state.rangeButtons[key].classList.toggle('important', active);
			state.rangeButtons[key].setAttribute('aria-pressed', active ? 'true' : 'false');
		}

		this.requestDraw();
	},

	drawCharts: function() {
		if (!this._state)
			return;

		drawUsageChart(this._state.usageCanvas, this._state.days || []);
		drawRemainingChart(this._state.remainingCanvas, this._state.days || []);
	},

	requestDraw: function() {
		var self = this;
		window.requestAnimationFrame(function() {
			self.drawCharts();
		});
	},

	confirmClear: function() {
		return new Promise(function(resolve) {
			var finished = false;

			function finish(value) {
				if (finished)
					return;
				finished = true;
				ui.hideModal();
				resolve(value);
			}

			ui.showModal(_('确认清空全部记录？'), [
				E('p', {}, _('此操作会删除空调和照明的历史电量、最新结果、运行日志及临时查询文件，且无法恢复。脚本和查询配置不会删除。')),
				E('div', {
					'class': 'right'
				}, [
					E('button', {
						'class': 'btn',
						'click': function() {
							finish(false);
						}
					}, _('取消')),
					' ',
					E('button', {
						'class': 'btn cbi-button-negative important',
						'click': function() {
							finish(true);
						}
					}, _('确认清空'))
				])
			]);
		});
	},

	queryNow: function(button) {
		var self = this;
		button.disabled = true;
		button.textContent = _('正在查询电表…');

		return fs.exec(API_PATH, [ 'query' ]).then(function(res) {
			if (res.code !== 0)
				throw new Error((res.stderr || '').trim() || _('立即查询失败'));

			var data = JSON.parse((res.stdout || '').trim() || '{}');
			if (!data.ok)
				throw new Error(data.error || _('返回电量数据无效'));

			self.applyData(data);
			self.requestDraw();
			ui.addNotification(null, E('p', {}, _('电表数据已更新（手动查询不消耗微信推送额度）')), 'info');
		}).catch(function(err) {
			ui.addNotification(null, E('p', {}, _('立即查询失败：') +
				(err && err.message ? err.message : String(err))), 'error');
		}).finally(function() {
			button.disabled = false;
			button.textContent = _('立即查询更新');
		});
	},

	clearLogs: function(button) {
		var self = this;

		return this.confirmClear().then(function(confirmed) {
			if (!confirmed)
				return;

			button.disabled = true;
			button.textContent = _('正在清空…');

			return fs.exec(API_PATH, [ 'clear' ]).then(function(res) {
				if (res.code !== 0)
					throw new Error((res.stderr || '').trim() || _('清空失败'));

				return self.loadData().then(function(data) {
					self.applyData(data);
					self.requestDraw();
					ui.addNotification(null, E('p', {}, _('全部电量记录和日志已清空')), 'info');
				});
			}).catch(function(err) {
				ui.addNotification(null, E('p', {}, _('清空失败：') +
					(err && err.message ? err.message : String(err))), 'error');
			}).finally(function() {
				button.disabled = false;
				button.textContent = _('清空全部记录与日志');
			});
		});
	},

	render: function(data) {
		var self = this;
		var cards = {};
		var airCard = this.createCard('10001');
		var lightCard = this.createCard('10002');
		cards['10001'] = airCard;
		cards['10002'] = lightCard;

		var error = E('div', {
			'class': 'alert-message error',
			'style': 'display:none;margin-bottom:12px'
		});
		var storage = E('span', {}, '--');
		var updated = E('span', {}, _('最近更新：--'));
		var usageCanvas = E('canvas', {
			'class': 'electricity-chart',
			'aria-label': _('每日用电量图')
		});
		var remainingCanvas = E('canvas', {
			'class': 'electricity-chart',
			'aria-label': _('每日剩余电量图')
		});
		var queryButton = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-apply',
			'click': function(ev) {
				self.queryNow(ev.currentTarget);
			}
		}, _('立即查询更新'));
		var clearButton = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-negative',
			'click': function(ev) {
				self.clearLogs(ev.currentTarget);
			}
		}, _('清空全部记录与日志'));
		var recentButton = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-action important',
			'aria-pressed': 'true',
			'click': function() {
				self.selectChartRange('recent');
			}
		}, _('最近 14 天'));
		var allButton = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cbi-button-action',
			'aria-pressed': 'false',
			'click': function() {
				self.selectChartRange('all');
			}
		}, _('全部日志'));

		var root = E('div', {
			'class': 'cbi-map'
		}, [
			E('style', {}, [
				'.electricity-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(220px,1fr));gap:12px}',
				'.electricity-card{padding:14px 16px;border:1px solid rgba(128,128,128,.32);border-radius:6px;background:rgba(128,128,128,.06);min-width:0}',
				'.electricity-card-title{display:flex;justify-content:space-between;align-items:center;gap:12px}',
				'.electricity-card-value{font-size:28px;font-weight:600;line-height:1.25;margin:.35em 0}',
				'.electricity-card-meta{opacity:.72;font-size:.9em;line-height:1.7;overflow-wrap:anywhere}',
				'.electricity-chart{display:block;width:100%;height:230px;color:inherit}',
				'.electricity-legend{display:flex;gap:14px;align-items:center;flex-wrap:wrap;font-size:.9em}',
				'.electricity-dot{display:inline-block;width:10px;height:10px;border-radius:50%;flex:0 0 auto}',
				'.electricity-section-head{display:flex;justify-content:space-between;align-items:center;gap:12px;flex-wrap:wrap;margin-bottom:8px}',
				'.electricity-section-head h3{margin:0}',
				'.electricity-actions{display:flex;justify-content:space-between;align-items:center;gap:12px;flex-wrap:wrap}',
				'.electricity-storage-meta{display:flex;gap:16px;flex-wrap:wrap;font-size:.92em;opacity:.85}'
			].join('')),
			E('h2', {}, _('电量查询')),
			E('div', {
				'class': 'cbi-map-descr'
			}, _('显示空调电表和照明电表的上次查询结果，默认绘制最近 14 天的每日用电量与每日剩余电量趋势，也可切换查看全部历史日志。查询记录保存在闪存，下载的临时网页只放在内存。')),
			error,
			E('div', {
				'class': 'cbi-section'
			}, [
				E('div', {
					'class': 'electricity-grid'
				}, [
					airCard.node,
					lightCard.node
				])
			]),
			E('div', {
				'class': 'cbi-section'
			}, [
				E('div', {
					'class': 'electricity-actions'
				}, [
					E('strong', {}, _('图表范围：')),
					E('div', {
						'style': 'display:flex;gap:8px;flex-wrap:wrap'
					}, [
						recentButton,
						allButton
					])
				])
			]),
			E('div', {
				'class': 'cbi-section'
			}, [
				E('div', {
					'class': 'electricity-section-head'
				}, [
					E('h3', {}, _('每日用电量图')),
					legend()
				]),
				usageCanvas
			]),
			E('div', {
				'class': 'cbi-section'
			}, [
				E('div', {
					'class': 'electricity-section-head'
				}, [
					E('h3', {}, _('每日剩余电量图')),
					legend()
				]),
				remainingCanvas
			]),
			E('div', {
				'class': 'cbi-section'
			}, [
				E('div', {
					'class': 'electricity-actions'
				}, [
					E('div', {
						'class': 'electricity-storage-meta'
					}, [
						E('span', {}, [
							E('strong', {}, _('闪存占用：')),
							storage
						]),
						updated
					]),
					E('div', { 'style': 'display:flex;gap:8px;flex-wrap:wrap' }, [
						queryButton,
						clearButton
					])
				])
			])
		]);

		this._state = {
			cards: cards,
			error: error,
			storage: storage,
			updated: updated,
			usageCanvas: usageCanvas,
			remainingCanvas: remainingCanvas,
			days: [],
			history: [],
			range: 'recent',
			rangeButtons: {
				recent: recentButton,
				all: allButton
			}
		};

		this.applyData(data);

		if (!this._resizeHandler) {
			this._resizeHandler = function() {
				window.clearTimeout(self._resizeTimer);
				self._resizeTimer = window.setTimeout(function() {
					self.drawCharts();
				}, 120);
			};
			window.addEventListener('resize', this._resizeHandler);
		}

		this.requestDraw();
		return root;
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
