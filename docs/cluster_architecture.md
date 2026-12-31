# NTP时钟服务器 - 集群架构设计

## 1. 集群架构概述

### 1.1 设计目标

实现两台NTP时钟服务器组成高可用集群，支持：
- **主从同步**：主节点提供时间服务，从节点同步主节点时间
- **故障转移**：主节点故障时，从节点自动接管服务
- **负载均衡**：两台节点共同承担客户端请求
- **数据同步**：配置和状态信息同步

### 1.2 集群架构图

```
                     ┌─────────────────────────────────────────────┐
                     │                 客户端网络                   │
                     └─────────────────────────┬───────────────────┘
                                               │
                    ┌──────────────────────────┼──────────────────────────┐
                    │                         │                         │
                    ▼                         ▼                         ▼
            ┌──────────────┐         ┌──────────────┐         ┌──────────────┐
            │   负载均衡器  │         │    VIP       │         │   DNS轮询    │
            │   (可选)     │         │ (Keepalived) │         │   (可选)     │
            └──────┬───────┘         └──────┬───────┘         └──────┬───────┘
                   │                        │                        │
            ┌──────┴───────┐         ┌──────┴───────┐         ┌──────┴───────┐
            │              │         │              │         │              │
            ▼              ▼         ▼              ▼         ▼              ▼
    ┌──────────────┐ ┌──────────────┐ ┌──────────────┐ ┌──────────────┐ ┌──────────────┐
    │   NTP节点A   │ │   NTP节点B   │ │   NTP节点A   │ │   NTP节点B   │ │   NTP节点A   │
    │   (主节点)   │ │   (从节点)   │ │   (Active)   │ │   (Standby)  │ │   (Primary)  │
    │   Stratum 1  │ │   Stratum 2  │ │   Stratum 1  │ │   Stratum 1  │ │   Stratum 1  │
    └──────┬───────┘ └──────┬───────┘ └──────┬───────┘ └──────┬───────┘ └──────┬───────┘
           │                │                │                │                │
           └────────────────┴────────────────┴────────────────┴────────────────┘
                              │
                              ▼
                     ┌───────────────────┐
                     │   集群同步链路     │
                     │ (心跳检测/状态同步)│
                     └───────────────────┘
```

### 1.3 集群模式

| 模式 | 描述 | 适用场景 |
|------|------|----------|
| **主从模式** | 主节点提供服务，从节点同步备用 | 高可用性要求高 |
| **双活模式** | 两台节点同时提供服务，负载分担 | 高并发场景 |
| **互为主从** | 互为备份，故障时自动切换 | 双节点部署 |

---

## 2. 硬件配置

### 2.1 集群专用接口

| 接口 | 用途 | 配置 |
|------|------|------|
| ETH2 | 集群同步链路 | 直连或专用VLAN |
| ETH3 | BMC管理 | 带外管理网络 |

### 2.2 网络拓扑

```
节点A ────────────────────────── 节点B
    │                              │
    │ ETH2: 10.0.0.1/24           │ ETH2: 10.0.0.2/24
    │ (集群同步)                   │ (集群同步)
    │                              │
    │ ETH0: 192.168.1.100/24      │ ETH0: 192.168.1.101/24
    │ (NTP服务)                    │ (NTP服务)
    │                              │
    └─────────── 交换机 ───────────┘
                     │
                     ▼
                客户端网络
```

---

## 3. 软件配置

### 3.1 Keepalived配置（主节点）

```plaintext
# /etc/keepalived/keepalived.conf

global_defs {
    router_id NTP_CLUSTER
}

vrrp_instance VI_1 {
    state MASTER
    interface eth0
    virtual_router_id 51
    priority 100
    advert_int 1
    
    authentication {
        auth_type PASS
        auth_pass 1111
    }
    
    virtual_ipaddress {
        192.168.1.200/24
    }
}

vrrp_script chk_ntp {
    script "/usr/bin/systemctl is-active chronyd"
    interval 2
    weight 2
}
```

### 3.2 Keepalived配置（从节点）

