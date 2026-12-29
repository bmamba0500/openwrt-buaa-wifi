# OpenWrt BUAA-WiFi 路由器完整配置与工具集

一套专为 **北京航空航天大学（BUAA）校园网 `BUAA-WiFi`** 打造的 **OpenWrt 24.10** 轻量级全功能配置方案。

实测硬件为 **斐讯 K2P（MT7621 / 16MB Flash / 128MB RAM / OpenWrt 24.10.1）**，无需 Python/Node.js 等重型运行时，全部采用 OpenWrt 原生 `ucode` + `ash` 实现，总闪存占用不足 **700 KB**。

---

## ✨ 核心特性

1. **BUAA-WiFi 无感自动登录 + LuCI 可视化管理**（`buaa-login/`）
   - 基于 OpenWrt 原生 `ucode` 实现深澜（Srun `srun_bx1`）加密认证，零 Python 依赖；
   - **冷启动自动校时**：路由器无电池、断电重启后在 NTP 尚未同步前，利用门户接口时间戳自动校正系统时间，避免 HTTPS 证书校验失败；
   - **双触发 + 并发保护**：`hotplug`（`wwan` 上线立即触发）+ 每分钟 `cron` 保活，内置 `flock` 内核文件锁防重入叠加；
   - 附带 **LuCI 图形配置页**（`服务 -> BUAA-WiFi 自动登录`），支持网页修改学号密码与一键测试登录。
2. **校园网免费 IPv6 接入（NAT66 方案）**（`configs/`）
   - 实测无线 STA 上联 `BUAA-WiFi` 时，上游无线 AP 会拦截二层 NDP 中继（Relay），导致下级设备回包失败；
   - 本方案采用 **`wwan6` + `fw4 masq6 (NAT66)` + `ra_default=1`**，让路由器后面所有台式机、Mac、手机共享北航免费免认证 IPv6 通道（下载 Steam / 教育网镜像 / 双栈视频省 IPv4 计费流量）。
3. **系统性能优化与无线避坑指南**（`configs/`）
   - 开启 **fw4 软件流量卸载（`flow_offloading=1`）** 降低大流量 CPU 软中断占用；
   - 限制 `dnsmasq` 排除 `wwan` 外网监听（`notinterface 'wwan'`），调高 `cronloglevel=9` 消除日志刷屏；
   - 针对 MT7615 + 宿舍 2.4G 智能家居（米家/Yeelight 台灯等）提供完整防掉线参数与 **K2P 外置功放近场过载** 调优经验。
4. **三个可选宿舍实用扩展模块**（`extras/`）
   - **宿舍电量查询与微信推送（`extras/electricity/`）**：定时抓取北航空调/照明电表，低于阈值触发 `⚠️低电量预警` Server酱推送，附带 LuCI 14 天趋势图与“立即查询更新”按钮（手动刷新不耗微信推送额度）。
   - **局域网电脑远程唤醒（`extras/wake-pc/`）**：广播 + 单播双发 Magic Packet，LuCI 面板实时检测主机在线状态与有线网口协商速率（`10 Mbps` 待机 / `1000 Mbps` 开机）。
   - **小闪存 Tailscale 内存运行方案（`extras/tailscale-ram/`）**：开机自动下载二进制到 `/tmp` 内存运行（不占 16MB 闪存），配合 `GOGC/GOMEMLIMIT` + `oom_score_adj=500` + `zram` 防 OOM，且带 **开机 10 分钟后介入的 `flock` 并发安全看门狗**。

---

## 📁 目录结构

