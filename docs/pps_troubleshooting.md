# PPS 故障排查指南

**版本**: v1.0
**日期**: 2026-12-31

本文档配套 `ntp_monitor.sh check_pps`、`chrony_exporter.sh`（`ntp_pps_available` 指标）与
`alert_rules.yml`（`NTPPPSFault` / `NTPPPSNotConfigured` 告警），形成「检测 → 告警 → 排查」闭环。

---

## 0. 先理解 PPS 的工作链路

PPS（Pulse Per Second，秒脉冲）只提供**精确的整秒边沿**，不包含年月日时分秒。
因此 chrony 必须同时具备：

1. **时间码源**（给出绝对时刻）：GPS 接收板串口 NMEA / gpsd 的 SHM 段 / PTP 硬件时间戳
2. **PPS 源**（给出精准秒边沿）：`/dev/pps0`，把秒边界校准到微秒/纳秒级

> ⚠️ 常见误区：只配 `refclock PPS /dev/pps0` 而没有时间码源，chrony 能看到 PPS 脉冲，
> 却无法确定当前是哪一秒，最终不会把 PPS 选为同步源。本项目 `chrony.conf` 同时配置了
> `refclock SHM 0 refid PTP`，若使用 gpsd 提供 NMEA，可让 gpsd 写入 SHM 0，
> 或改为 `refclock SOCK /var/run/chrony.ttyS0.sock refid GPS`（gpsd 的 SHM 方案）。

### 0.1 用 `lock` 把 PPS 与时间码源配对（推荐做法）

按 chrony.conf(5)，PPS refclock 应用 `lock <refid>` 绑定到提供绝对时刻的 refclock，
chrony 会把收到的每个 PPS 边沿直接与指定 refclock 的原始采样配对（官方示例）：

```plaintext
refclock PPS /dev/pps0 lock NMEA refid GPS
refclock SHM 0 offset 0.5 delay 0.2 refid NMEA noselect
```

对应到两种常见硬件方案：

```plaintext
# 方案 A：gpsd 提供 NMEA（SHM 0），PPS 来自 /dev/pps0
refclock SHM 0 refid GPS precision 1e-4 poll 2 noselect
refclock PPS /dev/pps0 lock GPS refid PPS precision 1e-9 poll 2

# 方案 B：PTP 硬件时钟（ptp4l 写 SHM 0，refid PTP）提供时间码，PPS 锁定它
refclock PPS /dev/pps0 lock PTP refid GPS precision 1e-9 poll 2
```

> 本项目仓库的 `chrony.conf` 目前写的是 `refclock PPS /dev/pps0 refid GPS ...`（未带 `lock`）：
> chrony 会借用其它可用源补全整秒信息，精度与稳定性不如 `lock` 配对。
> 部署时请按实际硬件在两种方案中选定一种，并在 PPS 行加上 `lock <refid>`；
> `validate_config.sh` 会对「PPS 未 lock」给出 WARN 提示。

完整信号链：

```text
GPS 天线（室外，供电）
   └─ 同轴电缆（RG-58，注意衰减与避雷）
        └─ GPS 接收模块 / 定时板卡（输出 NMEA 串口 + PPS 引脚）
             ├─ NMEA ──> /dev/ttyS0 或 /dev/ttyUSB0 ──> gpsd ──> SHM/SOCK（绝对时间）
             └─ PPS  ──> GPIO 或串口 DCD ──> 内核 pps-gpio / pps-ldisc ──> /dev/pps0
                                                                            └─> chrony refclock PPS
```

排查时**自底向上逐层确认**，不要跳层。

---

## 1. 快速定位决策树

