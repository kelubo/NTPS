# NTP集群 - RESTful API接口
# 版本: v1.4
# 日期: 2026-12-31
# v1.4 变更:
#   - 新增 /api/gnss/status 接口（gpsd 卫星数/定位模式/经纬度，与 gnss_check.sh 判据一致）
# v1.3 变更:
#   - 新增 /api/time HTTP 时间接口（epoch + ISO8601 UTC，供脚本/IoT 粗同步）
# v1.2 变更:
#   - 新增 /api/pps/status 接口（PPS 信号状态，与 ntp_pps_available 指标对齐）
# v1.1 变更:
#   - 增加 Bearer Token 认证（保护写操作接口）
#   - 修复集群角色判断：通过 keepalived 状态 + VIP 实际持有判断
#   - 修复集群节点列表：从配置读取，不再硬编码
#   - 修复 system/info 解析脆弱性（改用 /proc 与 df 稳定输出）
#   - 增加 /api/alerts 接收 Alertmanager webhook
#   - 生产部署请使用 gunicorn: gunicorn -b 127.0.0.1:5000 api:app

from flask import Flask, jsonify, request
import subprocess
import json
import os
import re
import shutil
import time
from datetime import datetime, timezone

app = Flask(__name__)

# ==============================================
# 配置
# ==============================================

# API Token 从环境变量读取；未设置时写操作接口拒绝服务（只读接口不受影响）
API_TOKEN = os.environ.get('NTP_API_TOKEN', '')

# VIP 地址（与 keepalived 配置保持一致）
VIP_ADDRESS = '192.168.1.200'

# 集群节点配置（可按实际部署修改）
CLUSTER_NODES = [
    {'name': 'NTP-Node-A', 'ip': '10.0.0.1'},
    {'name': 'NTP-Node-B', 'ip': '10.0.0.2'},
]

def require_token():
    """校验写操作接口的 Bearer Token"""
    if not API_TOKEN:
        return jsonify({'status': 'error', 'message': '服务端未配置 NTP_API_TOKEN，写操作被禁用'}), 503
    auth = request.headers.get('Authorization', '')
    if not auth.startswith('Bearer ') or auth[7:] != API_TOKEN:
        return jsonify({'status': 'error', 'message': '未授权'}), 401
    return None

def run(cmd, timeout=10):
    """执行命令并返回 (returncode, stdout, stderr)"""
    try:
        result = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return result.returncode, result.stdout, result.stderr
    except subprocess.TimeoutExpired:
        return -1, '', '命令超时'
    except Exception as e:
        return -1, '', str(e)

# ==============================================
# 健康检查接口
# ==============================================

@app.route('/api/health', methods=['GET'])
def health_check():
    """检查NTP服务健康状态"""
    rc, out, _ = run(['systemctl', 'is-active', 'chronyd'])
    ntp_status = out.strip()

    rc, out, _ = run(['chronyc', 'tracking'])
    tracking_info = parse_chronyc_output(out) if rc == 0 else {}
    jitter = get_selected_jitter()
    if jitter is not None:
        tracking_info['jitter'] = f"{jitter:.9f}"

    healthy = ntp_status == 'active' and 'stratum' in tracking_info
    return jsonify({
        'status': 'healthy' if healthy else 'unhealthy',
        'ntp_service': ntp_status,
        'offset': tracking_info.get('offset', 'N/A'),
        'jitter': tracking_info.get('jitter', 'N/A'),
        'stratum': tracking_info.get('stratum', 'N/A')
    })

# ==============================================
# NTP状态接口
# ==============================================

@app.route('/api/ntp/status', methods=['GET'])
def ntp_status():
    """获取NTP同步状态"""
    rc, out, err = run(['chronyc', 'tracking'])
    if rc != 0:
        return jsonify({'status': 'error', 'message': err or 'chronyc 执行失败'}), 500
    info = parse_chronyc_output(out)
    # chronyc tracking 无 Jitter 字段，抖动从 sourcestats 选中源的 Std Dev 取
    jitter = get_selected_jitter()
    if jitter is not None:
        info['jitter'] = f"{jitter:.9f}"
    return jsonify(info)

