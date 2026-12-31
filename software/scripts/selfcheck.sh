#!/bin/bash
# NTP时钟服务器 - 部署后自检脚本
# 版本: v1.1（接入 gnss_check.sh 专项检查）
# 日期: 2026-12-31
#
# 用途: 在 NTPS 服务器上一次性验收部署结果：服务状态、端口监听、时间同步、
#       PPS、指标采集链路、API/Web、crontab、配置与权限。
# 用法: selfcheck.sh [--quiet]
# 返回码: 0=全部通过（允许 WARN）  1=存在 FAIL

set -u

QUIET=0
for arg in "$@"; do
    [ "$arg" = "--quiet" ] && QUIET=1
done

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m'

PASS=0
FAIL=0
WARN=0

ok() { [ "$QUIET" -eq 1 ] || echo -e "${GREEN}[PASS]${NC} $1"; PASS=$((PASS + 1)); }
ng() { echo -e "${RED}[FAIL]${NC} $1"; FAIL=$((FAIL + 1)); }
ww() { [ "$QUIET" -eq 1 ] || echo -e "${YELLOW}[WARN]${NC} $1"; WARN=$((WARN + 1)); }

echo "=== NTPS 部署自检 $(date '+%Y-%m-%d %H:%M:%S') ==="

# ----------------------------------------------
# 1. 系统服务
# ----------------------------------------------
echo ""
echo "【1. 系统服务】"
for svc in chronyd nginx prometheus prometheus-alertmanager prometheus-node-exporter ntp-api cron; do
    if systemctl is-active --quiet "$svc" 2>/dev/null; then
        ok "服务 $svc 运行中"
    else
        ng "服务 $svc 未运行（systemctl status $svc）"
    fi
done

# ----------------------------------------------
# 2. 端口监听
# ----------------------------------------------
echo ""
echo "【2. 端口监听】"
if ss -lun 2>/dev/null | grep -qE ':123[[:space:]]'; then
    ok "UDP 123（NTP 服务）监听中"
else
    ng "UDP 123 未监听"
fi

for port in 80 5000 9100; do
    if ss -ltn 2>/dev/null | grep -qE ":${port}[[:space:]]"; then
        ok "TCP ${port} 监听中"
    else
        ng "TCP ${port} 未监听"
    fi
done

# ----------------------------------------------
# 3. chrony 同步状态
# ----------------------------------------------
echo ""
echo "【3. chrony 同步状态】"
TRACKING=$(chronyc tracking 2>/dev/null)
if [ -z "$TRACKING" ]; then
    ng "无法执行 chronyc tracking（chronyd 未运行或权限不足）"
else
    LEAP=$(echo "$TRACKING" | awk -F': ' '/^Leap status/ {print $2}')
    STRATUM=$(echo "$TRACKING" | awk -F': ' '/^Stratum/ {print $2}')
    OFFSET=$(echo "$TRACKING" | awk -F': ' '/^Last offset/ {print $2}' | awk '{print $1}')
    echo "  Leap=$LEAP Stratum=$STRATUM Last offset=${OFFSET}s"

    [ "$LEAP" = "Normal" ] && ok "Leap status Normal" || ng "Leap status 异常: ${LEAP:-未知}"

    if [ -n "$STRATUM" ] && [ "$STRATUM" -le 8 ] 2>/dev/null; then
        ok "Stratum=${STRATUM}（≤8）"
    else
        ng "Stratum=${STRATUM:-未知}（应 ≤8，16=未同步）"
    fi

    ABS_OFFSET=$(echo "$OFFSET" | awk '{v=$1; if (v<0) v=-v; print v}')
    if awk -v v="${ABS_OFFSET:-1}" 'BEGIN {exit !(v <= 0.1)}'; then
        ok "Last offset=${OFFSET}s（≤0.1s）"
    else
        ng "Last offset=${OFFSET}s 超过 0.1s"
    fi
fi

if chronyc sources 2>/dev/null | grep -qE '^[\^=#]\*'; then
    ok "存在已选中时间源（*）"
else
    ng "没有任何已选中时间源"
