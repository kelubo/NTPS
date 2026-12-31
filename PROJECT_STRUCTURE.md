# NTP时钟服务器 - 项目结构总览

## 项目目录结构

```
NTP/
├── README.md                    # 项目说明文档
├── PROJECT_STRUCTURE.md         # 项目结构总览
├── docs/                        # 技术文档
│   ├── hardware_design.md       # 硬件设计方案
│   ├── software_architecture.md # 软件架构设计
│   ├── cluster_architecture.md  # 集群架构设计
│   ├── deployment_guide.md      # 部署指南
│   └── operations_manual.md     # 运维手册
├── software/                    # 软件配置和源码
│   ├── config/                  # 配置文件
│   │   ├── chrony.conf          # NTP服务配置
│   │   ├── chrony_cluster_master.conf  # 集群主节点配置
│   │   ├── chrony_cluster_backup.conf  # 集群从节点配置
│   │   ├── interfaces           # 网络接口配置
│   │   ├── bonding.conf         # 网卡绑定配置
│   │   ├── ipv6.conf            # IPv6配置
│   │   ├── iptables.rules       # 防火墙规则
│   │   ├── keepalived_master.conf      # Keepalived主节点配置
│   │   ├── keepalived_backup.conf      # Keepalived从节点配置
│   │   ├── snmpd.conf           # SNMP配置
│   │   ├── prometheus.yml       # Prometheus配置
│   │   ├── alertmanager.yml     # Alertmanager配置
│   │   ├── alert_rules.yml      # 告警规则
│   │   ├── logrotate.conf       # 日志轮转配置
│   │   └── crontab.conf         # 定时任务配置
│   ├── scripts/                 # 运维脚本
│   │   ├── ntp_init.sh          # 初始化脚本
│   │   ├── ntp_monitor.sh       # 监控脚本
│   │   ├── ntp_backup.sh        # 备份脚本
│   │   ├── cluster_deploy.sh    # 集群部署脚本
│   │   ├── cluster_monitor.sh   # 集群监控脚本
│   │   ├── check_ntp.sh         # NTP健康检查脚本
│   │   ├── notify_cluster.sh    # 集群状态通知脚本
│   │   ├── time_tracking.py     # 时间溯源工具
│   │   └── config_manager.py    # 配置管理工具
│   └── web/                     # Web管理界面
│       ├── index.html           # 管理界面主页
│       └── api.py               # RESTful API接口
├── hardware/                    # 硬件设计文件（预留）
└── firmware/                    # 固件文件（预留）
```

## 文件说明

### 文档文件

| 文件 | 说明 |
|------|------|
| `README.md` | 项目概述和快速开始指南 |
| `PROJECT_STRUCTURE.md` | 项目结构总览 |
| `docs/hardware_design.md` | 1U机架式硬件设计方案 |
| `docs/software_architecture.md` | 软件架构设计文档 |
| `docs/deployment_guide.md` | 部署安装指南 |
| `docs/operations_manual.md` | 运维手册 |

### 配置文件

| 文件 | 说明 |
|------|------|
| `software/config/chrony.conf` | NTP服务核心配置 |
| `software/config/interfaces` | 网络接口配置 |
| `software/config/iptables.rules` | 防火墙规则 |
| `software/config/prometheus.yml` | Prometheus监控配置 |
| `software/config/alertmanager.yml` | 告警管理配置 |
| `software/config/alert_rules.yml` | 告警规则定义 |
| `software/config/logrotate.conf` | 日志轮转配置 |
| `software/config/crontab.conf` | 定时任务配置 |

### 脚本文件

| 文件 | 说明 |
|------|------|
| `software/scripts/ntp_init.sh` | 系统初始化脚本 |
| `software/scripts/ntp_monitor.sh` | NTP状态监控脚本 |
| `software/scripts/ntp_backup.sh` | 配置备份脚本 |

### Web文件

| 文件 | 说明 |
|------|------|
| `software/web/index.html` | NTP服务器管理界面 |

## 部署步骤

1. **硬件安装**
   - 将1U机箱安装到标准19英寸机架
   - 连接双冗余电源和网络线缆

2. **系统安装**
   - 安装Debian 12 Linux
   - 配置基础网络

3. **软件部署**
   ```bash
   # 创建目录结构
   mkdir -p /opt/ntp-server/{config,scripts,web}
   
   # 复制配置文件
   cp software/config/* /opt/ntp-server/config/
   cp software/scripts/* /opt/ntp-server/scripts/
   cp software/web/* /opt/ntp-server/web/
   
   # 设置权限
   chmod +x /opt/ntp-server/scripts/*.sh
   
   # 执行初始化
   /opt/ntp-server/scripts/ntp_init.sh
   ```

4. **验证服务**
   ```bash
   # 检查NTP状态
   chronyc tracking
   
   # 访问Web界面
   # http://<服务器IP>
   ```

## 硬件规格

| 规格 | 参数 |
|------|------|
| 外形 | 1U机架式 |
| 尺寸 | 44.45mm × 482.6mm × 500mm |
| CPU | Intel Atom C3558 |
| 内存 | 4GB DDR4 |
| 存储 | 32GB mSATA SSD |
| 网口 | 4×1000BASE-T |
| 电源 | 双冗余300W |

## 软件组件

| 组件 | 版本 | 用途 |
|------|------|------|
| Debian | 12 | 操作系统 |
| chrony | 4.3+ | NTP时间同步 |
| nginx | 1.24+ | Web服务器 |
| Prometheus | 2.47+ | 性能监控 |
| Alertmanager | 0.26+ | 告警管理 |

---

**项目状态**: 完成  
**最后更新**: 2026-04-29