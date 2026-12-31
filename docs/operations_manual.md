# NTP时钟服务器 - 运维手册

## 1. 日常运维

### 1.1 日常检查

#### 1.1.1 状态检查

```bash
# 检查NTP服务状态
systemctl status chronyd

# 检查时间同步状态
chronyc tracking
chronyc sources

# 检查系统状态
htop
free -m
df -h
```

#### 1.1.2 日志检查

```bash
# 查看NTP日志
tail -f /var/log/chrony/chronyd.log

# 查看系统日志
tail -f /var/log/syslog

# 查看监控日志
tail -f /var/log/prometheus/prometheus.log
```

#### 1.1.3 网络检查

```bash
# 检查网口状态
ip addr show
ip link show

# 检查网络连通性
ping ntp.ntsc.ac.cn
ping 192.168.1.1

# 检查NTP端口
ss -tuln | grep 123
```

### 1.2 定期维护

#### 1.2.1 每日维护

| 任务 | 执行命令 | 说明 |
|------|----------|------|
| 检查NTP状态 | `chronyc tracking` | 确认时间同步正常 |
| 检查系统负载 | `uptime` | 确认系统运行正常 |
| 检查磁盘空间 | `df -h` | 确保磁盘空间充足 |

#### 1.2.2 每周维护

| 任务 | 执行命令 | 说明 |
|------|----------|------|
| 更新系统 | `apt-get update && apt-get upgrade` | 保持系统最新 |
| 检查日志 | `cat /var/log/syslog` | 排查潜在问题 |
| 备份配置 | `/opt/ntp-server/scripts/ntp_backup.sh` | 备份重要配置 |

#### 1.2.3 每月维护

| 任务 | 说明 |
|------|------|
| 硬件检查 | 检查风扇、电源、网线连接状态 |
| 性能评估 | 分析系统性能数据 |
| 安全审计 | 检查防火墙规则和访问日志 |

---

## 2. 故障排查

### 2.1 NTP服务故障

#### 2.1.1 服务无法启动

```bash
# 检查服务状态
systemctl status chronyd

# 检查配置文件
chronyc -f /etc/chrony/chrony.conf check

# 查看启动日志
journalctl -u chronyd
```

**常见问题**:
- 配置文件语法错误
- 时间源不可达
- 权限问题

#### 2.1.2 时间同步异常

```bash
# 检查时间源状态
chronyc sources -v

# 强制同步
chronyc makestep

# 检查网络连通性
ping ntp.ntsc.ac.cn
```

**常见问题**:
- 网络连接问题
- NTP服务器不可用
- 防火墙阻止UDP 123端口

### 2.2 网络故障

#### 2.2.1 网口断开

```bash
# 检查网口状态
ip link show eth0

# 重启网口
ifdown eth0 && ifup eth0

# 检查网线连接
ethtool eth0
```

#### 2.2.2 网络不通

```bash
# 检查路由表
ip route show

# 检查DNS配置
cat /etc/resolv.conf

# 测试DNS解析
nslookup ntp.ntsc.ac.cn
```

### 2.3 系统故障

#### 2.3.1 CPU使用率过高

```bash
# 查看进程占用
top
htop

# 检查进程详情
ps aux --sort=-%mem | head -10

# 检查系统日志
tail -f /var/log/syslog
```

#### 2.3.2 内存不足

```bash
# 查看内存使用
free -m
vmstat 1 10

# 检查内存占用进程
ps aux --sort=-%mem | head -10
```

#### 2.3.3 磁盘空间不足

```bash
# 查看磁盘使用
df -h

# 查找大文件
find / -type f -size +100M | sort -nr

# 清理日志
find /var/log -name "*.log" -delete
```

---

## 3. 告警处理

### 3.1 告警类型

| 告警级别 | 颜色 | 含义 | 处理优先级 |
|----------|------|------|------------|
| critical | 红色 | 严重故障，服务中断 | P0 |
| warning | 黄色 | 警告，性能下降 | P1 |
| info | 蓝色 | 信息，状态变更 | P2 |