```text
告警 NTPPPSFault（ntp_pps_available == 2）
   │
   ├─ /dev/pps0 是否存在？ ─── 否 ──> 见 §2.1 设备节点缺失
   │                              │
   │                             是
   │                              ↓
   ├─ ppstest /dev/pps0 是否持续输出 assert/sequence 行？ ─── 否 ──> 见 §2.2 无脉冲
   │                                              │
   │                                             是
   │                                              ↓
   ├─ chronyc sources -v 中 PPS 源是否为 '#'（已选中）？ ─── 否 ──> 见 §2.3 未选中
   │                                                          │
   │                                                         是
   │                                                          ↓
   └─ chronyc tracking 的 Refid 是否为 GPS/PPS 且偏移稳定？ ─── 否 ──> 见 §2.4 精度异常
                                                                    │
                                                                   是 → 正常
```

---

## 2. 分层排查

### 2.1 `/dev/pps0` 不存在（内核层）

```bash
# 1. 检查内核模块
lsmod | grep -E 'pps|gps'
modprobe pps-gpio        # GPIO PPS 引脚
modprobe pps-ldisc       # 串口 DCD 作为 PPS（LDISC 方式）
modprobe pps_parport     # 并口 PPS（老设备）

# 2. 检查内核是否收到 PPS 事件
dmesg | grep -iE 'pps|gps'

# 3. 检查设备节点
ls -l /dev/pps*
cat /sys/class/pps/pps0/assert 2>/dev/null   # 应看到秒级递增的 epoch 时间戳
```

| 现象 | 原因 | 处理 |
|------|------|------|
| `modprobe pps-gpio` 报 `No such device` | 未配置设备树/固件 overlay | 树莓派在 `/boot/firmware/config.txt` 加 `dtoverlay=pps-gpio,gpiopin=18`；x86 需主板 GPIO/ACPICA 支持 |
| 模块加载成功但无 `/dev/pps0` | 未触发 PPS 中断（硬件无信号） | 转 §2.2 查天线与接线 |
| 串口 PPS 使用 `pps-ldisc` 后仍无节点 | 未调用 `ldattach` 绑定线路规程 | `ldattach 18 /dev/ttyS0`（需先确认串口号） |

### 2.2 设备存在但 `ppstest` 无脉冲（硬件/信号层）

```bash
apt-get install -y pps-tools
ppstest /dev/pps0
# 正常输出示例（每秒一条）：
# trying PPS source "/dev/pps0"
# found PPS source "/dev/pps0"
# ok, found 1 source(s), now start fetching data...
# source 0 - assert 1735651200.000000412, sequence: 412 - clear  0.000000000, sequence: 0
```

按如下顺序检查：

1. **GPS 天线供电与位置**：有源天线需 3.3V/5V 馈电（同轴供电模块），天线必须**户外可见天空**，
   室内/金属遮挡/靠窗都可能导致搜星不足。
2. **搜星状态**：`gpsd` 场景下用 `cgps -s` 或 `gpspipe -w -n 5` 查看 `satellites`、`fix`。
   fix 未锁定（无 3D Fix）时多数接收板不输出 PPS。
3. **同轴电缆与接头**：RG-58 超过 30 m 衰减明显；检查 SMA/BNC 接头是否松动、进水。
4. **PPS 接线引脚**：串口 DCD 方式需要接对引脚（DB9 的 1 脚），只接 TX/RX 不会有 PPS。
5. **信号极性/触发沿**：`pps-gpio` 默认上升沿，若接收板输出下降沿，需在设备树加 `assert-falling-edge`。

### 2.3 有脉冲但 chrony 未选中 PPS（配置层）

```bash
chronyc sources -v
# 字段含义：'^?' 未测  '^x'  falseticker  '^-' 不可选  '^+' 可选  '^#' 已选中
# PPS 源的 Name 列应显示 PPS（与 chrony.conf 的 refid 一致）

chronyc sourcestats -v
chronyc -c sources      # 机器可读格式，便于脚本采集
```

