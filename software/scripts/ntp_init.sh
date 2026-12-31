#!/bin/bash
# NTP时钟服务器 初始化脚本
# 版本: v1.2
# 日期: 2026-12-31
# v1.2 变更:
#   - 新增 --gps 选项：安装本机 GNSS/PPS 时源链路（gpsd + udev 稳定名 +
#     pps-ldisc + chrony_gps.conf），对应 1U 整机配置（docs/hardware_build_1u.md）
# v1.1 变更:
#   - 依赖包名按 Debian 12 校验（prometheus-alertmanager，移除已废弃的 ntpdate）
#   - 补全部署闭环：安装 crontab、API 服务（gunicorn + /etc/ntp-api.env 自动生成 Token）、
#     node_exporter textfile drop-in、告警规则文件
#   - 修正 Alertmanager 配置路径与服务名（/etc/prometheus/alertmanager.yml、
#     prometheus-alertmanager）

set -e

# 是否启用本地 GNSS/PPS 时源（--gps）
GPS_MODE=0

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

    EXTRA_PKGS=""
    if [ "$GPS_MODE" = "1" ]; then
        # 本地 GNSS 时源所需的用户态工具
        EXTRA_PKGS="gpsd gpsd-clients"
    fi

    apt-get update
    # 包名按 Debian 12 (bookworm) 仓库校验：
    #   alertmanager 的包名是 prometheus-alertmanager
    #   ntpdate 已废弃（bookworm 移除），chrony 用 chronyc makestep / chronyd -Q 代替
    apt-get install -y \
        chrony \
        nginx \
        prometheus \
        prometheus-node-exporter \
        prometheus-alertmanager \
        cron \
        rsyslog \
        pps-tools \
        openssl \
        apache2-utils \
        python3-flask \
        gunicorn \
        ethtool \
        net-tools \
        vim \
        htop \
        iptables-persistent $EXTRA_PKGS

    log_info "依赖包安装完成"
}

# ==============================================
# 配置本机 GNSS/PPS 时源（--gps）
# ==============================================
configure_gnss() {
    log_info "配置本机 GNSS/PPS 时源（gpsd + pps-ldisc）..."

    # 1) udev 稳定命名：FT232RL -> /dev/ttyGNSS
    if [ -f /opt/ntp-server/config/99-gnss.rules ]; then
        cp /opt/ntp-server/config/99-gnss.rules /etc/udev/rules.d/99-gnss.rules
        udevadm control --reload-rules 2>/dev/null || true
        udevadm trigger 2>/dev/null || true
    else
        log_warn "未找到 config/99-gnss.rules，将使用默认串口名 /dev/ttyUSB0"
    fi

    # 2) gpsd 配置
    if [ -f /opt/ntp-server/config/gpsd_default ]; then
        cp /opt/ntp-server/config/gpsd_default /etc/default/gpsd
    else
        log_warn "未找到 config/gpsd_default，gpsd 将按默认配置运行"
    fi

    # 3) pps-ldisc：开机 ldattach 18（DCD 上的 1PPS -> /dev/pps0）
    if [ -f /opt/ntp-server/config/pps-ldisc.service ]; then
        cp /opt/ntp-server/config/pps-ldisc.service /etc/systemd/system/pps-ldisc.service
        systemctl daemon-reload
        systemctl enable pps-ldisc
        systemctl restart pps-ldisc || \
            log_warn "pps-ldisc 启动失败：确认 GNSS USB 串口已接入且设备名为 /dev/ttyGNSS"
    else
        log_warn "未找到 config/pps-ldisc.service，请手动执行: ldattach 18 /dev/ttyUSB0"
    fi

    # 4) gpsd 以服务方式运行（关闭 socket 激活，避免抢设备）
    systemctl disable --now gpsd.socket 2>/dev/null || true
    systemctl enable gpsd
    systemctl restart gpsd || \
        log_warn "gpsd 启动失败：检查 /etc/default/gpsd 的 DEVICES 与设备是否在位"

    log_info "GNSS 配置完成（验收: /opt/ntp-server/scripts/gnss_check.sh）"
}

