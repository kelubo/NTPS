#!/bin/bash
# NTP时钟服务器 - NTS 自签证书生成脚本
# 版本: v1.0
# 日期: 2026-12-31
#
# 功能: 生成内部 CA + chrony NTS 服务器证书（含 SAN），供 NTS-KE（TCP 4460）使用。
# 用法:
#   generate_nts_certs.sh <域名或IP[,域名或IP...]> [选项]
#   选项:
#     --out DIR      服务器证书输出目录（默认 /etc/chrony）
#     --ca-dir DIR   CA 密钥与证书目录（默认 /root/ntps-ca，仅 root 可读）
#     --days N       证书有效期天数（默认 365）
#     --force        覆盖已存在的同名证书
#     --no-install   不修改文件属主/权限（用于本地预生成后分发）
#
# 示例:
#   generate_nts_certs.sh ntp.internal.example.com,192.168.1.200
#   generate_nts_certs.sh 192.168.1.200 --out ./certs --no-install

set -euo pipefail

OUTDIR="/etc/chrony"
CADIR="/root/ntps-ca"
DAYS=365
FORCE=0
INSTALL=1
TARGET=""

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'
log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_err()  { echo -e "${RED}[ERROR]${NC} $1"; }

while [ $# -gt 0 ]; do
    case "$1" in
        --out)       OUTDIR="$2"; shift 2 ;;
        --ca-dir)    CADIR="$2"; shift 2 ;;
        --days)      DAYS="$2"; shift 2 ;;
        --force)     FORCE=1; shift ;;
        --no-install) INSTALL=0; shift ;;
        -h|--help)   sed -n '2,20p' "$0"; exit 0 ;;
        -*)          log_err "未知选项: $1"; exit 1 ;;
        *)           TARGET="$1"; shift ;;
    esac
done

if [ -z "$TARGET" ]; then
    log_err "请提供服务器域名或 IP（多个用逗号分隔）"
    echo "用法: $0 <域名或IP[,域名或IP...]> [--out DIR] [--ca-dir DIR] [--days N] [--force] [--no-install]"
    exit 1
fi

if ! command -v openssl &>/dev/null; then
    log_err "未安装 openssl，请先执行: apt-get install -y openssl"
    exit 1
fi

if [ "$(id -u)" != "0" ] && [ "$INSTALL" -eq 1 ]; then
    log_err "默认安装模式需要 root 权限（或使用 --no-install 仅生成文件）"
    exit 1
fi

# 构造 SAN（subjectAltName）：IP 用 IP:，其余用 DNS:
san_entries=""
IFS=',' read -ra ITEMS <<< "$TARGET"
for item in "${ITEMS[@]}"; do
    item=$(echo "$item" | tr -d '[:space:]')
    [ -z "$item" ] && continue
    if [[ "$item" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || [[ "$item" == *:* ]]; then
        san_entries="${san_entries}${san_entries:+,}IP:${item}"
    else
        san_entries="${san_entries}${san_entries:+,}DNS:${item}"
    fi
done
[ -z "$san_entries" ] && { log_err "SAN 解析失败: $TARGET"; exit 1; }

CA_KEY="$CADIR/ca.key"
CA_CRT="$CADIR/ca.crt"
SRV_KEY="$OUTDIR/nts.key"
SRV_CRT="$OUTDIR/nts.crt"
OUT_CA="$OUTDIR/ca.crt"

for f in "$CA_KEY" "$CA_CRT" "$SRV_KEY" "$SRV_CRT"; do
    if [ -e "$f" ] && [ "$FORCE" -ne 1 ]; then
        log_err "文件已存在，拒绝覆盖: $f（如需覆盖请加 --force）"
        exit 1
    fi
done

mkdir -p "$CADIR" "$OUTDIR"
chmod 700 "$CADIR"

TMPDIR_WORK=$(mktemp -d)
trap 'rm -r "$TMPDIR_WORK" 2>/dev/null || true' EXIT

# ----------------------------------------------
# 1. 内部 CA（ECDSA P-256，私钥仅 root 可读，不放进 /etc/chrony）
# ----------------------------------------------
if [ ! -f "$CA_KEY" ] || [ "$FORCE" -eq 1 ]; then
    log_info "生成内部 CA 私钥与自签根证书..."
    openssl ecparam -name prime256v1 -genkey -noout -out "$CA_KEY"
    chmod 600 "$CA_KEY"
    openssl req -x509 -new -sha256 -days "$DAYS" \
        -key "$CA_KEY" -out "$CA_CRT" \
        -subj "/CN=NTPS Internal CA/O=NTPS" \
        -addext "basicConstraints=critical,CA:TRUE" \
        -addext "keyUsage=critical,keyCertSign,cRLSign"
    chmod 644 "$CA_CRT"
else
    log_info "复用已有 CA: $CA_CRT"
fi

# ----------------------------------------------
# 2. 服务器私钥与 CSR
# ----------------------------------------------
log_info "生成服务器私钥与证书签发请求（SAN: $san_entries）..."
openssl ecparam -name prime256v1 -genkey -noout -out "$SRV_KEY"
openssl req -new -sha256 -key "$SRV_KEY" \
    -out "$TMPDIR_WORK/nts.csr" \
    -subj "/CN=$(echo "$TARGET" | cut -d',' -f1)/O=NTPS"

cat > "$TMPDIR_WORK/ext.cnf" << EOF
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature,keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = $san_entries
EOF

# ----------------------------------------------
# 3. CA 签发服务器证书
# ----------------------------------------------
openssl x509 -req -sha256 -days "$DAYS" \
    -in "$TMPDIR_WORK/nts.csr" \
    -CA "$CA_CRT" -CAkey "$CA_KEY" -CAcreateserial \
    -out "$SRV_CRT" \
    -extfile "$TMPDIR_WORK/ext.cnf"

# ----------------------------------------------
# 4. 权限与属主
# ----------------------------------------------
cp -f "$CA_CRT" "$OUT_CA"
if [ "$INSTALL" -eq 1 ]; then
    chown root:chrony "$SRV_KEY" "$SRV_CRT" "$OUT_CA"
    chmod 0440 "$SRV_KEY" "$SRV_CRT" "$OUT_CA"
    log_info "已按 chrony 用户设置权限（0440 root:chrony）"
else
    chmod 644 "$SRV_CRT" "$OUT_CA"
    chmod 600 "$SRV_KEY"
    log_warn "跳过属主设置（--no-install）：部署到目标机后须执行 chown root:chrony 并 chmod 0440"
fi

log_info "证书生成完成："
echo "  CA 私钥（离线保管）: $CA_KEY"
echo "  CA 证书（分发客户端）: $OUT_CA"
echo "  服务器私钥: $SRV_KEY"
echo "  服务器证书: $SRV_CRT"

echo ""
log_info "服务端 /etc/chrony/chrony.conf 追加："
cat << EOF
ntsserverkey $SRV_KEY
ntsservercert $SRV_CRT
ntsdumpdir /var/lib/chrony
EOF

echo ""
log_info "客户端追加（并分发 $OUT_CA 到客户端同路径）："
cat << EOF
server $(echo "$TARGET" | cut -d',' -f1) iburst nts
ntstrustedcerts /etc/chrony/ca.crt
ntsdumpdir /var/lib/chrony
EOF

echo ""
log_warn "防火墙需放行 TCP 4460（NTS-KE）与 UDP 123；详见 docs/chrony_auth_guide.md §3"
log_warn "证书到期前需重新签发并重启 chronyd；CA 私钥请勿复制到客户端"
