# Regenerates the app icon PNGs (light / dark / tinted). Run: python3 scripts/make_icon.py  (needs Pillow); copy outputs into AgentHub/Resources/Assets.xcassets/AppIcon.appiconset/
from PIL import Image, ImageDraw, ImageFilter, ImageChops
import math
S=4096; K=S/1024
def lerp(a,b,t): return tuple(int(a[i]+(b[i]-a[i])*t) for i in range(len(a)))
def gradient(c1,c2,angle_deg=135):
    g=Image.new('RGB',(S,S)); px=g.load()
    # build 1D then rotate is expensive; use linear along diagonal via small image upscale
    small=Image.new('RGB',(256,256)); sp=small.load()
    a=math.radians(angle_deg); dx,dy=math.cos(a),math.sin(a)
    for y in range(256):
        for x in range(256):
            u=((x/255-0.5)*dx+(y/255-0.5)*dy)/ (abs(dx)*0.5+abs(dy)*0.5)
            t=min(1,max(0,(u+1)/2))
            t=t*t*(3-2*t)
            sp[x,y]=lerp(c1,c2,t)
    return small.resize((S,S),Image.BICUBIC)
def radial(center,radius,color,alpha):
    m=Image.new('L',(S,S),0); d=ImageDraw.Draw(m)
    cx,cy=center; r=radius
    d.ellipse([cx-r,cy-r,cx+r,cy+r],fill=int(255*alpha))
    m=m.filter(ImageFilter.GaussianBlur(r*0.6))
    layer=Image.new('RGB',(S,S),color)
    return layer,m
def glyph_mask(scale=1.0):
    m=Image.new('L',(S,S),0); d=ImageDraw.Draw(m)
    w=int(100*K)
    pts=[(318,352),(498,512),(318,672)]
    sc=1.1; cx,cy=524,512
    tr=lambda x,y:((cx+(x-cx)*sc)*K,(cy+(y-cy)*sc)*K)
    P=[tr(x,y) for x,y in pts]
    d.line(P,fill=255,width=w,joint='curve')
    for x,y in [P[0],P[2]]:
        d.ellipse([x-w/2,y-w/2,x+w/2,y+w/2],fill=255)
    u=[tr(578,672),tr(730,672)]
    d.line(u,fill=255,width=w)
    for x,y in u: d.ellipse([x-w/2,y-w/2,x+w/2,y+w/2],fill=255)
    return m
def build(bg1,bg2,glyph_top,glyph_bot,glow_color,glow_alpha,shadow_alpha,underscore_dim=0.78,mono=False):
    img=gradient(bg1,bg2,120)
    # soft light top-left
    layer,m=radial((300*K,220*K),420*K,glow_color,glow_alpha)
    img=Image.composite(layer,img,m)
    gm=glyph_mask()
    # shadow
    sh=gm.filter(ImageFilter.GaussianBlur(28*K))
    sh=ImageChops.offset(sh,0,int(22*K))
    img=Image.composite(Image.new('RGB',(S,S),(10,8,40)),img,sh.point(lambda v:int(v*shadow_alpha)))
    # glyph fill gradient (vertical)
    gfill=Image.new('RGB',(S,S)); gd=ImageDraw.Draw(gfill)
    for y in range(0,S,4):
        t=min(1,max(0,(y/K-320)/(720-320)))
        gd.rectangle([0,y,S,y+4],fill=lerp(glyph_top,glyph_bot,t))
    # underscore slightly translucent (layer feel): mask split
    us=Image.new('L',(S,S),0); ud=ImageDraw.Draw(us); ud.rectangle([540*K,630*K,820*K,780*K],fill=255)
    ch_mask=ImageChops.subtract(gm,us)
    u_mask=ImageChops.multiply(gm,us).point(lambda v:int(v*underscore_dim))
    img=Image.composite(gfill,img,ch_mask)
    img=Image.composite(gfill,img,u_mask)
    # specular edge highlight on glyph top
    hl=ImageChops.subtract(gm,ImageChops.offset(gm,0,int(10*K))).filter(ImageFilter.GaussianBlur(3*K))
    img=Image.composite(Image.new('RGB',(S,S),(255,255,255)),img,hl.point(lambda v:int(v*0.55)))
    out=img.resize((1024,1024),Image.LANCZOS)
    if mono: out=out.convert('L').convert('RGB')
    return out
light=build((86,120,255),(124,72,246),(255,255,255),(226,230,255),(170,220,255),0.55,0.30)
light.save('AppIcon.png')
dark=build((22,26,48),(12,12,24),(150,178,255),(158,120,255),(70,90,200),0.35,0.5)
dark.save('AppIcon-Dark.png')
tint=build((0,0,0),(0,0,0),(255,255,255),(200,200,200),(40,40,40),0.0,0.0,mono=True)
tint.save('AppIcon-Tinted.png')
# preview: rounded mask set
prev=Image.new('RGB',(3*560+80,640),(242,242,247))
for i,im in enumerate([light,dark,tint]):
    sm=im.resize((512,512),Image.LANCZOS)
    mask=Image.new('L',(512,512),0); ImageDraw.Draw(mask).rounded_rectangle([0,0,511,511],radius=115,fill=255)
    prev.paste(sm,(40+i*560,64),mask)
prev.save('preview.png')
print('ok')
