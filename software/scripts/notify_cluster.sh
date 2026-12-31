#!/bin/bash
# NTP集群 - 状态通知脚本
# 版本: v1.0
# 日期: 2026-04-29

# 配置参数
LOG_FILE="/var/log/ntp-cluster.log"
ALERT_EMAIL="admin@example.com"
VIP="192.168.1.200"

# 当前节点IP
NODE_IP=$(hostname -I | awk '{print $1}')

# 日志函数
log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOG_FILE"
}

# 发送邮件告警
send_alert() {
    local SUBJECT="$1"
    local MESSAGE="$2"
    
    echo "$MESSAGE" | mail -s "$SUBJECT" "$ALERT_EMAIL"
    log "发送告警邮件: $SUBJECT"
}

# 发送SNMP Trap
send_trap() {
    local OID="$1"
    local VALUE="$2"
    
    # 使用snmptrap发送告警（需要安装snmpd）
    if command -v snmptrap &>/dev/null; then
        snmptrap -v 2c -c public localhost "" "$OID" s "$VALUE"
    fi
}

# 主函数
main() {
    local STATE="$1"
    local INSTANCE="${2:-VI_NTP}"
    
    log "========================================"
    log "集群状态变化通知"
    log "节点: $NODE_IP"
    log "实例: $INSTANCE"
    log "状态: $STATE"
    
    case "$STATE" in
        MASTER)
            log "当前节点成为主节点"
            log "VIP $VIP 已漂移到本节点"
            
            send_alert \
                "NTP集群 - 节点成为主节点" \
                "节点: $NODE_IP\n状态: 主节点\nVIP: $VIP\n时间: $(date)"
            
            send_trap "1.3.6.1.4.1.12345.1.1.1" "Master"
            ;;
        
        BACKUP)
            log "当前节点成为从节点"
            
            send_alert \
                "NTP集群 - 节点成为从节点" \
                "节点: $NODE_IP\n状态: 从节点\n时间: $(date)"
            
            send_trap "1.3.6.1.4.1.12345.1.1.2" "Backup"
            ;;
        
        FAULT)
            log "当前节点故障"
            
            send_alert \
                "NTP集群 - 节点故障" \
                "节点: $NODE_IP\n状态: 故障\n时间: $(date)\n请立即检查！"
            
            send_trap "1.3.6.1.4.1.12345.1.1.3" "Fault"
            ;;
        
        *)
            log "未知状态: $STATE"
            ;;
    esac
    
    log "========================================"
}

main "$@"