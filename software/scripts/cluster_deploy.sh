#!/bin/bash
# NTP集群 - 部署脚本
# 版本: v1.0
# 日期: 2026-04-29

set -e

# 颜色定义
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

# 日志函数
log_info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# 配置参数
MASTER_IP="10.0.0.1"
BACKUP_IP="10.0.0.2"
VIP="192.168.1.200"

# ==============================================
# 安装依赖包
# ==============================================
install_packages() {
    log_info "安装集群依赖包..."
    
    apt-get update
    apt-get install -y \
        keepalived \
        chrony \
        bc \
        mailutils \
        snmpd
    
    log_info "依赖包安装完成"
}

# ==============================================
# 配置主节点
# ==============================================
configure_master() {
    log_info "配置主节点..."
    
    # 复制Keepalived配置
    cp /opt/ntp-server/config/keepalived_master.conf /etc/keepalived/keepalived.conf
    
    # 复制chrony配置
    cp /opt/ntp-server/config/chrony_cluster_master.conf /etc/chrony/chrony.conf
    
    # 配置集群网络接口
    cat >> /etc/network/interfaces << EOF

# 集群同步接口
auto eth2
iface eth2 inet static
    address $MASTER_IP/24
EOF
    
    # 重启服务
    systemctl restart keepalived
    systemctl enable keepalived
    systemctl restart chronyd
    
    log_info "主节点配置完成"
}

# ==============================================
# 配置从节点
# ==============================================
configure_backup() {
    log_info "配置从节点..."
    
    # 复制Keepalived配置
    cp /opt/ntp-server/config/keepalived_backup.conf /etc/keepalived/keepalived.conf
    
    # 复制chrony配置
    cp /opt/ntp-server/config/chrony_cluster_backup.conf /etc/chrony/chrony.conf
    
    # 配置集群网络接口
    cat >> /etc/network/interfaces << EOF

# 集群同步接口
auto eth2
iface eth2 inet static
    address $BACKUP_IP/24
EOF
    
    # 重启服务
    systemctl restart keepalived
    systemctl enable keepalived
    systemctl restart chronyd
    
    log_info "从节点配置完成"
}

# ==============================================
# 配置集群网络
# ==============================================
configure_cluster_network() {
    log_info "配置集群网络..."
    
    # 启用IP转发
    echo "net.ipv4.ip_forward=1" >> /etc/sysctl.conf
    sysctl -p
    
    # 配置防火墙规则
    iptables -A INPUT -s 10.0.0.0/24 -j ACCEPT
    iptables-save > /etc/iptables/rules.v4
    
    log_info "集群网络配置完成"
}

# ==============================================
# 设置脚本权限
# ==============================================
configure_scripts() {
    log_info "配置集群脚本..."
    
    chmod +x /opt/ntp-server/scripts/check_ntp.sh
    chmod +x /opt/ntp-server/scripts/notify_cluster.sh
    
    log_info "脚本配置完成"
}

# ==============================================
# 验证集群配置
# ==============================================
verify_cluster() {
    log_info "验证集群配置..."
    
    # 检查Keepalived状态
    systemctl status keepalived | grep -q "active (running)" && \
        log_info "Keepalived服务: 正常" || \
        log_error "Keepalived服务: 异常"
    
    # 检查chrony状态
    systemctl status chronyd | grep -q "active (running)" && \
        log_info "chrony服务: 正常" || \
        log_error "chrony服务: 异常"
    
    # 检查集群网络
    ping -c 1 $MASTER_IP &>/dev/null && \
        log_info "集群网络连接: 正常" || \
        log_error "集群网络连接: 异常"
    
    log_info "集群验证完成"
}

# ==============================================
# 主函数
# ==============================================
main() {
    log_info "========================================"
    log_info "NTP集群部署脚本"
    log_info "版本: v1.0"
    log_info "========================================"
    
    # 检查是否为root用户
    if [ "$(id -u)" != "0" ]; then
        log_error "请以root用户运行此脚本"
        exit 1
    fi
    
    # 解析参数
    case "$1" in
        master)
            log_info "部署主节点"
            install_packages
            configure_master
            configure_cluster_network
            configure_scripts
            verify_cluster
            ;;
        
        backup)
            log_info "部署从节点"
            install_packages
            configure_backup
            configure_cluster_network
            configure_scripts
            verify_cluster
            ;;
        
        both)
            log_info "部署双节点集群"
            log_warn "请分别在两台节点上执行: master 和 backup"
            ;;
        
        *)
            log_error "用法: $0 {master|backup|both}"
            exit 1
            ;;
    esac
    
    log_info "========================================"
    log_info "集群部署完成！"
    log_info "VIP地址: $VIP"
    log_info "主节点: $MASTER_IP"
    log_info "从节点: $BACKUP_IP"
    log_info "========================================"
}

# 执行主函数
main "$@"