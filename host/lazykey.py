#!/usr/bin/env python3
"""LazyKey LAN receiver and local-only configuration web server (stdlib)."""
from __future__ import annotations
import argparse
from collections import OrderedDict
import hmac
import ipaddress
import json
import os
from pathlib import Path
import queue
import re
import secrets
import socket
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

EVENTS = ('tap', 'long')
BINDINGS = ('tap', 'tap2', 'long')
MODS = {'cmd', 'ctrl', 'alt', 'shift'}
SPECIAL_CODES = {'enter': 36, 'escape': 53, 'space': 49, 'tab': 48,
                 'backspace': 51, 'delete': 117, 'left': 123, 'right': 124,
                 'up': 126, 'down': 125, 'home': 115, 'end': 119,
                 'pageup': 116, 'pagedown': 121,
                 'f1': 122, 'f2': 120, 'f3': 99, 'f4': 118, 'f5': 96,
                 'f6': 97, 'f7': 98, 'f8': 100, 'f9': 101, 'f10': 109,
                 'f11': 103, 'f12': 111}
# macOS hardware keycodes (ANSI Latin layout); keycode actions do not depend on
# a user-supplied AppleScript string, never run a shell.
KEY_CODES = dict(SPECIAL_CODES)
# Explicit ASCII letters/digits are unambiguous on an ANSI layout.
KEY_CODES.update({'a':0,'b':11,'c':8,'d':2,'e':14,'f':3,'g':5,
'h':4,'i':34,'j':38,'k':40,'l':37,'m':46,'n':45,'o':31,'p':35,
'q':12,'r':15,'s':1,'t':17,'u':32,'v':9,'w':13,'x':7,'y':16,'z':6,
'0':29,'1':18,'2':19,'3':20,'4':21,'5':23,'6':22,'7':26,'8':28,'9':25,
'-':27,'=':24,',':43,'.':47,'/':44,';':41,'[':33,']':30,"'":39,
'\\':42,'`':50})
MOD_APPLESCRIPT = {'cmd':'command down','ctrl':'control down',
                   'alt':'option down','shift':'shift down'}
ID_RE = re.compile(r'^[A-Za-z0-9._:-]{1,100}$')
BODY_LIMIT = 8192
ACTION_TTL = 2.0

def empty_bindings():
    return [{'label': f'K{i}', 'tap': {'type':'none'}, 'tap2': {'type':'none'}, 'long': {'type':'none'}}
            for i in range(1,7)]

def validate_action(action):
    if not isinstance(action, dict):
        raise ValueError('动作必须是对象')
    kind = action.get('type')
    if kind == 'none':
        return {'type': 'none'}
    if kind == 'shortcut':
        key = action.get('key')
        mods = action.get('mods', [])
        if not isinstance(key,str) or key not in KEY_CODES:
            raise ValueError('不支持的键')
        if not isinstance(mods,list) or any(not isinstance(m,str) or m not in MODS for m in mods) or len(set(mods))!=len(mods):
            raise ValueError('不支持的组合键')
        return {'type':'shortcut', 'key':key, 'mods':sorted(mods)}
    if kind == 'app':
        bundle = action.get('bundle')
        if not isinstance(bundle,str) or not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9.-]{0,149}',bundle) or '.' not in bundle:
            raise ValueError('请输入 macOS App Bundle ID，例如 com.apple.Safari')
        return {'type':'app','bundle':bundle}
    if kind == 'url':
        url = action.get('url')
        if not isinstance(url,str) or len(url)>500 or any(ord(c)<32 or c.isspace() for c in url):
            raise ValueError('网址格式错误')
        parsed = urlsplit(url)
        if parsed.scheme not in ('http','https') or not parsed.hostname or parsed.username or parsed.password:
            raise ValueError('仅允许 http/https 网页')
        return {'type':'url','url':url}
    raise ValueError('不支持的动作类型')

def validate_bindings(rows):
    if not isinstance(rows,list) or len(rows)!=6:
        raise ValueError('需要六个按键配置')
    result=[]
    for row in rows:
        if not isinstance(row,dict):
            raise ValueError('按键配置无效')
        label=row.get('label')
        if not isinstance(label,str) or not label.strip() or len(label)>24 or any(ord(c)<32 for c in label):
            raise ValueError('标签须为 1–24 个字符')
        result.append({'label': label.strip(), **{event:validate_action(row.get(event, {'type':'none'}) if event=='tap2' else row.get(event)) for event in BINDINGS}})
    return result

