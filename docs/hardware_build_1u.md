# 1U 机架式 NTPS 整机配置单（GNSS + PPS 软件方案）

> 定位：**两三千元档商用时间服务器的等价自建方案**——普通 1U 工控机 + 授时型 GNSS 模块
> （u-blox NEO-M8T）+ 可选 GPSDO（OCXO 驯服）+ 授时天线，软件跑本仓库 NTPS。
>
> 价格说明：下表为 **2026 年 12 月** 淘宝 / 1688 / 京东 公开报价的估算区间，仅用于预算，
> 以采购实价为准。来源：u-blox 模块官方报价（NEO-M8T-0 $96.15/颗，500 片卷带）、
> Leo Bodnar GPSDO 官网（LBE-1420 £110 / LBE-1421 £165）、北天/翔宇天线公开价、
> 1U 工控机报价（华悍 IPC-1227 ¥1200、锐世 1U ¥1300–1600、Qotom 1U $188 起）。

---

## 1. 方案总览

```
                       ┌──────────────┐
                       │ 屋顶 GNSS 天线 │  IP67 蘑菇头，有源，30m 低损同轴
                       └──────┬───────┘
                              │
                     ┌────────┴────────┐
                     │ GDT 天馈避雷器   │─── 接地排（机房 PE）
                     └────────┬────────┘
                              │ SMA
                    ┌─────────▼──────────┐
                    │ NEO-M8T 授时模块板  │  GPS/北斗/Galileo/GLONASS
                    │  UART + 1PPS(3.3V) │  1PPS 精度 ~20 ns RMS（datasheet）
                    └──┬────────┬────────┘
                       │ TXD    │ PPS
                       │        │
             ┌─────────▼────────▼─────────┐
             │ FT232RL USB-TTL 板          │  TXD→RXD, PPS→DCD(载波检测)
             └─────────────┬──────────────┘
                           │ USB2.0
        ┌──────────────────▼───────────────────────────┐
        │ 1U 上架工控机（N100 / J6412，无风扇，~10W）    │
        │  ├ 2× Intel i226-V 2.5G 网口（支持硬件时间戳）  │
        │  ├ 2× RS232（预留：IRIG-B / 调试 / GPSDO 串口） │
        │  └ Debian 12 + NTPS 软件栈                     │
        │       udev → /dev/ttyGNSS                      │
        │       pps-ldisc (ldattach 18) → /dev/pps0      │
        │       gpsd（NMEA → SHM 0）                     │
        │       chrony: SHM 0 refid GPS + PPS lock GPS   │
        │       Web/API + Prometheus + Alertmanager      │
        └───────┬───────────────────────────┬───────────┘
                │ eth0 (NTP 服务)            │ eth1 (管理/集群)
                ▼                            ▼
          客户端网段 / VIP              管理网 / keepalived 集群
```

可选升级（标准版及以上）：**GPSDO（OCXO 驯服板）** 输出 10MHz + 1PPS，1PPS 接 FT232RL 的 DCD，
替代 NEO-M8T 的 PPS（低抖动、失锁保持）；NEO-M8T 仍负责 NMEA 整秒。

---

## 2. 三档配置与报价

### 2.1 经济版（约 ¥2,200–2,500）—— 满足 ms 级 NTP，无硬件 holdover

