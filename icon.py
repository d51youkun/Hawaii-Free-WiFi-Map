"""Generate the app's original 1024×1024 RGB icon with Pillow."""
from PIL import Image, ImageDraw
import math
from pathlib import Path
S=1536
im=Image.new('RGB',(S,S))
pix=im.load()
for y in range(S):
 for x in range(S):
  u,v=x/S,y/S
  glow=max(0,1-math.hypot((u-.28)*1.1,(v-.18)*1.05))
  sea=(1-v)*.45+glow*.55
  pix[x,y]=(int(8+11*sea),int(45+105*sea),int(95+122*sea))
d=ImageDraw.Draw(im)
def xy(a):return tuple(round(p*S/1024) for p in a)
def arc(box,start,end,color,width):d.arc(xy(box),start,end,fill=color,width=round(width*S/1024))
def poly(points,color):d.polygon([xy(p) for p in points],fill=color)
# Very subtle ocean contour lines, behind the icon mark.
for i in range(5):
 arc((-360-i*80, 530+i*45, 1220+i*80, 1510+i*65),210,331,(26,117,169),3)
# A warm sun on the horizon, not a second icon.
d.ellipse(xy((676,514,765,603)),fill=(255,212,120))
# Stylized island shape, with a crisp shoreline highlight.
poly([(170,725),(249,679),(301,664),(351,611),(377,603),(433,651),(473,645),(523,685),(563,668),(605,626),(637,630),(702,685),(774,700),(852,738),(814,772),(721,790),(591,796),(464,787),(341,806),(235,771)],(54,221,184))
poly([(170,725),(249,679),(301,664),(351,611),(377,603),(433,651),(473,645),(523,685),(563,668),(605,626),(637,630),(702,685),(774,700),(852,738),(814,755),(721,769),(591,774),(464,765),(341,784),(235,749)],(23,153,158))
poly([(301,664),(351,611),(377,603),(433,651),(390,638),(367,647),(350,637)],(119,242,204))
# Wi-Fi signal arcs with round caps. Each arc is centered at the same point.
def round_arc(cx,cy,r,width):
 a,b=222,318
 outer=r+width/2
 box=(cx-outer,cy-outer,cx+outer,cy+outer)
 arc(box,a,b,(248,253,255),width)
 for q in (a,b):
  x=cx+r*math.cos(math.radians(q));y=cy+r*math.sin(math.radians(q))
  d.ellipse(xy((x-width/2,y-width/2,x+width/2,y+width/2)),fill=(248,253,255))
for r in (270,192,114):round_arc(512,500,r,48)
d.ellipse(xy((483,482,541,540)),fill=(248,253,255))
out=Path('App/Assets.xcassets/AppIcon.appiconset/AppIcon.png')
im.resize((1024,1024),Image.Resampling.LANCZOS).save(out,optimize=True)