```plaintext
# /etc/keepalived/keepalived.conf

global_defs {
    router_id NTP_CLUSTER
}

vrrp_instance VI_1 {
    state BACKUP
    interface eth0
    virtual_router_id 51
    priority 90
    advert_int 1
    
    authentication {
        auth_type PASS
        auth_pass 1111
    }
    
    virtual_ipaddress {
        192.168.1.200/24
    }
}

vrrp_script chk_ntp {
    script "/usr/bin/systemctl is-active chronyd"
    interval 2
    weight 2
}
```

### 3.3 chrony集群配置

#### 主节点配置

```plaintext
# /etc/chrony/chrony.conf

# 主节点配置
refclock PPS /dev/pps0 refid GPS precision 1e-9
server ntp.ntsc.ac.cn iburst

# 允许从节点同步
allow 10.0.0.0/24

# 本地时间参考（Stratum 1）
local stratum 1
```

#### 从节点配置

```plaintext
# /etc/chrony/chrony.conf

# 优先同步主节点
server 10.0.0.1 iburst prefer

# 备用时间源
server ntp.ntsc.ac.cn iburst

# 本地时间参考（Stratum 2）
local stratum 2
```

### 3.4 集群监控脚本

```bash
#!/bin/bash
# 集群状态监控脚本

NODE_A="10.0.0.1"
NODE_B="10.0.0.2"
VIP="192.168.1.200"

# 检查节点状态
check_node() {
    if ping -c 1 $1 &>/dev/null; then
        echo "节点 $1: 正常"
        return 0
    else
        echo "节点 $1: 异常"
        return 1
    fi
}

# 检查VIP状态
check_vip() {
    if ip addr show | grep -q "$VIP"; then
        echo "VIP $VIP: 当前节点持有"
    else
        echo "VIP $VIP: 其他节点持有"
    fi
}

# 主函数
echo "=== NTP集群状态检查 ==="
check_node $NODE_A
check_node $NODE_B
check_vip
```

---

## 4. 集群部署

### 4.1 部署步骤

1. **配置集群网络**
   ```bash
   # 在两台节点上配置集群接口
   cat >> /etc/network/interfaces << EOF
   auto eth2
   iface eth2 inet static
       address 10.0.0.1/24  # 节点A
       # address 10.0.0.2/24  # 节点B
   EOF
   ```

2. **安装Keepalived**
   ```bash
   apt-get install -y keepalived
   ```

3. **配置Keepalived**
   - 主节点: `/etc/keepalived/keepalived.conf`
   - 从节点: `/etc/keepalived/keepalived.conf`

4. **配置chrony集群**
   - 更新主从节点的chrony配置

5. **启动服务**
   ```bash
   systemctl restart keepalived
   systemctl enable keepalived
   systemctl restart chronyd
   ```

### 4.2 集群验证

```bash
# 检查VIP状态
ip addr show eth0

# 检查NTP同步状态
chronyc tracking

# 检查集群状态
/etc/keepalived/check_cluster.sh
```

---

## 5. 故障转移

### 5.1 故障检测

| 检测项 | 检测方法 | 阈值 |
|--------|----------|------|
| NTP服务 | 检查chronyd状态 | 服务停止触发切换 |
| 网络连通性 | ICMP ping检测 | 连续3次失败触发 |
| 时间同步 | 检查偏移量 | > 100ms触发告警 |

### 5.2 故障转移流程

```
主节点故障 → Keepalived检测 → VIP漂移 → 从节点接管 → 通知告警
     ↑                                                      │
     └──────────────────────────────────────────────────────┘
                          恢复后自动回切(可选)
```

### 5.3 手动故障转移

```bash
# 在主节点停止服务，触发故障转移
systemctl stop chronyd

# 查看集群状态
ip addr show eth0

# 恢复服务
systemctl start chronyd
```

---

## 6. 集群管理

### 6.1 集群状态查看

```bash
# 查看Keepalived状态
systemctl status keepalived

# 查看VRRP状态
ip addr show | grep inet

# 查看NTP对等节点
chronyc sources
```

### 6.2 配置同步

```bash
# 同步配置文件到从节点
rsync -avz /etc/chrony/ root@10.0.0.2:/etc/chrony/
rsync -avz /etc/keepalived/ root@10.0.0.2:/etc/keepalived/
```

---

**文档版本**: v1.0  
**创建日期**: 2026-04-29