| # | 部件 | 型号 / 规格 | 数量 | 单价 | 小计 | 说明 |
|---|------|------------|-----|------|------|------|
| 1 | 1U 机架主机 | 1U 上架式无风扇工控机，Intel N100 / J6412，≥2×**Intel i226-V** 网口 + 1–2×RS232，M.2 2280 + SATA，12V DC/AC | 1 | ¥1,200 | ¥1,200 | 锐世/华悍/倍控 1U 款、Qotom 1U 均可 |
| 2 | 内存 | DDR4/DDR5 SO-DIMM 8GB | 1 | ¥120 | ¥120 | 8GB 足够（Prometheus+Grafana 本机） |
| 3 | SSD | M.2 2280 128GB | 1 | ¥100 | ¥100 | 64GB 也可 |
| 4 | 授时 GNSS 模块 | **u-blox NEO-M8T** 模块板（SMA 天线座 + UART + PPS，如 CandG / 微雪 / GL 板） | 1 | ¥550 | ¥550 | 必须是 **T 型**（授时/raw），不是 M8N |
| 5 | 授时天线 | GNSS 蘑菇头有源天线（IP67，增益≥35dB，1575±5MHz，TNC/N 口）+ 30m 低损馈线 | 1 | ¥200 | ¥200 | 北天 BT-800 级 / 翔宇 XY50-3 级 |
| 6 | 天馈避雷器 | 同轴 GDT 避雷器（N/TNC）+ 接地线 | 1 | ¥40 | ¥40 | 只放室外走线时必须 |
| 7 | USB-TTL 板 | FT232RL 模块（RXD/TXD/DCD 引出，VCCIO=3.3V） | 1 | ¥30 | ¥30 | PPS 经 DCD 进主机 → `/dev/pps0` |
| 8 | 线材辅料 | 杜邦线、热缩管、标签、防静电袋 | 1 套 | ¥40 | ¥40 | |
| 9 | 机柜配件 | 1U 理线架、CAT6 网线×2、C13 电源线 | 1 套 | ¥50 | ¥50 | |
| | | | | **合计** | **≈¥2,330** | |

> 经济版靠 NEO-M8T + 主机时钟软件驯服，**没有硬件 holdover**：断天线后主机靠 chrony 学到的
> 频偏维持，小时级漂移到 ms 量级；适合"断网/断星不敏感"的内网。

### 2.2 标准版（推荐，约 ¥3,300–3,600）—— 加 GPSDO，短时 holdover + 低抖动 PPS

| # | 部件 | 型号 / 规格 | 数量 | 单价 | 小计 | 说明 |
|---|------|------------|-----|------|------|------|
| 1–4, 6–9 | 同经济版 | 同上（主机建议 2×RS232 且 **双 Intel i226-V**） | — | — | ¥2,130 | |
| 5 | **GPSDO（OCXO 驯服）** | Leo Bodnar LBE-1421（2 路，含 1PPS）或国产 GPSDO 模块（10MHz + 1PPS，OCXO 恒温） | 1 | ¥700–1,000 | ¥900 | 1PPS 接 FT232RL DCD；10MHz 留作扩展 |
| | | | | **合计** | **≈¥3,030–3,600** | |

> GPSDO 的价值：① 失锁后 OCXO 保持（1e-9~1e-10 量级，小时级 µs~几十 µs）；② PPS 抖动更低，
> chrony 短期稳定度更好；③ 10MHz 可喂外部设备（测量/广播/RF）。**要往几万元档靠，先补这块。**

### 2.3 增强版（约 ¥6,500–9,000）—— 国产化主板 / 工业级驯服钟 / 双机

| 方向 | 选法 | 参考价 | 说明 |
|------|------|--------|------|
| 国产化整机 | 飞腾 D2000 等 1U 上架工控机（预装麒麟/UOS） | ¥4,950 起 | 党政/电力合规场景；NTPS 软件栈 Debian 版可移植 |
| 工业级驯服 OCXO | 西安同步 SYN3633 系列（1PPS/TOD 输入，10MHz 输出，24h 守时 ≤50 µs，日老化补偿） | 询价（约 ¥1,500–3,000） | 需 NEO-M8T 先驯服 GPSDO 再驯服 OCXO 的两级方案 |
| 双机热备 | 两台标准版 + keepalived VIP（见 `docs/cluster_architecture.md`） | 标准版 ×2 | 时间服务不停机；也是双 GNSS 天线冗余 |
| 输出扩展 | MCU/FPGA 板从 1PPS 生成 IRIG-B / 可编程脉冲 | ¥100–500 | 见 `docs/protocol_options.md` |

---

## 3. 关键选型要点（为什么这么选）

### 3.1 主机
- **为什么选 N100 1U 工控机而不是品牌机架服务器**：空载 6–10W、无风扇、1U 短机箱（深 250–450mm）、
  自带 2 个 RS232 和多个 USB；品牌 1U 服务器（如 R230）50W+、噪音大、无串口，对 NTP 服务是浪费。
