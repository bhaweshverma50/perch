#!/usr/bin/env python3
"""Generate the original 'Bit' pixel pet — a cute round slime with big sparkly eyes,
blush, a tiny smile and a little sprout. Lives in/around the notch (hide/peek/slide).
24x24 frames in one row:
  0 idle  1 blink  2 walk0  3 walk1  4 sleep0  5 sleep1  6 happy  7 peek(look-up)
Outputs assets/sprites/eyes/{sheet.png,pet.json} + a scaled preview.png."""
import json, os
from PIL import Image, ImageDraw

F = 24
BODY=(150,228,196,255); OUT=(40,96,82,255); HI=(206,247,228,255)
WHITE=(255,255,255,255); PUP=(34,58,50,255); BLUSH=(255,158,176,255)
SPROUT=(255,158,176,255); Zc=(206,247,228,255)

def nf():
    im=Image.new("RGBA",(F,F),(0,0,0,0)); return im, ImageDraw.Draw(im), im.load()

def body(d, px, dy=0, squish=0):
    # round, slightly squat slime
    d.ellipse([3, 6+dy, 20, 21+dy-squish], fill=BODY, outline=OUT)
    # soft top highlight
    for (x,y) in [(7,9),(8,9),(7,10)]:
        if px[x,y+dy][3]: px[x,y+dy]=HI
    # little sprout on top
    sx=11
    if not squish:
        px[sx,5+dy]=OUT; px[sx,4+dy]=OUT; px[sx-1,3+dy]=SPROUT; px[sx,3+dy]=SPROUT

def feet(px, pts):
    for (x,y) in pts:
        px[x,y]=OUT; px[x+1,y]=OUT

def cheeks(px, dy=0):
    for (x,y) in [(5,16),(6,16),(17,16),(18,16)]:
        if px[x,y+dy][3]: px[x,y+dy]=BLUSH

def smile(px, dy=0, big=False):
    px[11,18+dy]=PUP; px[12,18+dy]=PUP
    if big: px[10,17+dy]=PUP; px[13,17+dy]=PUP

def eyes(px, dy=0, look_up=0, closed=False, happy=False):
    # big eyes set low; lx/rx are eye left columns
    lx,rx,ey=6,14,11+dy
    if closed:
        for ex in (lx,rx):
            for ox in range(4): px[ex+ox,ey+2]=PUP
        return
    if happy:   # ^ ^ arcs
        for ex in (lx,rx):
            px[ex,ey+2]=PUP; px[ex+1,ey+1]=PUP; px[ex+2,ey+1]=PUP; px[ex+3,ey+2]=PUP
        return
    for ex in (lx,rx):                       # 4x5 white eye
        for ox in range(4):
            for oy in range(5): px[ex+ox,ey+oy]=WHITE
        py = ey+1+look_up                    # pupil 2x2 + a shine pixel
        for ox in range(2):
            for oy in range(2): px[ex+1+ox,py+oy]=PUP
        px[ex+1,py]=WHITE                    # sparkle

def make():
    out=[]
    def base(dy=0, squish=0, sprout=True):
        im,d,px=nf(); body(d,px,dy=dy,squish=squish); return im,px
    # idle
    im,px=base(); eyes(px); cheeks(px); smile(px); feet(px,[(8,21),(14,21)]); out.append(im)
    # blink
    im,px=base(); eyes(px,closed=True); cheeks(px); smile(px); feet(px,[(8,21),(14,21)]); out.append(im)
    # walk0 / walk1 (bob + feet)
    im,px=base();      eyes(px); cheeks(px); smile(px); feet(px,[(7,21),(15,21)]); out.append(im)
    im,px=base(dy=1);  eyes(px,dy=1); cheeks(px,dy=1); smile(px,dy=1); feet(px,[(8,22),(14,22)]); out.append(im)
    # sleep
    im,px=base(dy=2,squish=2); eyes(px,dy=2,closed=True); smile(px,dy=2); feet(px,[(8,21),(14,21)])
    px[19,6]=Zc; px[20,5]=Zc; out.append(im)
    im,px=base(dy=3,squish=3); eyes(px,dy=3,closed=True); smile(px,dy=3); feet(px,[(8,21),(14,21)])
    px[20,4]=Zc; px[21,3]=Zc; out.append(im)
    # happy
    im,px=base(); eyes(px,happy=True); cheeks(px); smile(px,big=True); feet(px,[(8,21),(14,21)]); out.append(im)
    # peek (curious, looking up)
    im,px=base(); eyes(px,look_up=-1); cheeks(px); smile(px); feet(px,[(8,21),(14,21)]); out.append(im)
    return out

frames=make()
sheet=Image.new("RGBA",(F*len(frames),F),(0,0,0,0))
for i,im in enumerate(frames): sheet.paste(im,(i*F,0),im)

root=os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
outdir=os.path.join(root,"assets","sprites","eyes"); os.makedirs(outdir,exist_ok=True)
sheet.save(os.path.join(outdir,"sheet.png"))

manifest={"schema":1,"name":"Bit","author":"Perch","license":"Original","frameSize":F,"fps":10,
    "animations":{
        "idle": {"frames":[0,1,0,0], "fps":2.5, "loop":True},
        "walk": {"frames":[2,3],     "fps":6,   "loop":True},
        "sleep":{"frames":[4,5],     "fps":1.5, "loop":True},
        "happy":{"frames":[6],       "fps":1,   "loop":True},
        "peek": {"frames":[7],       "fps":1,   "loop":True},
    }}
with open(os.path.join(outdir,"pet.json"),"w") as f: json.dump(manifest,f,indent=2)

sc=10
prev=Image.new("RGBA",(F*len(frames)*sc, F*sc+34),(238,240,245,255))
big=sheet.resize((sheet.width*sc, sheet.height*sc), Image.NEAREST)
prev.paste(big,(0,30),big)
d=ImageDraw.Draw(prev)
for i,l in enumerate(["idle","blink","walk0","walk1","sleep0","sleep1","happy","peek"]):
    d.text((i*F*sc+4,8),l,fill=(90,90,105))
prev.convert("RGB").save(os.path.join(outdir,"preview.png"))
print("wrote", outdir)
