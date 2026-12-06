from PIL import Image, ImageDraw, ImageFilter
import numpy as np, math
from scipy import ndimage as ndi
src=np.array(Image.open('/tmp/icon/orig.png').convert('RGBA')).astype(np.float32)
H,W=src.shape[:2]
fg=np.load('/tmp/icon/fg.npy')
cx,cy=(120+885)/2,(160+915)/2; hx,hy,r=(885-120)/2,(915-160)/2,82
yy,xx=np.mgrid[0:H,0:W].astype(np.float32)
qx=np.abs(xx-cx)-(hx-r); qy=np.abs(yy-cy)-(hy-r)
d=np.sqrt(np.maximum(qx,0)**2+np.maximum(qy,0)**2)+np.minimum(np.maximum(qx,qy),0)-r
rgb=src[...,:3]/255; lum=rgb.mean(-1); mx=rgb.max(-1); sat=(rgb.max(-1)-rgb.min(-1))/(mx+1e-6)
hp=Image.new('L',(W,H),0); ImageDraw.Draw(hp).polygon([(248,168),(262,138),(722,48),(748,78),(738,118),(565,150),(565,300),(450,300),(450,178),(300,218),(252,208)],fill=255)
zones=np.array(hp)>0
z2=Image.new('L',(W,H),0); dz=ImageDraw.Draw(z2); dz.rectangle([60,270,200,600],fill=255); dz.rectangle([780,330,965,490],fill=255)
zones|=np.array(z2)>0
# panel outline band: drop it unless it is part of a protruding object or the object continues inward and outward
band=(d>-16)&(d<=40)
inner=ndi.binary_erosion(fg,np.ones((3,3)))
# object continues: fg 18px inward along the normal
px=xx-cx; py=yy-cy; horiz=(np.abs(px)/hx>np.abs(py)/hy)
ix=np.clip(xx-np.sign(px)*20*horiz,0,W-1).astype(int); iy=np.clip(yy-np.sign(py)*20*(~horiz),0,H-1).astype(int)
cont=fg[iy,ix]&(lum>0.22)
warm=(sat>0.42)&(rgb[...,0]>=rgb[...,1])&(mx>0.45)
rimcol=(sat<0.25)&(lum>0.5)&(d>-4)
fg=np.where(band, fg&((zones&~warm&~((d>-11)&(d<9)&(lum<0.3)&~np.array(hp).astype(bool)))|(cont&~rimcol&(d<0))), fg)
# rim outside the panel (cream/grey sticker edge) never belongs to the art
fg&=~((d>0)&~zones)
hpm=np.array(hp)>0
fg|=hpm&(src[...,3]>128)&(d>2)
cz=np.zeros_like(fg); cz[362:476,800:952]=True
fg|=cz&(src[...,3]>128)&(d>0)
cz2=np.zeros_like(fg); cz2[330:490,840:960]=True
cloud=cz2&(lum>0.6)&(sat<0.3)&(src[...,3]>128)&~((d>-2)&(d<40)&(lum<0.8)&(sat<0.12)&(xx>885)&(xx<915)&((yy<372)|(yy>462)))
cloud=ndi.binary_fill_holes(ndi.binary_closing(cloud,np.ones((7,7))))
lab_c,nc=ndi.label(cloud); sz=ndi.sum(cloud,lab_c,range(1,nc+1)); cloud=lab_c==(1+int(np.argmax(sz)))
cloud=ndi.binary_dilation(cloud,np.ones((9,9)))
bz=np.zeros_like(fg); bz[497:622,878:962]=True
fg|=bz&(src[...,3]>128)
fg[440:505,830:905]&=~warm[440:505,830:905]
cz3=cz2.copy(); cz3[452:,:]=False
fg&=~(cz3&~cloud)
fg|=cloud&(src[...,3]>128)
fg[455:490,880:930]&=~((sat<0.2)&(lum<0.8))[455:490,880:930]
strip=np.zeros_like(fg); strip[270:610,105:145]=True
pz=np.zeros_like(fg); pz[270:610,60:300]=True
paper=pz&(lum>0.5)&(sat<0.5)&(src[...,3]>128)
paper=ndi.binary_fill_holes(ndi.binary_closing(paper,np.ones((9,9))))
paper=ndi.binary_dilation(paper,np.ones((5,5)))
fg&=~(strip&~paper&((lum<0.4)|warm))
fg|=paper&(src[...,3]>128)&pz&(xx<200)
fg[:368,880:]&=~(d[:368,880:]>-2)
fg[476:497,880:]&=~(d[476:497,880:]>0)
fg=ndi.binary_opening(fg,np.ones((3,3)))
lab,n=ndi.label(fg,structure=np.ones((3,3))); sizes=ndi.sum(fg,lab,range(1,n+1))
big=1+int(np.argmax(sizes))
keepl=[big]
for i in range(1,n+1):
    if i==big or sizes[i-1]<1500: continue
    yy_,xx_=np.where(lab==i)
    if zones[yy_,xx_].mean()>0.5 and (xx_.max()-xx_.min())>40 and (yy_.max()-yy_.min())>25: keepl.append(i)
