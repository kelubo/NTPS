#!/bin/bash
# NTP时钟服务器 - chrony 配置预检脚本
# 版本: v1.0
# 日期: 2026-12-31
#
# 功能: 部署前校验 chrony.conf 语法、权限与引用文件，避免手误导致 chronyd 启动失败。
# 用法:
#   validate_config.sh [配置文件路径] [--strict]
#   默认路径: /etc/chrony/chrony.conf
#   --strict : 将警告（WARN）也视为失败
#
# 返回码: 0=通过  1=错误  2=有警告（仅 --strict）

set -u

CONF="${1:-/etc/chrony/chrony.conf}"
STRICT=0
for arg in "$@"; do
    [ "$arg" = "--strict" ] && STRICT=1
done

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

ERRORS=0
WARNINGS=0

err() { echo -e "${RED}[ERROR]${NC} $1"; ERRORS=$((ERRORS + 1)); }
warn() { echo -e "${YELLOW}[WARN]${NC} $1"; WARNINGS=$((WARNINGS + 1)); }
ok() { echo -e "${GREEN}[OK]${NC} $1"; }

echo "=== chrony 配置预检: $CONF ==="

# ----------------------------------------------
# 1. 文件基础检查
# ----------------------------------------------
if [ ! -f "$CONF" ]; then
    err "配置文件不存在: $CONF"
    exit 1
fi
if [ ! -s "$CONF" ]; then
    err "配置文件为空: $CONF"
    exit 1
fi

PERM=$(stat -c '%a' "$CONF" 2>/dev/null || echo "unknown")
OWNER=$(stat -c '%U' "$CONF" 2>/dev/null || echo "unknown")
echo "文件权限: $PERM, 属主: $OWNER"

case "$PERM" in
    600|640|644) ok "配置文件权限合理" ;;
    *) warn "配置文件权限为 $PERM，建议 644（若含 keyfile 则 600）" ;;
esac

# ----------------------------------------------
# 2. chronyd 官方语法校验（-t 仅测试，不启动守护进程）
# ----------------------------------------------
if command -v chronyd &>/dev/null; then
    if chronyd -f "$CONF" -t 2>&1; then
        ok "chronyd 语法校验通过"
    else
        err "chronyd 语法校验失败（见上方输出）"
    fi
else
    warn "未安装 chronyd，跳过官方语法校验；以下仅做静态检查（部署机务必安装 chrony 后重跑）"
fi

# ----------------------------------------------
# 3. 静态检查：关键指令
# ----------------------------------------------
grep -qE '^[[:space:]]*(server|pool|peer|refclock)[[:space:]]' "$CONF" \
    || err "未配置任何时间源（server/pool/peer/refclock）"
grep -qE '^[[:space:]]*driftfile[[:space:]]' "$CONF" \
    || warn "未配置 driftfile，chrony 无法持久化时钟漂移率"
grep -qE '^[[:space:]]*makestep[[:space:]]' "$CONF" \
    || warn "未配置 makestep，大偏差时只能缓慢 slewing，启动可能长时间不同步"
grep -qE '^[[:space:]]*allow[[:space:]]' "$CONF" \
    || warn "未配置 allow 白名单，chrony 默认拒绝所有客户端（若仅作客户端可忽略）"
grep -qE '^[[:space:]]*deny[[:space:]]+all' "$CONF" \
    && warn "存在 deny all：chrony 默认白名单语义，该行多余且易误导"

