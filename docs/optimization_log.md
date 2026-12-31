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

## 二、待办（需要决策/硬件，未动）

| 项 | 说明 | 建议 |
|----|------|------|
| **NTP 认证** | chrony 未配置认证，内网时间源可被伪造 | 评估启用 NTS 或对称密钥（`keyfile`），客户端侧配合 |
| **Keepalived VRRP 认证** | `auth_type PASS` 已弃用且明文 | 升级 keepalived 后改用 VRRP 原生认证或网络层隔离 |
| **GPS/PPS 设备** | `/dev/pps0` 依赖 pps-tools + 硬件接线，文档未写使能步骤 | 在部署指南补充 `dtoverlay`/`ppsgen` 配置步骤 |
| **chrony exporter** | 告警规则依赖 `ntp_*` 指标但无采集器 | 部署 `chrony_exporter` 或 node_exporter textfile 脚本 |
| **Web 登录** | 管理界面无登录，仅 API 写操作有 token | 如需对外暴露建议加 nginx basic auth 或 SSO |
| **`ipv6.conf`** | 内容与 chrony/防火墙配置混写，非标准格式 | 拆分为独立文档或并入对应配置 |
| **`bonding.conf` 与 `interfaces` 冲突** | 两者都定义 eth0/eth2，用途重叠 | 明确二选一（bonding 或独立网口），删除冗余 |
| **备份异地化** | `ntp_backup.sh` 只备份到本地 `/backup` | 评估 rsync 到异地/对象存储 |

---

## 三、验证

- `python -m py_compile software/web/api.py` ✅
- `bash -n` 全部修改脚本 ✅
- `yaml.safe_load` 全部 YAML 配置 ✅
- 新 `nginx.conf` 为模板文件，需在目标机 `nginx -t` 验证

---

**记录版本**: v1.0