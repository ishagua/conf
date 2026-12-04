#!/usr/bin/env bash
set -Eeuo pipefail

# ==========================================
# Xboard-Node + Shadowsocks HTTP Obfs
# HTTP Fallback -> Nginx
#
# 公网入口：8080
# SS 后端：127.0.0.1:8388
# HTTP 回落：127.0.0.1:80
# ==========================================

OBFS_BIN="/usr/bin/obfs-server"
SERVICE_FILE="/etc/systemd/system/obfs-server.service"

PUBLIC_PORT="8080"
BACKEND_HOST="127.0.0.1"
BACKEND_PORT="8388"
FALLBACK_HOST="127.0.0.1"
FALLBACK_PORT="80"

SERVICE_NAME="obfs-server"

echo "=========================================="
echo " Xboard-Node HTTP Fallback 部署"
echo "=========================================="

# 必须使用 root
if [[ "$EUID" -ne 0 ]]; then
    echo "[错误] 请使用 root 执行此脚本"
    exit 1
fi

# 检查程序
for cmd in systemctl ss curl; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "[错误] 缺少命令：$cmd"
        exit 1
    fi
done

# 检查 obfs-server
if [[ ! -x "$OBFS_BIN" ]]; then
    echo "[错误] 未找到 $OBFS_BIN"
    echo "请先安装 simple-obfs"
    exit 1
fi

# 检查服务
if ! systemctl is-active --quiet nginx; then
    echo "[错误] Nginx 未运行"
    exit 1
fi

if ! systemctl is-active --quiet xboard-node; then
    echo "[错误] Xboard-Node 未运行"
    exit 1
fi

# 检查 Nginx 80 端口
if ! ss -lnt | grep -qE "0.0.0.0:${FALLBACK_PORT}[[:space:]]|\\*:${FALLBACK_PORT}[[:space:]]|\\[::\\]:${FALLBACK_PORT}[[:space:]]"; then
    echo "[错误] Nginx 没有监听 ${FALLBACK_PORT} 端口"
    exit 1
fi

# 检查 Xboard-Node 8388 后端
if ! ss -lnt | grep -qE "${BACKEND_HOST}:${BACKEND_PORT}[[:space:]]"; then
    echo "[错误] Xboard-Node 没有监听 ${BACKEND_HOST}:${BACKEND_PORT}"
    echo "请先完成 Xray Shadowsocks 后端端口改造"
    exit 1
fi

# 检查 8080 端口
PORT_PID="$(ss -lntp 2>/dev/null | grep -E "0.0.0.0:${PUBLIC_PORT}[[:space:]]|\\*:${PUBLIC_PORT}[[:space:]]" || true)"

if [[ -n "$PORT_PID" ]] && ! echo "$PORT_PID" | grep -q 'obfs-server'; then
    echo "[错误] ${PUBLIC_PORT} 端口已被其他程序占用："
    echo "$PORT_PID"
    exit 1
fi

echo "[正常] Nginx、Xboard-Node、8388 后端检查通过"

# 备份旧服务配置
if [[ -f "$SERVICE_FILE" ]]; then
    cp -a "$SERVICE_FILE" \
        "${SERVICE_FILE}.backup.$(date +%Y%m%d%H%M%S)"
    echo "[备份] 已备份原 obfs-server 服务配置"
fi

# 写入 systemd 服务
cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=Shadowsocks HTTP Obfuscation with HTTP Fallback
After=network-online.target xboard-node.service nginx.service
Wants=network-online.target
Requires=xboard-node.service nginx.service

[Service]
Type=simple
ExecStart=${OBFS_BIN} -s 0.0.0.0 -p ${PUBLIC_PORT} --obfs http -r ${BACKEND_HOST}:${BACKEND_PORT} --failover ${FALLBACK_HOST}:${FALLBACK_PORT}
Restart=always
RestartSec=3
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF

echo "[完成] systemd 服务配置已写入"

# 启动服务
systemctl daemon-reload
systemctl enable "$SERVICE_NAME"
systemctl restart "$SERVICE_NAME"

sleep 2

# 检查服务状态
if ! systemctl is-active --quiet "$SERVICE_NAME"; then
    echo "[失败] obfs-server 启动失败"
    journalctl -u "$SERVICE_NAME" -n 30 --no-pager
    exit 1
fi

# 检查端口监听
if ! ss -lntp | grep -qE "0.0.0.0:${PUBLIC_PORT}[[:space:]]"; then
    echo "[失败] ${PUBLIC_PORT} 端口没有正常监听"
    journalctl -u "$SERVICE_NAME" -n 30 --no-pager
    exit 1
fi

# 检查 HTTP 回落
echo
echo "===== 测试 HTTP Fallback ====="

if curl -sSI --connect-timeout 5 \
    "http://127.0.0.1:${PUBLIC_PORT}/" | head -n 1; then
    echo "[正常] HTTP 回落测试完成"
else
    echo "[警告] HTTP 回落测试失败，请检查日志"
fi

echo
echo "=========================================="
echo " 部署完成"
echo "=========================================="

echo
echo "===== 端口监听 ====="
ss -lntp | grep -E ":80|:8080|:8388"

echo
echo "===== 服务状态 ====="
systemctl status "$SERVICE_NAME" --no-pager -l

echo
echo "===== 最近日志 ====="
journalctl -u "$SERVICE_NAME" -n 15 --no-pager

echo
echo "公网入口：8080"
echo "Shadowsocks 后端：127.0.0.1:8388"
echo "HTTP Fallback：127.0.0.1:80"
echo
echo "部署脚本执行结束"
