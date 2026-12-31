#!/bin/bash
# NTP时钟服务器 备份脚本
# 版本: v1.1
# 日期: 2026-12-31
# v1.1 变更: 新增可选异地同步（rsync），通过环境变量启用

# 配置参数
BACKUP_DIR="/backup/ntp-server"
BACKUP_FILE="ntp-backup-$(date '+%Y%m%d-%H%M%S').tar.gz"
LOG_FILE="/var/log/ntp-backup.log"
RETENTION_DAYS=7

# 异地同步配置（可选，默认禁用）
# 启用方式: 设置环境变量 OFFSITE_DEST 和 OFFSITE_SSH_KEY
#   OFFSITE_DEST="backup@192.168.1.50:/backup/ntp-server/"
#   OFFSITE_SSH_KEY="/root/.ssh/ntp_backup_ed25519"
OFFSITE_DEST="${OFFSITE_DEST:-}"
OFFSITE_SSH_KEY="${OFFSITE_SSH_KEY:-}"

# 日志函数
log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOG_FILE"
}

# 创建备份目录
create_backup_dir() {
    if [ ! -d "$BACKUP_DIR" ]; then
        mkdir -p "$BACKUP_DIR"
        log "创建备份目录: $BACKUP_DIR"
    fi
}

# 执行备份
perform_backup() {
    log "开始执行备份..."
    
    # 创建备份文件
    tar -czf "${BACKUP_DIR}/${BACKUP_FILE}" \
        /etc/chrony/ \
        /etc/network/interfaces \
        /etc/iptables/ \
        /etc/prometheus/ \
        /etc/alertmanager/ \
        /var/lib/chrony/ \
        /opt/ntp-server/
    
    if [ $? -eq 0 ]; then
        log "备份成功: ${BACKUP_FILE}"
        echo "备份成功: ${BACKUP_FILE}"
    else
        log "备份失败"
        echo "备份失败"
        exit 1
    fi
}

# 清理旧备份
cleanup_old_backups() {
    log "清理 ${RETENTION_DAYS} 天前的旧备份..."
    
    find "$BACKUP_DIR" -name "ntp-backup-*.tar.gz" -mtime +$RETENTION_DAYS -delete
    
    if [ $? -eq 0 ]; then
        log "旧备份清理完成"
    else
        log "旧备份清理失败"
    fi
}

# 验证备份
verify_backup() {
    log "验证备份文件..."
    
    tar -tzf "${BACKUP_DIR}/${BACKUP_FILE}" > /dev/null
    
    if [ $? -eq 0 ]; then
        log "备份验证成功"
    else
        log "备份验证失败"
        exit 1
    fi
}

# 异地同步（可选）
sync_offsite() {
    if [ -z "$OFFSITE_DEST" ]; then
        return 0  # 未配置异地目标，跳过
    fi

    log "开始异地同步: $OFFSITE_DEST"

    local ssh_opts="-o BatchMode=yes -o StrictHostKeyChecking=accept-new"
    if [ -n "$OFFSITE_SSH_KEY" ]; then
        ssh_opts="$ssh_opts -i $OFFSITE_SSH_KEY"
    fi

    if rsync -az -e "ssh $ssh_opts" \
        "${BACKUP_DIR}/${BACKUP_FILE}" "$OFFSITE_DEST" 2>>"$LOG_FILE"; then
        log "异地同步成功: $OFFSITE_DEST"
    else
        log "异地同步失败（本地备份不受影响）"
        return 1
    fi
}

# 主函数
main() {
    log "========================================"
    log "NTP时钟服务器备份脚本"
    log "========================================"
    
    create_backup_dir
    perform_backup
    verify_backup
    cleanup_old_backups
    sync_offsite
    
    log "备份任务完成"
    echo "备份任务完成"
}

# 执行主函数
main "$@"