#!/bin/bash
# NTP集群 - 健康检查脚本
# 版本: v1.1
# 日期: 2026-12-31
# v1.1 变更: 修复偏移量比较（chronyc tracking 的 Offset 单位为秒，
#            原脚本按毫秒比较，阈值实际失效）

OFFSET_THRESHOLD=0.1   # 秒（100ms）

# 检查NTP服务状态
check_ntp_service() {
    if systemctl is-active --quiet chronyd; then
        return 0
    else
        return 1
    fi
}

# 检查时间同步状态（chronyc tracking 的 Offset 单位为秒）
check_sync_status() {
    local offset
    offset=$(chronyc tracking 2>/dev/null | grep 'Offset' | awk '{print $4}')

    if [ -z "$offset" ]; then
        return 1
    fi

    # 检查偏移量是否超过阈值（取绝对值，chrony 输出可能带正负号）
    offset=${offset#-}
    if (( $(echo "$offset > $OFFSET_THRESHOLD" | bc -l) )); then
        return 1
    fi

    return 0
}

# 检查网络连通性
check_network() {
    ping -c 1 -W 1 10.0.0.1 &>/dev/null || ping -c 1 -W 1 10.0.0.2 &>/dev/null
    return $?
}

# 主函数
main() {
    check_ntp_service && check_sync_status && check_network
    exit $?
}

main "$@"