#!/bin/bash
# NTP时钟服务器 备份脚本
# 版本: v1.0
# 日期: 2026-04-29

# 配置参数
BACKUP_DIR="/backup/ntp-server"
BACKUP_FILE="ntp-backup-$(date '+%Y%m%d-%H%M%S').tar.gz"
LOG_FILE="/var/log/ntp-backup.log"
RETENTION_DAYS=7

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

# 主函数
main() {
    log "========================================"
    log "NTP时钟服务器备份脚本"
    log "========================================"
    
    create_backup_dir
    perform_backup
    verify_backup
    cleanup_old_backups
    
    log "备份任务完成"
    echo "备份任务完成"
}

# 执行主函数
main "$@"