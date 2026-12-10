from lib import *
O='/Volumes/MrinmoySSD/ArtimsInfotech/Projects/Avdok/screenshots/'
e = Ed(O+'originals/04-calendar.png')
RED = tuple(int(v) for v in e.arr[int(571*S), int(881*S)]); GREEN = tuple(int(v) for v in e.arr[int(571*S), int(900*S)])
print(RED, GREEN)
# clone hearing card twice (before edits)
e.copy_region((1237,525,2303,817), 0, 316)
e.copy_region((1237,525,2303,817), 0, 632)
# tiles
e.text((1686,266,1735,308),'03','01','Bold')
e.text((2260,266,2308,308),'02','01','Bold')
def card(dy, badge, n1, n2, court, ctype):
    e.text((1269,562+dy,1371,579+dy),badge,'SDFASDASD','SemiBold',align='m',fit=True)
    e.row([('t',(1259,608+dy,1352,642+dy),n1,'Asdasd','Bold'),
           ('t',(1353,615+dy,1382,637+dy),'vs','vs','Regular'),
           ('t',(1383,608+dy,1576,642+dy),n2,'Yoo Testing 200','Bold'),
           ('c',(1578,614+dy,1603,638+dy))])
    if court:
        e.text((1349,652+dy,1486,675+dy),court,'Supreme Court','Regular')
        e.text((1393,688+dy,1502,711+dy),ctype,'Civil Appeal','Regular')
card(0,'CS-1482/26','Rajesh Kumar','Kapoor Realty Pvt Ltd',None,None)
card(316,'OS-215/26','Sunita Devi','Mehta Constructions','District Court','Civil Suit')
card(632,'CR-402/26','Priya Nair','Eastern Logistics Ltd','Calcutta High Court','Civil Revision')
# dots
cols=[497,596,694,792,891,989,1088]; rows=[548,733,919,1105,1290]
def dot(cx, cy, color):
    r=6; k=6
    big=Image.new('RGBA',(2*r*k+k*2,2*r*k+k*2),(0,0,0,0))
    ImageDraw.Draw(big).ellipse((k,k,k+2*r*k,k+2*r*k),fill=color+(255,))
    sm=big.resize((2*r+2,2*r+2),Image.LANCZOS)
    e.img.paste(sm,(int(cx)-r-1,int(cy)-r-1),sm)
marks={1:'r',2:'g',8:'r',9:'rg',11:'r',12:'g',15:'r',16:'rg',17:'r',18:'g',22:'r',23:'rg',24:'r',26:'g',29:'r',30:'rg'}
for d,m in marks.items():
    cx=cols[d%7]; cy=rows[d//7]
    p=e._prep((cx-26,cy-22,cx+26,cy+20),str(d),'Regular','h')
    i=p['ink']
    e.erase(i['x0'],i['y0'],i['x1'],i['y1'],4); e.flush()
    f=F('Regular',p['size']); l,t,r,b=f.getbbox(str(d),anchor='ls')
    ImageDraw.Draw(e.img).text(((i['x0']+i['x1'])/2-(l+r)/2,p['baseline']-8*S),str(d),font=f,fill=i['color'],anchor='ls')
    ycen=(cy+23)*S
    xs=[(cx*S)] if len(m)==1 else [(cx-9.5)*S,(cx+9.5)*S]
    for x,c in zip(xs,m):
        dot(x,ycen,RED if c=='r' else GREEN)
    e.sync()
e.save(O+'_tmp_calendar.png')
from PIL import Image
Image.open(O+'_tmp_calendar.png').resize((1653,1072)).save('prev.png')
