#!/bin/sh
# 在 OpenWrt 路由器上运行：部署 BUAA-WiFi 自动登录核心模块及 LuCI 页面
# 用法：将本仓库的 buaa-login/ 与 configs/ 上传到路由器 /tmp/openwrt-buaa-wifi 后执行：
#   sh /tmp/openwrt-buaa-wifi/scripts/install-buaa-login.sh

set -e

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
REPO_DIR="$(dirname -- "$SCRIPT_DIR")"
SRC="$REPO_DIR/buaa-login"

if [ ! -d "$SRC" ]; then
    echo "[ERROR] 未找到 buaa-login 目录：$SRC"
    exit 1
fi

echo "[1/5] 检查 ucode-mod-digest 依赖..."
if [ ! -f /usr/lib/ucode/digest.so ]; then
    echo "[WARN] 未检测到 /usr/lib/ucode/digest.so，请先执行："
    echo "       opkg update && opkg install ucode-mod-digest"
fi

echo "[2/5] 安装 buaa-login 脚本、hotplug 与 LuCI 界面..."
mkdir -p /usr/sbin /usr/share/buaa-login /etc/hotplug.d/iface \
         /usr/share/luci/menu.d /usr/share/rpcd/acl.d \
         /www/luci-static/resources/view

cp -f "$SRC/usr/sbin/buaa-login" /usr/sbin/buaa-login
cp -f "$SRC/usr/share/buaa-login/buaa-login.uc" /usr/share/buaa-login/buaa-login.uc
cp -f "$SRC/etc/hotplug.d/iface/90-buaa-login" /etc/hotplug.d/iface/90-buaa-login
cp -f "$SRC/usr/share/luci/menu.d/luci-app-buaa-login.json" /usr/share/luci/menu.d/luci-app-buaa-login.json
cp -f "$SRC/usr/share/rpcd/acl.d/luci-app-buaa-login.json" /usr/share/rpcd/acl.d/luci-app-buaa-login.json
cp -f "$SRC/www/luci-static/resources/view/buaa-login.js" /www/luci-static/resources/view/buaa-login.js

chmod 755 /usr/sbin/buaa-login /usr/share/buaa-login/buaa-login.uc /etc/hotplug.d/iface/90-buaa-login

echo "[3/5] 初始化 /etc/config/buaa-login（若已存在则保留）..."
if [ ! -f /etc/config/buaa-login ]; then
    cat << 'EOF' > /etc/config/buaa-login
config login 'main'
	option username ''
	option password ''
	option interface 'wwan'
	option acid '76'
EOF
    chmod 600 /etc/config/buaa-login
fi

echo "[4/5] 配置 dnsmasq 重绑定白名单与定时保活任务..."
uci -q del_list dhcp.@dnsmasq[0].rebind_domain='buaa.edu.cn' || true
uci add_list dhcp.@dnsmasq[0].rebind_domain='buaa.edu.cn'
uci commit dhcp
/etc/init.d/dnsmasq reload || true

CRON_FILE="/etc/crontabs/root"
touch "$CRON_FILE"
if ! grep -q "/usr/sbin/buaa-login" "$CRON_FILE"; then
    echo "* * * * * /usr/sbin/buaa-login 2>&1 | logger -t buaa-login" >> "$CRON_FILE"
fi
uci set system.@system[0].cronloglevel='9'
uci commit system
/etc/init.d/cron restart

echo "[5/5] 刷新 LuCI 缓存并重载 rpcd..."
rm -f /tmp/luci-indexcache.*.json 2>/dev/null || true
/etc/init.d/rpcd reload || true

echo "========================================"
echo "安装完成！请打开路由器 LuCI 后台："
echo "  服务 -> BUAA-WiFi 自动登录"
echo "填写学号和密码，保存并应用后点击「立即登录」测试。"
echo "========================================"
