# 1U机架式NTP时钟服务器

## 项目概述

本项目实现一个1U机架式NTP（Network Time Protocol）时钟服务器，提供高精度网络时间同步服务。设备采用工业级硬件设计，支持GPS/PTP/本地时钟等多种时间源，适用于数据中心、企业网络等需要精确时间同步的场景。

## 主要特性

- **1U机架式设计**：标准19英寸机架安装
- **多时间源支持**：GPS、PTP、NTP、本地RTC
- **高精度时间同步**：亚毫秒级时间精度
- **冗余网络**：双千兆以太网端口
- **远程管理**：Web管理界面 + CLI控制台
- **告警监控**：SNMP/Trap告警通知
- **集群支持**：双节点高可用集群（主从模式/双活模式）
- **故障转移**：自动VIP漂移，秒级故障切换

## 项目结构

```
NTP/
├── docs/           # 技术文档
│   ├── hardware_design.md          # 硬件设计方案
│   ├── software_architecture.md    # 软件架构设计
│   ├── cluster_architecture.md     # 集群架构设计
│   ├── deployment_guide.md         # 部署指南
│   └── operations_manual.md        # 运维手册
├── software/       # 软件配置和源码
│   ├── config/     # 配置文件
│   ├── scripts/    # 运维脚本
│   └── web/        # Web管理界面
├── hardware/       # 硬件设计文件
├── firmware/       # 固件和启动配置
└── tools/          # 运维工具脚本
```

## 快速开始

### 硬件要求

- 1U机架式机箱
- x86架构主板（Intel Atom/Celeron）
- GPS/PTP时间卡（可选）
- 4×千兆以太网（支持集群同步）
- 双冗余电源

### 软件环境

- Debian 12 Linux
- chrony 4.3+
- Keepalived（集群高可用）
- Nginx（Web管理）
- Prometheus + Alertmanager（监控告警）

### 集群部署

```bash
# 在主节点执行
/opt/ntp-server/scripts/cluster_deploy.sh master

# 在从节点执行
/opt/ntp-server/scripts/cluster_deploy.sh backup
```

### 集群验证

```bash
# 查看集群状态
/opt/ntp-server/scripts/cluster_monitor.sh status

# 检查VIP状态
ip addr show eth0 | grep inet

# 检查NTP同步
chronyc tracking
```

## 集群架构

```
                     ┌─────────────────────────────────┐
                     │         客户端网络              │
                     └───────────────┬─────────────────┘
                                     │
                                     ▼
                              ┌───────────┐
                              │   VIP     │
                              │192.168.1.200│
                              └──────┬──────┘
                                     │
              ┌──────────────────────┼──────────────────────┐
              │                      │                      │
              ▼                      ▼                      ▼
       ┌─────────────┐      ┌─────────────┐      ┌─────────────┐
       │  NTP节点A   │──────│  Keepalived │──────│  NTP节点B   │
       │ (主节点)    │      │   故障检测   │      │  (从节点)   │
       │Stratum 1    │      └─────────────┘      │Stratum 2    │
       └─────────────┘                           └─────────────┘
              │                                          │
              └───────────────────┬──────────────────────┘
                                  │
                                  ▼
                          ┌─────────────┐
                          │  集群同步链路 │
                          │  10.0.0.0/24│
                          └─────────────┘
```

## 故障转移流程

1. **故障检测**：Keepalived定期检查NTP服务状态
2. **VIP漂移**：主节点故障时，VIP自动漂移到从节点
3. **服务接管**：从节点成为新的主节点，继续提供NTP服务
4. **告警通知**：通过邮件/SNMP发送故障告警
5. **自动恢复**：原主节点恢复后，可配置自动回切或手动切换

---

**版本**: v1.1  
**状态**: 开发中  
**集群支持**: 双节点高可用