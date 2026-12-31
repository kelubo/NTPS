# NTP集群 - 配置管理工具
# 版本: v1.0
# 日期: 2026-04-29

import os
import json
import shutil
import subprocess

# 配置目录
CONFIG_DIR = "/opt/ntp-server/config"
BACKUP_DIR = "/backup/ntp-config"

def load_config(config_name):
    """加载配置文件"""
    config_path = os.path.join(CONFIG_DIR, config_name)
    
    if os.path.exists(config_path):
        if config_name.endswith('.json'):
            with open(config_path, 'r') as f:
                return json.load(f)
        else:
            with open(config_path, 'r') as f:
                return f.read()
    else:
        return None

def save_config(config_name, content):
    """保存配置文件"""
    config_path = os.path.join(CONFIG_DIR, config_name)
    
    if isinstance(content, dict):
        with open(config_path, 'w') as f:
            json.dump(content, f, indent=2)
    else:
        with open(config_path, 'w') as f:
            f.write(content)
    
    return True

def backup_config():
    """备份所有配置文件"""
    import time
    backup_name = f"config-backup-{time.strftime('%Y%m%d-%H%M%S')}"
    backup_path = os.path.join(BACKUP_DIR, backup_name)
    
    if not os.path.exists(BACKUP_DIR):
        os.makedirs(BACKUP_DIR)
    
    shutil.make_archive(backup_path, 'tar', CONFIG_DIR)
    return backup_path

def restore_config(backup_file):
    """从备份恢复配置"""
    if os.path.exists(backup_file):
        shutil.unpack_archive(backup_file, CONFIG_DIR)
        return True
    return False

def sync_config(target_host):
    """同步配置到目标主机"""
    try:
        result = subprocess.run([
            'rsync', '-avz',
            CONFIG_DIR + '/',
            f'root@{target_host}:/opt/ntp-server/config/'
        ], capture_output=True, text=True)
        
        if result.returncode == 0:
            return {'status': 'success', 'message': '配置同步成功'}
        else:
            return {'status': 'error', 'message': result.stderr}
    except Exception as e:
        return {'status': 'error', 'message': str(e)}

def validate_config():
    """验证配置文件"""
    errors = []
    
    # 检查chrony配置
    chrony_config = load_config('chrony.conf')
    if chrony_config:
        if 'server' not in chrony_config and 'refclock' not in chrony_config:
            errors.append('chrony.conf: 缺少时间源配置')
    else:
        errors.append('chrony.conf: 文件不存在')
    
    # 检查网络配置
    network_config = load_config('interfaces')
    if network_config:
        if 'eth0' not in network_config:
            errors.append('interfaces: 缺少eth0配置')
    else:
        errors.append('interfaces: 文件不存在')
    
    # 检查防火墙配置
    iptables_config = load_config('iptables.rules')
    if iptables_config:
        if '-A INPUT -p udp --dport 123' not in iptables_config:
            errors.append('iptables.rules: 缺少NTP端口规则')
    else:
        errors.append('iptables.rules: 文件不存在')
    
    return errors

def diff_config(config_name, compare_with):
    """比较配置文件差异"""
    config1 = load_config(config_name)
    config2 = load_config(compare_with)
    
    if not config1 or not config2:
        return {'error': '配置文件不存在'}
    
    # 简单的差异比较
    diff_lines = []
    lines1 = config1.split('\n')
    lines2 = config2.split('\n')
    
    max_lines = max(len(lines1), len(lines2))
    
    for i in range(max_lines):
        line1 = lines1[i] if i < len(lines1) else ''
        line2 = lines2[i] if i < len(lines2) else ''
        
        if line1 != line2:
            diff_lines.append({
                'line': i + 1,
                'original': line1,
                'new': line2
            })
    
    return {'differences': diff_lines}

def main():
    """主函数"""
    import argparse
    
    parser = argparse.ArgumentParser(description='NTP配置管理工具')
    parser.add_argument('--load', type=str, help='加载配置文件')
    parser.add_argument('--save', type=str, help='保存配置文件')
    parser.add_argument('--backup', action='store_true', help='备份所有配置')
    parser.add_argument('--restore', type=str, help='从备份恢复配置')
    parser.add_argument('--sync', type=str, help='同步配置到目标主机')
    parser.add_argument('--validate', action='store_true', help='验证配置文件')
    parser.add_argument('--diff', nargs=2, metavar=('CONFIG1', 'CONFIG2'), 
                       help='比较两个配置文件')
    
    args = parser.parse_args()
    
    if args.load:
        config = load_config(args.load)
        if config:
            print(config)
        else:
            print(f"配置文件 {args.load} 不存在")
    
    elif args.save:
        content = input("请输入配置内容: ")
        if save_config(args.save, content):
            print(f"配置已保存到 {args.save}")
    
    elif args.backup:
        backup_path = backup_config()
        print(f"配置已备份到 {backup_path}")
    
    elif args.restore:
        if restore_config(args.restore):
            print("配置恢复成功")
        else:
            print("配置恢复失败")
    
    elif args.sync:
        result = sync_config(args.sync)
        print(json.dumps(result, indent=2))
    
    elif args.validate:
        errors = validate_config()
        if errors:
            print("配置验证失败，发现以下问题:")
            for error in errors:
                print(f"  - {error}")
        else:
            print("配置验证通过")
    
    elif args.diff:
        result = diff_config(args.diff[0], args.diff[1])
        print(json.dumps(result, indent=2))
    
    else:
        parser.print_help()

if __name__ == '__main__':
    main()