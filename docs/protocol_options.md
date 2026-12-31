# NTPS 其他时间协议扩展指南

> 版本: v1.2　日期: 2026-12-31

NTPS 默认对外只提供 **NTP（UDP 123）**、**Web/API（TCP 80）**，按需可扩展
**NTS**、**HTTP 时间接口**、**RFC 868 Time** 与 **PTP Grandmaster**。
本文说明每种协议在本项目中的启用方式、验证方法与限制。

---

## 1. 一览

| 协议 | 端口 | 精度 | 现状 | 建议 |
|------|------|------|------|------|
| NTPv4/SNTP | UDP 123 | 毫秒~微秒 | 默认提供（chrony） | — |
| NTS（RFC 8915） | TCP 4460 + UDP 123 | 同 NTP | 需证书，指南与脚本现成 | **推荐，跨不可信网络必开** |
| HTTP 时间接口 | TCP 80 | 秒~百毫秒 | **已提供** `/api/time` | 脚本/IoT 粗同步 |
| RFC 868 Time（rdate） | TCP/UDP 37 | 1 秒 | 配置片段已备，默认关闭 | 内网有老设备才开 |
| NTP 广播 | UDP 123 | 较差、无认证 | chrony `broadcast` 指令 | 不推荐主方案 |
| hwtimestamp | UDP 123 | 亚微秒（对端也要支持） | chrony 指令（注释） | 网卡支持时值得开 |
| PTP Grandmaster | UDP 319/320 或 L2 | 亚微秒（需硬件） | 示例 `config/ptp4l.conf.example` | 有硬件条件才做 |
| RFC 867 Daytime | TCP/UDP 13 | 秒 | 不提供 | 不建议 |
| SyncE / Roughtime | — | — | 不提供 | 当前不需要 |

---

## 2. HTTP 时间接口（已内置于 API）

`software/web/api.py` 新增 `GET /api/time`，经 nginx `/api/` 反代对外：

```json
{
  "epoch": 1798796621.123456,
  "iso8601": "2026-12-31T09:43:41.123456Z",
  "timezone": "UTC"
}
```

- 响应头 `Cache-Control: no-store`，避免中间缓存
- 精度受 HTTP 往返与应用延迟影响，**只用于粗同步/对时校验**，不能替代 NTP
- 验证：`curl -s http://<服务器IP>/api/time`
- 部署无需额外配置（沿用现有 nginx + ntp-api）；`selfcheck.sh` 会自动检查

---

## 3. RFC 868 Time Protocol（TCP/UDP 37，`rdate` 客户端）

用于只能 `rdate` 的老设备、嵌入式系统。**1 秒精度、明文无认证、阶跃式校时**，
只在内网对需要的网段开放。

### 3.1 启用步骤

```bash
apt-get install -y xinetd
cp /opt/ntp-server/config/xinetd.d/time-stream /etc/xinetd.d/time-stream
# 可选：客户端只支持 UDP 37 时再装 time-dgram
cp /opt/ntp-server/config/xinetd.d/time-dgram  /etc/xinetd.d/time-dgram
sed -i 's/disable *= *yes/disable = no/' /etc/xinetd.d/time-stream

systemctl enable --now xinetd
```

防火墙：在 `iptables.rules` 取消注释 37 端口规则，并把源网段改成实际需要的网段：

```
-A INPUT -s 192.168.0.0/16 -p tcp --dport 37 -j ACCEPT
```

### 3.2 验证

```bash
# 服务器端
ss -tlnp | grep :37
# 客户端
rdate -p <服务器IP>        # 应返回服务器当前时间
# 若需要设置客户端时间（阶跃）
rdate -s <服务器IP>
```

### 3.3 回滚

```bash
sed -i 's/disable *= *no/disable = yes/' /etc/xinetd.d/time-stream
systemctl reload xinetd
```

---

## 4. NTS（推荐，证书脚本已有）

按 `docs/chrony_auth_guide.md` §3 操作，要点回顾：

