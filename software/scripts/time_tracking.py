# NTP集群 - 时间溯源日志
# 版本: v1.0
# 日期: 2026-04-29

import subprocess
import json
import time
import os
from datetime import datetime

# 配置参数
LOG_DIR = "/var/log/ntp-tracking"
LOG_FILE = os.path.join(LOG_DIR, "time-tracking.log")
MAX_LOG_SIZE = 100 * 1024 * 1024  # 100MB
MAX_LOG_FILES = 10

def ensure_log_dir():
    """确保日志目录存在"""
    if not os.path.exists(LOG_DIR):
        os.makedirs(LOG_DIR)

def get_ntp_status():
    """获取当前NTP状态"""
    try:
        result = subprocess.run(['chronyc', 'tracking'], 
                              capture_output=True, text=True)
        return parse_tracking_output(result.stdout)
    except Exception as e:
        return {'error': str(e)}

def parse_tracking_output(output):
    """解析chronyc tracking输出"""
    info = {}
    for line in output.split('\n'):
        parts = line.split()
        if len(parts) >= 2:
            key = parts[0].replace(':', '').lower()
            info[key] = ' '.join(parts[1:])
    return info

def get_system_time():
    """获取系统时间"""
    now = datetime.now()
    return {
        'datetime': now.isoformat(),
        'timestamp': time.time(),
        'utc': datetime.utcnow().isoformat()
    }

def log_time_sync():
    """记录时间同步日志"""
    ensure_log_dir()
    
    # 获取状态信息
    ntp_status = get_ntp_status()
    system_time = get_system_time()
    
    # 构建日志条目
    log_entry = {
        'timestamp': system_time['timestamp'],
        'datetime': system_time['datetime'],
        'utc': system_time['utc'],
        'ntp': ntp_status
    }
    
    # 写入日志文件
    with open(LOG_FILE, 'a') as f:
        f.write(json.dumps(log_entry) + '\n')
    
    # 检查日志文件大小，进行轮转
    check_log_rotation()

def check_log_rotation():
    """检查并轮转日志文件"""
    if os.path.exists(LOG_FILE):
        file_size = os.path.getsize(LOG_FILE)
        if file_size > MAX_LOG_SIZE:
            # 轮转日志
            for i in range(MAX_LOG_FILES - 1, 0, -1):
                old_file = f"{LOG_FILE}.{i}"
                new_file = f"{LOG_FILE}.{i + 1}"
                if os.path.exists(old_file):
                    os.rename(old_file, new_file)
            
            # 重命名当前日志
            os.rename(LOG_FILE, f"{LOG_FILE}.1")

def query_history(start_time=None, end_time=None, limit=100):
    """查询历史时间同步记录"""
    ensure_log_dir()
    
    if not os.path.exists(LOG_FILE):
        return []
    
    records = []
    with open(LOG_FILE, 'r') as f:
        for line in f:
            try:
                record = json.loads(line)
                timestamp = record.get('timestamp', 0)
                
                # 时间范围过滤
                if start_time and timestamp < start_time:
                    continue
                if end_time and timestamp > end_time:
                    continue
                
                records.append(record)
            except json.JSONDecodeError:
                continue
    
    # 按时间戳排序并限制数量
    records.sort(key=lambda x: x['timestamp'], reverse=True)
    return records[:limit]

def generate_report(days=7):
    """生成时间同步报告"""
    end_time = time.time()
    start_time = end_time - (days * 24 * 60 * 60)
    
    records = query_history(start_time, end_time)
    
    if not records:
        return {'error': '没有找到记录'}
    
    # 统计分析
    offsets = []
    jitters = []
    stratum_counts = {}
    
    for record in records:
        ntp = record.get('ntp', {})
        offset = ntp.get('offset', '0')
        jitter = ntp.get('jitter', '0')
        stratum = ntp.get('stratum', 'N/A')
        
        try:
            offsets.append(float(offset))
            jitters.append(float(jitter))
        except ValueError:
            pass
        
        stratum_counts[stratum] = stratum_counts.get(stratum, 0) + 1
    
    # 计算统计值
    report = {
        'period': f"{days}天",
        'total_records': len(records),
        'offset': {
            'min': min(offsets) if offsets else 0,
            'max': max(offsets) if offsets else 0,
            'avg': sum(offsets) / len(offsets) if offsets else 0
        },
        'jitter': {
            'min': min(jitters) if jitters else 0,
            'max': max(jitters) if jitters else 0,
            'avg': sum(jitters) / len(jitters) if jitters else 0
        },
        'stratum_distribution': stratum_counts,
        'first_record': records[-1]['datetime'] if records else None,
        'last_record': records[0]['datetime'] if records else None
    }
    
    return report

def main():
    """主函数"""
    import argparse
    
    parser = argparse.ArgumentParser(description='NTP时间溯源工具')
    parser.add_argument('--log', action='store_true', help='记录时间同步状态')
    parser.add_argument('--query', action='store_true', help='查询历史记录')
    parser.add_argument('--report', type=int, default=7, help='生成报告（天数）')
    parser.add_argument('--limit', type=int, default=100, help='查询限制数量')
    
    args = parser.parse_args()
    
    if args.log:
        log_time_sync()
        print("时间同步状态已记录")
    
    elif args.query:
        records = query_history(limit=args.limit)
        for record in records:
            print(json.dumps(record, indent=2, ensure_ascii=False))
    
    elif args.report:
        report = generate_report(args.report)
        print(json.dumps(report, indent=2, ensure_ascii=False))
    
    else:
        parser.print_help()

if __name__ == '__main__':
    main()