#!/bin/bash
# NTP时钟服务器 监控脚本
# 版本: v1.1
# 日期: 2026-12-31
# v1.1 变更: 修复偏移量/抖动比较单位（chronyc tracking 输出为秒，原脚本按毫秒比较，阈值实际失效）

# 配置参数
LOG_FILE="/var/log/ntp-monitor.log"
ALERT_EMAIL="admin@example.com"
MAX_OFFSET=0.1  # 秒（100ms）
MAX_JITTER=0.05 # 秒（50ms）

# 日志函数
log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOG_FILE"
}

# 检查NTP服务状态
check_ntp_service() {
    log "=== NTP服务状态检查 ==="
    
    if systemctl is-active --quiet chronyd; then
        log "NTP服务: 运行中 ✓"
        return 0
    else
        log "NTP服务: 停止 ✗"
        send_alert "NTP服务已停止"
        return 1
    fi
}

# 检查时间同步状态
check_sync_status() {
    log "=== 时间同步状态检查 ==="
    
    # 获取chronyc输出
    OUTPUT=$(chronyc tracking 2>/dev/null)
    
    if [ $? -ne 0 ]; then
        log "无法获取NTP状态"
        send_alert "无法获取NTP状态"
        return 1
    fi
    
    # 解析偏移量
    OFFSET=$(echo "$OUTPUT" | grep 'Offset' | awk '{print $4}')
    JITTER=$(echo "$OUTPUT" | grep 'Jitter' | awk '{print $4}')
    STRATUM=$(echo "$OUTPUT" | grep 'Stratum' | awk '{print $3}')
    REFID=$(echo "$OUTPUT" | grep 'Refid' | awk '{print $3}')
    
    log "偏移量: ${OFFSET}s"
    log "抖动: ${JITTER}s"
    log "层级: ${STRATUM}"
    log "参考源: ${REFID}"
    
    # 检查偏移量（取绝对值，chrony 输出可能带正负号）
    OFFSET_ABS=${OFFSET#-}
    if (( $(echo "$OFFSET_ABS > $MAX_OFFSET" | bc -l) )); then
        log "警告: 偏移量超过阈值"
        send_alert "NTP偏移量异常: ${OFFSET}s (阈值: ${MAX_OFFSET}s)"
    fi
    
    # 检查抖动（取绝对值）
    JITTER_ABS=${JITTER#-}
    if (( $(echo "$JITTER_ABS > $MAX_JITTER" | bc -l) )); then
        log "警告: 抖动超过阈值"
        send_alert "NTP抖动异常: ${JITTER}s (阈值: ${MAX_JITTER}s)"
    fi
}

# 检查系统资源
check_system_resources() {
    log "=== 系统资源检查 ==="
    
    # CPU使用率
    CPU_USAGE=$(top -bn1 | grep 'Cpu(s)' | sed 's/.*, *\([0-9.]*\)%* id.*/\1/' | awk '{print 100 - $1}')
    log "CPU使用率: ${CPU_USAGE}%"
    
    # 内存使用率
    MEM_TOTAL=$(free -m | grep Mem | awk '{print $2}')
    MEM_USED=$(free -m | grep Mem | awk '{print $3}')
    MEM_USAGE=$(echo "scale=2; $MEM_USED / $MEM_TOTAL * 100" | bc)
    log "内存使用率: ${MEM_USAGE}%"
    
    # 磁盘使用率
    DISK_USAGE=$(df -h / | grep / | awk '{print $5}' | sed 's/%//g')
    log "磁盘使用率: ${DISK_USAGE}%"
    
    # 温度
    if [ -f /sys/class/thermal/thermal_zone0/temp ]; then
        TEMP=$(cat /sys/class/thermal/thermal_zone0/temp | awk '{print $1 / 1000}')
        log "CPU温度: ${TEMP}°C"
        
        if (( $(echo "$TEMP > 70" | bc -l) )); then
            log "警告: CPU温度过高"
            send_alert "CPU温度异常: ${TEMP}°C"
        fi
    fi
}

# 检查PPS信号状态（GPS 秒脉冲）
check_pps() {
    log "=== PPS信号检查 ==="

    # 未配置 PPS 硬件时跳过（无 /dev/pps0 视为未启用，不告警）
    if [ ! -e /dev/pps0 ]; then
        log "PPS: 未启用（无 /dev/pps0，跳过）"
        return 0
    fi

    # 检查 PPS 内核模块与设备
    if ! lsmod 2>/dev/null | grep -q pps; then
        log "PPS: 内核模块未加载 ✗"
        send_alert "PPS 内核模块未加载（pps_core/pps_gpio/pps_ldisc）"
        return 1
    fi

    # 用 ppstest 检测脉冲（ppstest 正常输出含 "assert ... sequence:"，不含 "pulse" 字样）
    if command -v ppstest &>/dev/null; then
        PPS_OUT=$(timeout 5 ppstest /dev/pps0 2>/dev/null | head -5)
        if echo "$PPS_OUT" | grep -q "assert .*sequence:"; then
            log "PPS: 信号正常 ✓"
        else
            log "PPS: 无脉冲信号 ✗"
            send_alert "PPS 无脉冲信号（检查 GPS 天线/接线）"
            return 1
        fi
    else
        # 无 ppstest 时退化为检查 chrony 是否在用 PPS 源
        if chronyc sources 2>/dev/null | grep -q "PPS"; then
            log "PPS: chrony 已引用 PPS 源 ✓"
        else
            log "PPS: 设备存在但 chrony 未引用 ✗"
            send_alert "PPS 设备存在但 chrony 未引用（检查 refclock PPS 配置）"
            return 1
        fi
    fi

    return 0
}

# 检查网络状态
check_network() {
    log "=== 网络状态检查 ==="
    
    # 检查网口状态
    for IFACE in eth0 eth1 eth2; do
        if ip link show "$IFACE" | grep -q "UP"; then
            log "网口 ${IFACE}: 正常 ✓"
        else
            log "网口 ${IFACE}: 断开 ✗"
            send_alert "网口 ${IFACE} 已断开"
        fi
    done
    
    # 检查NTP端口
    if ss -tuln | grep -q ":123"; then
        log "NTP端口 (UDP 123): 监听中 ✓"
    else
        log "NTP端口 (UDP 123): 未监听 ✗"
        send_alert "NTP端口未监听"
    fi
}

# 发送告警
send_alert() {
    local MESSAGE="$1"
    log "告警: $MESSAGE"
    
    # 通过邮件发送告警
    echo "$MESSAGE" | mail -s "NTP服务器告警" "$ALERT_EMAIL"
    
    # 发送到系统日志
    logger -p user.warning "NTP Monitor: $MESSAGE"
}

# 显示状态摘要
show_summary() {
    echo "========================================"
    echo "NTP时钟服务器状态监控"
    echo "========================================"
    
    # NTP状态
    echo ""
    echo "【NTP状态】"
    chronyc tracking | grep -E 'Offset|Jitter|Stratum|Refid'
    
    # 系统状态
    echo ""
    echo "【系统状态】"
    echo "CPU: $(top -bn1 | grep 'Cpu(s)' | sed 's/.*, *\([0-9.]*\)%* id.*/\1/' | awk '{print 100 - $1}')%"
    echo "内存: $(free -m | grep Mem | awk '{print $3 "/" $2}') MB"
    echo "磁盘: $(df -h / | grep / | awk '{print $3 "/" $2}')"
    
    # 网络状态
    echo ""
    echo "【网络状态】"
    echo "NTP端口: $(if ss -tuln | grep -q ":123"; then echo "✓ 监听中"; else echo "✗ 未监听"; fi)"

    # PPS状态
    echo ""
    echo "【PPS状态】"
    if [ -e /dev/pps0 ]; then
        if command -v ppstest &>/dev/null; then
            PPS_PULSE=$(timeout 3 ppstest /dev/pps0 2>/dev/null | grep -c "assert .*sequence:")
            if [ "$PPS_PULSE" -gt 0 ]; then
                echo "PPS: ✓ 信号正常"
            else
                echo "PPS: ✗ 无脉冲"
            fi
        else
            echo "PPS: 设备存在（未安装 ppstest，无法检测脉冲）"
        fi
    else
        echo "PPS: 未启用（无 /dev/pps0）"
    fi

    echo ""
    echo "========================================"
}

# 主函数
main() {
    case "$1" in
        check)
            check_ntp_service
            check_sync_status
            check_system_resources
            check_network
            check_pps
            ;;
        status)
            show_summary
            ;;
        alert)
            send_alert "$2"
            ;;
        *)
            echo "用法: $0 {check|status|alert <消息>}"
            exit 1
            ;;
    esac
}

# 执行主函数
main "$@"