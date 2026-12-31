# NTPS 时钟服务器 - 项目结构总览

## 项目目录结构

```
NTPS/
├── README.md                    # 项目说明与快速开始
├── PROJECT_STRUCTURE.md         # 项目结构总览（本文件）
├── docs/                        # 技术文档
│   ├── hardware_design.md       # 硬件设计方案（初期构想）
│   ├── hardware_build_1u.md     # 1U 整机配置单（BOM/报价/接线/GNSS+PPS 装配）
│   ├── software_architecture.md # 软件架构设计
│   ├── cluster_architecture.md  # 集群架构设计
│   ├── deployment_guide.md      # 部署指南
│   ├── operations_manual.md     # 运维手册
│   ├── chrony_auth_guide.md     # NTP 认证配置指南（对称密钥 / NTS）
│   ├── pps_troubleshooting.md   # PPS 故障排查指南
│   ├── protocol_options.md      # 其他时间协议扩展（HTTP/RFC 868/PTP GM/hwtimestamp）
│   └── optimization_log.md      # 审查与优化记录
├── software/
│   ├── config/                  # 配置文件
│   │   ├── chrony.conf                     # chrony 单机配置
│   │   ├── chrony_gps.conf                 # chrony 单机 + 本地 GNSS/PPS 时源配置
│   │   ├── chrony_cluster_master.conf      # 集群主节点 chrony 配置
│   │   ├── chrony_cluster_backup.conf      # 集群从节点 chrony 配置
│   │   ├── chrony.keys.example             # NTP 对称密钥文件示例
│   │   ├── client_chrony.conf.example      # 内网客户端同步配置模板
│   │   ├── gpsd_default                    # gpsd 配置模板（DEVICES=/dev/ttyGNSS）
│   │   ├── 99-gnss.rules                   # udev 稳定命名 FT232RL -> /dev/ttyGNSS
│   │   ├── pps-ldisc.service               # 开机 ldattach 18（DCD -> /dev/pps0）
│   │   ├── keepalived_master.conf          # Keepalived 主节点配置
│   │   ├── keepalived_backup.conf          # Keepalived 从节点配置
│   │   ├── interfaces                      # 网络接口配置（默认方案）
│   │   ├── bonding.conf                    # 网卡绑定配置（可选，与 interfaces 互斥）
│   │   ├── ipv6.conf                       # IPv6 配置（sysctl/chrony/ip6tables 片段）
│   │   ├── iptables.rules                  # 防火墙规则
│   │   ├── nginx.conf                      # Nginx 站点配置（Basic Auth + API 反代）
│   │   ├── api.service                     # ntp-api systemd unit（gunicorn）
│   │   ├── node_exporter.service.d/
│   │   │   └── textfile.conf               # node_exporter textfile collector drop-in
│   │   ├── xinetd.d/
│   │   │   ├── time-stream                 # RFC 868 Time TCP 37（rdate，可选）
│   │   │   └── time-dgram                  # RFC 868 Time UDP 37（可选）
│   │   ├── ptp4l.conf.example              # linuxptp PTP Grandmaster 配置示例
│   │   ├── prometheus.yml                  # Prometheus 配置
│   │   ├── alert_rules.yml                 # 告警规则
│   │   ├── alertmanager.yml                # Alertmanager 配置
│   │   ├── grafana_ntp_dashboard.json      # Grafana 仪表盘模板
│   │   ├── snmpd.conf                      # SNMP 配置
│   │   ├── logrotate.conf                  # 日志轮转配置
│   │   └── crontab.conf                    # 定时任务配置
│   ├── scripts/                 # 运维脚本
│   │   ├── ntp_init.sh                     # 一键初始化部署（--gps 启用 GNSS/PPS 时源）
│   │   ├── selfcheck.sh                    # 部署后自检（PASS/WARN/FAIL）
│   │   ├── gnss_check.sh                   # GNSS/PPS 授时链路专项检查
│   │   ├── validate_config.sh              # chrony 配置预检
│   │   ├── chrony_exporter.sh              # chrony 指标采集（textfile collector）
│   │   ├── ntp_monitor.sh                  # NTP 状态监控（含 PPS 检查）
│   │   ├── check_ntp.sh                    # NTP 健康检查（keepalived 用）
│   │   ├── ntp_backup.sh                   # 配置备份（可选 rsync 异地）
│   │   ├── cluster_deploy.sh               # 集群部署
│   │   ├── cluster_monitor.sh              # 集群监控
│   │   ├── notify_cluster.sh               # 集群状态切换通知
│   │   ├── generate_nts_certs.sh           # NTS 自签证书生成（CA + 服务器证书）
│   │   ├── time_tracking.py                # 时间溯源工具
│   │   └── config_manager.py               # 配置管理工具
│   └── web/                     # Web 管理界面
│       ├── index.html                      # 管理界面（真实 API 数据）
│       └── api.py                          # RESTful API（Flask）
├── hardware/                    # 硬件设计文件（预留）
└── firmware/                    # 固件文件（预留）
```