### 3.2 常见告警处理

#### 3.2.1 NTP偏移量异常

**告警信息**: NTP偏移量超过100ms

**处理步骤**:
1. 检查NTP服务状态
2. 检查网络连接
3. 检查时间源可用性
4. 强制同步时间

#### 3.2.2 CPU温度过高

**告警信息**: CPU温度超过70°C

**处理步骤**:
1. 检查风扇状态
2. 清理机箱灰尘
3. 检查空调系统
4. 降低系统负载

#### 3.2.3 磁盘使用率过高

**告警信息**: 磁盘使用率超过90%

**处理步骤**:
1. 查找大文件
2. 清理日志文件
3. 扩展磁盘空间

### 3.3 告警恢复

```bash
# 确认告警已恢复
/opt/ntp-server/scripts/ntp_monitor.sh status

# 清除告警状态
curl -X POST http://localhost:9093/api/v1/alerts
```

---

## 4. 备份与恢复

### 4.1 备份策略

| 备份类型 | 频率 | 保留期限 | 备份内容 |
|----------|------|----------|----------|
| 配置备份 | 每日 | 7天 | NTP配置、网络配置 |
| 系统备份 | 每周 | 30天 | 完整系统镜像 |
| 日志备份 | 每日 | 30天 | 系统日志、NTP日志 |

### 4.2 执行备份

```bash
# 手动执行备份
/opt/ntp-server/scripts/ntp_backup.sh

# 查看备份文件
ls -la /backup/ntp-server/
```

### 4.3 恢复配置

```bash
# 停止相关服务
systemctl stop chronyd

# 解压备份文件
tar -xzf /backup/ntp-server/ntp-backup-xxxx.tar.gz -C /

# 启动服务
systemctl start chronyd
```

---

## 5. 性能优化

### 5.1 NTP性能优化

```bash
# 调整NTP轮询间隔
echo "poll 4" >> /etc/chrony/chrony.conf
systemctl restart chronyd

# 启用硬件时间戳
ethtool -T eth0
```

### 5.2 系统性能优化

```bash
# 调整文件描述符限制
echo "* soft nofile 65536" >> /etc/security/limits.conf
echo "* hard nofile 65536" >> /etc/security/limits.conf

# 调整TCP参数
cat >> /etc/sysctl.conf << EOF
net.core.somaxconn = 65535
net.ipv4.tcp_max_syn_backlog = 65535
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_fin_timeout = 30
EOF
sysctl -p
```

---

## 6. 安全管理

### 6.1 访问控制

```bash
# 限制SSH访问
echo "AllowUsers admin@192.168.1.0/24" >> /etc/ssh/sshd_config
systemctl restart sshd

# 配置防火墙规则
iptables -A INPUT -s 192.168.1.0/24 -p tcp --dport 22 -j ACCEPT
iptables -A INPUT -p tcp --dport 22 -j DROP
```

### 6.2 日志审计

```bash
# 查看SSH登录日志
grep "sshd" /var/log/auth.log

# 查看NTP访问日志
grep "chrony" /var/log/syslog

# 查看Web访问日志
tail -f /var/log/nginx/access.log
```

---

## 7. 命令速查

### 7.1 NTP命令

| 命令 | 说明 |
|------|------|
| `chronyc tracking` | 查看时间同步状态 |
| `chronyc sources` | 查看时间源列表 |
| `chronyc makestep` | 强制时间同步 |
| `chronyc clients` | 查看连接的客户端 |
| `chronyc activity` | 查看NTP活动状态 |

### 7.2 系统命令

| 命令 | 说明 |
|------|------|
| `systemctl status chronyd` | 查看NTP服务状态 |
| `systemctl restart chronyd` | 重启NTP服务 |
| `timedatectl` | 查看系统时间 |
| `hwclock -r` | 查看硬件时钟 |
| `hwclock -w` | 同步硬件时钟 |

---

**文档版本**: v1.0  
**创建日期**: 2026-04-29