# ==============================================
# 配置chrony服务
# ==============================================
configure_chrony() {
    log_info "配置chrony服务..."
    
    # 备份原配置
    cp /etc/chrony/chrony.conf /etc/chrony/chrony.conf.bak
    
    # 复制新配置（--gps 时用本机 GNSS/PPS 时源配置）
    if [ "$GPS_MODE" = "1" ] && [ -f /opt/ntp-server/config/chrony_gps.conf ]; then
        cp /opt/ntp-server/config/chrony_gps.conf /etc/chrony/chrony.conf
        log_info "使用本地 GNSS/PPS 时源配置: chrony_gps.conf"
    else
        cp /opt/ntp-server/config/chrony.conf /etc/chrony/chrony.conf
    fi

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
# 配置 Web API 服务（gunicorn）
# ==============================================
configure_api() {
    log_info "配置 Web API 服务（ntp-api）..."

    if [ ! -f /etc/ntp-api.env ]; then
        # 随机生成 64 位十六进制 Token，仅 root 可读
        API_TOKEN_GEN=$(openssl rand -hex 32)
        printf 'NTP_API_TOKEN=%s\n' "$API_TOKEN_GEN" > /etc/ntp-api.env
        chmod 600 /etc/ntp-api.env
        log_info "已生成 /etc/ntp-api.env（NTP_API_TOKEN 已随机生成，权限 600）"
        log_info "查看 Token: cat /etc/ntp-api.env（Web 界面写操作需填入）"
    else
        log_info "/etc/ntp-api.env 已存在，保留现有 Token"
    fi

    if [ -f /opt/ntp-server/config/api.service ]; then
        cp /opt/ntp-server/config/api.service /etc/systemd/system/ntp-api.service
        systemctl daemon-reload
        systemctl enable ntp-api
        systemctl restart ntp-api
        log_info "API 服务已启动（127.0.0.1:5000，由 nginx /api/ 反代）"
    else
        log_warn "未找到 config/api.service，跳过 API 服务安装"
    fi
}

# ==============================================
# 配置定时任务
# ==============================================
configure_cron() {
    log_info "配置定时任务..."

    if [ ! -f /opt/ntp-server/config/crontab.conf ]; then
        log_warn "未找到 config/crontab.conf，跳过定时任务安装"
        return 0
    fi

    # 备份现有 root crontab（不覆盖历史备份）
    BACKUP_FILE="/var/backups/root-crontab-$(date '+%Y%m%d-%H%M%S').bak"
    mkdir -p /var/backups
    if crontab -l >/dev/null 2>&1; then
        crontab -l > "$BACKUP_FILE"
        log_info "原 crontab 已备份: $BACKUP_FILE"
    fi

    crontab /opt/ntp-server/config/crontab.conf
    systemctl enable cron
    systemctl restart cron
    log_info "crontab 已安装（监控/采集/备份/日志轮转）"
}

# ==============================================
# 配置监控服务
# ==============================================
configure_monitoring() {
    log_info "配置监控服务..."
    
    # 配置Prometheus
    cp /opt/ntp-server/config/prometheus.yml /etc/prometheus/prometheus.yml
    
    # 配置Alertmanager（Debian 路径为 /etc/prometheus/alertmanager.yml）
    cp /opt/ntp-server/config/alertmanager.yml /etc/prometheus/alertmanager.yml
    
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
    systemctl restart prometheus-alertmanager
    systemctl enable prometheus-alertmanager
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
    # 参数解析
    for arg in "$@"; do
        case "$arg" in
            --gps) GPS_MODE=1 ;;
            --help|-h)
                echo "用法: $0 [--gps]"
                echo "  --gps  安装本机 GNSS/PPS 时源链路（gpsd + pps-ldisc + chrony_gps.conf）"
                exit 0
                ;;
            *) ;;
        esac
    done

    log_info "========================================"
    log_info "NTP时钟服务器初始化脚本"
    log_info "版本: v1.2"
    log_info "========================================"

    # 检查是否为root用户
    if [ "$(id -u)" != "0" ]; then
        log_error "请以root用户运行此脚本"
        exit 1
    fi

    # 执行配置步骤
    install_packages
    if [ "$GPS_MODE" = "1" ]; then
        configure_gnss
    fi
    configure_chrony
    configure_network
    configure_firewall
    configure_web
    configure_api
    configure_monitoring
    configure_logs
    configure_cron
    
    log_info "========================================"
    log_info "初始化完成！"
    log_info "NTP服务器已配置完成，正在运行中"
    log_info "管理地址: http://$(hostname -I | cut -d' ' -f1)"
    log_info "========================================"
}

# 执行主函数
main "$@"