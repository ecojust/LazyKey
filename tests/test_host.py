import http.client
import json
from pathlib import Path
import sys
import tempfile
import threading
import time
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]/'host'))
import lazykey

class Integration(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory()
        self.path=Path(self.temp.name)/'config.json'
        self.store=lazykey.Store(self.path)
        self.executed=[]
        self.receiver=lazykey.Receiver(self.store, True, lambda action,dry:self.executed.append(action) or '模拟')
        self.lan,self.admin=lazykey.start_servers(self.receiver,'127.0.0.1',0,0)
    def tearDown(self):
        for server in (self.lan,self.admin):
            server.shutdown();server.server_close()
        self.temp.cleanup()
    def fetch(self,server,path,body=None,headers=None):
        c=http.client.HTTPConnection('127.0.0.1',server.server_address[1],timeout=5)
        hs=dict(headers or {})
        if body is not None: hs['Content-Type']='application/json'
        c.request('GET' if body is None else 'POST',path,None if body is None else json.dumps(body),hs)
        r=c.getresponse(); raw=r.read(); status=r.status;c.close()
        return status, json.loads(raw) if r.getheader('Content-Type','').startswith('application/json') else raw
    def event(self,**changes):
        d={'device':'esp32-00AABBCCDD11','button':1,'event':'tap','id':'000000000000abcd-00000001'};d.update(changes)
        return d
    def configure(self,rows):
        return self.fetch(self.admin,'/api/config',{'bindings':rows},{'X-LazyKey-CSRF':self.store.csrf})
    def send(self,d,token=None):
        return self.fetch(self.lan,'/v1/button',d,{'X-LazyKey-Token':token if token is not None else self.store.token})
    def test_web_config_and_persistence(self):
        status,html=self.fetch(self.admin,'/')
        self.assertEqual(200,status);self.assertIn(b'LazyKey',html)
        status,cfg=self.fetch(self.admin,'/api/config')
        self.assertEqual(200,status);self.assertEqual(6,len(cfg['bindings']));self.assertEqual(self.store.token,cfg['token'])
        rows=cfg['bindings'];rows[0]['label']='发送';rows[0]['tap']={'type':'shortcut','key':'enter','mods':[]};rows[0]['long']={'type':'shortcut','key':'escape','mods':[]}
        self.assertEqual(200,self.configure(rows)[0])
        reopened=lazykey.Store(self.path)
        self.assertEqual(rows,reopened.bindings)
        self.assertEqual(self.path.stat().st_mode & 0o777,0o600)
    def test_event_auth_dedup_and_distinct_events(self):
        rows=self.store.snapshot();rows[0]['tap']={'type':'shortcut','key':'enter','mods':[]};rows[0]['long']={'type':'shortcut','key':'escape','mods':[]}
        self.assertEqual(200,self.configure(rows)[0])
        self.assertEqual(401,self.send(self.event(),'wrong')[0])
        self.assertEqual(200,self.send(self.event())[0])
        self.assertTrue(self.send(self.event())[1]['duplicate'])
        self.assertEqual(200,self.send(self.event(event='long',id='next-2'))[0])
        self.receiver.queue.join()
        self.assertEqual([rows[0]['tap'],rows[0]['long']],self.executed)
    def test_alternating_tap_and_long(self):
        rows=self.store.snapshot()
        rows[0]['tap']={'type':'shortcut','key':'f8','mods':[]}
        rows[0]['tap2']={'type':'shortcut','key':'f9','mods':[]}
        rows[0]['long']={'type':'shortcut','key':'escape','mods':[]}
        self.assertEqual(200,self.configure(rows)[0])
        for i,event in enumerate(('tap','long','tap','tap')):
            self.assertEqual(200,self.send(self.event(event=event,id=f'alt-{i}'))[0])
        self.receiver.queue.join()
        self.assertEqual([rows[0]['tap'], rows[0]['long'], rows[0]['tap2'], rows[0]['tap']],self.executed)
        self.assertEqual(2,self.receiver.status()['nextPhase'])
        self.assertTrue(self.send(self.event(id='alt-3'))[1]['duplicate'])
        self.assertEqual(200,self.configure(rows)[0])
        self.assertEqual(200,self.send(self.event(id='reset'))[0])
        self.receiver.queue.join()
        self.assertEqual(rows[0]['tap'],self.executed[-1])
    def test_same_tap_and_failure_does_not_advance(self):
        rows=self.store.snapshot()
        rows[0]['tap']={'type':'shortcut','key':'f8','mods':[]}
        self.assertEqual(200,self.configure(rows)[0])
        for i in range(2): self.assertEqual(200,self.send(self.event(id=f'repeat-{i}'))[0])
        self.receiver.queue.join()
        self.assertEqual([rows[0]['tap']]*2,self.executed)
        rows[0]['tap2']={'type':'shortcut','key':'f9','mods':[]}
        self.assertEqual(200,self.configure(rows)[0])
        def fail(action,dry):
            raise RuntimeError('example failure')
        prev=self.receiver.executor
        self.receiver.executor=fail
        self.assertEqual(200,self.send(self.event(id='fail'))[0])
        self.receiver.queue.join()
        self.receiver.executor=prev
        self.assertEqual(200,self.send(self.event(id='retry'))[0])
        self.receiver.queue.join()
        self.assertEqual(rows[0]['tap'],self.executed[-1])
    def test_four_and_six_key_modes(self):
        status,cfg=self.fetch(self.admin,'/api/config')
        self.assertEqual(4,cfg['keyCount'])
        rows=cfg['bindings']
        rows[4]['tap']={'type':'shortcut','key':'enter','mods':[]}
        headers={'X-LazyKey-CSRF':self.store.csrf}
        self.assertEqual(200,self.fetch(self.admin,'/api/config',{'bindings':rows,'keyCount':4},headers)[0])
        self.assertTrue(self.send(self.event(button=5))[1]['disabled'])
        self.receiver.queue.join()
        self.assertEqual([],self.executed)
        self.assertEqual(200,self.fetch(self.admin,'/api/config',{'bindings':rows,'keyCount':6},headers)[0])
        self.assertEqual(6,lazykey.Store(self.path).key_count)
        self.assertEqual(200,self.send(self.event(button=5,id='six-mode'))[0])
        self.receiver.queue.join()
        self.assertEqual([rows[4]['tap']],self.executed)
        self.assertEqual(400,self.fetch(self.admin,'/api/config',{'bindings':rows,'keyCount':5},headers)[0])
    def test_invalid_untrusted_payload(self):
        for event in [self.event(button=0),self.event(button=True),self.event(button=7),self.event(event='down'),self.event(id='bad id'),self.event(device='bad device')]:
            self.assertEqual(400,self.send(event)[0])
        self.assertEqual(404,self.fetch(self.lan,'/api/config',{}, {'X-LazyKey-Token':self.store.token})[0])
        self.assertEqual(403,self.fetch(self.lan,'/api/config')[0])
        self.assertEqual(0,len(self.executed))
    def test_csrf_dns_rebind(self):
        self.assertEqual(403,self.fetch(self.admin,'/api/config',{'bindings':self.store.snapshot()})[0])
        self.assertEqual(403,self.fetch(self.admin,'/api/config',headers={'Host':'evil.example'})[0])
        self.assertEqual(403,self.fetch(self.admin,'/api/config',{},headers={'Origin':'http://evil.example','X-LazyKey-CSRF':self.store.csrf})[0])
    def test_rotate(self):
        old=self.store.token
        self.assertEqual(200,self.fetch(self.admin,'/api/rotate',{}, {'X-LazyKey-CSRF':self.store.csrf})[0])
        self.assertNotEqual(old,self.store.token)
        self.assertEqual(401,self.send(self.event(),old)[0])
        self.assertEqual(200,self.send(self.event())[0])
    def test_reject_arbitrary_execution(self):
        old=self.store.snapshot()
        for action in ({'type':'shell','command':'echo no'},{'type':'shortcut','key':'not-a-key','mods':[]},{'type':'shortcut','key':'a','mods':['cmd','cmd']},{'type':'url','url':'file:///tmp/a'},{'type':'app','bundle':'-e'}):
            rows=self.store.snapshot();rows[0]['tap']=action
            self.assertEqual(400,self.configure(rows)[0]);self.assertEqual(old,self.store.snapshot())
    def test_queue_expiry_and_token_rotation(self):
        entered=threading.Event()
        release=threading.Event()
        def slow(action,dry):
            entered.set()
            release.wait(3)
            self.executed.append(action)
            return '完成'
        self.receiver.executor=slow
        self.assertEqual(200,self.send(self.event(id='first'))[0])
        self.assertTrue(entered.wait(1))
        self.assertEqual(200,self.send(self.event(id='second'))[0])
        self.store.rotate()
        release.set()
        self.receiver.queue.join()
        self.assertEqual(1,len(self.executed))
        self.assertEqual('已丢弃过期动作',self.receiver.status()['result'])
        with patch.object(lazykey,'ACTION_TTL',-1):
            self.assertEqual(200,self.send(self.event(id='third'))[0])
            self.receiver.queue.join()
        self.assertEqual(1,len(self.executed))
        self.assertEqual('已丢弃过期动作',self.receiver.status()['result'])
    def test_no_action_and_rate_limit(self):
        for i in range(12): self.assertEqual(200,self.send(self.event(id=f'e{i}'))[0])
        self.assertEqual(429,self.send(self.event(id='limit'))[0])
        self.receiver.queue.join()

class MacExecutor(unittest.TestCase):
    def test_fixed_arguments(self):
        with patch.object(lazykey.sys,'platform','darwin'),patch.object(lazykey.subprocess,'run') as run:
            lazykey.execute({'type':'shortcut','key':'enter','mods':['cmd','shift']})
            self.assertEqual(run.call_args.args[0],['/usr/bin/osascript','-e','tell application "System Events" to key code 36 using {command down, shift down}'])
            self.assertNotIn('shell',run.call_args.kwargs)
            lazykey.execute({'type':'app','bundle':'com.apple.Safari'})
            self.assertEqual(run.call_args.args[0],['/usr/bin/open','-b','com.apple.Safari'])
            lazykey.execute({'type':'url','url':'https://chatgpt.com/'})
            self.assertEqual(run.call_args.args[0],['/usr/bin/open','https://chatgpt.com/'])

if __name__=='__main__':unittest.main()
