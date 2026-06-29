#!/usr/bin/env python3
"""Generate the original 'Bit' eyes-creature pixel pet: a sprite sheet + manifest.
Original art (no IP). 24x24 frames laid out in one row:
  0 idle      1 idle-breathe
  2 walk0     3 walk1   4 walk2   5 walk3
  6 sleep0    7 sleep1
  8 type0     9 type1
Outputs assets/sprites/eyes/{sheet.png,pet.json} + a scaled preview.png to eyeball."""
import json, os
from PIL import Image, ImageDraw

F = 24
BODY=(124,131,232,255); OUT=(40,36,76,255); HI=(186,191,247,255)
WHITE=(255,255,255,255); PUP=(34,30,54,255); Zc=(214,217,247,255)
LIMB=(40,36,76,255)

def frame():
    im=Image.new("RGBA",(F,F),(0,0,0,0))
    return im, ImageDraw.Draw(im), im.load()

def body(d, dy=0, squish=0):
    # rounded blob; PIL ellipse is aliased (hard pixels) — good for pixel art
    d.ellipse([4, 5+dy, 19, 20+dy-squish], fill=BODY, outline=OUT)

def hilite(px, dy=0):
    for (x,y) in [(8,8+dy),(9,8+dy),(8,9+dy)]:
        if px[x,y][3]: px[x,y]=HI

def feet(px, pts):
    for (x,y) in pts:
        px[x,y]=OUT
        if x+1<F: px[x+1,y]=OUT

def eyes(px, dy=0, look=0, lookdown=0, closed=False):
    lx,rx,ey=7,13,11+dy
    if closed:
        for ex in (lx,rx):
            for ox in range(4): px[ex+ox,ey+1]=PUP
        return
    for ex in (lx,rx):                  # 4x4 white
        for ox in range(4):
            for oy in range(4): px[ex+ox,ey+oy]=WHITE
        # 2x2 pupil, shifted by look (x) / lookdown (y)
        for ox in range(2):
            for oy in range(2):
                px[ex+1+look+ox, ey+1+lookdown+oy]=PUP

def arms(px, y):
    for (x,yy) in [(3,y),(2,y+1),(20,y),(21,y+1)]:
        px[x,yy]=LIMB

def make():
    out=[]
    # idle
    im,d,px=frame(); body(d); hilite(px); eyes(px); feet(px,[(9,21),(13,21)]); out.append(im)
    im,d,px=frame(); body(d,squish=1); hilite(px); eyes(px); feet(px,[(9,21),(13,21)]); out.append(im)
    # walk (bob + alternating feet)
    im,d,px=frame(); body(d);        eyes(px); feet(px,[(8,21),(14,21)]); out.append(im)
    im,d,px=frame(); body(d,dy=1);   eyes(px,dy=1); feet(px,[(7,22),(13,21)]); out.append(im)
    im,d,px=frame(); body(d);        eyes(px); feet(px,[(8,21),(14,21)]); out.append(im)
    im,d,px=frame(); body(d,dy=1);   eyes(px,dy=1); feet(px,[(9,21),(15,22)]); out.append(im)
    # sleep (squished, eyes closed, drifting z)
    im,d,px=frame(); body(d,dy=2,squish=2); eyes(px,dy=2,closed=True); feet(px,[(9,21),(13,21)])
    px[19,5]=Zc; px[20,4]=Zc; out.append(im)
    im,d,px=frame(); body(d,dy=3,squish=3); eyes(px,dy=3,closed=True); feet(px,[(9,21),(13,21)])
    px[20,3]=Zc; px[21,2]=Zc; out.append(im)
    # type (focused look-down + tapping arms)
    im,d,px=frame(); body(d); eyes(px,lookdown=1); feet(px,[(9,21),(13,21)]); arms(px,17); out.append(im)
    im,d,px=frame(); body(d); eyes(px,lookdown=1); feet(px,[(9,21),(13,21)]); arms(px,15); out.append(im)
    return out

frames=make()
sheet=Image.new("RGBA",(F*len(frames),F),(0,0,0,0))
for i,im in enumerate(frames): sheet.paste(im,(i*F,0),im)

root=os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
outdir=os.path.join(root,"assets","sprites","eyes")
os.makedirs(outdir,exist_ok=True)
sheet.save(os.path.join(outdir,"sheet.png"))

manifest={
    "schema":1, "name":"Bit", "author":"Perch", "license":"Original",
    "frameSize":F, "fps":10,
    "animations":{
        "idle": {"frames":[0,1], "fps":2.5, "loop":True},
        "walk": {"frames":[2,3,4,5], "fps":9, "loop":True},
        "sleep":{"frames":[6,7], "fps":1.5, "loop":True},
        "type": {"frames":[8,9], "fps":12, "loop":True},
    },
}
with open(os.path.join(outdir,"pet.json"),"w") as f: json.dump(manifest,f,indent=2)

# preview for eyeballing (8x, on a menubar-ish strip)
sc=8
prev=Image.new("RGBA",(F*len(frames)*sc, F*sc+40),(28,28,34,255))
big=sheet.resize((sheet.width*sc, sheet.height*sc), Image.NEAREST)
prev.paste(big,(0,30),big)
d=ImageDraw.Draw(prev)
labels=["idle","breathe","walk0","walk1","walk2","walk3","sleep0","sleep1","type0","type1"]
for i,l in enumerate(labels): d.text((i*F*sc+4,8),l,fill=(170,170,185))
prev.convert("RGB").save(os.path.join(outdir,"preview.png"))
print("wrote", outdir, "(", len(frames), "frames )")
