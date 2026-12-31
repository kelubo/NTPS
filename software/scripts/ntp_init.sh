#!/bin/bash
# NTP时钟服务器 初始化脚本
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

# ==============================================
# 安装依赖包
# ==============================================
install_packages() {
    log_info "开始安装依赖包..."
    
    apt-get update
    apt-get install -y \
        chrony \
        nginx \
        prometheus \
        prometheus-node-exporter \
        alertmanager \
        rsyslog \
        ntpdate \
        ethtool \
        net-tools \
        vim \
        htop \
        iptables-persistent
    
    log_info "依赖包安装完成"
}

# ==============================================
# 配置chrony服务
# ==============================================
configure_chrony() {
    log_info "配置chrony服务..."
    
    # 备份原配置
    cp /etc/chrony/chrony.conf /etc/chrony/chrony.conf.bak
    
    # 复制新配置
    cp /opt/ntp-server/config/chrony.conf /etc/chrony/chrony.conf

    # 创建运行时目录
    mkdir -p /var/log/chrony /var/lib/chrony

    # 部署前配置预检（语法错误时中止，避免 chronyd 启动失败）
    if [ -f /opt/ntp-server/scripts/validate_config.sh ]; then
        install -m 755 /opt/ntp-server/scripts/validate_config.sh /usr/local/bin/validate_config.sh
        /usr/local/bin/validate_config.sh /etc/chrony/chrony.conf
    else
        log_warn "未找到 validate_config.sh，跳过配置预检"
    fi
    
    # 重启服务
    systemctl restart chronyd
    systemctl enable chronyd
    
    log_info "chrony配置完成"
}

# ==============================================
# 配置网络接口
# ==============================================
configure_network() {
    log_info "配置网络接口..."
    
    # 备份原配置
    cp /etc/network/interfaces /etc/network/interfaces.bak
    
    # 复制新配置
    cp /opt/ntp-server/config/interfaces /etc/network/interfaces
    
    # 重启网络服务
    systemctl restart networking
    
    log_info "网络配置完成"
}

# ==============================================
# 配置防火墙
# ==============================================
configure_firewall() {
    log_info "配置防火墙规则..."
    
    # 复制防火墙规则
    cp /opt/ntp-server/config/iptables.rules /etc/iptables/rules.v4
    
    # 重启防火墙服务
    systemctl restart netfilter-persistent
    
    log_info "防火墙配置完成"
}

# ==============================================
# 配置Web管理界面
# ==============================================
configure_web() {
    log_info "配置Web管理界面..."
    
    # 创建Web目录
    mkdir -p /var/www/ntp-server
    
    # 复制Web文件
    cp -r /opt/ntp-server/web/* /var/www/ntp-server/
    
    # 配置nginx（站点配置由本仓库提供，若缺失则跳过并提示）
    if [ -f /opt/ntp-server/config/nginx.conf ]; then
        cp /opt/ntp-server/config/nginx.conf /etc/nginx/sites-available/ntp-server
        ln -sf /etc/nginx/sites-available/ntp-server /etc/nginx/sites-enabled/
        
        # 创建 Basic Auth 密码文件（若不存在）
        # 注意：-c 会覆盖已有文件，仅在文件不存在时创建
        if [ ! -f /etc/nginx/.htpasswd ]; then
            log_warn "Basic Auth 密码文件不存在，请执行以下命令创建管理账户:"
            log_warn "  htpasswd -c /etc/nginx/.htpasswd ntpadmin"
            log_warn "  chmod 640 /etc/nginx/.htpasswd && chown root:www-data /etc/nginx/.htpasswd"
        fi
    else
        log_warn "未找到 nginx.conf，跳过nginx配置（请手动配置站点）"
    fi
    
    # 重启nginx
    systemctl restart nginx
    systemctl enable nginx
    
    log_info "Web配置完成"
}

# ==============================================
# 配置监控服务
# ==============================================
configure_monitoring() {
    log_info "配置监控服务..."
    
    # 配置Prometheus
    cp /opt/ntp-server/config/prometheus.yml /etc/prometheus/prometheus.yml
    
    # 配置Alertmanager
    cp /opt/ntp-server/config/alertmanager.yml /etc/alertmanager/alertmanager.yml
    
    # 配置 node_exporter textfile collector 目录（chrony 指标）
    mkdir -p /var/lib/node_exporter/textfile

    # 安装 node_exporter drop-in：开启 --collector.textfile.directory
    # 否则 chrony.prom 不会被读取，ntp_* 指标与告警均不生效
    if [ -f /opt/ntp-server/config/node_exporter.service.d/textfile.conf ]; then
        mkdir -p /etc/systemd/system/prometheus-node-exporter.service.d
        cp /opt/ntp-server/config/node_exporter.service.d/textfile.conf \
           /etc/systemd/system/prometheus-node-exporter.service.d/
        systemctl daemon-reload
    else
        log_warn "未找到 node_exporter textfile drop-in，ntp_* 指标可能无法采集"
    fi

    # 安装 chrony 指标采集脚本
    install -m 755 /opt/ntp-server/scripts/chrony_exporter.sh /usr/local/bin/chrony_exporter.sh

    # 安装告警规则（prometheus.yml 的 rule_files 指向 /etc/prometheus/rules/*.yml）
    mkdir -p /etc/prometheus/rules
    cp /opt/ntp-server/config/alert_rules.yml /etc/prometheus/rules/ntp_alerts.yml

    # 重启服务
    systemctl restart prometheus
    systemctl enable prometheus
    systemctl restart alertmanager
    systemctl enable alertmanager
    systemctl restart prometheus-node-exporter
    systemctl enable prometheus-node-exporter
    
    log_info "监控配置完成"
}

# ==============================================
# 配置日志系统
# ==============================================
configure_logs() {
    log_info "配置日志系统..."
    
    # 复制日志轮转配置
    cp /opt/ntp-server/config/logrotate.conf /etc/logrotate.d/ntp-server
    
    # 重启rsyslog
    systemctl restart rsyslog
    
    log_info "日志配置完成"
}

# ==============================================
# 主函数
# ==============================================
main() {
    log_info "========================================"
    log_info "NTP时钟服务器初始化脚本"
    log_info "版本: v1.0"
    log_info "========================================"
    
    # 检查是否为root用户
    if [ "$(id -u)" != "0" ]; then
        log_error "请以root用户运行此脚本"
        exit 1
    fi
    
    # 执行配置步骤
    install_packages
    configure_chrony
    configure_network
    configure_firewall
    configure_web
    configure_monitoring
    configure_logs
    
    log_info "========================================"
    log_info "初始化完成！"
    log_info "NTP服务器已配置完成，正在运行中"
    log_info "管理地址: http://$(hostname -I | cut -d' ' -f1)"
    log_info "========================================"
}

# 执行主函数
main "$@"