- **网卡必须 Intel**（i210 / i225 / i226）：Linux 下支持 PTP 硬件时间戳，`chrony.conf` 的
  `hwtimestamp eth0` 才有效；Realtek RTL8111/8125 **不支持**（`ethtool -T eth0` 看不到
  hardware-transmit/receive），只能用户态打戳。买之前让商家确认网卡型号。
- 电源：整机 <15W，随机 12V 3A 适配器即可；机房建议插 PDU（UPS 供电），可选 12V DC 双路。
- 需插的 USB 只有 FT232RL 一个；主板 USB2.0 口即可（避免 USB3 对串口的干扰，任一均可）。

### 3.2 授时 GNSS：为什么是 NEO-M8T（T 型）
| | NEO-M8T（授时型） | NEO-M8N / ATGM336H（定位型） |
|---|---|---|
| 1PPS 精度 | **~20 ns RMS**（datasheet，相对卫星钟） | 几十 ns~µs，温漂/抖动大，无保证 |
| 单星授时 | 支持（single-satellite timing） | 不支持 |
| 固定位置模式 | 支持 Survey-In / Fixed（降低授时抖动） | 不支持 |
| 原始观测 | 支持 RAWX（可后处理/RTK） | 不支持 |
| 完整性 | RAIM 告警 | 无 |
| 价格 | 模块板 ¥400–650 | ¥20–60 |

配套软件（u-center 或 UBX 命令，一次性配置后存 Flash）：
- 串口协议：NMEA 9600 8N1，输出 GGA / RMC / ZDA / GSV（gpsd 只需要 GGA+RMC）；
- 时模：`UBX-CFG-TMODE2` 设 Survey-In（观察 10–20 分钟后自动固定）或手动 Fixed 坐标；
- 时脉冲：`UBX-CFG-TP1` 1Hz、脉宽 100ms、极性上升沿；
- 关闭不需要的 NMEA 语句以减小串口负载。

### 3.3 GPSDO（标准版）
- 选型看三点：**1PPS 抖动**（ps~ns 级）、**OCXO 等级**（老化率、24h 守时）、
  是否有独立 10MHz 输出和串口监控；
- 参考：Leo Bodnar LBE-1421（£165，2 路可切 1PPS，内置 u-blox 7N + CTI OCXO，0.05 ppb）；
  国产 GPSDO 模块 ¥300–800（注意辨别"恒温"真伪，见 §7）；
- 接法：GPSDO 的 1PPS → FT232RL DCD（同时 NEO-M8T 的 TXD → RXD 提供 NMEA）；
  若 GPSDO 自带 GNSS 与串口 NMEA，可省掉 NEO-M8T（只需确认其 NMEA 输出为 1Hz 且与 PPS 对齐）。

### 3.4 天线与馈线
- **有源蘑菇头**（内置 LNA，模块通过同轴馈电 3.3V）优于陶瓷贴片；
- 馈线：30m 内可用 RG58/LMR195；>30m 选低损线（LMR400）或加在线放大器，否则 LNA 增益被损耗吃掉；
- 避雷器用**同轴 GDT 天馈避雷器**（不是电源防雷器），外壳接地线 ≤1.5m 接到机房接地排；
- 天线位置：屋顶/窗外无遮挡，仰角 10° 以上开阔；远离大功率无线电、避雷针。

### 3.5 别买这些
| 不要买 | 原因 |
|--------|------|
| NEO-M8N / ATGM336H / "GPS+北斗双模" 定位模块 | 定位型，PPS 无精度保证 |
| 只有 WiFi 的 ESP32 NTP 小盒子 | 无线抖动 ms 级 |
| Realtek 网卡的 1U 主机 | 无硬件时间戳 |
| "恒温晶振" 但只标 ppm 的 GPSDO | 实为 TCXO（见 §7） |
| 5 元级同轴防雷头 | GDT 参数不明，插损/驻波无保证 |

---

## 4. 接线说明

### 4.1 标准接线（NEO-M8T 直连主机）

