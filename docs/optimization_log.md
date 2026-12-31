# MyNTP 项目优化记录

**日期**: 2026-12-31
**范围**: 对 `D:/Git/MyNTP` 全项目审查后的修复与优化

---

## 一、已修复（本次）

### 1. chrony 配置（`software/config/chrony.conf` 等）
- **移除 `deny all`**：chrony 默认即拒绝所有客户端（白名单语义），`deny all` 多余且易误导。三个 chrony 配置统一清理。
- **移除 `pool.ntp.org`**：轮询池 DNS 多地址轮询导致源不稳定，单机配置中已移除。
- 补充 `local stratum` 语义注释（有上游时按上游层级，失联时降级）。

### 2. 偏移量阈值单位错误（严重，已修复）
`chronyc tracking` 的 `Offset`/`Jitter` 输出单位是**秒**，但以下脚本按**毫秒**比较，导致阈值形同虚设（偏移 50 秒也不会告警）：
- `scripts/check_ntp.sh`：`> 100` → `> 0.1`（100ms），并取绝对值（chrony 输出带正负号）
- `scripts/ntp_monitor.sh`：`MAX_OFFSET=100ms` → `0.1s`、`MAX_JITTER=50ms` → `0.05s`，取绝对值
- `scripts/cluster_monitor.sh`：`< 100` → `< 0.1`，取绝对值

### 3. Web 界面全部改为真实数据（`software/web/index.html`）
原界面所有指标均为 `Math.random()` 模拟数据（偏移量、CPU、集群角色、健康状态全是随机的），操作按钮只弹 `alert`。已重写：
- 全部指标改为调用 `/api/*` 真实接口（NTP 状态、系统资源、客户端数、时间源表、集群状态、节点表）
- 「立即同步」「重启服务」按钮改为真实调用 `POST /api/ntp/sync`、`POST /api/ntp/restart`，带加载/成功/失败反馈
- 同步状态判定：偏移 < 1s 且层级 ≤ 8 显示「已同步」
- 每 5 秒轮询刷新

### 4. API 后端（`software/web/api.py`）
- **新增 Bearer Token 认证**：写操作接口（sync/restart）需 `Authorization: Bearer $NTP_API_TOKEN`（环境变量注入），未配置 token 时写接口返回 503 拒绝服务；只读接口不受影响。
- **修复集群角色判断**：原逻辑靠 `/var/run/ntp-master` 文件（项目中无任何代码创建该文件，永远误判为 backup）。改为：本机是否持有 VIP → keepalived journal 最近状态事件。
- **修复集群节点列表**：原硬编码两节点恒为 online。改为 ping 探测 + `chronyc -h <节点> tracking` 查询远端同步状态。
- **修复 system/info 解析**：原用 `top -bn1` 按固定列切分（版本间列格式不同极易崩）。改为 `/proc/stat` 两次采样算 CPU、`/proc/meminfo` 算内存、`shutil.disk_usage` 算磁盘、`/proc/uptime` 算运行时间。
- **新增 `/api/alerts`**：接收 Alertmanager webhook 并落盘 `/var/log/ntp-alerts.log`（alertmanager.yml 原本就指向该地址但后端没有此路由）。
- **chronyc 输出解析加固**：改用「冒号分割键值」通用解析，兼容不同 chrony 版本输出格式。
- 监听地址 `0.0.0.0` → `127.0.0.1`（由 nginx 反代，不直接暴露）。

### 5. 防火墙（`software/config/iptables.rules`）
- 移除 `TCP 123` 放行（NTP 只用 UDP，TCP 123 无用途）。
- **监控端口收紧**：Prometheus 9090 / Node Exporter 9100 从全网开放改为仅允许监控网段 `192.168.1.0/24`。
- 补充集群同步链路（10.0.0.0/24）的 NTP/ICMP 放行规则。

### 6. Alertmanager（`software/config/alertmanager.yml`）
- 移除明文示例密码 `password`，改为环境变量占位符 + `require_tls: true`。

### 7. 初始化脚本（`software/scripts/ntp_init.sh`）
- **修复 nginx.conf 缺失导致脚本中断**：`set -e` 下 `cp` 不存在的 `config/nginx.conf` 会直接退出。已加存在性检查。**并新增 `config/nginx.conf`**（静态页 + `/api/` 反代 127.0.0.1:5000），补上项目缺失的关键文件。

