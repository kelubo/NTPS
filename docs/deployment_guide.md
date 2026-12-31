# NTP时钟服务器 - 部署指南

## 1. 硬件部署

### 1.1 设备安装

1. **机架安装**
   - 将1U机箱安装到标准19英寸机架中
   - 确保设备水平放置，使用机架螺丝固定

2. **连接电源线**
   - 连接双冗余电源到不同的PDU（电源分配单元）
   - 确保电源线连接牢固

3. **连接网络**
   - ETH0 (主NTP网口): 连接到主网络交换机
   - ETH1 (备用网口): 连接到备用网络（可选）
   - ETH2 (管理网口): 连接到管理网络
   - ETH3 (BMC网口): 连接到带外管理网络

4. **连接GPS天线**
   - 将GPS天线安装到室外或信号良好的位置
   - 使用RG-58同轴电缆连接到GPS模块

### 1.2 硬件检查清单

| 项目 | 检查内容 | 状态 |
|------|----------|------|
| 机箱 | 固定牢固，无松动 | □ |
| 电源 | 双电源已连接，LED指示灯正常 | □ |
| 网络 | 所有网口已连接，链路指示灯正常 | □ |
| GPS天线 | 天线已安装，信号正常 | □ |
| 风扇 | 风扇运转正常，无异常噪音 | □ |

---

## 2. 软件部署

### 2.1 系统安装

1. **安装Debian Linux**
   - 使用Debian 12 (Bookworm) 安装镜像
   - 选择最小化安装
   - 设置root密码

2. **配置网络**
   - 配置IP地址: 参考 `software/config/interfaces`
   - 设置DNS服务器

3. **安装依赖包**
   ```bash
   apt-get update && apt-get upgrade -y
   apt-get install -y chrony nginx prometheus prometheus-node-exporter alertmanager rsyslog
   ```

### 2.2 部署NTP服务器

1. **创建目录结构**
   ```bash
   mkdir -p /opt/ntp-server/{config,scripts,web}
   ```

2. **复制配置文件**
   ```bash
   cp /path/to/ntp-server/config/* /opt/ntp-server/config/
   cp /path/to/ntp-server/scripts/* /opt/ntp-server/scripts/
   cp /path/to/ntp-server/web/* /opt/ntp-server/web/
   ```

3. **设置权限**
   ```bash
   chmod +x /opt/ntp-server/scripts/*.sh
   chown -R www-data:www-data /opt/ntp-server/web
   ```

4. **运行初始化脚本**
   ```bash
   /opt/ntp-server/scripts/ntp_init.sh
   ```
   初始化脚本会依次完成：安装依赖包 → 配置 chrony（含 `validate_config.sh` 预检）→ 网络与防火墙
   → nginx 与 Web 界面 → **API 服务（ntp-api，自动生成 `/etc/ntp-api.env` Token）** → 监控
   （Prometheus/Alertmanager/node_exporter drop-in/告警规则）→ 日志轮转 → **root crontab**
   （旧 crontab 自动备份到 `/var/backups/root-crontab-*.bak`）。

   > 手动改配置后建议先跑一遍预检再 `systemctl restart chronyd`：
   > ```bash
   > /opt/ntp-server/scripts/validate_config.sh /etc/chrony/chrony.conf --strict
   > ```

   > **本地 GNSS/PPS 机型（1U 整机，NEO-M8T + FT232RL 接线）**：硬件配置、采购清单与接线见
   > `docs/hardware_build_1u.md`；初始化时加 `--gps` 参数，脚本会额外安装 gpsd、udev 稳定名
   > `/dev/ttyGNSS`、`pps-ldisc.service` 并改用 `config/chrony_gps.conf`：
   > ```bash
   > /opt/ntp-server/scripts/ntp_init.sh --gps
   > /opt/ntp-server/scripts/gnss_check.sh     # GNSS/PPS 专项验收
   > ```

### 2.3 配置验证

1. **检查NTP服务状态**
   ```bash
   chronyc tracking
   chronyc sources
   ```

2. **检查网络配置**
   ```bash
   ip addr show
   ping ntp.ntsc.ac.cn
   ```

3. **配置Web管理界面**
   - 访问: http://<服务器IP>
   - 首次访问需输入 Basic Auth 账户（部署时通过 `htpasswd` 创建，见 `config/nginx.conf` 头部说明）
   - 确认时间显示正常