| 模块侧 | 方向 | FT232RL 侧 | 说明 |
|--------|------|-----------|------|
| NEO-M8T `TXD` | → | `RXD` | NMEA 9600 8N1 |
| NEO-M8T `RXD` | ← | `TXD` | 仅配置时需要，运行可悬空 |
| NEO-M8T `PPS` | → | `DCD`（DB9 pin1 / 排针） | 1PPS 3.3V TTL；FT232RL 的 modem 输入为 CMOS 电平，3.3V 直连可用 |
| NEO-M8T `GND` | — | `GND` | 共地 |
| NEO-M8T `VCC` | — | 3.3V（或独立 LDO） | 模块 2.7–3.6V，典型 23mA |
| 天线 `SMA` | — | NEO-M8T 天线座 | 模块给有源天线馈电 |

> FT232RL 的 VCCIO 必须设 3.3V（跳线/焊盘），与 NEO-M8T 电平一致。

### 4.2 加 GPSDO（标准版）

```
NEO-M8T  TXD ──────────▶ FT232RL RXD     （NMEA 整秒时间码）
GPSDO    1PPS ─────────▶ FT232RL DCD     （低抖动 PPS，替代 M8T 的 PPS）
GPSDO    10MHz ────────▶ （可选）SMA 输出给外部设备 / 或经 MCU 做 1PPS 分频
NEO-M8T  PPS ── 悬空（不接）
```
若 GPSDO 输出的是 50Ω 正弦/5V 电平，需经比较器（如 74HC14 + 分压）整形到 3.3V TTL 再接 DCD。

### 4.3 备选接线（主机自带 RS232 COM 口）
用 MAX232/SP3232 模块把 TTL 的 NMEA/PPS 转成 RS232 电平，PPS 接 DB9 的 pin1（DCD）、
NMEA 接 pin2/3/5；适用于 GPSDO 直接输出 RS232 的型号，省掉 FT232RL。

---

## 5. 装配与软件部署步骤

### 5.1 硬件装配
1. 机箱上架、装内存与 M.2 SSD、接电源；网口 eth0 → 客户端/上联，eth1 → 管理/集群。
2. 天线固定（屋顶/窗外），馈线走弱电井/穿管，进机柜前串接避雷器并接地。
3. 断电状态接 FT232RL 与 NEO-M8T 的 4 根线（TXD/RXD/PPS/GND）；通电后模块 TP LED 应 1Hz 闪烁。
4. BIOS：`Restore on AC Power Loss = Power On`（来电自启）、关闭不需要的硬件、风扇策略静音。

### 5.2 系统与软件
```bash
# 1) 装 Debian 12 minimal（U 盘 dd ISO），时区留 UTC，主机名如 ntps-01
# 2) 复制本仓库软件到 /opt/ntp-server（同 docs/deployment_guide.md §2.2）
# 3) 一键初始化（带 --gps 会安装 GNSS 时源链路）
/opt/ntp-server/scripts/ntp_init.sh --gps
#     - 安装 gpsd/gpsd-clients、udev 规则（/dev/ttyGNSS）、pps-ldisc.service
#     - 使用 config/chrony_gps.conf（SHM 0 refid GPS + PPS /dev/pps0 lock GPS）
#     - 其余同普通部署（API Token、nginx、Prometheus、crontab 等）

# 4) 验收
/opt/ntp-server/scripts/gnss_check.sh     # GNSS/PPS 专项检查
/opt/ntp-server/scripts/selfcheck.sh      # 整机自检
chronyc sources -v                        # 应看到 #* PPS 与 GPS 源
chronyc tracking                          # Stratum 1，Reference ID = PPS
```

### 5.3 u-blox 模块一次性配置（Windows 用 u-center 或 Linux 发 UBX）
- 波特率 9600、NMEA 输出 GGA/RMC/ZDA/GSV；
- TMODE2 = Survey-In（10–20 min）→ 自动固定位置；或直接输入固定坐标；
- TP1 = 1Hz、脉宽 100ms、上升沿；
- 写入 Flash（`CFG` 保存），断电重启后生效。

### 5.4 可选：启用硬件时间戳
```bash
ethtool -T eth0 | grep -E 'hardware-(transmit|receive)'   # 有输出才可用
# chrony.conf 取消注释: hwtimestamp eth0
```

---

## 6. 相关配置文件（本仓库）

