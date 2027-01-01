#!/usr/bin/env python3
"""Generate same-scale compact concept comparison; validate nominal 2D clearances."""
from pathlib import Path
from math import hypot
W=64
BOARD=(4.8,3.5,54.4,27.94)
RING=8.75
ANT=(4.8,3.5,6.04,27.94)
pins=[25,26,27,32,33,23]
def coords(n, h): return [(x,51.5+20*r) for r in range(n//2) for x in (24,44)]
def rectdist(x,y,r):
    a,b,w,h=r
    return hypot(max(a-x,0,x-(a+w)),max(b-y,0,y-(b+h)))
for n,h in [(4,84),(6,104)]:
    keys=coords(n,h)
    bolts=[(5,37),(59,37),(5,h-8),(59,h-8)]
    assert W-BOARD[0]-BOARD[2]>=2.5
    assert min(rectdist(x,y,ANT)-RING for x,y in keys)>=15
    assert min(rectdist(x,y,BOARD)-RING for x,y in keys)>=10
    for i,(x,y) in enumerate(keys):
        assert min(x,W-x,y,h-y)-RING>2.5
        assert all(hypot(x-a,y-b)>RING+3 for a,b in bolts)
        assert all(hypot(x-a,y-b)>2*RING for a,b in keys[i+1:])
    print(f'{n} keys: {W}×{h}×33 mm; antenna nominal clearance {min(rectdist(x,y,ANT)-RING for x,y in keys):.2f} mm')
s=[]
def add(v):s.append(v)
def box(x,y,w,h,fill,rx=0,stroke='none',sw=1):
    add(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}" fill="{fill}" stroke="{stroke}" stroke-width="{sw}"/>')
def txt(x,y,t,size=20,fill='#d2e2ee',anchor='start',weight=400):
    add(f'<text x="{x}" y="{y}" font-family="Noto Sans CJK SC,sans-serif" font-size="{size}" fill="{fill}" text-anchor="{anchor}" font-weight="{weight}">{t}</text>')
def circ(x,y,r,fill,stroke='none',sw=1):
    add(f'<circle cx="{x}" cy="{y}" r="{r}" fill="{fill}" stroke="{stroke}" stroke-width="{sw}"/>')
def line(x1,y1,x2,y2,color='#6aa7aa',sw=1,dash=''):
    add(f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{color}" stroke-width="{sw}" stroke-dasharray="{dash}"/>')
add('<svg xmlns="http://www.w3.org/2000/svg" width="1600" height="1050" viewBox="0 0 1600 1050"><defs><linearGradient id="shell" x2="1" y2="1"><stop stop-color="#3a5369"/><stop offset="1" stop-color="#172634"/></linearGradient><linearGradient id="ring" x2="1" y2="1"><stop stop-color="#b9c9cd"/><stop offset=".45" stop-color="#526675"/><stop offset=".75" stop-color="#1c2730"/><stop offset="1" stop-color="#8a9eaa"/></linearGradient><linearGradient id="orange" x2="0" y2="1"><stop stop-color="#ffbd6e"/><stop offset="1" stop-color="#e37637"/></linearGradient></defs>')
box(0,0,1600,1050,'#0d1824')
txt(45,70,'LazyKey  ·  Compact',48,'#f0f7fb',weight=700)
txt(48,109,'原开发板 + M12 实体键  /  同比例外形对比  /  单位 mm',22,'#9eb5c6')
# each drawing shares same scale
z=4.8
for idx,(label,w,h,positions,area) in enumerate([
    ('原六键',72,118,[(22,56),(50,56),(22,77),(50,77),(22,98),(50,98)],'846?'),
    ('紧凑六键',64,104,coords(6,104),'−21.7% 投影面积'),
    ('紧凑四键 · 推荐',64,84,coords(4,84),'−36.7% 投影面积'),
]):
    cx=270+530*idx
    box(cx-235,147,470,810,'#142536',20,'#31495d',1.5)
    txt(cx,200,label,28,'#eef5fc','middle',700)
    txt(cx,236,f'{w} × {h} × 33 mm',23,'#72d9c3','middle',600)
    x=cx-w*z/2;y=300
    box(x+5,y+8,w*z,h*z,'#050b10',7*z)
    box(x,y,w*z,h*z,'url(#shell)',7*z,'#6d899a',1.5)
    box(x+5,y+5,w*z-10,h*z-10,'none',6*z,'#597185',1)
    # board shown as projected envelope in top area
    bx,by,bw,bh=BOARD if idx else (15,3.5,54.4,27.94)
    box(x+bx*z,y+by*z,bw*z,bh*z,'#275749',5,'#7ea69a',1)
    box(x+bx*z,y+by*z,6.04*z,bh*z,'#927b48',3,'#d0bc76',1)
    txt(x+bx*z+bw*z/2+5,y+by*z+bh*z/2+5,'ESP32',16,'#d4e7dd','middle',700)
    txt(x+bx*z+15,y+by*z+16,'ANT',9,'#f7d788','middle',600)
    for i,(a,b) in enumerate(positions):
        kx=x+a*z;ky=y+b*z
        circ(kx,ky+3,RING*z,'#0b1119');circ(kx,ky,RING*z,'url(#ring)','#a2b1b8')
        circ(kx,ky,6*z,'url(#orange)' if i==0 else '#334c60','#1d2c39')
        txt(kx,ky+6,f'K{i+1}',18,'#172432' if i==0 else '#eef6fc','middle',700)
    # USB side marker
    box(x+w*z-10,y+17.47*z-18,10,36,'#101b25',3,'#73d9c5')
    # side dimensions
    line(x,y-18,x+w*z,y-18);line(x,y-25,x,y-8);line(x+w*z,y-25,x+w*z,y-8)
    txt(cx,y-26,f'{w}',17,'#75d8c3','middle',600)
    line(x-23,y,x-23,y+h*z);line(x-30,y,x-16,y);line(x-30,y+h*z,x-16,y+h*z)
    txt(x-29,y+h*z/2,f'{h}',16,'#75d8c3','end',600)
    # common aligned bottom annotation
    txt(cx,893,'基准 100%' if idx==0 else area,23,'#f2c27a' if idx==2 else '#a0c4ce','middle',700)
    txt(cx,928,'18 个动作' if idx<2 else '12 个动作（短按①/② + 长按）',18,'#a8bdd0','middle')
txt(48,1000,'厚度保留 33 mm：M12 开关本体、端子与线束需要空间。顶端为透明投影示意，实物外壳不透明。',16,'#93aeba')
txt(48,1027,'紧凑版本保留名义 15 mm 天线至按钮金属净距；USB、按钮螺母与天线仍需实物试装。',16,'#93aeba')
add('</svg>')
Path(__file__).with_name('lazykey-compact.svg').write_text('\n'.join(s),encoding='utf-8')