def execute(action, dry_run=False):
    """Only fixed executable paths and validated args; no arbitrary command API."""
    action=validate_action(action)
    if action['type']=='none':
        return '未配置'
    if dry_run:
        return '模拟：' + action['type']
    if sys.platform!='darwin':
        raise RuntimeError('当前真机执行器仅支持 macOS；使用 --dry-run 验证其他电脑')
    if action['type']=='shortcut':
        modifiers = ', '.join(MOD_APPLESCRIPT[m] for m in action['mods'])
        script = 'tell application "System Events" to key code '+str(KEY_CODES[action['key']])
        if modifiers:
            script += ' using {' + modifiers + '}'
        args=['/usr/bin/osascript','-e',script]
    elif action['type']=='app':
        args=['/usr/bin/open','-b',action['bundle']]
    else:
        args=['/usr/bin/open',action['url']]
    subprocess.run(args,check=True,timeout=5,capture_output=True)
    return '完成'

class Store:
    def __init__(self,path):
        self.path=Path(path)
        self.lock=threading.RLock()
        self.csrf=secrets.token_urlsafe(32)
        self.revision=0
        if self.path.exists():
            data=json.loads(self.path.read_text(encoding='utf-8'))
            self.token=data['token']
            if not isinstance(self.token,str) or len(self.token)<32:
                raise ValueError('配对令牌不合法')
            self.bindings=validate_bindings(data['bindings'])
            self.key_count=data.get('keyCount',6)  # Preserve existing six-key installations.
            if type(self.key_count)!=int or self.key_count not in (4,6):
                raise ValueError('按键数量必须为 4 或 6')
            os.chmod(self.path,0o600)
        else:
            self.token=secrets.token_urlsafe(32)
            self.bindings=empty_bindings()
            self.key_count=4
            self.save(self.bindings)
    def save(self,rows,key_count=None):
        rows=validate_bindings(rows)
        with self.lock:
            key_count=self.key_count if key_count is None else key_count
            if type(key_count)!=int or key_count not in (4,6):
                raise ValueError('按键数量必须为 4 或 6')
            self.path.parent.mkdir(mode=0o700,parents=True,exist_ok=True)
            temp=self.path.with_name(self.path.name+'.tmp')
            fd=os.open(temp,os.O_WRONLY|os.O_CREAT|os.O_TRUNC,0o600)
            with os.fdopen(fd,'w',encoding='utf-8') as f:
                json.dump({'token':self.token,'bindings':rows,'keyCount':key_count},f,ensure_ascii=False,indent=2)
                f.flush()
                os.fsync(f.fileno())
            os.chmod(temp,0o600)
            os.replace(temp,self.path)
            self.bindings=rows
            self.key_count=key_count
            self.revision+=1
    def snapshot(self):
        with self.lock:
            return json.loads(json.dumps(self.bindings))
    def rotate(self):
        with self.lock:
            old=self.token
            self.token=secrets.token_urlsafe(32)
            try: self.save(self.bindings)
            except Exception:
                self.token=old
                raise

