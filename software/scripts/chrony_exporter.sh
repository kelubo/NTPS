#!/bin/bash
# NTP时钟服务器 - chrony 指标采集脚本
# 版本: v1.0
# 日期: 2026-12-31
#
# 功能: 将 chronyc tracking 的关键指标写入 node_exporter 的
#       textfile collector 目录，使 Prometheus 告警规则中的
#       ntp_offset / ntp_jitter / ntp_stratum 等指标真正可用。
#
# 部署: 由 cron 定期执行（见 crontab.conf），或手动运行调试。
#       textfile 目录默认 /var/lib/node_exporter/textfile/
#       （node_exporter 需带 --collector.textfile.directory 参数启动）

TEXTFILE_DIR="${TEXTFILE_DIR:-/var/lib/node_exporter/textfile}"
OUTPUT_FILE="${TEXTFILE_DIR}/chrony.prom"
TMP_FILE="${OUTPUT_FILE}.tmp"

# 阈值参考（与 alert_rules.yml 保持一致，单位：秒）
# chronyc tracking 的 Offset/Jitter/RMS 输出单位均为秒

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> /var/log/chrony-exporter.log
}

main() {
    # 确保输出目录存在
    mkdir -p "$TEXTFILE_DIR"

    # 采集 chrony 状态
    TRACKING=$(chronyc tracking 2>/dev/null)
    if [ -z "$TRACKING" ]; then
        log "错误: 无法获取 chronyc tracking 输出"
        exit 1
    fi

    # 解析字段（chronyc tracking 输出格式：Key : Value）
    get_field() {
        echo "$TRACKING" | grep "^$1" | head -1 | sed 's/.*: //' | awk '{print $1}'
    }

    OFFSET=$(get_field "Offset")
    PEER_OFFSET=$(get_field "Last offset")
    RMS_OFFSET=$(get_field "RMS offset")
    JITTER=$(get_field "Jitter")
    STRATUM=$(get_field "Stratum")
    REFID=$(get_field "Refid")
    POLL=$(get_field "Poll")
    LEAP=$(get_field "Leap status")

    # 处理空值
    OFFSET=${OFFSET:-0}
    PEER_OFFSET=${PEER_OFFSET:-0}
    RMS_OFFSET=${RMS_OFFSET:-0}
    JITTER=${JITTER:-0}
    STRATUM=${STRATUM:-16}
    REFID=${REFID:-0}
    POLL=${POLL:-0}

    # Leap status: Normal/Insert second/Delete second/Not synchronised
    LEAP_SYNC=0
    case "$LEAP" in
        "Normal") LEAP_SYNC=1 ;;
    esac

    # PPS 状态检测（0=未启用 1=正常 2=故障）
    # 注意：ppstest 正常输出为 "source 0 - assert <epoch>, sequence: <n> ..."，
    #       输出在 stdout 且不含 "pulse" 字样，须匹配 "assert .*sequence:"
    PPS_AVAILABLE=0
    if [ -e /dev/pps0 ]; then
        if command -v ppstest &>/dev/null; then
            if timeout 3 ppstest /dev/pps0 2>/dev/null | grep -q "assert .*sequence:"; then
                PPS_AVAILABLE=1
            else
                PPS_AVAILABLE=2
            fi
        else
            # 无 ppstest 时以 chrony 是否引用 PPS 源为判据
            if chronyc sources 2>/dev/null | grep -q "PPS"; then
                PPS_AVAILABLE=1
            else
                PPS_AVAILABLE=2
            fi
        fi
    fi

    # 写入 textfile（原子写入：先写临时文件再 mv）
    cat > "$TMP_FILE" << EOF
# HELP ntp_offset_seconds NTP system clock offset from reference (seconds)
# TYPE ntp_offset_seconds gauge
ntp_offset_seconds $OFFSET
# HELP ntp_peer_offset_seconds Last offset from peer (seconds)
# TYPE ntp_peer_offset_seconds gauge
ntp_peer_offset_seconds $PEER_OFFSET
# HELP ntp_rms_offset_seconds RMS offset of system clock (seconds)
# TYPE ntp_rms_offset_seconds gauge
ntp_rms_offset_seconds $RMS_OFFSET
# HELP ntp_jitter_seconds NTP clock jitter (seconds)
# TYPE ntp_jitter_seconds gauge
ntp_jitter_seconds $JITTER
# HELP ntp_stratum NTP stratum level (16 = unsynchronized)
# TYPE ntp_stratum gauge
ntp_stratum $STRATUM
# HELP ntp_refid Reference identifier (hex or IP)
# TYPE ntp_refid gauge
ntp_refid $REFID
# HELP ntp_poll_seconds Current polling interval (seconds)
# TYPE ntp_poll_seconds gauge
ntp_poll_seconds $POLL
# HELP ntp_leap_sync Leap status (1 = Normal/synchronized, 0 = not synchronized)
# TYPE ntp_leap_sync gauge
ntp_leap_sync $LEAP_SYNC
# HELP ntp_pps_available PPS signal status (0 = not configured, 1 = OK, 2 = faulty)
# TYPE ntp_pps_available gauge
ntp_pps_available $PPS_AVAILABLE
EOF

    mv "$TMP_FILE" "$OUTPUT_FILE"
    chmod 644 "$OUTPUT_FILE"

    log "指标已更新: offset=${OFFSET}s stratum=${STRATUM} jitter=${JITTER}s"
}

main "$@"