## 关键流程一览

| 流程 | 入口 | 说明 |
|------|------|------|
| 首次部署 | `scripts/ntp_init.sh` | 安装依赖/配置 chrony/网络/防火墙/nginx/API/监控/crontab |
| GNSS 机型部署 | `scripts/ntp_init.sh --gps` | 装 gpsd + udev 命名 + pps-ldisc + chrony_gps.conf |
| 部署验收 | `scripts/selfcheck.sh`、`scripts/gnss_check.sh` | 整机 / GNSS-PPS 链路，FAIL 返回 1 |
| 改配置后验证 | `scripts/validate_config.sh <conf> --strict` | `chronyd -t` + 静态检查 |
| 指标采集 | `crontab` → `chrony_exporter.sh` → `/var/lib/node_exporter/textfile/chrony.prom` | 需 drop-in 开启 textfile 目录 |
| 告警 | `alert_rules.yml` → Prometheus → Alertmanager → `/api/alerts` | 规则安装到 `/etc/prometheus/rules/` |
| Web 管理 | `nginx (Basic Auth)` → `/api/` → `ntp-api` (127.0.0.1:5000) | 写操作需 Bearer Token |
| 集群高可用 | `cluster_deploy.sh` + keepalived | VIP 192.168.1.200，主从切换 |
| NTS 证书 | `scripts/generate_nts_certs.sh <域名/IP>` | 内部 CA + 服务器证书（含 SAN） |
| HTTP 时间接口 | `GET /api/time` | epoch + ISO8601 UTC（nginx `/api/` 反代） |

## 硬件规格（实际落地：见 `docs/hardware_build_1u.md`）

| 规格 | 参数 |
|------|------|
| 外形 | 1U 上架工控机（无风扇） |
| CPU | Intel N100 / J6412（低功耗 6W TDP） |
| 内存/存储 | 8GB SO-DIMM / 128GB M.2 SSD |
| 网口 | 2×Intel i226-V 2.5G（支持硬件时间戳）+ 2×RS232 |
| 时源 | u-blox NEO-M8T 授时模块（1PPS + NMEA）+ 可选 GPSDO（OCXO） |
| 天线 | GNSS 蘑菇头有源天线 + 30m 低损馈线 + 同轴避雷器 |
| 功耗 | 整机 8–15W |

## 软件组件

| 组件 | 版本 | 用途 |
|------|------|------|
| Debian | 12 (Bookworm) | 操作系统 |
| chrony | 4.3+ | NTP 时间同步 |
| nginx | 1.22+ | Web 服务器 |
| Prometheus | 2.42+ | 指标监控 |
| Alertmanager | 0.25+ | 告警管理（Debian 包名 `prometheus-alertmanager`） |
| node_exporter | 1.5+ | 主机与 textfile 指标 |
| Python3 + Flask + gunicorn | — | Web API |

---

**最后更新**: 2026-12-31
