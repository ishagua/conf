#!/usr/bin/env bash

set -Eeuo pipefail

export DEBIAN_FRONTEND=noninteractive

# 必须使用 root
if [[ $EUID -ne 0 ]]; then
    echo "[错误] 请使用 root 用户执行"
    exit 1
fi

echo "========== 1. 检测内存并创建 Swap =========="

MEM_MB=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)

if (( MEM_MB < 2048 )); then
    if [[ ! -f /swapfile ]]; then
        fallocate -l 1G /swapfile 2>/dev/null ||
            dd if=/dev/zero of=/swapfile bs=1M count=1024 status=progress
        chmod 600 /swapfile
        mkswap /swapfile
    fi

    if ! swapon --show=NAME --noheadings | grep -Fxq '/swapfile'; then
        swapon /swapfile
    fi

    grep -qE '^/swapfile[[:space:]]' /etc/fstab ||
        echo '/swapfile none swap sw 0 0' >> /etc/fstab

    echo "1GB Swap 已启用"
else
    echo "内存 ${MEM_MB}MB，无需创建 Swap"
fi

echo "========== 2. 设置香港东八区 =========="

timedatectl set-timezone Asia/Hong_Kong

echo "========== 3. 更新仓库并安装软件 =========="

apt update
apt install -y vim net-tools simple-obfs wget curl nginx

echo "========== 4. 停止并禁用 Shadowsocks-libev =========="

while read -r SERVICE _; do
    [[ "$SERVICE" == shadowsocks-libev* ]] || continue

    systemctl stop "$SERVICE" 2>/dev/null || true
    systemctl disable "$SERVICE" 2>/dev/null || true
done < <(systemctl list-unit-files --type=service --no-legend)

echo "========== 5. 优化文件描述符 =========="

LIMITS_FILE="/etc/security/limits.conf"

if ! grep -qFx '* soft nofile 51200' "$LIMITS_FILE"; then
    cat >> "$LIMITS_FILE" <<'EOF'
* soft nofile 51200
* hard nofile 51200
# for server running in root:
root soft nofile 51200
root hard nofile 51200
EOF
fi

ulimit -n 51200

echo "========== 6. 优化内核参数 =========="

SYSCTL_FILE="/etc/sysctl.d/99-custom.conf"

cat > "$SYSCTL_FILE" <<'EOF'
# 文件句柄
fs.file-max = 51200

# 网络缓冲区
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.core.somaxconn = 4096
net.core.netdev_max_backlog = 8192

# TCP 优化
net.ipv4.tcp_congestion_control = bbr
net.core.default_qdisc = fq
net.ipv4.tcp_syncookies = 1
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_fin_timeout = 30
net.ipv4.tcp_keepalive_time = 1200
net.ipv4.ip_local_port_range = 10000 65000
net.ipv4.tcp_max_syn_backlog = 8192

# TCP 缓冲区
net.ipv4.tcp_rmem = 4096 87380 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216

# MTU 探测
net.ipv4.tcp_mtu_probing = 1
EOF

# 检测并关闭 TCP Fast Open
if [[ -r /proc/sys/net/ipv4/tcp_fastopen ]]; then
    FASTOPEN=$(cat /proc/sys/net/ipv4/tcp_fastopen)

    if [[ "$FASTOPEN" != "0" ]]; then
        echo "检测到 TCP Fast Open = ${FASTOPEN}，正在关闭"
        sysctl -w net.ipv4.tcp_fastopen=0
    else
        echo "TCP Fast Open 已关闭"
    fi

    echo "" >> "$SYSCTL_FILE"
    echo "# 关闭 TCP Fast Open" >> "$SYSCTL_FILE"
    echo "net.ipv4.tcp_fastopen = 0" >> "$SYSCTL_FILE"
else
    echo "当前内核不支持 TCP Fast Open 参数"
fi

modprobe tcp_bbr 2>/dev/null || true

sysctl -p "$SYSCTL_FILE" ||
    echo "[警告] 部分内核参数未能加载，请检查内核支持情况"

echo "========== 7. 保留系统审计日志 =========="

echo "为保证系统安全，保留 Bash 历史及 SSH 登录审计记录"

echo "========== 8. 检测阿里云进程 =========="

if ps aux | grep -qi '[a]liyun'; then
    echo "检测到包含 aliyun 字样的进程："
    ps aux | grep -i '[a]liyun'

    echo
    echo 'wget https://doc.derk.top/aliclean.sh && chmod +x aliclean.sh && bash aliclean.sh'
else
    echo "未检测到 aliyun 相关进程"
fi

echo "========== 9. 更新 Xboard Node =========="

CONFIG_FILE="/etc/xboard-node/config.yml"
NODE_BINARY="./xboard-node"
NODE_TARGET="/usr/local/bin/xboard-node"

if [[ -f "$CONFIG_FILE" ]]; then

    echo "检测到 Xboard Node 配置文件"

    # 修改内核类型及相关参数
    sed -i 's/singbox/xray/g' "$CONFIG_FILE"
    sed -i 's/65530/0/g' "$CONFIG_FILE"

    echo "Xboard Node 配置修改完成"

    # 检查新二进制文件
    if [[ ! -f "$NODE_BINARY" ]]; then
        echo "[错误] 当前目录不存在 ./xboard-node"
        exit 1
    fi

    # 停止服务
    echo "正在停止 xboard-node..."
    systemctl stop xboard-node

    # 替换二进制文件
    echo "正在更新 Node 二进制文件..."
    mv -f "$NODE_BINARY" "$NODE_TARGET"

    chmod +x "$NODE_TARGET"

    # 启动服务
    echo "正在启动 xboard-node..."
    systemctl start xboard-node

    echo "Xboard Node 更新完成"

    systemctl status xboard-node --no-pager || true

else
    echo "未检测到 $CONFIG_FILE，跳过 Xboard Node 更新"
fi

echo
echo "========== 初始化完成 =========="

echo "内存及 Swap："
free -h

echo
echo "文件描述符："
ulimit -n

echo
echo "系统时区："
timedatectl | grep 'Time zone'

echo
echo "BBR："
sysctl net.ipv4.tcp_congestion_control

echo
echo "TCP Fast Open："
sysctl net.ipv4.tcp_fastopen 2>/dev/null || true

echo
echo "Xboard Node："
systemctl is-active xboard-node 2>/dev/null || true

echo
echo "全部操作执行完毕！"
echo
