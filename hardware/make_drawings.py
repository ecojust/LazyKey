#!/usr/bin/env python3
"""Generate the LazyKey v1 editable SVG engineering reference (millimetres)."""
from pathlib import Path
from math import hypot
from html import escape

W,H=72,118
R=9
BODY=33
PANEL=2.6
HOLE=12.3
RING=17.5
KEYS=[(22,56,25),(50,56,26),(22,77,27),(50,77,32),(22,98,33),(50,98,23)]
BOARD=(15,3.5,54.4,27.94)
BOSSES=[(6,37),(66,37),(6,109),(66,109)]
BOARD_ANT=(15,3.5,6.04,27.94)
# Bounds and conservative spacing checks, not full 3D fit.
assert W-BOARD[0]-BOARD[2]>=2.5
assert KEYS[0][1]-RING/2-(BOARD[1]+BOARD[3])>=15
assert min(hypot(x1-x2,y1-y2) for i,(x1,y1,_) in enumerate(KEYS) for x2,y2,_ in KEYS[i+1:])>=RING
for x,y,_ in KEYS:
    assert x-RING/2>2.5 and W-x-RING/2>2.5
    assert H-y-RING/2>2.5
    assert min(hypot(x-bx,y-by) for bx,by in BOSSES)>RING/2+3
assert BODY-PANEL-18-3.6-2.5>=5

s=[]
def add(v): s.append(v)
def rect(x,y,w,h,fill,stroke=None,rx=0,sw=1,extra=''):
    add(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}" fill="{fill}"' + (f' stroke="{stroke}" stroke-width="{sw}"' if stroke else '') + f' {extra}/>')
def circ(x,y,r,fill,stroke=None,sw=1,extra=''):
    add(f'<circle cx="{x}" cy="{y}" r="{r}" fill="{fill}"'+(f' stroke="{stroke}" stroke-width="{sw}"' if stroke else '')+f' {extra}/>')
