#!/bin/bash
# NTPS GNSS / PPS 授时链路检查脚本
# 版本: v1.0
# 日期: 2026-12-31
#
# 用途: 1U 整机（NEO-M8T + FT232RL 接线）部署后专项验收：
#       串口设备 → 内核 PPS → gpsd 定位 → chrony 源选中状态
# 用法: gnss_check.sh [-d /dev/ttyGNSS]
# 返回: 0 = 全部通过；1 = 存在 FAIL

DEV="/dev/ttyGNSS"
while [ $# -gt 0 ]; do
    case "$1" in
        -d) DEV="${2:-/dev/ttyGNSS}"; shift 2 ;;
        -h|--help) echo "用法: $0 [-d /dev/ttyGNSS]"; exit 0 ;;
        *) shift ;;
    esac
done

PASS=0; WARN=0; FAIL=0
ok() { echo "  [OK]   $1"; PASS=$((PASS + 1)); }
ww() { echo "  [WARN] $1"; WARN=$((WARN + 1)); }
ng() { echo "  [FAIL] $1"; FAIL=$((FAIL + 1)); }

echo "=== GNSS/PPS 授时链路检查 ==="

echo "[1. 串口与内核 PPS]"
if [ -c "$DEV" ]; then
    ok "串口设备存在: $DEV"
else
    ng "串口设备不存在: $DEV（检查 FT232RL/USB 与 udev 规则 99-gnss.rules）"
fi

if [ -c /dev/pps0 ]; then
    ok "/dev/pps0 存在"
    if command -v ppstest >/dev/null 2>&1; then
        PPS_OUT=$(timeout 4 ppstest /dev/pps0 2>/dev/null)
        N_PPS=$(echo "$PPS_OUT" | grep -c "assert .*sequence:")
        if [ "$N_PPS" -ge 2 ]; then
            ok "PPS 脉冲正常（4s 内 $N_PPS 个 assert）"
        else
            ng "ppstest 无 assert 脉冲（检查 PPS 接线 / 天线 / GPS 是否锁定）"
        fi
    else
        ww "未安装 ppstest（apt-get install pps-tools），跳过脉冲检测"
    fi
else
    ng "无 /dev/pps0（检查 pps-ldisc.service：ldattach 18 $DEV）"
fi

echo "[2. gpsd / NMEA]"
if systemctl is-active --quiet gpsd 2>/dev/null; then
    ok "gpsd 运行中"
    if command -v gpspipe >/dev/null 2>&1; then
        OUT=$(timeout 5 gpspipe -w -n 10 2>/dev/null)
        USED=$(echo "$OUT" | grep -o '"used":true' | wc -l | tr -d ' ')
        MODE=$(echo "$OUT" | grep -o '"mode":[0-9]' | tail -1 | cut -d: -f2)
        if [ "${USED:-0}" -ge 4 ]; then
            ok "gpsd 已定位：使用卫星 ${USED} 颗（mode ${MODE:-?}）"
        elif [ "${USED:-0}" -ge 1 ]; then
            ww "gpsd 卫星数偏少：${USED} 颗（mode ${MODE:-?}，检查天线位置与天空遮挡）"
        else
            ng "gpsd 未定位（mode ${MODE:-?}，检查天线/馈线/避雷器/模块供电）"
        fi
    else
        ww "未安装 gpspipe（apt-get install gpsd-clients），跳过卫星数检查"
    fi
else
    ng "gpsd 未运行（systemctl status gpsd；检查 /etc/default/gpsd 的 DEVICES）"
fi

echo "[3. chrony 源状态]"
if command -v chronyc >/dev/null 2>&1; then
    SRC=$(chronyc sources 2>/dev/null)
    if echo "$SRC" | grep -qE '(^#?\*|^#\+) (PPS|GPS)'; then
        ok "chrony 已选中本地参考源（PPS/GPS）"
    elif echo "$SRC" | grep -qE ' PPS( |$)| GPS( |$)'; then
        ww "chrony 能见到 PPS/GPS 源但尚未选中（收敛中或与上游冲突，稍等后重看 chronyc sources -v）"
    else
        ng "chronyc sources 中无 PPS/GPS 源（检查 chrony_gps.conf 的 refclock 行与 /dev/pps0）"
    fi

    TRK=$(chronyc tracking 2>/dev/null)
    STR=$(echo "$TRK" | awk -F: '/^Stratum/{gsub(/ /,"",$2); print $2}')
    LEAP=$(echo "$TRK" | awk -F: '/^Leap status/{sub(/^ /,"",$2); print $2}')
    if [ "$LEAP" = "Normal" ]; then
        ok "chrony 同步正常（Leap status: Normal, Stratum: ${STR:-?}）"
    else
        ng "chrony 未同步（Leap status: ${LEAP:-unknown}）"
    fi
else
    ww "未安装 chronyc（apt-get install chrony），跳过源状态检查"
fi

echo "----------------------------------------"
echo "结果: PASS=$PASS  WARN=$WARN  FAIL=$FAIL"
[ "$FAIL" -eq 0 ] || exit 1
exit 0
