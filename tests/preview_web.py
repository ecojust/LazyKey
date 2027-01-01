"""Render real local config page in a quarantined dry-run fixture, test interactions."""
from pathlib import Path
import shutil
import sys
from tempfile import TemporaryDirectory
from playwright.sync_api import sync_playwright, expect

root=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(root/'host'))
import lazykey

out=root/'preview-output'
out.mkdir(exist_ok=True)
lazykey.lan_addresses=lambda: ['192.168.1.50']  # documentation-only address fixture
def shortcut(key,*mods):return {'type':'shortcut','key':key,'mods':list(mods)}
with TemporaryDirectory() as tmp:
    store=lazykey.Store(Path(tmp)/'config.json')
    rows=store.snapshot()
    rows[0]={'label':'语音开关（示例）','tap':shortcut('f8'),'tap2':shortcut('f9'),'long':shortcut('escape')}
    rows[1]={'label':'发送消息','tap':shortcut('enter'),'tap2':{'type':'none'},'long':shortcut('enter','shift')}
    rows[2]={'label':'打开 ChatGPT','tap':{'type':'url','url':'https://chatgpt.com/'},'tap2':{'type':'none'},'long':shortcut('tab','cmd')}
    rows[3]={'label':'页面滚动','tap':shortcut('pagedown'),'tap2':shortcut('pageup'),'long':shortcut('home')}
    store.save(rows,4)
    receiver=lazykey.Receiver(store,dry_run=True)
    events,admin=lazykey.start_servers(receiver,'127.0.0.1',8768,8767)
    try:
        with sync_playwright() as p:
            chrome=shutil.which('google-chrome') or shutil.which('chromium')
            browser=p.chromium.launch(executable_path=chrome,headless=True,args=['--no-sandbox'])
            errors=[]
            page=browser.new_page(viewport={'width':1440,'height':1080},device_scale_factor=1)
            page.on('pageerror',lambda e: errors.append(str(e)))
            page.goto('http://127.0.0.1:8767/')
            page.locator('#cards .card').nth(3).wait_for()
            assert page.locator('#cards .card').count()==4
            assert page.locator('#cards .action').count()==12
            assert page.locator('#token').get_attribute('type')=='password'
            assert page.locator('#runstate').inner_text()=='模拟模式'
            page.locator('#keyCount').select_option('6')
            assert page.locator('#cards .card').count()==6
            assert page.locator('#cards .action').count()==18
            page.locator('#keyCount').select_option('4')
            page.locator('#save').click()
            expect(page.locator('#message')).to_contain_text('已保存')
            assert store.key_count==4
            page.reload()
            page.locator('#cards .card').nth(3).wait_for()
            assert page.locator('#cards .action').count()==12
            assert not errors,errors
            page.screenshot(path=str(out/'lazykey-config-desktop.png'),full_page=True,animations='disabled')
            print('Desktop: four physical keys, 12 action editors, six-key mode, persistence and masked token verified.')
            mobile=browser.new_page(viewport={'width':420,'height':900},device_scale_factor=1)
            mobile.goto('http://127.0.0.1:8767/')
            mobile.locator('#cards .card').nth(3).wait_for()
            for panel in mobile.locator('.panel').all():
                bounds=panel.bounding_box()
                assert bounds and bounds['x']>=0 and bounds['x']+bounds['width']<=420
            mobile.screenshot(path=str(out/'lazykey-config-mobile.png'),full_page=True,animations='disabled')
            print('Mobile: no horizontal overflow.')
            browser.close()
    finally:
        for server in (events,admin):server.shutdown();server.server_close()