fi

# ----------------------------------------------
# 4. 配置预检
# ----------------------------------------------
echo ""
echo "【4. chrony 配置预检】"
if [ -x /opt/ntp-server/scripts/validate_config.sh ]; then
    if /opt/ntp-server/scripts/validate_config.sh /etc/chrony/chrony.conf >/tmp/validate_out 2>&1; then
        ok "validate_config.sh 通过"
    else
        ng "validate_config.sh 失败（详见 /tmp/validate_out）"
    fi
else
    ww "未找到 /opt/ntp-server/scripts/validate_config.sh，跳过"
fi

# ----------------------------------------------
# 5. PPS 信号
# ----------------------------------------------
echo ""
echo "【5. PPS 信号】"
if [ ! -e /dev/pps0 ]; then
    ww "未配置 /dev/pps0（PPS 未启用，仅依赖外部 NTP 源）"
elif command -v ppstest &>/dev/null; then
    if timeout 3 ppstest /dev/pps0 2>/dev/null | grep -q "assert .*sequence:"; then
        ok "/dev/pps0 脉冲正常"
    else
        ng "/dev/pps0 存在但无脉冲（查 docs/pps_troubleshooting.md）"
    fi
else
    ww "未安装 ppstest（apt-get install -y pps-tools）"
fi

# ----------------------------------------------
# 6. GNSS 授时链路（NEO-M8T + gpsd）
# ----------------------------------------------
echo ""
echo "【6. GNSS 授时链路】"
SELF_DIR=$(cd "$(dirname "$0")" && pwd)
GNSS_SCRIPT="/opt/ntp-server/scripts/gnss_check.sh"
[ -x "$GNSS_SCRIPT" ] || GNSS_SCRIPT="$SELF_DIR/gnss_check.sh"

if [ -e /dev/ttyGNSS ] || systemctl is-active --quiet gpsd 2>/dev/null; then
    if [ -x "$GNSS_SCRIPT" ]; then
        GNSS_OUT=$("$GNSS_SCRIPT" 2>&1)
        GNSS_RC=$?
        GNSS_SUM=$(echo "$GNSS_OUT" | grep '^结果:' | tail -1)
        if [ "$GNSS_RC" -eq 0 ]; then
            ok "gnss_check.sh 通过（${GNSS_SUM:-无汇总}）"
        else
            ng "gnss_check.sh 存在失败项（${GNSS_SUM:-无汇总}）"
            echo "$GNSS_OUT" | sed 's/^/    /'
        fi
    else
        ww "未找到 gnss_check.sh，跳过 GNSS 链路检查"
    fi
else
    ww "未配置 GNSS（无 /dev/ttyGNSS 且 gpsd 未运行），跳过（详见 docs/hardware_build_1u.md）"
fi

# ----------------------------------------------
# 7. 指标采集链路
# ----------------------------------------------
echo ""
echo "【6. 指标采集链路】"
PROM_FILE="/var/lib/node_exporter/textfile/chrony.prom"
if [ -f "$PROM_FILE" ]; then
    MTIME=$(stat -c '%Y' "$PROM_FILE" 2>/dev/null || echo 0)
    NOW=$(date +%s)
    AGE=$((NOW - MTIME))
    if [ "$AGE" -le 180 ] && grep -q "ntp_offset_seconds" "$PROM_FILE"; then
        ok "chrony.prom 存在且新鲜（${AGE}s 前更新）"
    elif [ "$AGE" -gt 180 ]; then
        ng "chrony.prom 已过期（${AGE}s 未更新，检查 crontab 中的 chrony_exporter.sh）"
    else
        ng "chrony.prom 缺少 ntp_offset_seconds 指标"
    fi
else
    ng "缺少 $PROM_FILE（chrony_exporter.sh 未运行或 textfile 目录未启用）"
fi

if [ -f /etc/systemd/system/prometheus-node-exporter.service.d/textfile.conf ]; then
    ok "node_exporter textfile drop-in 已安装"
else
    ng "缺少 node_exporter textfile drop-in（ntp_* 指标不会被暴露）"