def line(x1,y1,x2,y2,stroke="#5c7b98",sw=1,extra=''):
    add(f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{stroke}" stroke-width="{sw}" stroke-linecap="round" {extra}/>')
def txt(x,y,t,size=20,fill="#d8e6ef",anchor="start",weight="400",extra=''):
    add(f'<text x="{x}" y="{y}" fill="{fill}" font-family="Noto Sans CJK SC, sans-serif" font-size="{size}" text-anchor="{anchor}" font-weight="{weight}" {extra}>{escape(t)}</text>')
def panel(x,y,w,h,num,title,sub=None):
    rect(x,y,w,h,"#111e2e","#29435a",22,1.5)
    txt(x+24,y+48,num,16,"#53d5bc",weight="700")
    txt(x+68,y+48,title,28,"#eef7ff",weight="700")
    if sub:txt(x+24,y+79,sub,17,"#8ea9be")
def hd(x1,x2,y,text,from_y):
    line(x1,from_y,x1,y,"#5c8095");line(x2,from_y,x2,y,"#5c8095")
    line(x1,y,x2,y,"#58d8c1",1.5,'marker-start="url(#dim)" marker-end="url(#dim)"')
    txt((x1+x2)/2,y-8,text,17,"#58d8c1","middle","500")
def vd(x,y1,y2,text,from_x):
    line(from_x,y1,x,y1,"#5c8095");line(from_x,y2,x,y2,"#5c8095")
    line(x,y1,x,y2,"#58d8c1",1.5,'marker-start="url(#dim)" marker-end="url(#dim)"')
    txt(x-9,(y1+y2)/2,text,17,"#58d8c1","middle","500",f'transform="rotate(-90 {x-9} {(y1+y2)/2})"')
add('<svg xmlns="http://www.w3.org/2000/svg" width="1920" height="1280" viewBox="0 0 1920 1280">')
add('''<defs>
<linearGradient id="back" x2="0" y2="1"><stop stop-color="#0b1726"/><stop offset="1" stop-color="#08101b"/></linearGradient>
<linearGradient id="shell" x2="1" y2="1"><stop stop-color="#324b60"/><stop offset="0.55" stop-color="#1b2c3e"/><stop offset="1" stop-color="#111c2b"/></linearGradient>
<linearGradient id="ring" x1="0" y1="0" x2="1" y2="1"><stop stop-color="#a8c1ce"/><stop offset=".3" stop-color="#516776"/><stop offset=".62" stop-color="#17212e"/><stop offset="1" stop-color="#8ba2ae"/></linearGradient>
<linearGradient id="key" x2="0" y2="1"><stop stop-color="#426178"/><stop offset="1" stop-color="#263b4b"/></linearGradient>
<linearGradient id="accent" x2="0" y2="1"><stop stop-color="#ffb96b"/><stop offset="1" stop-color="#df713c"/></linearGradient>
<marker id="dim" markerWidth="6" markerHeight="6" refX="3" refY="3" orient="auto-start-reverse"><path d="M0 0 L6 3 L0 6 Z" fill="#58d8c1"/></marker>
<pattern id="hatch" width="8" height="8" patternUnits="userSpaceOnUse"><path d="M-2 8 L8 -2 M4 12 L12 4" stroke="#53d5bc" stroke-opacity=".42" stroke-width="1.5"/></pattern>
</defs>''')
rect(0,0,1920,1280,"url(#back)")
txt(48,62,"LazyKey",52,"#f2f8fb",weight="700")
txt(280,61,"V1  ·  六键无线快捷控制器",30,"#a3bcd0",weight="500")
txt(48,99,"ESP32 DevKitC  ·  M12 自复位按键  ·  Wi-Fi 局域网",20,"#8ea9be")
rect(1604,42,268,48,"#163a3a","#245e59",24)
txt(1738,73,"工程概念 / 试装前复核",17,"#6ce0ce","middle","500")

panel(40,130,555,810,"01","外观及俯视孔位","六键单手拇指布局 · 全部可网页映射")
# coordinates px per mm
z=5.1; ox=136; oy=287
def pos(x,y): return ox+x*z,oy+y*z
def sr(x,y,w,h,fill,stroke=None,rx=0,sw=1,extra=''): 
    a,b=pos(x,y);rect(a,b,w*z,h*z,fill,stroke,rx*z,sw,extra)
sr(-1,1,74,119,"#040b13",rx=9)
sr(0,0,W,H,"url(#shell)","#506e80",R,2)
sr(1,1,70,116,"none","#405e70",8,1.3)
# decorative header panel
txt(*pos(36,15),"LazyKey",28,"#e0edf3","middle","700")
txt(*pos(36,22),"WI-FI   /   6 KEYS",11,"#7d9cae","middle","500")
# key mapping ID
for i,(x,y,pin) in enumerate(KEYS,1):
    a,b=pos(x,y)
    circ(a,b+3,RING*z/2+1,"#0b131e")
    circ(a,b,RING*z/2,"url(#ring)","#78909c",1)
    circ(a,b,6*z,"url(#accent)" if i==1 else "url(#key)","#162532",1)
    txt(a,b+7,f"K{i}",20,"#1b2630" if i==1 else "#edf7fa","middle","700")
    txt(a,b+RING*z/2+15,f"GPIO {pin}",13,"#8da9bd","middle")
# Four nylon lid fasteners; no conductive fastener near antenna.
for x,y in BOSSES:
    a,b=pos(x,y);circ(a,b,2.2*z,"#182736","#577184",.8);line(a-4,b,a+4,b,"#6e8696",1)
# direct USB outlet side mark
sr(69.5,15,2.5,5.5,"#0b1119","#58d8c1",.5,1.5)
txt(*pos(72.5,13),"USB",14,"#58d8c1")
# dimensions
hd(ox,ox+W*z,oy-31,"72 mm",oy)
vd(ox-35,oy,oy+H*z,"118 mm",ox)
# x pitch marker between K1/K2, top row
a,b=pos(22,43);c,_=pos(50,43)
line(a,b,c,b,"#67cebc",1.4,'marker-start="url(#dim)" marker-end="url(#dim)"')
txt((a+c)/2,b-7,"28",16,"#58d8c1","middle")
# row spaces outside
for y1,y2 in [(56,77),(77,98)]:
    a,b=pos(75,y1);_,d=pos(75,y2);line(a,b,a,d,"#58d8c1",1.4,'marker-start="url(#dim)" marker-end="url(#dim)"')
    txt(a+8,(b+d)/2+6,"21",14,"#58d8c1")
txt(317,917,"Ø12.3 孔  /  Ø17.5 外圈  /  R9 圆角",18,"#b8ccdb","middle")

panel(615,130,585,810,"02","开盖俯视（投影）","上盖按键与底壳板位共享尺寸基准")
z=5.1;ox=733;oy=287
sr(0,0,W,H,"#1c2f40","#54768a",R,2)
sr(2.5,2.5,W-5,H-5,"#0a1320","#2c4355",6.5,1.3)
# Antenna zone approximation / board
sr(2.5,2.5,38,42,"url(#hatch)","#43a79d",4,1,'stroke-dasharray="5 5"')
sr(*BOARD,"#285a54","#82c3b1",1.3,1.5)
sr(*BOARD_ANT,"#cbbd94","#e3d0a5",0.4,1)
# ESP module cover
sr(23,9,23,17,"#c2ced3","#344a56",1,1)
txt(*pos(34.5,19),"ESP32",17,"#344959","middle","700")
for x in range(22,65,3):
    for y in (5,29.5):
        a,b=pos(x,y);circ(a,b,2.5,"#c5aa70")
sr(63.4,13,6,8,"#80919f","#c1d0d6",.5,1.5)
sr(69.4,11.8,2.6,10.4,"#0b131e","#58d8c1",.2,1)
# GND wires routing (side corridor)
for i,(x,y,pin) in enumerate(KEYS):
    a,b=pos(x,y)
    circ(a,b,RING/2*z,"#28394a","#537087",1.2,'stroke-dasharray="4 4"')
    circ(a,b,HOLE/2*z,"#0d1926","#8fa0ae",1)
    line(a-6,b,a+6,b,"#d0b782",2)
    circ(a-6,b,2.8,"#c9ae7f");circ(a+6,b,2.8,"#a3b4be")
    txt(a,b+29,f"K{i+1}",14,"#d5e2e8","middle","700")
# Nylon screw bosses
for x,y in BOSSES:
    a,b=pos(x,y);circ(a,b,3*z,"#344657","#a3bdcf",1)
    circ(a,b,1.1*z,"#131e28","#768c9d",1)
# separation line
a,b=pos(3,45.4);c,_=pos(68,45.4);line(a,b,c,b,"#54d9c1",1.5,'stroke-dasharray="5 5"')
txt(*pos(36,41.5),"板边至金属外圈 ≥15 mm",16,"#53d5bc","middle","500")
a,b=pos(3,7);txt(a-2,b-14,"天线端",14,"#53d5bc")
a,b=pos(72,17);txt(a+8,b+5,"USB",15,"#53d5bc")
txt(907,912,"尼龙紧固件／非金属板托；导线避开天线区",17,"#b8ccdb","middle")

panel(1220,130,660,810,"03","六键电气接线","常开开关接 GND；使用 ESP32 内部上拉")
# MCU box
rect(1254,245,250,540,"#203d43","#4e9f95",16,2)
txt(1379,282,"ESP32-DevKitC",21,"#d9eee8","middle","700")
txt(1379,310,"经典 ESP32 / 3.3 V GPIO",15,"#91b9b6","middle")
# bus
busx=1814
line(busx,355,busx,737,"#f5b65e",4)
for i,(_,_,pin) in enumerate(KEYS):
    y=355+i*68
    txt(1277,y+6,f"GPIO {pin}",20,"#e5f2ee",weight="500")
    circ(1488,y,5,"#78cfc0")
    line(1494,y,1577,y,"#78cfc0",2.5)
    circ(1580,y,5,"#cfe5e8")
    circ(1650,y,5,"#f0c38f")
    line(1580,y,1637,y-23,"#cfe5e8",3)
    line(1655,y,busx,y,"#f5b65e",2.5)
    txt(1615,y-30,f"K{i+1}",18,"#e8f1f4","middle","700")
    circ(busx,y,3.5,"#f5b65e")
line(1490,754,busx,754,"#f5b65e",3);line(busx,737,busx,754,"#f5b65e",3)
txt(1277,761,"GND",22,"#f5b65e",weight="700")
txt(1787,782,"共地",18,"#f5b65e","middle","500")
rect(1254,813,592,101,"#0c1724","#2b475d",12)
txt(1272,842,"输入逻辑",18,"#53d5bc",weight="700")
txt(1272,870,"松开 HIGH · 按下 LOW · 软件消抖 · 非阻塞扫描",17)
txt(1272,896,"禁止将 5V 接入按键 GPIO；只使用板载 USB 供电。",16,"#edae73")

panel(40,960,1160,265,"04","侧面剖视 / 按钮装配（示意）","总厚 33 mm 不含键帽；上盖 2.6 mm，底壳壁厚设计值 2.5 mm")
# cutaway x length y thickness visual
sx,sy=94,1095;scale=3.0
rect(sx,sy,118*scale,33*scale,"#172b3c","#54778b",6,1.5)
rect(sx+2.5*scale,sy+PANEL*scale,(118-5)*scale,(33-PANEL-2.5)*scale,"#0a1320","#3b5365",2,1)
rect(sx,sy,118*scale,PANEL*scale,"#648394","#84a2b4",3)
for xc in (56,77,98):
    p=sx+xc*scale
    rect(p-8.75*scale,sy-4*scale,17.5*scale,4*scale,"url(#ring)",None,5)
    rect(p-6*scale,sy-5.2*scale,12*scale,2*scale,"url(#key)",None,3)
    rect(p-6*scale,sy+PANEL*scale,12*scale,18*scale,"#354a56","#627d92",2)
    rect(p-3.5*scale,sy+(PANEL+18)*scale,2*scale,3.6*scale,"#d2ae76")
    rect(p+1.5*scale,sy+(PANEL+18)*scale,2*scale,3.6*scale,"#d2ae76")
vd(sx-21,sy,sy+33*scale,"33",sx)
txt(486,1100,"18 + 3.6 mm",20,"#58d8c1",weight="700")
txt(486,1128,"开关本体与端子标称值，留线束弯曲余量。",16)
txt(486,1160,"M12×0.75 螺纹；2.6 mm 面板旋紧原螺母。",16)
txt(486,1193,"底壳预留约 6.3 mm 净高（名义值）。",16,"#edae73")

panel(1220,960,660,265,"05","供电与使用边界","无内置电池，也无需摇杆或额外屏幕")
txt(1254,1071,"外部 5V USB 供电 → 板载 Micro-USB",19,"#dbe7ee",weight="500")
txt(1254,1104,"建议使用有保护的成品电源；电源及线材远离被褥。",16)
txt(1254,1137,"Wi-Fi 仅在可信局域网；网页负责键位映射。",16)
txt(1254,1170,"外壳、线材及天线边界需用实物二次校验。",16,"#edae73")
txt(48,1251,"Rev A · 概念工程图，单位 mm，投影示意非生产公差图",15,"#6e899e")
txt(1872,1251,"LAZYKEY / HARDWARE",15,"#6e899e","end","500")
add('</svg>')
Path(__file__).with_name('lazykey-v1-design.svg').write_text('\n'.join(s),encoding='utf-8')
print("Nominal checks passed: button spacing, shell edge clearance, mounting boss distance, board side fit, board-to-button clearance, terminal reserve")
print("Button-to-board conservative gap:", KEYS[0][1]-RING/2-(BOARD[1]+BOARD[3]), "mm")