### 8. Crontab（`software/config/crontab.conf`）
- 移除每日 `hwclock -w`：chrony 已配置 `rtcsync` 自动同步 RTC，手动任务多余。
- 日志清理任务收紧：`*.log` 7 天删除 → 仅删轮转产物（`*.log.N`、`*.gz`），避免误删活动日志。
- 每周升级改为仅安全更新 + 保留旧配置（`--with-new-pkgs` + confdef/confold），避免无人值守大版本升级破坏服务。

### 9. Prometheus（`software/config/prometheus.yml`）
- 为 `ntp` job 补充说明：node_exporter 不输出 `ntp_*` 指标，需 textfile collector 或独立 chrony exporter 配合（原配置指向 9100 但实际采不到 NTP 指标，告警规则 `ntp_offset > 100` 永远不会触发）。

---

## 二、待办（已全部完成，2026-12-31）

| 项 | 状态 | 落地方式 |
|----|------|----------|
| **NTP 认证** | ✅ 已完成 | 新增 `docs/chrony_auth_guide.md`（对称密钥 + NTS 两方案）与 `config/chrony.keys.example`；实际启用时按指南操作 |
| **Keepalived VRRP 认证** | ✅ 已完成 | keepalived 2.x + VRRPv3 已移除认证机制，旧 PASS 块被静默忽略；主从配置已移除明文密码块，改为集群专线/VLAN 隔离 + 可选 unicast_peer 单播说明 |
| **GPS/PPS 设备** | ✅ 已完成 | `deployment_guide.md` 补充 pps-tools 安装、`/dev/pps0` 检查、`ppstest` 验证、GPIO/串口 PPS 使能差异 |
| **chrony exporter** | ✅ 已完成 | 新增 `scripts/chrony_exporter.sh`（textfile collector），crontab 每分钟采集，告警规则指标对齐（秒） |
| **Web 登录** | ✅ 已完成 | nginx Basic Auth（API 路径豁免，写操作由 Bearer Token 保护），部署指南补充配置说明 |
| **`ipv6.conf`** | ✅ 已完成 | 拆分为 sysctl / chrony 片段 / ip6tables 三段规范格式，各自标注部署方式 |
| **`bonding.conf` 与 `interfaces` 冲突** | ✅ 已完成 | 两文件头部互斥标注 + 切换步骤（含 keepalived 接口同步调整提醒） |
| **备份异地化** | ✅ 已完成 | `ntp_backup.sh` 新增可选 rsync 异地同步（`OFFSITE_DEST`/`OFFSITE_SSH_KEY` 环境变量，默认禁用） |

---

## 三、后续增强（2026-12-31 第二轮）

| 项 | 落地方式 |
|----|----------|
| **PPS 故障排查文档** | 新增 `docs/pps_troubleshooting.md`（信号链、决策树、四层排查、故障速查表、恢复清单）；部署指南交叉引用 |
| **chrony 配置预检** | 新增 `scripts/validate_config.sh`（`chronyd -t` + 权限/引用路径/语义检查，支持 `--strict`），接入 `ntp_init.sh` |
| **Web PPS 卡片** | `api.py` 新增 `/api/pps/status`，`index.html` 新增 PPS 状态卡片；同步修复写操作按钮未带 Bearer Token 导致 401 的问题 |
| **NTS 自签证书脚本** | 新增 `scripts/generate_nts_certs.sh`（内部 CA + 服务器证书含 SAN，权限按 chrony 用户设置），认证指南与部署指南补充用法 |
| **PPS 判据 bug 修复** | `ppstest` 实际输出 `assert ... sequence:`，不含 `pulse`；修正 `ntp_monitor.sh`、`chrony_exporter.sh` 及文档，统一 `ntp_pps_available` 取值说明（0/1/2） |
| **其他修复** | `ntp_init.sh` 误将 `/etc/nginx/.htpasswd` 当目录创建；`nginx.conf` 头部注释同步修正 |

---

## 四、验证

- `python -m py_compile software/web/api.py` ✅
- `bash -n` 全部脚本 ✅
- `node --check` 前端 JS ✅
- `yaml.safe_load` 全部 YAML 配置 ✅
- `generate_nts_certs.sh` 实测：证书链 `openssl verify` OK、SAN 含 DNS + IP ✅
- `validate_config.sh` 正反例测试通过 ✅
- 新 `nginx.conf` 为模板文件，需在目标机 `nginx -t` 验证

---

**记录版本**: v1.0