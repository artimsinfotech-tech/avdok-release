import os, shutil
from PIL import Image, ImageDraw, ImageFilter
O='/Volumes/MrinmoySSD/ArtimsInfotech/Projects/Avdok/screenshots/'
mv = {'_tmp_dash_light.png':'01-dashboard-light.png','_tmp_dash_dark.png':'02-dashboard-dark.png',
      '_tmp_cases.png':'04-cases.png','_tmp_calendar.png':'05-calendar.png','_tmp_tasks.png':'06-tasks.png',
      '_tmp_invoices.png':'07-invoices.png','_tmp_reports.png':'09-reports.png',
      '_tmp_files.png':'11-file-manager.png','_tmp_approvals.png':'12-approvals.png'}
for a,b in mv.items(): shutil.move(O+a,O+b)
shutil.copy(O+'originals/07-new-invoice.png',O+'08-new-invoice.png')
shutil.copy(O+'originals/09-invoice-settings.png',O+'10-invoice-settings.png')
# split light / dark
L=Image.open(O+'01-dashboard-light.png').convert('RGB'); Dk=Image.open(O+'02-dashboard-dark.png').convert('RGB')
W,H=L.size; mid=W//2
out=L.copy(); out.paste(Dk.crop((mid,0,W,H)),(mid,0))
# soft shadow + line
sh=Image.new('RGBA',(W,H),(0,0,0,0)); ImageDraw.Draw(sh).rectangle((mid-3,0,mid+3,H),fill=(0,0,0,90))
sh=sh.filter(ImageFilter.GaussianBlur(6)); out=Image.alpha_composite(out.convert('RGBA'),sh)
d=ImageDraw.Draw(out)
d.rectangle((mid-3,0,mid+2,H),fill=(255,255,255,255))
cy=H//2; r=46
hs=Image.new('RGBA',(W,H),(0,0,0,0)); ImageDraw.Draw(hs).ellipse((mid-r,cy-r+8,mid+r,cy+r+8),fill=(0,0,0,110)); hs=hs.filter(ImageFilter.GaussianBlur(10))
out=Image.alpha_composite(out,hs); d=ImageDraw.Draw(out)
d.ellipse((mid-r,cy-r,mid+r,cy+r),fill=(255,255,255,255),outline=(255,138,40,255),width=5)
d.polygon([(mid-8,cy),(mid-24,cy-12),(mid-24,cy+12)],fill=(30,30,30,255))
d.polygon([(mid+8,cy),(mid+24,cy-12),(mid+24,cy+12)],fill=(30,30,30,255))
out.convert('RGB').save(O+'03-dashboard-light-dark-split.png',optimize=True)
out.convert('RGB').resize((1653,1072)).save('prev.png')
