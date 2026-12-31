# NTP 认证配置指南

**版本**: v1.0
**日期**: 2026-12-31

本文档说明如何为 NTP 服务器启用时间同步认证，防止内网时间源被伪造（时间漂移攻击 / NTP 反射放大）。

---

## 1. 两种认证方案对比

| 方案 | 协议 | 复杂度 | 适用场景 |
|------|------|--------|----------|
| **对称密钥** | NTP 对称密钥（MD5/SHA1/SHA256） | 低 | 内网小规模部署，客户端可控 |
| **NTS** | Network Time Security（TLS + PKI） | 高 | 跨网络/互联网暴露，需要证书体系 |

chrony 4.3+（Debian 12 自带）两者都支持。**内网部署推荐先上对称密钥**，简单可靠；
如果服务器需要暴露到不可信网络，再升级 NTS。

---

## 2. 对称密钥认证（推荐起步方案）

### 2.1 服务端配置

1. **生成密钥文件**（在 NTP 服务器上执行）：
   ```bash
   chronykeygen -P -f /etc/chrony.keys -a SHA256 -n 1
   # 按提示输入密码短语，生成 KeyID=1 的密钥
   chmod 600 /etc/chrony.keys && chown root:root /etc/chrony.keys
   ```

2. **修改 `/etc/chrony/chrony.conf`**，追加：
   ```plaintext
   keyfile /etc/chrony.keys
   ```
   服务端本身不需要 `key` 选项（它只验证客户端请求是否带正确密钥）。

3. **重启并验证**：
   ```bash
   systemctl restart chronyd
   chronyc authdata    # 应显示已加载的密钥信息
   ```

### 2.2 客户端配置

1. **分发密钥文件**到每台客户端 `/etc/chrony.keys`（权限 600，root 属主）。

2. **修改客户端 `/etc/chrony/chrony.conf`**：
   ```plaintext
   keyfile /etc/chrony.keys
   server <NTP服务器IP> iburst key 1
   ```

3. **验证**：
   ```bash
   systemctl restart chronyd
   chronyc sources -v     # 对应源应正常同步
   chronyc authdata       # 确认认证模式
   ```

### 2.3 防止未认证源干扰（重要）

启用认证后，若配置中仍存在**未带 key 的源**（如默认的公共 NTP 源），
攻击者可伪造未认证源实施时间漂移。两种处理方式：

**方式 A：只保留认证源**（最严格）
```plaintext
# 删除所有未认证 server 行，仅保留带 key 的源
server 192.168.1.100 iburst key 1
```

**方式 B：require 选项**（认证源为准，未认证源仅作交叉验证）
```plaintext
server 192.168.1.100 iburst key 1 require
server ntp.backup.example.org iburst
# 只有当未认证源与认证源一致时才采用，防止单点伪造
```

> ⚠️ 本项目 chrony.conf 中的公共备份源（ntsc/aliyun/windows）在启用认证后
> 应移除或加 `require`，否则认证形同虚设。

### 2.4 密钥轮换

1. 生成新密钥（KeyID=2）：`chronykeygen -P -f /etc/chrony.keys -a SHA256 -n 2`
2. 服务端 chrony.conf 增加 `key 2` 相关配置过渡期（新旧密钥并存）
3. 客户端逐台切换到 KeyID=2
4. 全部切换完成后删除 KeyID=1

---

## 3. NTS 认证（进阶方案）

NTS 基于 TLS 证书体系，适合服务器暴露到不可信网络的场景。

### 3.1 前置条件

- chrony 编译时启用 NTS（Debian 12 官方包已启用）
- 需要 TLS 证书 + 私钥（PEM 格式），可用内部 CA 或 Let's Encrypt 签发
- 防火墙需放行 **TCP 4460**（NTS-KE 密钥协商）+ UDP 123（NTP 数据）

### 3.1.1 一键生成自签证书（内网推荐）

使用 `software/scripts/generate_nts_certs.sh` 自动生成内部 CA + 服务器证书（ECDSA P-256，含 SAN）：

```bash
# 在 NTPS 服务器上执行，域名与 IP 均写入 SAN（多个用逗号分隔）
/opt/ntp-server/scripts/generate_nts_certs.sh ntp.internal.example.com,192.168.1.200
```

脚本行为与产物：
- CA 私钥 `ca.key` 仅存 `/root/ntps-ca/`（权限 600，root 可读，**不进 /etc/chrony、不分发客户端**）
- 服务器证书/私钥安装到 `/etc/chrony/nts.crt`、`nts.key`（0440 `root:chrony`），CA 证书复制到 `/etc/chrony/ca.crt`
- 客户端只需分发 `ca.crt`，服务端追加 `ntsserverkey`/`ntsservercert`/`ntsdumpdir`（脚本末尾会打印现成配置片段）
- 选项：`--out DIR`、`--ca-dir DIR`、`--days N`（默认 365）、`--force`、`--no-install`（仅生成不设属主，便于预生成后分发）

> 对外提供 NTS 服务时建议改用 Let's Encrypt 或企业 CA 签发证书，自签 CA 仅适合内网。

### 3.2 服务端配置

```plaintext
# /etc/chrony/chrony.conf
ntsserverkey /etc/chrony/nts.key          # PEM 私钥
ntsservercert /etc/chrony/nts.crt         # PEM 证书（含中间证书链）
ntsdumpdir /var/lib/chrony                # 保存 NTS 状态，重启免重新握手
keyfile /etc/chrony.keys                  # 可与其他认证并存
```

证书文件需 chrony 用户可读：
```bash
install -m 0440 -o chrony -g chrony nts.key /etc/chrony/
install -m 0440 -o chrony -g chrony nts.crt /etc/chrony/
```

### 3.3 客户端配置

```plaintext
# /etc/chrony/chrony.conf
server <NTP服务器域名> iburst nts
ntstrustedcerts /etc/chrony/ca.crt        # 信任签发服务器证书的 CA
ntsdumpdir /var/lib/chrony
```

### 3.4 验证

```bash
# 客户端单次查询（不改本地时钟）
chronyd -Q -t 3 'server <NTP服务器> iburst nts maxsamples 1'

# 检查认证状态
chronyc -N authdata
# Mode 列应显示 NTS，KeyID/KLen 非零，NAK 为 0

# 服务端统计
chronyc serverstats
# NTS-KE connections accepted 与 Authenticated NTP packets 应非零
```

### 3.5 注意事项

- NTS 协商失败时源不会被使用，**不会静默降级**为未认证同步
- 证书到期需及时更新；`ntsdumpdir` 保证重启后免重新握手
- RHEL 系 FIPS 模式与 NTS 冲突（Debian 无此问题）

---

## 4. 本项目部署建议

| 阶段 | 方案 | 说明 |
|------|------|------|
| 内网初期 | 对称密钥（KeyID=1） | 客户端可控，5 分钟完成 |
| 暴露外网前 | 升级 NTS | 需证书体系 + 4460 端口 |
| 集群内部 | 对称密钥 | 主从节点间同步同样建议加认证 |

启用认证后记得同步更新：
- `software/config/chrony.conf`（移除或 require 未认证公共源）
- `software/config/chrony_cluster_master.conf` / `chrony_cluster_backup.conf`
- 防火墙规则（NTS 需放行 TCP 4460）

---

**参考**: chrony.conf(5) man page、NTS 规范 RFC 8915