4. **配置 API Token（写操作保护）**
   - Web 界面的「立即同步」「重启服务」按钮调用写操作 API，需要 Bearer Token
   - 初始化脚本会自动生成随机 Token 并写入 `/etc/ntp-api.env`（权限 600），
     由 `config/api.service`（systemd `EnvironmentFile`）注入，不出现于进程命令行
   - 查看 Token：`cat /etc/ntp-api.env`，在 Web 界面「系统操作」区的 Token 输入框填写
   - 未设置 Token 时写操作接口返回 503（只读接口不受影响）

5. **配置内网客户端同步**
   - 使用 `config/client_chrony.conf.example` 模板：客户端指向 NTPS VIP（192.168.1.200），
     主从故障切换时客户端无感知；并配置节点直连 IP 作为兜底
   - 验证：客户端执行 `chronyc sources` 确认同步到 VIP 源

6. **运行部署自检**
   ```bash
   /opt/ntp-server/scripts/selfcheck.sh
   ```
   一次性检查服务状态、端口监听、chrony 同步、PPS、指标采集链路、API/Web、
   crontab 与 Token 权限，输出 PASS/WARN/FAIL 汇总；全部通过（无 FAIL）即部署完成。

---

## 3. 初始配置

### 3.1 时间源配置

1. **配置GPS时间源（PPS）**
   - 确保GPS模块已正确识别（`dmesg | grep -i gps`、`ls /dev/ttyUSB*` 或 `ls /dev/serial0`）
   - 安装 PPS 支持工具：
     ```bash
     apt-get install -y pps-tools linux-image-$(uname -r)
     ```
   - 使能 PPS 设备（x86 平台通常通过 GPIO/串口 PPS 引脚，需确认硬件接线）：
     ```bash
     # 检查 pps_led 或 pps-gpio 设备树/模块是否加载
     ls /dev/pps*        # 应出现 /dev/pps0
     modprobe pps-ldisc  # 如使用串口 DCD 信号作 PPS
     ```
   - 验证 PPS 信号：
     ```bash
     ppstest /dev/pps0
     # 正常应持续输出 "source 0 - assert <epoch>, sequence: <n>" 行，每秒递增
     ```
   - 若使用 GPIO PPS，需在 `/boot/firmware/config.txt`（树莓派类）或设备树中配置 `pps-gpio`；
     x86 平台参考主板文档将 PPS 信号接入 GPIO 并加载 `pps-gpio` 模块。
   - 注意：PPS 只提供整秒边沿，需同时配置时间码源（NMEA/gpsd SHM 或 PTP）才能锁定绝对时刻。
   - PPS 出现告警或脉冲异常时，按 `docs/pps_troubleshooting.md` 的决策树逐层排查。

2. **配置PTP时间源（可选）**
   - 确认 PTP 硬件卡驱动已加载，SHM 段可用（`ipcs -m` 查看）
   - chrony 配置中 `refclock SHM 0` 对应 PTP 守护进程（如 ptpd）创建的共享内存段

3. **配置外部NTP服务器**
   - 编辑 `/etc/chrony/chrony.conf`
   - 添加备用NTP服务器（默认已含 ntsc/aliyun/windows）

### 3.2 网络安全配置

1. **配置防火墙**
   ```bash
   iptables-restore < /etc/iptables/rules.v4
   systemctl enable netfilter-persistent
   ```

2. **配置SSH访问**
   - 限制SSH访问IP范围
   - 禁用密码登录，使用密钥认证

3. **启用 NTS 认证（可选，暴露不可信网络时使用）**
   - 执行 `/opt/ntp-server/scripts/generate_nts_certs.sh <域名或IP[,域名或IP...]>` 一键生成内部 CA 与服务器证书
   - 放行 TCP 4460，并按 `docs/chrony_auth_guide.md` §3 配置服务端与客户端

### 3.3 告警配置

0. **确认指标采集链路（初始化脚本已自动完成）**
   - `config/node_exporter.service.d/textfile.conf` 以 systemd drop-in 开启
     `--collector.textfile.directory=/var/lib/node_exporter/textfile`，否则 `chrony_exporter.sh`
     写入的 `chrony.prom` 不会被采集，NTP 告警不会触发
   - `alert_rules.yml` 安装到 `/etc/prometheus/rules/ntp_alerts.yml`（prometheus.yml 的 rule_files 指向该目录）
   - 验证：`curl -s localhost:9100/metrics | grep -E 'ntp_(offset|stratum|pps)'`