print("comps",[(i,int(sizes[i-1]),round(float(zones[lab==i].mean()),2)) for i in range(1,n+1) if sizes[i-1]>800]); print("kept",keepl)
fg=np.isin(lab,keepl)
alpha=Image.fromarray((fg*255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(0.7))
art=Image.fromarray(src.astype(np.uint8)); art.putalpha(alpha)
ys,xs=np.where(fg); bb=(xs.min(),ys.min(),xs.max()+1,ys.max()+1); print('bbox',bb)
art=art.crop(bb)

S=824; K=2; SS=S*K
fill=0.88
f=fill*SS/max(art.size)
aw,ah=int(art.size[0]*f),int(art.size[1]*f)
art=art.resize((aw,ah),Image.LANCZOS)
ox=(SS-aw)//2; oy=(SS-ah)//2+int(0.01*SS)
# where the old burst centre (560,430) lands
bcx=ox+(560-bb[0])*f; bcy=oy+(430-bb[1])*f

g=np.mgrid[0:SS,0:SS].astype(np.float32); Y,X=g[0],g[1]
u=X/SS; v=Y/SS
yellow=np.array([253,216,52.]); orange=np.array([245,142,38.]); red=np.array([216,46,38.])
t=np.clip(v*1.2-0.12+(0.5-u)*0.4,0,1)[...,None]
col=np.where(t<0.5, yellow+(orange-yellow)*(t/0.5), orange+(red-orange)*((t-0.5)/0.5))
ang=np.arctan2(Y-bcy,X-bcx)
rng=np.random.default_rng(11); nr=150
edges=np.sort(rng.uniform(-math.pi,math.pi,nr)); idx=np.searchsorted(edges,ang)%nr
dark=(idx%2==0); shade=rng.uniform(0.80,0.95,nr)[idx]
col=np.where(dark[...,None], col*shade[...,None], np.minimum(col*1.05+6,255))
rad=np.clip(np.hypot(X-bcx,Y-bcy)/(SS*0.7),0,1)
cell=12*K
dots=((np.mod(X,cell)-cell/2)**2+(np.mod(Y+(cell/2)*(np.floor(X/cell)%2),cell)-cell/2)**2)<(cell*0.22*rad)**2
col=np.where(dots[...,None], col*0.8, col)
bg=Image.fromarray(np.dstack([col,np.full((SS,SS),255.)]).astype(np.uint8))
# soft contact shadow under the art
sh=Image.new('L',(SS,SS),0); sh.paste(art.getchannel('A'),(ox,oy+int(10*K)))
sh=sh.filter(ImageFilter.GaussianBlur(10*K)).point(lambda a:a*0.45)
bg.paste(Image.new('RGBA',(SS,SS),(60,20,0,255)),(0,0),sh)
bg.alpha_composite(art,(ox,oy))
a=np.array(bg).astype(np.float32)
c=(SS-1)/2; R=SS/2
sq=np.abs((X-c)/R)**5+np.abs((Y-c)/R)**5
mask=(sq<=1).astype(np.float32)
gloss=np.clip(1-v/0.45,0,1)**2*0.14
a[...,:3]=a[...,:3]*(1-gloss[...,None])+255*gloss[...,None]
edge=np.clip(1-(1-sq)/0.014,0,1)*mask
light=0.5+0.5*np.clip(((c-X)+(c-Y))/(2*R),-1,1)
k=(edge*light*0.75)[...,None]
a[...,:3]=a[...,:3]*(1-k)+255*k
innr=(np.clip(1-(1-sq)/0.07,0,1)*mask*np.clip((Y-c)/R,0,1)*0.2)[...,None]
a[...,:3]*=(1-innr)
a[...,3]=mask*255
icon=Image.fromarray(a.astype(np.uint8)).resize((S,S),Image.LANCZOS)
canvas=Image.new('RGBA',(1024,1024),(0,0,0,0))
m=icon.getchannel('A'); s1=Image.new('RGBA',(S,S),(0,0,0,0)); s1.putalpha(m.point(lambda v:v*80//255))
shd=Image.new('RGBA',(1024,1024),(0,0,0,0)); shd.paste(s1,(100,112),s1); shd=shd.filter(ImageFilter.GaussianBlur(16))
canvas=Image.alpha_composite(canvas,shd); canvas.alpha_composite(icon,(100,100))
canvas.save('/tmp/icon/c.png')
for name,colr in (('c_prev.png',(236,236,236,255)),('c_dark.png',(30,30,32,255))):
    pv=Image.new('RGBA',(1024,1024),colr); pv.alpha_composite(canvas); pv.convert('RGB').save('/tmp/icon/'+name)