```text
openwrt-buaa-wifi/
├── README.md                              # 本说明文档
├── LICENSE                                # MIT 开源协议
├── buaa-login/                            # 【核心】BUAA-WiFi 自动登录与 LuCI 面板
│   ├── usr/sbin/buaa-login                # flock 防重入包装入口
│   ├── usr/share/buaa-login/buaa-login.uc # ucode 深澜认证核心
│   ├── etc/hotplug.d/iface/90-buaa-login  # wwan 上线即时触发
│   ├── usr/share/luci/menu.d/             # LuCI 菜单注册
│   ├── usr/share/rpcd/acl.d/              # RPCD 权限声明
│   └── www/luci-static/resources/view/    # LuCI 前端页面
├── configs/                               # OpenWrt UCI 参考配置模板（已脱敏）
│   ├── buaa-login.example
│   ├── network-wwan-ipv6.example
│   ├── dhcp-nat66.example
│   ├── firewall-nat66-offload.example
│   ├── wireless-iot-2g.example
│   └── crontab.example
├── scripts/
│   └── install-buaa-login.sh              # 一键部署 buaa-login 核心模块
└── extras/                                # 【可选】宿舍实用扩展模块
    ├── electricity/                       # 宿舍电量查询 + Server酱推送 + LuCI 图表
    ├── wake-pc/                           # 有线电脑 WoL 唤醒 + LuCI 在线状态页
    └── tailscale-ram/                     # 16MB 小闪存 Tailscale 内存自启与看门狗
```

---

## 🚀 快速开始

### 前置条件
- 已刷入 **OpenWrt 24.10**（或其他带 `ucode` 与 `fw4` 的版本），实测参考机型为斐讯 K2P（MT7621 / `radio0` 为 2.4G、`radio1` 为 5G）。

---

### 第一步：配置 5G Wi-Fi 客户端（STA）连接 `BUAA-WiFi`

让路由器用 **5G 射频（`radio1`）作为客户端（STA）** 连接校园网 `BUAA-WiFi`，将接口命名为 `wwan` 并划入防火墙 `wan` 区域（2.4G 射频 `radio0` 留给宿舍内设备连接）。以下提供 **LuCI 网页操作** 和 **SSH 命令行** 两种方式，任选其一即可：

#### 方式 A：LuCI 网页界面配置（推荐新手）
1. 打开路由器后台 **网络 $\rightarrow$ 无线**；
2. 找到 5G 射频（`radio1`），先将默认的 5G AP 热点点击 **禁用**（避免与 STA 同频抢占空口）；
3. 点击 `radio1` 旁的 **扫描（Scan）**，在列表中找到 **`BUAA-WiFi`** 并点击 **加入网络（Join Network）**；
4. 新网络名称填 **`wwan`**，加密方式保持开放（无密码），分配防火墙区域选择 **`wan`**，点击提交并 **保存并应用**。

#### 方式 B：SSH 一键 UCI 命令配置
```sh
# 1. 启用 5G 射频并禁用默认 5G AP，创建连向 BUAA-WiFi 的 STA 客户端
uci set wireless.radio1.disabled='0'
uci -q set wireless.default_radio1.disabled='1' || true
uci set wireless.wwan='wifi-iface'
uci set wireless.wwan.device='radio1'
uci set wireless.wwan.network='wwan'
uci set wireless.wwan.mode='sta'
uci set wireless.wwan.ssid='BUAA-WiFi'
uci set wireless.wwan.encryption='none'
uci set wireless.wwan.disabled='0'
uci commit wireless

# 2. 创建 wwan 逻辑接口（DHCP 获取校园网 10.x.x.x 地址）
uci set network.wwan='interface'
uci set network.wwan.proto='dhcp'
uci commit network

# 3. 将 wwan 加入防火墙 wan 区域（开启 NAT 转发与入站拦截）
WAN_ZONE="$(uci show firewall | awk -F'[.=]' '/\.name=\x27wan\x27$/ {print $2; exit}')"
uci -q del_list "firewall.${WAN_ZONE}.network=wwan" || true
uci add_list "firewall.${WAN_ZONE}.network=wwan"
uci commit firewall

# 4. 重载生效
/etc/init.d/network reload
/etc/init.d/firewall reload
wifi reload radio1
```

配置完成后，执行 `ubus call network.interface.wwan status` 看到路由器已经获取到 `10.x.x.x` 内网 IP 即表示无线桥接成功。

> **安装唯一依赖包**：此时可先用连上路由器的电脑/手机打开 `https://gw.buaa.edu.cn` 手动登录一次校园网（或用手机热点临时联网），然后 SSH 执行：
> ```sh
> opkg update
> opkg install ucode-mod-digest
> ```

---

### 第二步：部署 BUAA-WiFi 自动登录

将本仓库上传到路由器 `/tmp/openwrt-buaa-wifi` 后，SSH 登录路由器执行：

