from lib import *
O='/Volumes/MrinmoySSD/ArtimsInfotech/Projects/Avdok/screenshots/'
e = Ed(O+'originals/05-tasks.png')
dash = Image.open(O+'originals/01-dashboard-light.png').convert('RGB')
orig = e.img.copy()
x0,y0,x1,y1 = D((443,411,1332,740))
card = tuple(int(v) for v in e.arr[int(470*S), int(1000*S)])
border = tuple(max(0,c-7) for c in card)
print(card, border)
ins = int(16*S)
inner = orig.crop((x0+ins,y0+ins,x1-ins,y1-ins))
for dy in (354,708):
    oy = int(round(dy*S))
    d = ImageDraw.Draw(e.img)
    d.rounded_rectangle((x0,y0+oy,x1,y1+oy), radius=39, fill=card, outline=border, width=2)
    e.img.paste(inner,(x0+ins,y0+oy+ins))
e.sync()
# ROUTINE pill from dashboard over URGENT pill on clone 1
rp = dash.crop(D((466,1057,597,1093)))
ux0,uy0,ux1,uy1 = D((465,435,596,472))
for dy,use in ((354,True),(708,False)):
    if use:
        oy=int(round(dy*S))
        e.erase(ux0,uy0+oy,ux1,uy1+oy,0); e.flush()
        e.img.paste(rp,(ux0+2,uy0+oy+int((D((0,0,0,37))[3]-rp.height)/2)+0)); e.sync()
# card titles / names
def card_t(dy, title):
    e.text((467,488+dy,612,518+dy),title,'Test By Emp','SemiBold')
    e.text((534,628+dy,603,650+dy),'Riya Sen','Test 30','SemiBold')
card_t(0,'Draft Reply to Legal Notice')
card_t(354,'Prepare Written Statement for Hearing')
card_t(708,'Collect Original Documents from Client')
# right pane
e.text((1461,451,1640,490),'Draft Reply to Legal Notice','Test By Emp','Bold')
e.text((1451,667,1665,694),'Prepare a reply to the legal notice and share the draft for review.','Testing Without Case','Regular')
e.text((1524,839,1617,872),'Riya Sen','Test 30','Bold')
e.text((1504,1091,1560,1117),'Reply drafted and shared for review. Copy attached.','Hehd','Regular')
e.save(O+'_tmp_tasks.png')
Image.open(O+'_tmp_tasks.png').resize((1653,1072)).save('prev.png')