@app.route('/api/ntp/sources', methods=['GET'])
def ntp_sources():
    """获取NTP时间源列表"""
    rc, out, err = run(['chronyc', 'sources', '-v'])
    if rc != 0:
        return jsonify({'status': 'error', 'message': err or 'chronyc 执行失败'}), 500
    return jsonify({'sources': parse_sources_output(out)})

@app.route('/api/ntp/clients', methods=['GET'])
def ntp_clients():
    """获取连接的客户端列表"""
    rc, out, err = run(['chronyc', 'clients'])
    if rc != 0:
        return jsonify({'status': 'error', 'message': err or 'chronyc 执行失败'}), 500
    return jsonify({'clients': parse_clients_output(out)})

# ==============================================
# HTTP 时间接口（非标准时间协议，供脚本/IoT 粗同步）
# ==============================================

@app.route('/api/time', methods=['GET'])
def http_time():
    """返回当前 UTC 时间（epoch 秒 + ISO8601，微秒精度）。

    精度受 HTTP 往返与应用延迟影响，仅用于粗同步/对时校验；
    精密同步仍应使用 NTP（UDP 123）。
    """
    now = time.time()
    resp = jsonify({
        'epoch': round(now, 6),
        'iso8601': datetime.fromtimestamp(now, tz=timezone.utc)
                           .isoformat(timespec='microseconds')
                           .replace('+00:00', 'Z'),
        'timezone': 'UTC',
    })
    # 时间接口不需要缓存
    resp.headers['Cache-Control'] = 'no-store'
    return resp

# ==============================================
# PPS 信号状态接口
# ==============================================

PPS_DEVICE = '/dev/pps0'

@app.route('/api/pps/status', methods=['GET'])
def pps_status():
    """获取 GPS PPS 信号状态（code 与 ntp_pps_available 指标一致：0=未启用 1=正常 2=故障）"""
    if not os.path.exists(PPS_DEVICE):
        return jsonify({
            'code': 0,
            'status': 'disabled',
            'device': PPS_DEVICE,
            'module_loaded': False,
            'pulse_detected': False,
            'sequence': None,
            'chrony_source': None,
            'message': '未启用（无 /dev/pps0）'
        })

    rc, out, _ = run(['lsmod'])
    module_loaded = rc == 0 and 'pps_' in out

    # ppstest 正常输出为 "source 0 - assert <epoch>, sequence: <n> ..."
    pulse_detected = False
    sequence = None
    if shutil.which('ppstest'):
        try:
            probe = subprocess.run(['timeout', '3', 'ppstest', PPS_DEVICE],
                                   capture_output=True, text=True, timeout=5)
            m = re.search(r'assert\s+[\d.]+,\s*sequence:\s*(\d+)', probe.stdout)
            if m:
                pulse_detected = True
                sequence = int(m.group(1))
        except Exception:
            pass
    else:
        # 无 ppstest 时退化为检查 chrony 是否引用 PPS 源
        rc, out, _ = run(['chronyc', 'sources'])
        pulse_detected = rc == 0 and 'PPS' in out

    # 提取 chrony 中 PPS 源的状态字符（#=已选中、+=可选、^?=不可达等）
    chrony_source = None
    rc, out, _ = run(['chronyc', 'sources'])
    if rc == 0:
        for line in out.splitlines():
            if 'PPS' in line or ' GPS ' in line:
                chrony_source = line.strip()
                break

    ok = pulse_detected
    code = 1 if ok else 2
    message = '信号正常' if ok else '设备存在但无脉冲信号（检查 GPS 天线/接线/pps 模块）'
    if not module_loaded:
        message += '；注意：lsmod 未见 pps_* 模块（若已内建至内核可忽略）'

    return jsonify({
        'code': code,
        'status': 'ok' if ok else 'fault',
        'device': PPS_DEVICE,
        'module_loaded': module_loaded,
        'pulse_detected': pulse_detected,
        'sequence': sequence,
        'chrony_source': chrony_source,
        'message': message
    })

# ==============================================
# GNSS 接收机状态接口（gpsd 卫星数 / 定位模式）
# ==============================================

GNSS_DEVICE = '/dev/ttyGNSS'

