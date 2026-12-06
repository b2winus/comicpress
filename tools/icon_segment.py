from PIL import Image, ImageDraw
import numpy as np
from scipy import ndimage as ndi
src=np.array(Image.open('/tmp/icon/orig.png').convert('RGBA')).astype(np.float32)
H,W=src.shape[:2]
cx,cy=(120+885)/2,(160+915)/2; hx,hy,r=(885-120)/2,(915-160)/2,82
yy,xx=np.mgrid[0:H,0:W].astype(np.float32)
qx=np.abs(xx-cx)-(hx-r); qy=np.abs(yy-cy)-(hy-r)
d=np.sqrt(np.maximum(qx,0)**2+np.maximum(qy,0)**2)+np.minimum(np.maximum(qx,qy),0)-r
rgb=src[...,:3]/255; mx=rgb.max(-1); mn=rgb.min(-1); sat=(mx-mn)/(mx+1e-6)
R,G,B=rgb[...,0],rgb[...,1],rgb[...,2]
warm=(sat>0.45)&(mx>0.45)&(R>=G)&(G>=B-0.05)
inside=d<-3
closed=ndi.binary_closing(warm&inside,structure=np.ones((7,7)))
lab,n=ndi.label(closed)
seeds=np.unique(lab[(d>-30)&(d<-8)&closed]); seeds=seeds[seeds>0]
bgreg=np.isin(lab,seeds)
# also count dark speed lines fully surrounded by background as background
bgreg=ndi.binary_closing(bgreg,structure=np.ones((9,9)))&inside
bgreg|=(d>=-3)  # the panel outline and everything outside count as background first
fg=~bgreg
# protrusions outside the panel
alpha=src[...,3]>128
poly=Image.new('L',(W,H),0); p=ImageDraw.Draw(poly)
p.polygon([(248,168),(262,138),(722,48),(748,78),(738,118),(565,150),(565,300),(450,300),(450,178),(300,218),(252,208)],fill=255)
p.rectangle([60,270,200,600],fill=255); p.rectangle([780,330,965,490],fill=255)
poly=np.array(poly)>0
lum=rgb.mean(-1)
rim=(d>0)&(sat<0.22)&(lum>0.55)
handle_poly=np.zeros_like(poly); hp=Image.new('L',(W,H),0); ImageDraw.Draw(hp).polygon([(248,168),(262,138),(722,48),(748,78),(738,118),(565,150),(565,300),(450,300),(450,178),(300,218),(252,208)],fill=255); handle_poly=np.array(hp)>0
prot=poly&alpha&(d>-25)&~(rim&~handle_poly)
prot&=~(handle_poly&(sat>0.35))   # in the handle area keep only metal, not the yellow panel
fg|=prot
fg&=alpha
fg=ndi.binary_opening(fg,structure=np.ones((3,3)))
lab,n=ndi.label(fg); sizes=ndi.sum(fg,lab,range(1,n+1))
keep=np.isin(lab,1+np.where(sizes>400)[0])
np.save('/tmp/icon/fg.npy',keep)
v=src.copy(); v[~keep]=[40,160,90,255]
Image.fromarray(v.astype(np.uint8)).save('/tmp/icon/fg_view.png')
