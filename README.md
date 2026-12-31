# NTPS — 1U机架式NTP时钟服务器

## 项目概述

1U 机架式 NTP（Network Time Protocol）时钟服务器，提供高精度网络时间同步服务。
支持 GPS/PPS、PTP、外部 NTP 多种时间源，双节点 keepalived 高可用集群，
并具备 Prometheus 指标、告警、Web 管理界面与部署自检能力。
适用于数据中心、企业网络等需要精确时间同步的场景。

## 主要特性

- **多时间源**：GPS PPS（`/dev/pps0`）、PTP（SHM/PHC）、外部 NTP、本地时钟兜底
- **高可用集群**：双节点 keepalived + VIP 自动漂移（`allow` 白名单 + 集群专线隔离）
- **监控告警**：chrony exporter（textfile collector）→ Prometheus → Alertmanager，
  覆盖偏移/抖动/层级/同步状态/PPS 故障
- **Web 管理**：Nginx Basic Auth + REST API（写操作 Bearer Token），实时展示同步状态、
  PPS 基准、集群节点与系统资源
- **可扩展时间协议**：HTTP `/api/time`（已内置）、RFC 868 Time（xinetd 片段）、
  NTS、PTP Grandmaster 示例（见 `docs/protocol_options.md`）
- **安全与认证**：NTS（自签证书生成脚本）/ 对称密钥双方案、防火墙最小放行、
  API 仅监听 127.0.0.1
- **可运维**：配置预检、部署自检、定时备份（可选异地同步）、日志轮转、
  Grafana 仪表盘模板、PPS 故障排查指南

## 项目结构

```
NTPS/
├── docs/           # 技术文档
│   ├── hardware_design.md          # 硬件设计方案（初期构想）
│   ├── hardware_build_1u.md        # 1U 整机配置单（BOM/报价/接线/GNSS+PPS 装配）
│   ├── software_architecture.md    # 软件架构设计
│   ├── cluster_architecture.md     # 集群架构设计
│   ├── deployment_guide.md         # 部署指南
│   ├── operations_manual.md        # 运维手册
│   ├── chrony_auth_guide.md        # NTP 认证配置指南（对称密钥 / NTS）
│   ├── pps_troubleshooting.md      # PPS 故障排查指南
│   ├── protocol_options.md         # 其他时间协议扩展（HTTP / RFC 868 / PTP GM / hwtimestamp）
│   └── optimization_log.md         # 审查与优化记录
├── software/
│   ├── config/     # 配置文件（chrony/keepalived/nginx/prometheus/...）
│   ├── scripts/    # 运维脚本（初始化/监控/备份/校验/自检/证书）
│   └── web/        # Web 管理界面与 API
├── hardware/       # 硬件设计文件（预留）
└── firmware/       # 固件和启动配置（预留）
```

## 快速开始

### 软件环境

- Debian 12 (Bookworm)
- chrony 4.3+、Nginx、Keepalived
- Prometheus + Alertmanager（Debian 包名 `prometheus-alertmanager`）+ node_exporter
- Python 3 + Flask + gunicorn（Web API）

### 部署

```bash
# 1. 复制文件到服务器
mkdir -p /opt/ntp-server/{config,scripts,web}
cp software/config/* /opt/ntp-server/config/
cp -r software/config/node_exporter.service.d /opt/ntp-server/config/
cp -r software/config/xinetd.d /opt/ntp-server/config/
cp software/scripts/* /opt/ntp-server/scripts/
cp software/web/* /opt/ntp-server/web/
chmod +x /opt/ntp-server/scripts/*.sh

# 2. 一键初始化（依赖/chrony/网络/nginx/API/监控/日志/crontab 全自动）
/opt/ntp-server/scripts/ntp_init.sh
#    本地 GNSS/PPS 机型（NEO-M8T + FT232RL 接线，见 docs/hardware_build_1u.md）：
#    /opt/ntp-server/scripts/ntp_init.sh --gps

# 3. 部署后自检
/opt/ntp-server/scripts/selfcheck.sh      # 一站式验收（已自动调用 gnss_check.sh 做 GNSS 专项）
/opt/ntp-server/scripts/gnss_check.sh      # GNSS/PPS 专项（有 GPS 硬件时单独跑）
```

初始化脚本会自动生成 `/etc/ntp-api.env`（随机 API Token，权限 600）与补全
`/etc/nginx/.htpasswd` 提示（需手动 `htpasswd -c` 创建管理账户）。
详细步骤见 `docs/deployment_guide.md`。

### 集群部署

```bash
# 主节点
/opt/ntp-server/scripts/cluster_deploy.sh master
# 从节点
/opt/ntp-server/scripts/cluster_deploy.sh backup
# 查看集群状态
/opt/ntp-server/scripts/cluster_monitor.sh status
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
       │ (主节点)    │      │   故障检测   │      │  (从节点)    │
       │Stratum 1    │      └─────────────┘      │Stratum 2    │
       └─────────────┘                           └─────────────┘
              │                                          │
              └───────────────────┬──────────────────────┘
                                  ▼
                          ┌─────────────┐
                          │  集群同步链路 │
                          │  10.0.0.0/24│
                          └─────────────┘
```

## 故障转移流程

1. **故障检测**：Keepalived 用 `check_ntp.sh` 定期检查 NTP 服务状态
2. **VIP 漂移**：主节点故障时 VIP 自动漂移到从节点
3. **服务接管**：从节点成为新的主节点继续提供 NTP 服务
4. **告警通知**：`notify_cluster.sh` 发送状态切换通知
5. **自动恢复**：原主节点恢复后按优先级回切或保持主从

## 文档索引

| 想做什么 | 看哪里 |
|----------|--------|
| 采购 / 装一台 1U 整机（GNSS+PPS） | `docs/hardware_build_1u.md`、`scripts/gnss_check.sh` |
| 安装部署 / 自检 | `docs/deployment_guide.md`、`scripts/selfcheck.sh` |
| 修改 chrony 配置前预检 | `scripts/validate_config.sh <conf> --strict` |
| 配置 NTP 认证 / NTS 证书 | `docs/chrony_auth_guide.md`、`scripts/generate_nts_certs.sh` |
| PPS 没信号 / 告警排查 | `docs/pps_troubleshooting.md` |
| 扩展 HTTP / RFC 868 / PTP 等其他时间协议 | `docs/protocol_options.md` |
| 集群架构与切换 | `docs/cluster_architecture.md` |
| 日常运维 / 故障处理 | `docs/operations_manual.md` |
| 历史优化记录 | `docs/optimization_log.md` |

---

**版本**: v1.2
**状态**: 可用（单机 + 双节点集群）
**集群支持**: 双节点高可用