| 文件 | 作用 | 安装位置 |
|------|------|----------|
| `software/config/chrony_gps.conf` | 本机 GNSS/PPS 时源 chrony 配置 | `/etc/chrony/chrony.conf` |
| `software/config/gpsd_default` | gpsd 配置（DEVICES=/dev/ttyGNSS） | `/etc/default/gpsd` |
| `software/config/99-gnss.rules` | FT232RL 稳定命名 `/dev/ttyGNSS` | `/etc/udev/rules.d/99-gnss.rules` |
| `software/config/pps-ldisc.service` | 开机 `ldattach 18`（DCD→`/dev/pps0`） | `/etc/systemd/system/pps-ldisc.service` |
| `software/scripts/gnss_check.sh` | GNSS/PPS 链路检查 | `/opt/ntp-server/scripts/` |

`chrony_gps.conf` 关键两行：
```
refclock SHM 0 refid GPS precision 1e-1 offset 0.9999 delay 0.2 noselect
refclock PPS /dev/pps0 lock GPS refid PPS precision 1e-9 poll 2 prefer
```
`offset 0.9999 delay 0.2` 是 chrony/gpsd 经典配置（SHM 时间是句末时刻）；
若 `chronyc sources` 显示 GPS 源偏差接近 ±1s，按实测把 offset 调成 `0` 或 `0.9999`。

---

## 7. 验收指标与预期

| 项 | 预期 | 验证命令 |
|----|------|----------|
| 北斗/GPS 卫星数 | ≥6 颗（used） | `gpspipe -w -n 10 \| grep -c '"used":true'` |
| PPS 脉冲 | 每秒 1 个 assert，sequence 递增 | `ppstest /dev/pps0` |
| chrony 选中源 | `#* PPS`（Stratum 1） | `chronyc sources -v` |
| 系统钟偏差 | 微秒级（相对本地 GNSS） | `chronyc tracking`（System time / RMS offset） |
| 局域网客户端精度 | 0.1–1 ms（普通交换机、有线） | 客户端 `chronyc tracking` |
| 断天线 holdover | 经济版：小时级 ms；标准版+GPSDO：小时级 µs | 拔天线记录 offset 曲线 |
| 整机功耗 | 8–15 W | 带功率计插座 |
| 告警/监控 | `ntp_*` 指标齐、PPS 故障告警可达 | `curl -s localhost:9100/metrics \| grep ntp_` |

---

## 8. 采购避坑

1. **NEO-M8T 假货/翻新**：要求带 u-center 验证（能输出 `UBX-RXM-RAWX`、`UBX-TIM-TP`），
   看模块丝印与批次；定位型 M8N 无法通过"刷固件"变成 T。
2. **"恒温晶振" 真假**：问清 OCXO 型号、日老化率（1e-10 量级）、24h 守时指标（如 <50 µs）；
   只给 ppm 和"恒温"字样的多为 TCXO。
3. **天线**：不是蘑菇头（陶瓷贴片、无源）不能室外长期用；要求 IP67、有源、LNA 增益 ≥35dB。
4. **馈线损耗**：30m RG58 在 1.5GHz 损耗 ~10dB，请选低损线（LMR195/LMR400）或缩短距离。
5. **避雷器**：同轴 GDT 型，要求插入损耗 <0.5dB、回波损耗 <-18dB；外壳可靠接地。
6. **1U 主机**：确认网卡是 Intel i226-V（`lspci | grep Ethernet`）、有 2 个 RS232、无风扇；
   双网口生成独立 MAC。
7. **装完先跑 `gnss_check.sh`**：`/dev/pps0` 不存在多半是 pps-ldisc 失败或 udev 名字不对。

---

## 9. 升级路径

```
经济版（NEO-M8T）
   │ +GPSDO（OCXO 驯服）
   ▼
标准版（≈两三千元档商用机水准，软件更强）
   │ +10MHz/1PPS/IRIG-B 输出板（MCU/FPGA）
   ▼
扩展接口版（接近中端商用机输出能力）
   │ +第二台 + keepalived VIP（双机热备）
   ▼
高可用双机（等同商用双机热备）
   │ +国产化主板 / 工业级两级驯服钟
   ▼
合规/国产化场景
```

---

**文档版本**: v1.0
**创建日期**: 2026-12-31