1. **配置邮件告警**
   - 编辑 `/etc/alertmanager/alertmanager.yml`
   - 设置SMTP服务器和收件人邮箱

2. **配置SNMP告警（可选）**
   - 安装snmpd
   - 配置SNMP traps

3. **导入 Grafana 仪表盘（可选）**
   - 将 `software/config/grafana_ntp_dashboard.json` 通过 Grafana「Dashboards → Import」导入
   - 导入时选择 Prometheus 数据源（模板变量 `DS_PROMETHEUS`）
   - 面板含：同步状态/Stratum/偏移/抖动/PPS 状态大数卡，偏移与抖动趋势，
     PPS 状态时间线，CPU/内存/磁盘/网络流量

### 3.4 其他时间协议（可选）

NTPS 默认只提供 NTP（UDP 123）；按需可扩展以下协议，原理与选型见 `docs/protocol_options.md`：

1. **HTTP 时间接口（默认已开）**——`GET /api/time` 返回 epoch + ISO8601 UTC（沿用 nginx `/api/` 反代，无需额外配置）
   ```bash
   curl -s http://<服务器IP>/api/time
   ```
   精度受 HTTP 往返影响，只适合脚本/IoT 粗同步，不能替代 NTP。

2. **RFC 868 Time（rdate 老设备，默认关闭）**
   ```bash
   apt-get install -y xinetd
   cp /opt/ntp-server/config/xinetd.d/time-stream /etc/xinetd.d/time-stream
   sed -i 's/disable *= *yes/disable = no/' /etc/xinetd.d/time-stream
   systemctl enable --now xinetd
   ```
   并在 `iptables.rules` 取消注释 37 端口规则（仅对需要的网段放行）。
   验证：客户端 `rdate -p <服务器IP>`。注意 1 秒精度、明文无认证、阶跃校时。

3. **NTS（TCP 4460）**——见 §3.2 第 3 条与 `docs/chrony_auth_guide.md`。

4. **PTP Grandmaster（可选，需硬件）**——网卡需支持硬件时间戳（`ethtool -T eth0`），
   交换机需支持 PTP（TC/BC）或直连；配置见 `config/ptp4l.conf.example` 与
   `docs/protocol_options.md` §6。当前 chrony 里的 PTP 是输入时间源，对外提供 PTP 需 linuxptp。

5. **硬件时间戳 hwtimestamp（可选）**——`chrony.conf` 已留注释行，网卡支持时启用可提升精度。

---

## 4. 测试验证

### 4.1 功能测试

1. **NTP客户端测试**
   ```bash
   # 在客户端执行
   ntpdate -q <NTP服务器IP>
   ```

2. **时间精度测试**
   ```bash
   # 检查时间同步精度
   chronyc tracking
   ```

3. **故障转移测试**
   - 断开主网口，验证备用网口是否正常工作
   - 断开GPS天线，验证NTP服务器自动切换到备用时间源

### 4.2 性能测试

| 测试项 | 目标值 | 实际值 |
|--------|--------|--------|
| NTP偏移量 | < 10ms | |
| NTP抖动 | < 5ms | |
| 客户端连接数 | > 1000 | |
| 响应时间 | < 100ms | |

---

## 5. 开机启动配置

### 5.1 服务自启配置

```bash
# 启用chrony服务
systemctl enable chronyd

# 启用nginx服务
systemctl enable nginx

# 启用监控服务
systemctl enable prometheus
systemctl enable prometheus-alertmanager
systemctl enable prometheus-node-exporter

# 启用 API 服务与定时任务
systemctl enable ntp-api
systemctl enable cron

# 启用日志服务
systemctl enable rsyslog
```

### 5.2 Crontab配置

```bash
# 初始化脚本已自动安装；如需手动重装：
crontab -l > /var/backups/root-crontab-$(date +%F).bak   # 先备份
crontab /opt/ntp-server/config/crontab.conf
```

---

**文档版本**: v1.0  
**创建日期**: 2026-04-29