```sh
sh /tmp/openwrt-buaa-wifi/scripts/install-buaa-login.sh
```

随后打开路由器 LuCI 后台（默认 `http://192.168.1.1`）：
1. 进入 **服务 $\rightarrow$ BUAA-WiFi 自动登录**；
2. 填入你的**学号**和**校园网密码**，点击 **保存并应用**；
3. 点击 **立即登录**，看到 `[ok] online: ...` 即表示配置成功。

> 凭据仅保存在路由器本机 `/etc/config/buaa-login`（权限 `600`，仅 `root` 可读）。

---

### 第三步：开启校园网免费 IPv6（NAT66 模式）

北航无线 `BUAA-WiFi` 原生下发 `2001:da8:203:...` 公网 IPv6 且免认证直通。由于无线中继模式（Relay）会被校园网 AP 拦截 NDP 回包，推荐直接使用 **NAT66**（只需 3 组命令，全屋设备通用）：

```sh
# 1. 创建 wwan6 接口（复用 wwan 的 5G 无线网卡）
uci set network.wwan6='interface'
uci set network.wwan6.device='@wwan'
uci set network.wwan6.proto='dhcpv6'
uci set network.wwan6.reqaddress='try'
uci set network.wwan6.reqprefix='auto'
uci set network.wwan6.sourcefilter='0'
uci commit network

# 2. 将 wwan6 加入 wan 防火墙区域，并开启 IPv6 NAT66 (masq6) 与软件流量卸载
WAN_ZONE="$(uci show firewall | awk -F'[.=]' '/\.name=\x27wan\x27$/ {print $2; exit}')"
uci add_list "firewall.${WAN_ZONE}.network=wwan6"
uci set "firewall.${WAN_ZONE}.masq6=1"
uci set firewall.@defaults[0].flow_offloading='1'
uci commit firewall

# 3. 配置内网 DHCPv6/RA 下发默认路由，并禁止 dnsmasq 监听外网口
uci add_list dhcp.@dnsmasq[0].notinterface='wwan'
uci set dhcp.lan.ra='server'
uci set dhcp.lan.dhcpv6='server'
uci set dhcp.lan.ra_default='1'
uci set dhcp.lan.ra_slaac='1'
uci set dhcp.wwan='dhcp'
uci set dhcp.wwan.interface='wwan'
uci set dhcp.wwan.ignore='1'
uci set dhcp.wwan6='dhcp'
uci set dhcp.wwan6.interface='wwan6'
uci set dhcp.wwan6.ignore='1'
uci commit dhcp

# 4. 平滑生效
/etc/init.d/network reload
/etc/init.d/firewall reload
/etc/init.d/dnsmasq restart
/etc/init.d/odhcpd restart
ifup wwan6
```

**验证方式**：
- 确认电脑网卡属性已勾选 **Internet 协议版本 6 (TCP/IPv6)**；
- 浏览器访问 `https://test6.ustc.edu.cn` 或终端执行 `curl -6 https://api.ip.sb/ip`，返回 `2001:da8:...` 即表示成功！

---

### 第四步：2.4G Wi-Fi 与智能家居防掉线调优（可选）

如果宿舍里有米家/Yeelight 台灯等 2.4G 单天线智能家居设备，频繁出现“重置后能用 1 小时，随后掉线再也连不上”的问题，可参考 `configs/wireless-iot-2g.example`：

1. **设置国家码与干净信道**：设 `country 'CN'`、`htmode 'HT20'`，避开宿舍最拥挤的 1 信道（如切至空闲的 11 信道）；
2. **开启低速兼容与防误踢**：`legacy_rates '1'`、`uapsd '0'`、`disassoc_low_ack '0'`、`multicast_to_unicast '0'`、`wpa_group_rekey '86400'`；
3. **MT7615 专属避坑**：关闭 2.4G 单流 `TX-STBC`（`tx_stbc '0'`）；
4. **斐讯 K2P 专属物理避坑**：K2P 主板带有高增益外置独立功放，如果台灯直接摆在路由器上方/旁边，高功率会导致台灯廉价 Wi-Fi 接收端射频过载丢包。将 2.4G 基带功率下调至 `txpower '0'`（经外置功放放大后室内仍为标准家用强度，手机/Mac 满速 `144.4 Mbps`），台灯即可恢复 `0%` 丢包。