class Receiver:
    def __init__(self,store,dry_run=False,executor=execute):
        self.store=store
        self.dry_run=dry_run
        self.executor=executor
        self.queue=queue.Queue(maxsize=32)
        self.lock=threading.RLock()
        self.seen=OrderedDict()
        self.recent=[]
        self.device={}
        self.last_event_key=None
        self.phase_revision=-1
        self.next_second={}
        self.worker=threading.Thread(target=self._work,daemon=True)
        self.worker.start()
    def receive(self,data,token,peer):
        with self.store.lock:
            if not isinstance(token,str) or not hmac.compare_digest(token.encode('utf-8'),self.store.token.encode('utf-8')):
                return 401, {'error':'未配对'}
            if not isinstance(data,dict):
                return 400, {'error':'消息无效'}
            dev, bid, event, eid=(data.get(k) for k in ('device','button','event','id'))
            if not isinstance(dev,str) or not ID_RE.fullmatch(dev) or type(bid)!=int or not 1<=bid<=6 or event not in EVENTS or not isinstance(eid,str) or not ID_RE.fullmatch(eid):
                return 400, {'error':'消息字段无效'}
            if bid>self.store.key_count:
                return 200, {'ok':True,'disabled':True}
            row=self.store.bindings[bid-1]
            actions={kind:dict(row[kind]) for kind in BINDINGS}
            revision=self.store.revision
            label=row['label']
        now=time.monotonic()
        with self.lock:
            while self.seen and (now-next(iter(self.seen.values()))>600 or len(self.seen)>4096):
                self.seen.popitem(last=False)
            key=(dev,eid)
            if key in self.seen:
                return 200, {'ok':True,'duplicate':True}
            self.recent=[ts for ts in self.recent if now-ts<1]
            if len(self.recent)>=12 or self.queue.full():
                return 429, {'error':'事件过多'}
            self.recent.append(now)
            self.seen[key]=now
            self.device={'device':dev,'button':bid,'event':event,'label':label,'peer':peer,'time':time.time(),'result':'已接收'}
            self.last_event_key=key
            self.queue.put_nowait((key,bid,event,actions,now,token,revision))
        return 200, {'ok':True}
    def _work(self):
        while True:
            key,bid,event,actions,queued_at,token,revision=self.queue.get()
            phase=None
            next_phase=None
            try:
                with self.store.lock:
                    still_paired=hmac.compare_digest(token.encode('utf-8'),self.store.token.encode('utf-8')) and bid<=self.store.key_count and revision==self.store.revision
                if not still_paired or time.monotonic()-queued_at>ACTION_TTL:
                    result='已丢弃过期动作'
                else:
                    if self.phase_revision!=revision:
                        self.next_second.clear()
                        self.phase_revision=revision
                    if event=='tap':
                        alternating=actions['tap2']['type']!='none'
                        second=alternating and self.next_second.get(bid,False)
                        phase=2 if second else 1
                        action=actions['tap2' if second else 'tap']
                        result=self.executor(action,self.dry_run)
                        # A failed action raises; never advance phase after failure.
                        self.next_second[bid]=alternating and not second
                        next_phase=2 if self.next_second[bid] else 1
                    else:
                        result=self.executor(actions['long'],self.dry_run)
            except (Exception,) as exc:
                result='执行失败：'+type(exc).__name__
                if isinstance(exc,RuntimeError): result+=' ('+str(exc)+')'
            with self.lock:
                if self.last_event_key==key:
                    self.device['result']=result
                    if phase is not None:
                        self.device['phase']=phase
                    if next_phase is not None:
                        self.device['nextPhase']=next_phase
            self.queue.task_done()
    def status(self):
        with self.lock: return dict(self.device)