# ----------------------------------------------
# 4. 引用文件路径与权限检查
# ----------------------------------------------
# $1=指令名  $2=1 表示缺失即错误（密钥/证书），0 表示运行时自动创建（目录/drift）
check_file_ref() {
    local directive="$1"
    local critical="${2:-0}"
    local value
    value=$(grep -E "^[[:space:]]*${directive}[[:space:]]+" "$CONF" | awk '{print $2}' | head -1)
    [ -z "$value" ] && return 0
    case "$value" in
        /*)
            if [ ! -e "$value" ]; then
                if [ "$critical" -eq 1 ]; then
                    err "${directive} 引用的文件不存在: $value"
                else
                    warn "${directive} 引用的路径尚不存在（首次部署由 chronyd 创建）: $value"
                fi
            else
                ok "${directive} 引用存在: $value"
            fi
            ;;
        *) warn "${directive} 使用相对路径 '$value'，chrony 要求绝对路径" ;;
    esac
}

check_file_ref "keyfile" 1
check_file_ref "ntsserverkey" 1
check_file_ref "ntsservercert" 1
check_file_ref "ntstrustedcerts" 1
check_file_ref "driftfile" 0
check_file_ref "logdir" 0
check_file_ref "ntsdumpdir" 0

# keyfile 权限必须为 600（chrony 要求）
KEYFILE=$(grep -E '^[[:space:]]*keyfile[[:space:]]+' "$CONF" | awk '{print $2}' | head -1)
if [ -n "$KEYFILE" ] && [ -f "$KEYFILE" ]; then
    KPERM=$(stat -c '%a' "$KEYFILE")
    [ "$KPERM" = "600" ] || err "keyfile 权限为 $KPERM，chrony 要求 600: $KEYFILE"
fi

# ----------------------------------------------
# 5. 语义一致性提醒
# ----------------------------------------------
if grep -qE '^[[:space:]]*refclock[[:space:]]+PPS' "$CONF"; then
    PPS_LINE=$(grep -E '^[[:space:]]*refclock[[:space:]]+PPS' "$CONF" | head -1)
    PPS_LOCK=$(echo "$PPS_LINE" | awk '{for(i=1;i<=NF;i++) if($i=="lock") {print $(i+1); exit}}')
    if [ -n "$PPS_LOCK" ]; then
        # lock 指定的时间码源需存在（其它 refclock 行中 refid 等于该值）
        if grep -E '^[[:space:]]*refclock[[:space:]]+' "$CONF" \
           | grep -vE '^[[:space:]]*refclock[[:space:]]+PPS' \
           | grep -qE "refid[[:space:]]+${PPS_LOCK}([[:space:]]|$)"; then
            ok "PPS 已 lock 到时间码源 $PPS_LOCK"
        else
            warn "PPS 指定 lock $PPS_LOCK，但未找到 refid=$PPS_LOCK 的时间码源（SHM/SOCK/NMEA）"
        fi
    else
        # PPS 只提供整秒边沿，必须有时间码源；推荐 lock 配对
        if grep -qE '^[[:space:]]*refclock[[:space:]]+(SHM|SOCK|NMEA|PHC)' "$CONF" \
           || grep -qE '^[[:space:]]*server[[:space:]]' "$CONF"; then
            warn "PPS 未配置 lock <refid>，依赖其它源补全整秒信息；建议 lock 到同一时间码源（见 docs/pps_troubleshooting.md §0）"
        else
            warn "仅配置 refclock PPS 而缺少时间码源（SHM/SOCK/NMEA/server），无法锁定绝对时刻"
        fi
    fi
fi

if grep -qE '^[[:space:]]*keyfile[[:space:]]' "$CONF"; then
    if grep -qE '^[[:space:]]*(server|pool)[[:space:]]' "$CONF" \
       && ! grep -qE '^[[:space:]]*(server|pool)[[:space:]]+.*(key[[:space:]]+|require)' "$CONF"; then
        warn "已配置 keyfile 但 server/pool 均未使用 key/require，认证不会生效（见 docs/chrony_auth_guide.md）"
    fi
fi

if grep -qE '^[[:space:]]*ntsserverkey[[:space:]]' "$CONF"; then
    grep -qE '^[[:space:]]*ntsservercert[[:space:]]' "$CONF" \
        || err "配置了 ntsserverkey 但缺少 ntsservercert"
    grep -qE '^[[:space:]]*ntsdumpdir[[:space:]]' "$CONF" \
        || warn "NTS 建议配置 ntsdumpdir，避免重启后重新握手"
fi

# ----------------------------------------------
# 6. 汇总
# ----------------------------------------------
echo "----------------------------------------------"
echo "错误: $ERRORS, 警告: $WARNINGS"

if [ "$ERRORS" -gt 0 ]; then
    echo -e "${RED}校验失败，请勿应用该配置${NC}"
    exit 1
fi
if [ "$WARNINGS" -gt 0 ] && [ "$STRICT" -eq 1 ]; then
    echo -e "${YELLOW}严格模式：存在警告，视为失败${NC}"
    exit 2
fi
echo -e "${GREEN}校验通过${NC}"
exit 0
