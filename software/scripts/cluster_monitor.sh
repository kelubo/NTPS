#!/bin/bash
# NTP集群 - 监控脚本
# 版本: v1.1
# 日期: 2026-12-31
# v1.1 变更: 修复偏移量比较单位（chronyc tracking 的 Offset 单位为秒，原按毫秒比较导致阈值失效）

# 配置参数
MASTER_IP="10.0.0.1"
BACKUP_IP="10.0.0.2"
VIP="192.168.1.200"
LOG_FILE="/var/log/ntp-cluster-monitor.log"
OFFSET_THRESHOLD=0.1  # 秒（100ms）

# 颜色定义
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

# 日志函数
log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOG_FILE"
}

# 检查节点状态
check_node() {
    local NODE_IP="$1"
    local NODE_NAME="$2"
    
    echo -n "$NODE_NAME ($NODE_IP): "
    
    if ping -c 1 -W 1 "$NODE_IP" &>/dev/null; then
        echo -e "${GREEN}在线${NC}"
        log "$NODE_NAME 在线"
        return 0
    else
        echo -e "${RED}离线${NC}"
        log "$NODE_NAME 离线"
        return 1
    fi
}

# 检查VIP状态
check_vip() {
    echo -n "VIP ($VIP): "
    
    if ip addr show | grep -q "$VIP"; then
        echo -e "${GREEN}当前节点持有${NC}"
        log "VIP 在当前节点"
    else
        echo -e "${YELLOW}其他节点持有${NC}"
        log "VIP 在其他节点"
    fi
}

# 检查Keepalived状态
check_keepalived() {
    echo -n "Keepalived: "
    
    if systemctl is-active --quiet keepalived; then
        echo -e "${GREEN}运行中${NC}"
        log "Keepalived 运行中"
    else
        echo -e "${RED}停止${NC}"
        log "Keepalived 停止"
    fi
}

# 检查NTP同步状态
check_ntp_sync() {
    echo -n "NTP同步: "
    
    local offset
    offset=$(chronyc tracking 2>/dev/null | grep 'Offset' | awk '{print $4}')
    
    if [ -z "$offset" ]; then
        echo -e "${RED}无法获取状态${NC}"
        log "NTP同步: 无法获取状态"
        return 1
    fi
    
    # chronyc tracking 的 Offset 单位为秒，取绝对值后与阈值比较
    offset=${offset#-}
    if (( $(echo "$offset < $OFFSET_THRESHOLD" | bc -l) )); then
        echo -e "${GREEN}正常 (${offset}s)${NC}"
        log "NTP同步: 正常 (${offset}s)"
    else
        echo -e "${YELLOW}偏移较大 (${offset}s)${NC}"
        log "NTP同步: 偏移较大 (${offset}s)"
    fi
}

# 显示集群状态摘要
show_summary() {
    echo ""
    echo "========================================"
    echo "NTP集群状态监控"
    echo "========================================"
    echo ""
    
    check_keepalived
    check_vip
    echo ""
    
    echo "节点状态:"
    check_node "$MASTER_IP" "主节点"
    check_node "$BACKUP_IP" "从节点"
    echo ""
    
    check_ntp_sync
    echo ""
    
    echo "========================================"
}

# 检查故障并发送告警
check_faults() {
    log "=== 集群故障检查 ==="
    
    local FAULT_COUNT=0
    
    # 检查主节点
    if ! ping -c 1 -W 1 "$MASTER_IP" &>/dev/null; then
        log "告警: 主节点离线"
        ((FAULT_COUNT++))
    fi
    
    # 检查从节点
    if ! ping -c 1 -W 1 "$BACKUP_IP" &>/dev/null; then
        log "告警: 从节点离线"
        ((FAULT_COUNT++))
    fi
    
    # 检查Keepalived
    if ! systemctl is-active --quiet keepalived; then
        log "告警: Keepalived服务停止"
        ((FAULT_COUNT++))
    fi
    
    if [ $FAULT_COUNT -gt 0 ]; then
        log "发现 $FAULT_COUNT 个故障"
        return 1
    else
        log "所有检查通过"
        return 0
    fi
}

# 主函数
main() {
    case "$1" in
        status)
            show_summary
            ;;
        
        check)
            check_faults
            exit $?
            ;;
        
        log)
            tail -f "$LOG_FILE"
            ;;
        
        *)
            echo "用法: $0 {status|check|log}"
            exit 1
            ;;
    esac
}

# 执行主函数
main "$@"