fi

if [ -f /etc/prometheus/rules/ntp_alerts.yml ]; then
    ok "告警规则已安装（/etc/prometheus/rules/ntp_alerts.yml）"
else
    ng "告警规则未安装（/etc/prometheus/rules/ntp_alerts.yml）"
fi

if command -v curl &>/dev/null; then
    if curl -s --max-time 3 http://127.0.0.1:9100/metrics | grep -q "ntp_offset_seconds"; then
        ok "node_exporter 已暴露 ntp_* 指标"
    else
        ng "node_exporter /metrics 未见 ntp_offset_seconds"
    fi
else
    ww "未安装 curl，跳过 /metrics 检查"
fi

# ----------------------------------------------
# 8. API 与 Web
# ----------------------------------------------
echo ""
echo "【8. API 与 Web】"
if command -v curl &>/dev/null; then
    HEALTH=$(curl -s --max-time 3 http://127.0.0.1:5000/api/health)
    if echo "$HEALTH" | grep -q '"status": *"healthy"'; then
        ok "API /api/health 返回 healthy"
    else
        ng "API /api/health 异常: ${HEALTH:0:80}"
    fi

    CODE=$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 http://127.0.0.1:5000/api/pps/status)
    [ "$CODE" = "200" ] && ok "API /api/pps/status 200" || ng "API /api/pps/status 返回 HTTP $CODE"

    CODE=$(curl -s -o /dev/null -w '%{http_code}' --max-time 8 http://127.0.0.1:5000/api/gnss/status)
    [ "$CODE" = "200" ] && ok "API /api/gnss/status 200" || ng "API /api/gnss/status 返回 HTTP $CODE"

    TIME_JSON=$(curl -s --max-time 3 http://127.0.0.1:5000/api/time)
    if echo "$TIME_JSON" | grep -q '"epoch"'; then
        ok "API /api/time 正常（HTTP 时间接口）"
    else
        ng "API /api/time 异常: ${TIME_JSON:0:80}"
    fi

    CODE=$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 http://127.0.0.1/)
    case "$CODE" in
        200) ok "Web 首页 200（Basic Auth 未启用或已通过）" ;;
        401) ok "Web 首页 401（Basic Auth 生效，属正常）" ;;
        *)   ng "Web 首页返回 HTTP $CODE" ;;
    esac
else
    ww "未安装 curl，跳过 API/Web 检查"
fi

if [ -f /etc/ntp-api.env ]; then
    PERM=$(stat -c '%a' /etc/ntp-api.env)
    [ "$PERM" = "600" ] && ok "/etc/ntp-api.env 权限 600" || ng "/etc/ntp-api.env 权限为 $PERM（应为 600）"
else
    ng "缺少 /etc/ntp-api.env（API Token 未配置，写操作接口返回 503）"
fi

# ----------------------------------------------
# 9. 定时任务与备份
# ----------------------------------------------
echo ""
echo "【9. 定时任务与备份】"
CRON_NOW=$(crontab -l 2>/dev/null)
if echo "$CRON_NOW" | grep -q "chrony_exporter.sh"; then
    ok "crontab 已含 chrony_exporter.sh"
else
    ng "crontab 缺少 chrony_exporter.sh"
fi
if echo "$CRON_NOW" | grep -q "ntp_monitor.sh"; then
    ok "crontab 已含 ntp_monitor.sh"
else
    ng "crontab 缺少 ntp_monitor.sh"
fi
if [ -d /backup/ntp-server ]; then
    ok "备份目录 /backup/ntp-server 存在"
else
    ww "备份目录 /backup/ntp-server 不存在（首次备份后创建）"
fi

# ----------------------------------------------
# 汇总
# ----------------------------------------------
echo ""
echo "=============================================="
echo "自检结果: PASS=$PASS  WARN=$WARN  FAIL=$FAIL"
if [ "$FAIL" -gt 0 ]; then
    echo -e "${RED}存在 $FAIL 项失败，请按上面提示处理${NC}"
    exit 1
fi
echo -e "${GREEN}自检通过${NC}"
exit 0