---

## 🧩 可选扩展模块说明（`extras/`）

### 1. 宿舍电量查询与低电量预警（`extras/electricity/`）
- 复制 `extras/electricity/` 下文件到路由器对应路径；
- 将 `electricity.sh`、`api.uc`、`electricity.js` 中的示例电表号 `10001`（空调）和 `10002`（照明）替换为你宿舍的实际电表 ID；
- 复制 `serverchan.conf.example` 为 `/etc/electricity/serverchan.conf`（`chmod 600`）并填入你的 Server酱 SendKey；
- 在 `/etc/crontabs/root` 添加定时任务（见 `configs/crontab.example`）。

### 2. 局域网电脑远程唤醒（`extras/wake-pc/`）
- 安装依赖：`opkg install etherwake`（建议禁用其默认空跑自启：`/etc/init.d/etherwake disable`）；
- 复制 `extras/wake-pc/` 下文件到路由器，将示例 MAC `AA:BB:CC:DD:EE:FF`、IP `192.168.1.100`、主机名 `MY-WINDOWS-PC` 替换为你的目标电脑信息；
- 推荐在 LuCI `网络 -> DHCP/DNS -> 静态地址分配` 中为电脑绑定固定 IP。

### 3. 小闪存路由器 Tailscale 内存版（`extras/tailscale-ram/`）
- 适用于 16MB 闪存、128MB 内存机型（建议先安装 `zram-swap` 划出 `48 MB` 压缩内存交换区）；
- 首次登录认证后保留状态文件 `/etc/tailscale-ram/tailscaled.state`（约 2 KB，存于闪存）；
- 每次开机由 `/etc/init.d/tailscale-ram` 自动下载安装包解压到 `/tmp/ts`（内存）并启动；`/root/tailscale_watchdog.sh` 在路由器开机满 **10 分钟（600 秒）** 后开始每分钟巡检，与 `start.sh` 共用 `/tmp/ts_manage.lock` 防止并发冲突。

---

## ⚠️ 隐私与安全提醒

- 本仓库所有配置模板均已彻底脱敏，**请勿将你填好学号、密码、Server酱 SendKey、Tailscale state 文件的实际配置提交到公开仓库**；
- 强烈建议修改路由器默认管理密码，并开启 SSH 公钥登录；
- 请勿开启防火墙 `wan` 区域的入站放行（保持默认 `input='REJECT'`），防止校园网内网其他设备访问路由器管理后台。

## 🙏 参考与致谢（References & Credits）

本项目的北航校园网深澜（Srun `srun_bx1`）认证协议实现与 OpenWrt 校园网配置思路参考了以下优秀的北航开源社区项目，特此致谢：

| 仓库 | 语言 | 简介 |
| :--- | :--- | :--- |
| [buaahub/awesome-buaa](https://github.com/buaahub/awesome-buaa) | - | 北航实用工具与脚本导航合集 |
| [SincereXIA/buaa-login](https://github.com/SincereXIA/buaa-login) | Shell | 北航 `BUAA-WiFi` OpenWrt 登录脚本参考 |
| [BUAASubnet/srun](https://github.com/BUAASubnet/srun) | Rust | 超轻量多平台深澜认证登录工具（支持多拨、自动探测 IP、指定网卡） |
| [Dr-Bluemond/srun](https://github.com/Dr-Bluemond/srun) | Go | 北京航空航天大学校园网跨平台命令行登录工具 |
| [soyons/BUAALogin](https://github.com/soyons/BUAALogin) | Python | 北航校园网自动登录脚本与加密算法参考 |
| [panda361/BUAA_Network_Login](https://github.com/panda361/BUAA_Network_Login) | Python | 北航校园网深澜自动登录参考实现 |

本项目在此基础上结合 **OpenWrt 24.10 原生 `ucode`** 重写了零 Python 依赖的自动认证与冷启动校时脚本，并整合了 **LuCI 可视化管理页、无线 STA + NAT66 免费 IPv6、软件流量卸载、2.4G 智能家居调优及宿舍常用工具集**。

---

## 📄 License

本项目采用 [MIT License](LICENSE) 开源。