def make_handler(receiver,admin):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self,fmt,*args): pass
        def reply(self,code,payload,content_type='application/json; charset=utf-8'):
            body=payload if isinstance(payload,bytes) else json.dumps(payload,ensure_ascii=False).encode()
            self.send_response(code)
            self.send_header('Content-Type',content_type)
            self.send_header('Content-Length',str(len(body)))
            self.send_header('Cache-Control','no-store')
            self.send_header('X-Content-Type-Options','nosniff')
            self.send_header('X-Frame-Options','DENY')
            self.send_header('Content-Security-Policy',"default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'")
            self.end_headers()
            self.wfile.write(body)
        def local_origin(self):
            port=self.server.server_address[1]
            hosts={f'127.0.0.1:{port}',f'localhost:{port}'}
            host=self.headers.get('Host','')
            origin=self.headers.get('Origin')
            return host in hosts and (origin is None or origin in {f'http://{item}' for item in hosts}) and self.client_address[0]=='127.0.0.1'
        def body(self):
            if self.headers.get_content_type()!='application/json':
                raise ValueError('请求须为 JSON')
            size=int(self.headers.get('Content-Length','0'))
            if not 0<size<=BODY_LIMIT:
                raise ValueError('请求长度无效')
            return json.loads(self.rfile.read(size))
        def do_GET(self):
            if not admin or not self.local_origin():
                return self.reply(403,{'error':'仅本机配置界面可访问'})
            if self.path=='/':
                return self.reply(200,Path(__file__).with_name('index.html').read_bytes(),'text/html; charset=utf-8')
            if self.path=='/api/config':
                with receiver.store.lock:
                    return self.reply(200,{'bindings':receiver.store.snapshot(),'keyCount':receiver.store.key_count,'token':receiver.store.token,'csrf':receiver.store.csrf,'port':self.server.event_port,'addresses':lan_addresses(),'status':receiver.status(),'dryRun':receiver.dry_run})
            if self.path=='/api/status':
                return self.reply(200,receiver.status())
            return self.reply(404,{'error':'不存在'})
        def do_POST(self):
            if admin:
                if not self.local_origin() or self.headers.get('X-LazyKey-CSRF')!=receiver.store.csrf:
                    return self.reply(403,{'error':'仅本机授权配置请求'})
                try:
                    data=self.body()
                    if self.path=='/api/config':
                        receiver.store.save(data.get('bindings') if isinstance(data,dict) else None,data.get('keyCount') if isinstance(data,dict) else None)
                    elif self.path=='/api/rotate':
                        receiver.store.rotate()
                    else: return self.reply(404,{'error':'不存在'})
                    return self.reply(200,{'ok':True})
                except (ValueError,TypeError,KeyError,OSError) as exc:
                    return self.reply(400,{'error':str(exc)})
            if self.path!='/v1/button':
                return self.reply(404,{'error':'不存在'})
            # Authenticate before parsing an untrusted body.
            token=self.headers.get('X-LazyKey-Token','')
            with receiver.store.lock:
                if not hmac.compare_digest(token.encode('utf-8'),receiver.store.token.encode('utf-8')):
                    return self.reply(401,{'error':'未配对'})
            try: data=self.body()
            except (ValueError,TypeError): return self.reply(400,{'error':'JSON无效'})
            code,result=receiver.receive(data,token,self.client_address[0])
            return self.reply(code,result)
        def setup(self):
            super().setup()
            self.connection.settimeout(5)
    return Handler

def lan_addresses():
    result=set()
    try:
        for item in socket.getaddrinfo(socket.gethostname(),None,socket.AF_INET):
            ip=item[4][0]
            if not ipaddress.ip_address(ip).is_loopback: result.add(ip)
    except OSError: pass
    # UDP connect chooses route, does not send payload.
    try:
        with socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as s:
            s.connect(('192.0.2.1',9))
            ip=s.getsockname()[0]
            if not ipaddress.ip_address(ip).is_loopback: result.add(ip)
    except OSError: pass
    return sorted(result)

def start_servers(receiver,listen='0.0.0.0',event_port=8768,config_port=8767):
    events=ThreadingHTTPServer((listen,event_port),make_handler(receiver,False))
    try:
        config=ThreadingHTTPServer(('127.0.0.1',config_port),make_handler(receiver,True))
    except Exception:
        events.server_close()
        raise
    config.event_port=events.server_address[1]
    for server in (events,config):
        threading.Thread(target=server.serve_forever,daemon=True).start()
    return events,config

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--listen',default='0.0.0.0',help='设备事件监听地址；建议绑定可信 LAN IP')
    p.add_argument('--port',type=int,default=8768)
    p.add_argument('--config-port',type=int,default=8767)
    p.add_argument('--config',type=Path,default=Path.home()/'.lazykey'/'config.json')
    p.add_argument('--dry-run',action='store_true',help='只接收记录，不执行键盘动作')
    args=p.parse_args()
    rec=Receiver(Store(args.config),dry_run=args.dry_run)
    events,config=start_servers(rec,args.listen,args.port,args.config_port)
    print(f'LazyKey 配置页：http://127.0.0.1:{config.server_address[1]}/')
    print(f'设备事件端口：{events.server_address[1]}；电脑局域网 IP：{", ".join(lan_addresses()) or "请在系统设置查看"}')
    if args.dry_run: print('模拟模式：不会发送系统按键。')
    try:
        while True: time.sleep(3600)
    except KeyboardInterrupt: pass
    finally:
        for server in (events,config): server.shutdown(); server.server_close()
if __name__=='__main__': main()