| 现象 | 原因 | 处理 |
|------|------|------|
| PPS 源为 `^?` | chrony 无权限读 `/dev/pps0` | 确认 chrony 用户权限，必要时 `chmod 660 /dev/pps0 && chown root:chrony /dev/pps0`（或用 udev 规则固化） |
| PPS 源为 `^x` | 与其他时间源偏差超过 `maxupdateskew` 或 offset 过大 | 先排除时间码源异常，勿强行 `makestep` |
| PPS 源为 `^-` | 缺时间码源，PPS 无法判定绝对秒 | 见 §0 说明，配置 NMEA/gpsd SHM 时间码源 |
| PPS 源根本没出现 | `chrony.conf` 未加载该 refclock 或配置语法错误 | 运行 `scripts/validate_config.sh` 校验 |

### 2.4 选中但精度异常（校准层）

```bash
chronyc tracking
# 关注：Reference ID、Stratum、System time、Last offset、RMS offset、Leap status

若出现较大偏差，先确认时间码源（SHM/NMEA）是否正常：
ipcs -m                        # SHM 段是否存在（gpsd/ptpd 创建）
systemctl status gpsd ptpd     # 时间码进程是否存活
```

- **偏移在毫秒级而非微秒级**：PPS 没真正生效，多半是时间码源在抖动，或系统未启用硬件时间戳
  （`hwtimestamp` 需网卡支持，PPS 本身不依赖它）。
- **`Leap status : Not synchronised`**：所有源都不可信，检查 `chronyc sources -v` 的 `Reach` 列是否为 0。
- **偶发 1 秒跳变**：时间码与 PPS 边沿对齐错误（NMEA 句子滞后于 PPS 一个周期），
  可给 NMEA 源加 `offset` 补偿，或改用 gpsd 的 SOCK 接口自动对齐。

---

## 3. 常见故障速查表

| 症状 | 最可能原因 | 一句话处理 |
|------|------------|------------|
| `ntp_pps_available == 0` | 未启用 PPS / 无 `/dev/pps0` | 若本就该有 PPS，转 §2.1 |
| `ntp_pps_available == 2` 且 `ppstest` 失败 | 天线无信号或接线错误 | 转 §2.2 |
| `ntp_pps_available == 2` 但 `ppstest` 正常 | chrony 未引用 PPS / 权限问题 | 转 §2.3 |
| `NTPOffsetHigh` + PPS 正常 | 时间码源漂移或被公共源拉偏 | 检查 SHM/NMEA，必要时给认证源加 `prefer` |
| 重启后 PPS 消失 | 内核模块未持久化 | 模块写入 `/etc/modules`，设备树 overlay 写入固件配置 |
| 告警反复抖动 | `ppstest` 单次采样受瞬时干扰 | 检查 `chrony_exporter.sh` 的 `timeout 3`，可连续采样 2 次确认 |

---

## 4. 恢复验证清单

处理完毕后依次确认，全部通过才算恢复：

```bash
ls -l /dev/pps0                              # ① 设备节点存在
ppstest /dev/pps0                            # ② 每秒稳定输出 assert/sequence 行
chronyc sources -v | grep -E 'PPS|^\^#'      # ③ PPS 源状态为 #
chronyc tracking | grep -E 'Reference|Stratum|Leap'  # ④ Refid=GPS/PPS，Leap=Normal
/opt/ntp-server/scripts/ntp_monitor.sh check # ⑤ 监控脚本无 PPS 告警
sleep 60 && grep pps /var/log/chrony-exporter.log  # ⑥ 采集日志正常（cron 每分钟）
```

Prometheus 侧确认 `ntp_pps_available == 1` 且 `NTPPPSFault` 已恢复。

---

## 5. 参考

- `chrony.conf(5)` — `refclock PPS` 与 `refclock SHM` 参数说明
- `pps-tools` — `ppstest(1)`
- Linux PPS 子系统文档 `Documentation/drivers-api/pps.rst`
- 本项目：`docs/deployment_guide.md` §3.1、`software/scripts/chrony_exporter.sh`、`software/config/alert_rules.yml`
