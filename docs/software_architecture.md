# NTP时钟服务器 - 软件架构设计

## 1. 软件架构概述

### 1.1 整体架构

```
┌─────────────────────────────────────────────────────────────┐
│                     用户层                                  │
│  [NTP客户端] [Web管理] [CLI控制台] [SNMP监控]               │
└─────────────────────────┬───────────────────────────────────┘
                          │
┌─────────────────────────▼───────────────────────────────────┐
│                     服务层                                  │
│  ┌──────────┐ ┌──────────┐ ┌──────────┐ ┌──────────┐       │
│  │ NTP服务  │ │ 时间同步  │ │ 监控告警  │ │ 日志系统  │       │
│  │(chrony)  │ │  管理模块 │ │(Prometheus)││(rsyslog) │       │
│  └────┬─────┘ └────┬─────┘ └────┬─────┘ └────┬─────┘       │
│       │            │            │            │               │
└───────┼────────────┼────────────┼────────────┼───────────────┘
        │            │            │            │
┌───────▼────────────▼────────────▼────────────▼───────────────┐
│                     系统层                                  │
│  ┌──────────┐ ┌──────────┐ ┌──────────┐ ┌──────────┐       │
│  │ 操作系统  │ │ 网络栈   │ │ 时间子系统│ │ 硬件驱动 │       │
│  │  Debian  │ │(Linux)   │ │ (PTP/NTP)│ │(GPIO/PCI)│       │
│  └──────────┘ └──────────┘ └──────────┘ └──────────┘       │
└─────────────────────────────────────────────────────────────┘
```

### 1.2 软件栈

| 层级 | 组件 | 版本 | 用途 |
|------|------|------|------|
| 操作系统 | Debian GNU/Linux | 12 (Bookworm) | 基础系统 |
| NTP服务 | chrony | 4.3+ | 时间同步服务 |
| Web服务器 | nginx | 1.24+ | Web管理界面 |
| 监控系统 | Prometheus | 2.47+ | 性能监控 |
| 告警系统 | Alertmanager | 0.26+ | 告警管理 |
| 日志系统 | rsyslog | 8.21+ | 日志收集 |

---

## 2. NTP服务配置

### 2.1 chrony配置文件

```plaintext
# /etc/chrony/chrony.conf

# 使用本地时间源（GPS/PTP）优先
refclock PPS /dev/pps0 refid GPS precision 1e-9
refclock SHM 0 refid PTP precision 1e-9

# 外部NTP服务器作为备份
server ntp.ntsc.ac.cn iburst
server ntp1.aliyun.com iburst
server time.windows.com iburst

# 允许本地网络访问
allow 192.168.0.0/16
allow 10.0.0.0/8

# 日志配置
logdir /var/log/chrony
log measurements statistics tracking

# 时间同步策略
makestep 1.0 3
maxupdateskew 100.0
```

### 2.2 时间源优先级

| 优先级 | 时间源 | 精度 | 可靠性 |
|--------|--------|------|--------|
| 1 | GPS PPS | <1us | 高 |
| 2 | PTP Grandmaster | <10us | 高 |
| 3 | 外部NTP服务器 | <100ms | 中 |
| 4 | 本地RTC | <1s | 低 |

---

## 3. 网络配置

### 3.1 网口配置

```plaintext
# /etc/network/interfaces

# 主NTP网口
auto eth0
iface eth0 inet static
    address 192.168.1.100
    netmask 255.255.255.0
    gateway 192.168.1.1
    dns-nameservers 8.8.8.8

# 备用NTP网口
auto eth1
iface eth1 inet static
    address 192.168.2.100
    netmask 255.255.255.0

# 管理网口
auto eth2
iface eth2 inet static
    address 10.0.0.100
    netmask 255.255.255.0
```

### 3.2 防火墙规则

```plaintext
# /etc/iptables/rules.v4

# 允许NTP服务
-A INPUT -p udp --dport 123 -j ACCEPT

# 允许SSH管理
-A INPUT -p tcp --dport 22 -j ACCEPT

# 允许Web管理
-A INPUT -p tcp --dport 80 -j ACCEPT
-A INPUT -p tcp --dport 443 -j ACCEPT

# 允许监控
-A INPUT -p tcp --dport 9090 -j ACCEPT

# 允许ICMP
-A INPUT -p icmp -j ACCEPT

# 默认拒绝
-A INPUT -j DROP
```

---

## 4. Web管理界面

### 4.1 功能模块

| 模块 | 功能描述 |
|------|----------|
| 时间状态 | 显示当前时间、同步状态、精度 |
| 时间源管理 | 配置和管理时间源优先级 |
| 客户端监控 | 显示连接的NTP客户端 |
| 告警管理 | 查看和配置告警规则 |
| 系统配置 | 网络、日志、系统参数 |

### 4.2 API接口

| 接口 | 方法 | 描述 |
|------|------|------|
| `/api/time` | GET | 获取当前时间状态 |
| `/api/peers` | GET | 获取NTP对等节点 |
| `/api/config` | GET/PUT | 获取/更新配置 |
| `/api/alerts` | GET | 获取告警列表 |
| `/api/stats` | GET | 获取统计信息 |

---

## 5. 监控与告警

### 5.1 监控指标

| 指标 | 描述 | 单位 |
|------|------|------|
| ntp_offset | NTP偏移量 | ms |
| ntp_jitter | NTP抖动 | ms |
| ntp_stratum | NTP层级 | - |
| cpu_usage | CPU使用率 | % |
| mem_usage | 内存使用率 | % |
| temp_cpu | CPU温度 | °C |
| fan_speed | 风扇转速 | RPM |

### 5.2 告警规则

| 告警 | 条件 | 级别 |
|------|------|------|
| 时间同步异常 | offset > 100ms | 严重 |
| CPU温度过高 | temp > 70°C | 警告 |
| 内存使用率高 | mem > 90% | 警告 |
| 网络连接断开 | ping失败 | 严重 |

---

## 6. 日志系统

### 6.1 日志分类

| 日志类型 | 存储位置 | 保留期限 |
|----------|----------|----------|
| 系统日志 | /var/log/syslog | 30天 |
| NTP日志 | /var/log/chrony | 7天 |
| 访问日志 | /var/log/nginx | 30天 |
| 监控日志 | /var/log/prometheus | 7天 |

### 6.2 日志轮转

```plaintext
# /etc/logrotate.d/ntp-server

/var/log/chrony/*.log {
    daily
    rotate 7
    compress
    missingok
    notifempty
}
```

---

**文档版本**: v1.0  
**创建日期**: 2026-04-29