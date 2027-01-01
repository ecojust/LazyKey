#!/usr/bin/env python3
"""拉取当前分支最新代码；直连 GitHub 失败时自动使用本机代理。"""

import argparse
import datetime
import os
import re
import signal
import shutil
import socket
import subprocess
import sys
import urllib.parse
from pathlib import Path

ROOT = Path(__file__).resolve().parent
PROXY_ENV_KEYS = ('HTTPS_PROXY', 'https_proxy', 'HTTP_PROXY', 'http_proxy', 'ALL_PROXY', 'all_proxy')
DIRECT_TIMEOUT = 10
FETCH_TIMEOUT = 120


def log(message):
    print(f'[{datetime.datetime.now():%H:%M:%S}] {message}', flush=True)


def git(args, *, proxy=None, capture=True, timeout=None):
    env = os.environ.copy()
    for key in PROXY_ENV_KEYS + ('NO_PROXY', 'no_proxy'):
        env.pop(key, None)
    if proxy:
        for key in PROXY_ENV_KEYS:
            env[key] = proxy
        env['NO_PROXY'] = env['no_proxy'] = ''
    env['GIT_TERMINAL_PROMPT'] = '0'
    # Git starts transport helpers. Stop the whole attempt before retrying.
    with subprocess.Popen(
        ['git', *args], cwd=ROOT, env=env, text=True,
        stdout=subprocess.PIPE if capture else None,
        stderr=subprocess.PIPE if capture else None,
        start_new_session=os.name == 'posix' and timeout is not None,
    ) as proc:
        try:
            stdout, stderr = proc.communicate(timeout=timeout)
        except subprocess.TimeoutExpired:
            if os.name == 'posix':
                try:
                    os.killpg(proc.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
            else:
                proc.kill()
            proc.communicate()
            raise
        return subprocess.CompletedProcess(proc.args, proc.returncode, stdout, stderr)


def tcp_reachable(host, port, timeout=3):
    try:
        with socket.create_connection((host, port), timeout=timeout):
            return True
    except OSError:
        return False


def parse_proxy(value):
    if not value:
        return None
    value = value.strip()
    if not value:
        return None
    if '://' not in value:
        value = 'http://' + value
    parts = urllib.parse.urlsplit(value)
    if parts.scheme not in ('http', 'https', 'socks5', 'socks5h', 'socks4', 'socks4a') or not parts.hostname:
        return None
    return value


def system_proxies():
    if sys.platform != 'darwin' or not shutil.which('scutil'):
        return []
    try:
        output = subprocess.run(['scutil', '--proxy'], capture_output=True, text=True, check=True).stdout
    except (OSError, subprocess.CalledProcessError):
        return []
    values = {}
    for line in output.splitlines():
        match = re.match(r'\s*([A-Za-z]+)\s*:\s*(.*)', line)
        if match:
            values[match.group(1)] = match.group(2).strip()
    proxies = []
    for enabled, host, port, scheme in (
        ('HTTPSEnable', 'HTTPSProxy', 'HTTPSPort', 'http'),
        ('HTTPEnable', 'HTTPProxy', 'HTTPPort', 'http'),
        ('SOCKSEnable', 'SOCKSProxy', 'SOCKSPort', 'socks5h'),
    ):
        if values.get(enabled) == '1' and values.get(host) and values.get(port):
            proxies.append(f'{scheme}://{values[host]}:{values[port]}')
    return proxies


def proxy_candidates():
    candidates = []

    def add(value):
        normalized = parse_proxy(value)
        if normalized and normalized not in candidates:
            candidates.append(normalized)

    for key in PROXY_ENV_KEYS:
        add(os.environ.get(key))
    for key in ('http.proxy', 'https.proxy'):
        result = git(['config', '--get', key])
        if result.returncode == 0:
            add(result.stdout)
    for value in system_proxies():
        add(value)
    add('http://127.0.0.1:6864')
    return candidates


def display_proxy(proxy):
    parts = urllib.parse.urlsplit(proxy)
    host = parts.hostname or ''
    if ':' in host:
        host = f'[{host}]'
    netloc = host
    if parts.port:
        netloc = f'{netloc}:{parts.port}'
    return urllib.parse.urlunsplit((parts.scheme, netloc, '', '', ''))


def proxy_reachable(proxy):
    parts = urllib.parse.urlsplit(proxy)
    if not parts.hostname:
        return False
    try:
        port = parts.port or (443 if parts.scheme == 'https' else 80 if parts.scheme == 'http' else 1080)
    except ValueError:
        return False
    return tcp_reachable(parts.hostname, port)


def main():
    parser = argparse.ArgumentParser(description='拉取当前分支最新代码')
    parser.add_argument('--proxy', action='store_true', help='跳过直连，直接使用本机代理')
    args = parser.parse_args()

    if hasattr(sys.stdout, 'reconfigure'):
        sys.stdout.reconfigure(line_buffering=True)
    if not shutil.which('git'):
        raise SystemExit('未找到 git')
    branch = git(['rev-parse', '--abbrev-ref', 'HEAD']).stdout.strip()
    if not branch or branch == 'HEAD':
        raise SystemExit('当前不在任何分支上')

    remote_result = git(['config', '--get', f'branch.{branch}.remote'])
    remote = remote_result.stdout.strip() if remote_result.returncode == 0 else ''
    remote = remote or 'origin'
    upstream_result = git(['rev-parse', '--abbrev-ref', '--symbolic-full-name', '@{u}'])
    upstream = upstream_result.stdout.strip() if upstream_result.returncode == 0 else ''
    upstream = upstream or f'{remote}/{branch}'

    log(f'当前分支：{branch}，远端：{remote}，上游：{upstream}')
    proxies = proxy_candidates()
    candidates = proxies if args.proxy else [None] + proxies

    last_error = ''
    fetched = False
    for proxy in candidates:
        if proxy and not proxy_reachable(proxy):
            log(f'跳过不可达代理：{display_proxy(proxy)}')
            continue

        label = '直连' if proxy is None else f'代理 {display_proxy(proxy)}'
        if proxy:
            log(f'使用代理：{display_proxy(proxy)}')
        else:
            log(f'使用直连，最多 {DIRECT_TIMEOUT} 秒，超时自动切换代理')
        log(f'正在拉取 {remote} ...')
        try:
            config = [] if proxy else ['-c', 'http.proxy=']
            result = git(config + ['fetch', '--progress', remote], proxy=proxy, capture=False,
                         timeout=FETCH_TIMEOUT if proxy else DIRECT_TIMEOUT)
        except subprocess.TimeoutExpired:
            last_error = '连接超时'
            log(f'{label} 连接超时，继续尝试...')
            continue
        if result.returncode == 0:
            fetched = True
            log(f'{label} 拉取成功')
            break
        last_error = f'git fetch 失败（退出码 {result.returncode}）'
        log(f'{label} 拉取失败，继续尝试...')

    if not fetched:
        log('无法获取远端更新，未修改工作区。')
        if last_error:
            log(f'失败原因：{last_error}')
        return 1

    log(f'正在同步 {upstream} ...')
    result = git(['rebase', '--autostash', upstream], capture=False)
    if result.returncode != 0:
        log('同步远端更新失败，请手动处理冲突。')
        return result.returncode
    latest = git(['log', '-1', '--oneline']).stdout.strip()
    log(f'已同步 {upstream}')
    log(f'当前提交：{latest}')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