```bash
/opt/ntp-server/scripts/generate_nts_certs.sh <域名或IP[,域名或IP...]>
```

```conf
# /etc/chrony/chrony.conf
ntsservercert /etc/chrony/nts.crt
ntsserverkey  /etc/chrony/nts.key
ntsdumpdir    /var/lib/chrony
```

- 放行 TCP 4460（`iptables.rules` 已留注释行）
- 客户端 `chronyc -N sources` 的 Mode 列显示 `NTS` 即生效

---

## 5. 硬件时间戳 hwtimestamp（低成本提速）

网卡支持时（`ethtool -T eth0` 查看 `hardware-transmit` / `hardware-receive`），
在 `chrony.conf` 启用：

```conf
hwtimestamp eth0
```

- 服务端与客户端均有效，局域网同步精度可提升到亚微秒级（对端也需支持）
- 启用后 `chronyc ntpdata` 中 `TX`/`RX` 时间戳类型显示 `H`（hardware）
- `chrony.conf` 已留注释行，按实际网口名启用

---

## 6. PTP Grandmaster（IEEE 1588，可选，需硬件）

> ⚠️ 当前 `chrony.conf` 中的 `refclock SHM 0 refid PTP` 是**输入**时间源（从 PTP 取时间）。
> 本节讲的是**对外提供** PTP——本机做 Grandmaster，是相反方向。

前提条件（缺一则无实际意义）：

1. 网卡支持硬件时间戳：`ethtool -T eth0` 有 `hardware-transmit` / `hardware-receive`
   （Intel I210/I350/E810 等支持；Realtek 多数、virtio 不支持）
2. 交换机支持 PTP（透明时钟 TC / 边界时钟 BC），或与 PTP 客户端直连
3. 本机系统时间已由 GPS/NTP 驯服（chrony 正常同步）

部署（`linuxptp`）：

```bash
apt-get install -y linuxptp
cp /opt/ntp-server/config/ptp4l.conf.example /etc/linuxptp/ptp4l_gm.conf
# 按实际网卡修改 conf 里的 [eth0]

# 1) 系统时间 → 网卡 PHC（GM 时间基准）
phc2sys -s CLOCK_REALTIME -c eth0 -w -m
# 2) ptp4l 作为 master 发 Sync / Follow_Up
ptp4l -i eth0 -m -f /etc/linuxptp/ptp4l_gm.conf
```

验证：`ptp4l` 日志出现 `selected local clock ... as best master`；
PTP 客户端侧 `ptp4l -i ethX -s` 能收敛（offset 走向 0）。
长期运行请写成 systemd unit（`linuxptp` 包自带 `ptp4l@.service`/`phc2sys@.service` 模板）。

---

## 7. NTP 广播（不推荐作主方案）

chrony 支持发送 broadcast（`broadcast 192.168.1.255`），但 chrony 客户端**不支持**
接收广播，只有 ntpd/Windows NTP 客户端可用；且精度差、无认证。仅在海量客户端
无法逐个单播配置时考虑。

---

## 8. 不建议启用

| 项 | 原因 |
|----|------|
| RFC 867 Daytime（13） | 几乎没有客户端依赖，白开端口 |
| SyncE | 需要支持 SyncE 的网卡/交换机和时钟芯片，普通服务器不现实 |
| Roughtime（UDP 2002） | 防时移的小众协议，内网自建意义不大 |
| 对外暴露 gpsd（2947） | 不是标准时间协议，且泄露原始 GPS 数据 |
| 把 37/13 开到不可信网络 | 明文、无认证、可伪造/反射 |
| 对外开 SSH/管理口到全网 | 与本文无关但同样不建议 |

---

## 9. 相关文档

- `D:/Git/wfbook/网络服务/NTP/其他时间协议.md`（wfbook 知识库：原理与协议对比）
- `docs/chrony_auth_guide.md`（对称密钥 / NTS）
- `docs/deployment_guide.md` §3.4（部署步骤）
- `docs/pps_troubleshooting.md`（PPS 输入侧）
