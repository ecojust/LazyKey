#!/usr/bin/env python3
"""推送当前分支，直连失败时复用 pull.py 的代理探测。"""

import argparse
import shutil
import subprocess
import sys

from pull import DIRECT_TIMEOUT, display_proxy, git, log, proxy_candidates, proxy_reachable

PUSH_TIMEOUT = 300


def push(remote, target, set_upstream, dry_run=False):
    args = ['push', '--porcelain']
    if dry_run:
        args.append('--dry-run')
    elif set_upstream:
        args.append('--set-upstream')
    args.extend(['--', remote, f'HEAD:{target}'])

    url = git(['remote', 'get-url', '--push', '--', remote]).stdout.strip()
    proxies = proxy_candidates() if url.startswith(('https://', 'http://')) else []
    action = '推送预检' if dry_run else '推送'

    for proxy in [None, *proxies]:
        if proxy and not proxy_reachable(proxy):
            continue
        label = f'代理 {display_proxy(proxy)}' if proxy else '直连'
        log(f'正在尝试{label}{action}…')
        # 覆盖 Git 配置中的默认代理，仅对本次命令生效。
        config = [] if proxy else ['-c', 'http.proxy=']
        try:
            if not proxy:
                log(f'直连最多 {DIRECT_TIMEOUT} 秒，超时自动切换代理')
            result = git(config + args, proxy=proxy, timeout=PUSH_TIMEOUT if proxy else DIRECT_TIMEOUT)
        except subprocess.TimeoutExpired:
            log(f'{label}超时')
            continue
        if result.stdout:
            print(result.stdout, end='')
        if result.stderr:
            print(result.stderr, file=sys.stderr, end='')
        if result.returncode == 0:
            log(f'{label}{action}成功')
            return 0
        if any(line.startswith('!') for line in result.stdout.splitlines()):
            log('远端拒绝推送，请检查分支更新或保护规则。未强制推送。')
            return result.returncode
        if any(msg in result.stderr.lower() for msg in
               ('authentication failed', 'permission denied', 'returned error: 403')):
            log('请检查 Git 登录状态和仓库写入权限。')
            return result.returncode
    log(f'未确认{action}成功。本地提交已保留。')
    return 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--dry-run', action='store_true', help='仅预检推送，不提交、不更新远端')
    parser.add_argument('-m', '--message', help='先提交暂存区，再推送。省略时仅推送已有提交')
    parser.add_argument('-a', '--all', action='store_true',
                        help='先暂存全部未忽略的改动（包括新增和删除），需配合 -m')
    options = parser.parse_args()
    if options.dry_run and (options.all or options.message is not None):
        parser.error('--dry-run 不能与 -a 或 -m 一起使用')
    if options.message is not None and not options.message.strip():
        parser.error('提交信息不能为空')
    if options.all and not options.message:
        parser.error('--all 需要提供 -m 提交信息')
    if not shutil.which('git'):
        parser.error('未找到 git')
    if git(['status', '-sb'], capture=False).returncode:
        return 1
    branch = git(['symbolic-ref', '--quiet', '--short', 'HEAD']).stdout.strip()
    if not branch:
        parser.error('当前不在分支上')
    remote = git(['config', '--get', f'branch.{branch}.remote']).stdout.strip() or 'origin'
    merge = git(['config', '--get', f'branch.{branch}.merge']).stdout.strip()
    target = merge or f'refs/heads/{branch}'
    if remote == '.' or not target.startswith('refs/heads/') or git(
            ['remote', 'get-url', '--push', '--', remote]).returncode:
        parser.error('请先配置有效的远端仓库和上游分支')
    log(f'当前分支 {branch} → {remote}/{target[len("refs/heads/"):]}')
    conflicts = git(['ls-files', '--unmerged'])
    if conflicts.returncode or conflicts.stdout:
        parser.error('存在未解决的合并冲突，请处理后再运行')
    if options.all and git(['add', '-A'], capture=False).returncode:
        return 1
    if options.message:
        diff = git(['diff', '--cached', '--quiet', '--exit-code'])
        if diff.returncode == 0:
            parser.error('没有暂存改动。请先 git add，或使用 --all。仅推送已有提交请省略 -m')
        if diff.returncode != 1 or git(['diff', '--cached', '--check'], capture=False).returncode:
            return 1
        if git(['commit', '-m', options.message], capture=False).returncode:
            return 1
    code = push(remote, target, not merge, options.dry_run)
    status = git(['status', '-sb'], capture=False)
    return code or status.returncode


if __name__ == '__main__':
    raise SystemExit(main())