@app.route('/api/gnss/status', methods=['GET'])
def gnss_status():
    """获取 GNSS 接收机状态（卫星数、定位模式、经纬度）

    判据与 gnss_check.sh 一致：gpsd 运行 + 定位卫星数 >=4 视为正常。
    依赖 gpspipe（gpsd-clients）；未安装时 available=false 并给出提示。
    """
    info = {
        'available': False,
        'gpsd_active': False,
        'device': GNSS_DEVICE,
        'serial_present': os.path.exists(GNSS_DEVICE),
        'mode': None,
        'fix': 'unknown',
        'satellites_used': 0,
        'satellites_visible': 0,
        'lat': None,
        'lon': None,
        'alt': None,
        'time': None,
        'message': ''
    }

    rc, out, _ = run(['systemctl', 'is-active', 'gpsd'])
    gpsd_active = out.strip() == 'active'
    info['gpsd_active'] = gpsd_active
    if not gpsd_active:
        info['message'] = 'gpsd 未运行（检查 /etc/default/gpsd 的 DEVICES）'
        return jsonify(info)

    if not shutil.which('gpspipe'):
        info['message'] = '未安装 gpspipe（apt-get install gpsd-clients）'
        return jsonify(info)

    try:
        probe = subprocess.run(
            ['timeout', '5', 'gpspipe', '-w', '-n', '20'],
            capture_output=True, text=True, timeout=8
        )
    except Exception as e:
        info['message'] = f'gpspipe 执行失败: {e}'
        return jsonify(info)

    for line in probe.stdout.splitlines():
        line = line.strip()
        if not line.startswith('{'):
            continue
        try:
            obj = json.loads(line)
        except ValueError:
            continue
        cls = obj.get('class', '')
        if cls == 'TPV':
            if 'mode' in obj:
                info['mode'] = obj['mode']
            for k in ('lat', 'lon', 'alt', 'time'):
                if k in obj:
                    info[k] = obj[k]
        elif cls == 'SKY':
            sats = obj.get('satellites') or []
            info['satellites_visible'] = len(sats)
            info['satellites_used'] = sum(1 for s in sats if s.get('used'))

    info['available'] = True
    mode = info['mode']
    if mode == 3:
        info['fix'] = '3d'
    elif mode == 2:
        info['fix'] = '2d'
    else:
        info['fix'] = 'no_fix'

    used = info['satellites_used']
    if used >= 4:
        info['message'] = f'已定位：使用卫星 {used} 颗'
    elif used >= 1:
        info['message'] = f'卫星数偏少：{used} 颗（检查天线位置与天空遮挡）'
    else:
        info['message'] = f'gpsd 未定位（mode {mode if mode is not None else "?"}，检查天线/馈线/避雷器/模块供电）'
    return jsonify(info)

# ==============================================
# 集群状态接口
# ==============================================

def get_local_role():
    """判断本节点角色：优先看本机是否持有 VIP，其次看 keepalived 状态"""
    # 1. 本机是否持有 VIP（最可靠的判据）
    rc, out, _ = run(['ip', 'addr', 'show'])
    if rc == 0 and VIP_ADDRESS in out:
        return 'master'

    # 2. 查询 keepalived 最近的 VRRP 状态切换事件
    rc, out, _ = run(['journalctl', '-u', 'keepalived', '-n', '50', '--no-pager', '-o', 'cat'])
    if rc == 0:
        if 'Entering MASTER STATE' in out:
            return 'master'
        if 'Entering BACKUP STATE' in out:
            return 'backup'

    return 'backup'

@app.route('/api/cluster/status', methods=['GET'])
def cluster_status():
    """获取集群状态"""
    role = get_local_role()

    # 集群健康：调用监控脚本
    rc, _, _ = run(['/opt/ntp-server/scripts/cluster_monitor.sh', 'check'])
    health = 'healthy' if rc == 0 else 'unhealthy'

    # 探测各节点在线状态与同步情况（通过 chronyc 查询远端节点）
    nodes = []
    for node in CLUSTER_NODES:
        rc, out, _ = run(['ping', '-c', '1', '-W', '1', node['ip']])
        online = rc == 0
        node_info = {
            'name': node['name'],
            'ip': node['ip'],
            'role': 'master' if node['ip'] == get_master_ip() else 'backup',
            'status': 'online' if online else 'offline',
            'synced': False
        }
        # 尝试查询远端 chrony 状态
        if online:
            rc, out, _ = run(['chronyc', '-h', node['ip'], 'tracking'])
            if rc == 0:
                node_info['synced'] = True
        nodes.append(node_info)

    return jsonify({
        'role': role,
        'has_vip': VIP_ADDRESS in run(['ip', 'addr', 'show'])[1],
        'health': health,
        'vip_address': VIP_ADDRESS,
        'cluster_nodes': nodes
    })

