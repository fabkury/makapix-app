from PIL import Image,ImageDraw
from math import *
from pathlib import Path
import sys,random,ctypes as ct,subprocess,numpy as np
root=Path('../..')
sys.path.insert(0,str(next((root/'requests').glob('17-*'))))
import kit
N=48
def layer(name,bg=None):
 global d
 im=Image.new('RGBA',(128,128),bg)
 stack.append((name,im))
 d=ImageDraw.Draw(im)
 return im
def box(x,y,w,h,c,r=0):
 if not r:return d.rectangle((x,y,x+w-1,y+h-1),c)
 d.rounded_rectangle((x,y,x+w-1,y+h-1),r,c)
def oval(x,y,w,h,c):
 d.ellipse((x-w,y-h,x+w,y+h),c)
def poly(p,c): d.polygon(p,c)
def line(p,c,w=1): d.line(p,c,w)
def star(x,y,r,c):
 line([x-r,y,x+r,y],c);line([x,y-r,x,y+r],c)
 if r>2:box(x-1,y-1,3,3,c)
def label(s,y,c,f='pixellari',x=64,z=1):
 if not s:return
 font=kit.font('latin_'+f)
 a,b,u,v=font.ink(s)
 for i,j in font.layout(s)[0]:box(x-(u-a+1)*z//2+(i-a)*z,y+(j-b)*z,z,z,c)
def title(s,fg,accent,shade):
 layer('Makapix Editor')
 label('Makapix Editor',8,shade)
 label('Makapix Editor',6,fg)
 layer(s)
 label(s,112,accent,'pixoid_bold')
 w=kit.text_width('latin_pixoid_bold',s)//2
 for x in (54-w,73+w):star(x,116,2,accent)
def spark(c):
 layer('Twinkles')
 for i,(x,y) in enumerate([(16,42),(26,30),(104,35),(113,68),(19,85),(100,95),(32,99),(10,61)]):
  star(x,y,round(1.6+1.6*sin(t+i*2)),c)
def cake():
 ink='#502243';milk='#fff6d7';pink='#ff6583'
 layer('Gingham','#ffa6b3')
 for x in range(0,128,12):
  box(x,0,6,128,'#ffbaba')
 for y in range(0,128,12):
  box(0,y,128,6,'#ffbaba')
  for x in range(0,128,12):box(x,y,6,6,'#ffccbe')
 layer('China plate')
 oval(64,95,42,10,'#dc607a');oval(64,92,42,10,ink);oval(64,91,41,9,'#97babf');oval(64,89,40,9,milk);oval(64,89,34,7,'#f0b6a7')
 gap=round(12*min(1,max(0,.5+.82*cos(t))))
 for i,y in enumerate([82,72-gap,62-gap*2]):
  layer(['Vanilla sponge','Berry filling','Buttercream'][i])
  c,a,b=[('#ed8646','#ffc567','#ffe595'),('#ca305b',pink,'#ff97a0'),('#ff9997','#ffdfb6',milk)][i]
  oval(64,y+9,30,6,ink);box(34,y,61,10,ink);oval(64,y,30,6,ink)
  oval(64,y+8,29,6,c);box(35,y,59,9,c);oval(64,y,29,5,b)
  oval(62,y+7,27,6,a);box(35,y,54,7,a);oval(64,y,29,5,b)
  if i==2:
   for x,h in [(38,5),(44,10),(50,6),(55,6),(61,11),(67,8),(73,5),(79,8),(85,4),(90,6)]:
    j=y+round(5*sqrt(1-((x-64)/30)**2))
    box(x-2,j-2,6,h+1,b,2)
   for x in [44,65,83]:
    j=y-2+(x==65)*3
    oval(x,j,7,4,'#ffaf97');oval(x,j-4,6,6,ink);oval(x,j-4,5,5,'#ec2856')
    box(x-4,j-7,4,3,pink);box(x-3,j-7,2,2,milk)
    for dx in (-3,0,3):d.point((x+dx,j-3+dx%2),'#ffdf64')
    poly([x-6,j-11,x-1,j-10,x,j-13,x+2,j-10,x+5,j-11,x,j-7],'#236359')
  else:
   for k in range(16):
    x=39+k*3
    box(x,y+round(5*sqrt(1-((x-64)/30)**2))+2+k*7%5,2,2,c if k%3 else b)
 spark(milk);title('Layers',ink,ink,'#fff3dd')
def cat():
 ink='#211d42';gold='#ffd763';cream='#fff9cb'
 layer('Night track','#201c3d')
 for j in range(6):
  for x in range(0,128,8):d.point((x,32+j*12),'#605182')
 layer('Moving track')
 box(0,93,128,2,'#a398f1')
 for x in range(-32,160,32):
  box(x-f*2%32,98,18,2,'#5b508c')
 for k in range(8):
  x=128-(f*8+k*23)%155
  box(x,31+k*8,12,1,'#473d71')
 def runner(x,p,colors,name):
  layer(name)
  a,b,c,e,h=colors
  y=69+round(3*cos(2*p))
  for sign in [-1,1]:
   u=x+round(16*sin(p)*sign);v=y+20-round(6*abs(cos(p))+3*sign*cos(p))
   line([x,y,u,v],b if sign<0 else a,8);box(u-4,v-3,13,8,c if sign>0 else b,3)
  line([x-7,y,x-17,y-3,x-23,y-12+round(4*sin(p))],a,6)
  oval(x,y,12,11,a);oval(x+5,y,6,8,c)
  for j in range(21):
   box(x-30+j,y-15+round(3*sin(p*2+j/4)),1,5,h)
  for i in [-1,1]:
   u=x+14*i
   poly([u,y-24,u,y-38,u-13*i,y-26],a)
   poly([u-i*2,y-26,u-i*2,y-33,u-8*i,y-26],h)
  box(x-15,y-29,32,22,a,7)
  for i in [-6,10]:
   box(x+i,y-22,3,6,e,1);box(x+i-3,y-16,4,2,h)
  oval(x+4,y-13,6,3,c);box(x+3,y-16,3,2,e)
  box(x-12,y-10,24,4,h,1)
  line([x-4,y-4,x-4-round(10*sin(p)),y+1],b,5)
 p=t*4
 runner(27,p-1.2,['#75436a','#57365e','#935178','#322646','#b35482'],'Previous pose')
 runner(101,p+1.2,['#286480','#264966','#36859a','#172a4b','#47acaf'],'Next pose')
 runner(64,p,[gold,'#ee8649',cream,ink,'#ff5362'],'Running cat')
 title('Onion skin',cream,'#6bf2dc','#be4169')
def flower():
 layer('Midnight','#091d33')
 layer('Mirror guides')
 for i in range(8):
  for j in range(4,57,4):d.point((64+round(j*cos(i*pi/4)),65+round(j*sin(i*pi/4))),'#275069')
 for k,(r,c,b) in enumerate([(41,'#166783','#4bead0'),(33,'#b33771','#ff8092'),(21,'#df6737','#ffdb6e')]):
  layer(['Outer leaves','Rose petals','Golden petals'][k])
  for i in range(8):
   a=pi*i/4+k*pi/8
   def at(l,h=0):
    return (64+round(l*cos(a)-h*sin(a)),65+round(l*sin(a)+h*cos(a)))
   R=r-round((.5+.5*sin(t-k))*r*.42)
   W=round(R*.31)
   for q,col in [(0,b),(2,c)]:
    poly([at(1),at(R*.52,W-q),at(R*.78,W*.67-q),at(R-q),at(R*.78,-W*.67+q),at(R*.52,-W+q)],col)
   line([at(3),at(R-6)],b)
   star(*at(R+4),1,b)
 layer('Seed')
 oval(64,65,7,7,'#8c275b');poly([64,58,71,65,64,72,57,65],'#fff5c7');oval(64,65,3,3,'#ff785b')
 spark('#fecc73');title('Symmetry','#ffedbc','#53efcf','#a83362')
def castle():
 palettes=['222047 50458c 9d68bf f78ba5 ffce91 fff5ce','102c42 115264 198c88 66d49a e2ef8a fffbd4','391938 762754 c64252 f57e49 ffc852 fff6ae','161535 2a3060 4252a1 5d99dc 8bdfe2 eefaff']
 colors=['#'+q for q in palettes[f//12].split()]
 a,b,c,e,g,h=colors
 layer('Sky',a);box(0,25,128,72,c)
 oval(91,51,19,19,g)
 for i in range(6):
  x=(i*47+round(7*cos(t+i)))%156-24;y=31+i*5
  box(x,y,23,2,e);box(x+7,y-2,10,3,e)
 layer('Mountain range')
 for i in range(-1,8):
  x=i*20;y=52+i*17%16
  poly([x-26,82,x,y,x+24,82],b)
  poly([x, y,x+24,82,x+6,78],e)
 layer('Island')
 poly([0,91,34,78,48,69,84,69,98,83,128,90,128,97,0,97],a)
 for i in range(25):
  x=i*5;y=89-round(15*sin(pi*x/128))+i%4
  poly([x-4,y,x,y-9-i%6,x+4,y],a)
 layer('Citadel')
 box(39,62,49,15,g)
 for x,y in [(62,43),(43,56),(82,53),(54,61),(71,61)]:
  box(x-6,y,13,78-y,e);box(x-1,y,8,78-y,g);box(x-7,y,15,2,b)
  poly([x-9,y,x,y-16,x+9,y],a);poly([x,y-16,x+9,y,x+4,y],b)
  for j in range(y+4,75,6):box(x+1,j,2,4,a)
  if x==62:
   line([x,y-15,x,25],h)
   for j in range(11):box(x+j,26+round(1.3*sin(t*4-j*.6)),1,4,h)
 box(58,68,9,11,a,4)
 for i in range(14):box(60-i,78+i,6+i*2,1,e if i%2 else b)
 layer('Swatches')
 for i,col in enumerate(colors):box(17+16*i,94,14,9,col,1)
 x=24+16*(f//2%6)
 poly([x-3,105,x,102,x+3,105],h)
 title('Color palettes',h,g,b)
def typewriter():
 a='#301f54';b='#975495';c='#ea888d';g='#ffd392';h='#fff6cf';mint='#69ffbd'
 layer('Wallpaper','#6a4190')
 for x in range(0,140,8):
  for y in range(0,128,8):box(x+y%16//2,y,2,2,'#87509b')
 layer('Computer case')
 oval(64,99,46,6,'#4e3067')
 box(23,27,82,65,a,7);box(25,29,78,61,c,6);box(25,29,76,57,g,6)
 box(29,30,66,2,h);box(28,33,2,43,h)
 box(33,35,62,42,b,6);box(34,36,61,41,a,6);box(37,39,55,35,'#123b4c',5)
 for j in range(42,73,3):box(39,j,51,1,'#164556')
 box(72,80,20,2,a)
 for i in range(4):box(35+i*4,80,2,4,b)
 box(61,80,4,3,mint if f%4 else c)
 layer('Keyboard')
 box(22,89,84,13,a,3);box(24,90,80,10,c,2)
 for j in range(2):
  for i in range(12):
   y=91+j*4+(i==f%12 and j==f%2 and 5<f<24)
   box(28+i*6,y,5,4,b);box(28+i*6,y,5,3,h)
 layer('Text stamp')
 n=max(0,min(6,(f-3)//3,(47-f)//2))
 label('HELLO!'[:n],54,mint,'pixoid_mono',41+n*7//2)
 if n<6 or f%8<4:box(41+n*7,53,2,10,h)
 layer('Heart')
 for i,row in enumerate(['0110110','1111111','1111111','0111110','0011100','0001000']):
  for j,q in enumerate(row):
   if q=='1':box(57+2*j,51+2*i-round(min(1,n/4)*11)+round(sin(t*3)),2,2,'#ff678a')
 spark(g);title('Text tool',h,g,a)
def sunset():
 a='#151537';h='#fff4b9'
 layer('Twilight',a)
 mat=[[0,8,2,10],[12,4,14,6],[3,11,1,9],[15,7,13,5]]
 def gradient(y1,y2,cols):
  for y in range(y1,y2):
   p=(y-y1)/(y2-y1)*(len(cols)-1)
   for x in range(128):d.point((x,y),cols[int(p)+(mat[y%4][x%4]<(p%1)*16)])
 gradient(20,76,[a,'#553483','#b64183','#fc615d','#ffb34c'])
 layer('Setting sun')
 y=59+round(10*sin(t))
 oval(72,y,24,24,h)
 for j in range(6):box(46,y+3+j*4,52,1+j//2,'#ffad50')
 layer('Headlands')
 for i in range(2):
  pts=[(0,75),(0,48),(10,58),(15,56),(27,69),(39,73),(39,75)]
  poly([(127-x if i else x,y+i*4) for x,y in pts],a)
 layer('Dithered sea')
 gradient(75,108,['#cd427a','#573580','#263263',a])
 rng=random.Random(8)
 for i in range(74):
  y=rng.randrange(75,104);x=72+rng.randint(-18,18)+round(4*sin(i+t*2))
  box(x,y,rng.randint(2,10),1,['#ff8653',h,'#ffca61'][i%3] if y<94 else '#db4970')
 layer('Sailboat')
 x=48+round(15*sin(t));y=86+round(2*sin(3*t))
 poly([x-15,y,x+17,y-1,x+10,y+5,x-10,y+5],a)
 box(x,y-30,2,30,a)
 poly([x-2,y-28,x-2,y-3,x-16,y-3,x-10,y-10],a)
 poly([x+3,y-24,x+14,y-4,x+3,y-4],a)
 poly([x+3,y-20,x+11,y-6,x+3,y-6],'#ff945c')
 for i in range(4):box(x-10+i*2+round(3*sin(i+t*4)),y+6+i*3,18-i*4,1,a)
 layer('Gulls')
 for i in range(3):
  x=18+i*13+round(7*cos(t));y=40-i*4+round(3*sin(t+i))
  k=round(2*cos(t*3+i))
  line([x-4,y-k,x-2,y-1,x,y+1,x+2,y-1,x+4,y-k],h)
 title('Dithering',h,'#ffac6b','#a33269')
scenes=[cake,cat,flower,castle,typewriter,sunset]
names=['01-layers','02-onion-skin','03-symmetry','04-color-palettes','05-text-tool','06-dithering']
def draw(scene,i):
 global stack,f,t
 stack=[];f=i;t=tau*f/N
 scene()
 im=Image.new('RGBA',(128,128))
 for _,pic in stack:im.alpha_composite(pic)
 return im
def preview():
 sheet=Image.new('RGB',(768,512))
 for j,scene in enumerate(scenes):sheet.paste(draw(scene,[0,3,34,17,25,4][j]).resize((256,256),0),(256*(j%3),256*(j//3)))
 sheet.save('preview.png')
if len(sys.argv)==1:preview();quit()


dll=ct.CDLL(str((root/'target/release/makapix_ffi.dll').resolve()))
P=ct.c_void_p
def api(name,res,*args):
 fn=getattr(dll,'mkpx_'+name);fn.restype=res;fn.argtypes=args
 return fn
I=ct.c_int
new=api('new',P,I,I)
run=api('run',ct.c_char_p,P,P,ct.c_size_t)
save=api('save',P,P,P)
load=api('load',I,P,P,ct.c_size_t)
free=api('free',None,P)
release=api('free_bytes',None,P,ct.c_uint64)
render=api('composite_frame',I,P,I,P,I)
def build(j):
 name=names[j]; print(name,flush=True)
 src=[];p=new(128,128)
 for i in range(N):
  src.append(draw(scenes[j],i))
  cmds=['AddFrame()' if i else 'SetAA(false)',f'SetActiveFrame({i})',f'SetFrameDuration({i},90)']+['AddLayer()']*(len(stack)-1)
  for k,(title1,im) in enumerate(stack):
   cmds.extend([f'RenameLayer({k},{title1})',f'SetActiveLayer({k})'])
   pix=np.asarray(im).view('uint32').reshape(128,128)
   for value in np.unique(pix):
    if not value:continue
    color=int(value).to_bytes(4,'little').hex()
    mask=pix==value
    ys,xs=mask.nonzero()
    x,y=xs.min(),ys.min()
    crop=mask[y:ys.max()+1,x:xs.max()+1]
    h,w=crop.shape
    bits=np.packbits(crop,bitorder='little').tobytes().hex()
    cmds.extend([f'SetPrimaryColor(#{color})',f'MaskStamp({x},{y},{w},{h},{bits})'])
  if i==N-1:cmds+=['SetActiveFrame(0)','SetActiveLayer(2)']
  script='\n'.join(cmds).encode()
  err=run(p,script,len(script))
  assert not err,err
 length=ct.c_uint64()
 raw=save(p,ct.byref(length));assert raw
 path=Path(name+'.mkpx');path.write_bytes(ct.string_at(raw,length.value))
 release(raw,length);free(p)
 p=new(1,1);data=path.read_bytes()
 assert load(p,data,len(data))==0
 frames=[]
 for i in range(N):
  buf=ct.create_string_buffer(65536)
  assert render(p,i,buf,len(buf))==len(buf)
  assert buf.raw==src[i].tobytes(),(name,i)
  frames.append(Image.frombytes('RGBA',(128,128),buf.raw).convert('RGB').resize((1024,1024),0))
 free(p)
 web=name+'.webp'
 frames[0].save(web,save_all=True,append_images=frames[1:],loop=0,duration=90,lossless=True,method=2)
 check=Image.open(web)
 assert check.info['loop']==0
 pos=0
 for i in range(check.n_frames):
  check.seek(i);pixels=check.convert('RGB').tobytes()
  assert check.info['duration']%90==0
  for _ in range(check.info['duration']//90):
   assert pixels==frames[pos].tobytes()
   pos+=1
 assert pos==N
 print('Verified',name,pos,check.n_frames,flush=True)
for j in sys.argv[1:]:build(int(j))