def get_master_ip():
    """获取当前主节点IP（简化实现：VIP 持有者）"""
    rc, out, _ = run(['ip', 'addr', 'show'])
    if rc == 0 and VIP_ADDRESS in out:
        return get_local_ip()
    # VIP 不在本机时，默认对端为主（可按需完善）
    for node in CLUSTER_NODES:
        if node['ip'] != get_local_ip():
            return node['ip']
    return ''

def get_local_ip():
    """获取本机集群网口IP"""
    rc, out, _ = run(['hostname', '-I'])
    if rc == 0:
        ips = out.split()
        for ip in ips:
            if ip.startswith('10.0.0.'):
                return ip
        return ips[0] if ips else ''
    return ''

# ==============================================
# 系统信息接口
# ==============================================

@app.route('/api/system/info', methods=['GET'])
def system_info():
    """获取系统信息"""
    try:
        # CPU 使用率（读取 /proc/stat 两次采样）
        cpu_usage = get_cpu_usage()

        # 内存信息（读取 /proc/meminfo，比解析 free 更稳定）
        meminfo = {}
        with open('/proc/meminfo') as f:
            for line in f:
                parts = line.split()
                meminfo[parts[0].rstrip(':')] = int(parts[1])  # kB
        mem_total = meminfo.get('MemTotal', 0) / 1024
        mem_available = meminfo.get('MemAvailable', 0) / 1024
        mem_used = mem_total - mem_available
        mem_percent = int(mem_used / mem_total * 100) if mem_total > 0 else 0

        # 磁盘信息
        usage = shutil.disk_usage('/')
        disk_percent = int(usage.used / usage.total * 100)

        # 负载
        load1, load5, load15 = os.getloadavg()

        # 运行时间
        with open('/proc/uptime') as f:
            uptime_sec = float(f.read().split()[0])
        days = int(uptime_sec // 86400)
        hours = int(uptime_sec % 86400 // 3600)
        minutes = int(uptime_sec % 3600 // 60)

        return jsonify({
            'cpu_usage': f"{cpu_usage}%",
            'memory': {
                'total': f"{mem_total:.0f} MB",
                'used': f"{mem_used:.0f} MB",
                'percent': f"{mem_percent}%"
            },
            'disk_usage': f"{disk_percent}%",
            'load': f"{load1:.2f}",
            'uptime': f"{days}天 {hours}小时 {minutes}分钟"
        })
    except Exception as e:
        return jsonify({'status': 'error', 'message': str(e)}), 500

_last_cpu = None

def get_cpu_usage():
    """两次采样 /proc/stat 计算CPU使用率"""
    global _last_cpu
    def read_cpu():
        with open('/proc/stat') as f:
            parts = f.readline().split()[1:]
        vals = list(map(int, parts))
        idle = vals[3] + vals[4]  # idle + iowait
        total = sum(vals)
        return idle, total

    cur_idle, cur_total = read_cpu()
    if _last_cpu is None:
        _last_cpu = (cur_idle, cur_total)
        return 0.0

    last_idle, last_total = _last_cpu
    _last_cpu = (cur_idle, cur_total)

    idle_delta = cur_idle - last_idle
    total_delta = cur_total - last_total
    if total_delta == 0:
        return 0.0
    usage = (1 - idle_delta / total_delta) * 100
    return round(usage, 1)

# ==============================================
# 操作接口（需要 Bearer Token）
# ==============================================

@app.route('/api/ntp/sync', methods=['POST'])
def sync_time():
    """手动同步时间"""
    auth_err = require_token()
    if auth_err:
        return auth_err

    rc, out, err = run(['chronyc', 'makestep'])
    if rc == 0:
        return jsonify({'status': 'success', 'message': '时间同步成功'})
    return jsonify({'status': 'error', 'message': err}), 500

@app.route('/api/ntp/restart', methods=['POST'])
def restart_ntp():
    """重启NTP服务"""
    auth_err = require_token()
    if auth_err:
        return auth_err

    rc, out, err = run(['systemctl', 'restart', 'chronyd'])
    if rc == 0:
        return jsonify({'status': 'success', 'message': 'NTP服务已重启'})
    return jsonify({'status': 'error', 'message': err}), 500

# ==============================================
# 告警接收（Alertmanager webhook）
# ==============================================

ALERT_LOG = '/var/log/ntp-alerts.log'

@app.route('/api/alerts', methods=['POST'])
def receive_alerts():
    """接收 Alertmanager 发送的告警并记录"""
    try:
        alerts = request.get_json(force=True, silent=True) or {}
        with open(ALERT_LOG, 'a') as f:
            f.write(json.dumps({
                'received_at': time.strftime('%Y-%m-%d %H:%M:%S'),
                'alerts': alerts
            }, ensure_ascii=False) + '\n')
        return jsonify({'status': 'ok'})
    except Exception as e:
        return jsonify({'status': 'error', 'message': str(e)}), 500

# ==============================================
# 辅助函数
# ==============================================

def parse_chronyc_output(output):
    """解析chronyc tracking输出"""
    info = {}
    for line in output.split('\n'):
        line = line.strip()
        if not line:
            continue
        # 用冒号分割键值，兼容不同版本 chrony 的输出格式
        if ':' in line:
            key, _, value = line.partition(':')
            key = key.strip().lower().replace(' ', '_')
            value = value.strip()
            info[key] = value
    # 统一常用字段命名
    # 注意：chronyc tracking 实际字段为 "Last offset"（解析后 key 为 last_offset），
    # 并不存在单独的 "Offset"，前端与健康检查统一使用 offset
    if 'offset' not in info and 'last_offset' in info:
        info['offset'] = info['last_offset']
    if 'offset' in info:
        info['offset'] = info['offset'].split()[0]
    if 'jitter' in info:
        info['jitter'] = info['jitter'].split()[0]
    if 'stratum' in info:
        m = re.search(r'\d+', info['stratum'])
        if m:
            info['stratum'] = m.group()
    if 'refid' in info:
        info['refid'] = info['refid'].split()[0]
    return info

def get_selected_jitter():
    """从 chronyc sourcestats 取当前选中源的 Std Dev（秒），作为抖动估计

    chronyc tracking 输出没有 Jitter 字段；Std Dev 来自已选中源（*）的
    sourcestats 行最后一列，单位可能为 ns/us/ms/s。
    """
    rc, out, _ = run(['chronyc', 'sources'])
    if rc != 0:
        return None
    addr = ''
    for line in out.splitlines():
        parts = line.split()
        if len(parts) >= 2 and '*' in parts[0]:
            addr = parts[1]
            break
    if not addr:
        return None

    rc, out, _ = run(['chronyc', 'sourcestats'])
    if rc != 0:
        return None
    scale = {'ns': 1e-9, 'us': 1e-6, 'ms': 1e-3, 's': 1.0}
    for line in out.splitlines():
        parts = line.split()
        if len(parts) >= 2 and parts[0] == addr:
            val = parts[-1]
            for suffix, factor in scale.items():
                if val.endswith(suffix):
                    try:
                        return float(val[:-len(suffix)]) * factor
                    except ValueError:
                        return None
            try:
                return float(val)
            except ValueError:
                return None
    return None

def parse_sources_output(output):
    """解析chronyc sources输出"""
    sources = []
    lines = output.split('\n')[2:]
    for line in lines:
        if line.strip():
            parts = line.split()
            if len(parts) >= 5:
                sources.append({
                    'address': parts[3],
                    'status': parts[0],
                    'stratum': parts[2],
                    'offset': parts[4]
                })
    return sources

def parse_clients_output(output):
    """解析chronyc clients输出"""
    clients = []
    lines = output.split('\n')[2:]
    for line in lines:
        if line.strip():
            parts = line.split()
            if len(parts) >= 5:
                clients.append({
                    'ip': parts[0],
                    'port': parts[1],
                    'host': parts[2],
                    'stratum': parts[3],
                    'poll': parts[4]
                })
    return clients

# ==============================================
# 启动服务
# ==============================================

if __name__ == '__main__':
    # 开发模式；生产部署请用 gunicorn 并绑定 127.0.0.1，由 nginx 反代
    app.run(host='127.0.0.1', port=5000, debug=False)