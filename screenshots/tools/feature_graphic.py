"""Google Play feature graphic 1024x500 (rendered at 2x then downscaled)."""
import os
from PIL import Image, ImageDraw
import store2 as s2, store3 as s3
from store2 import F, wrap, logo, text_sh, ROOT
import phone_store as ps

CW, CH = 2048, 1000
s2.W = CW; s3.W = CW
cv = s2.make_bg(CH, 'o1').convert('RGB')
ps.textures(cv, 1.2, 5, cols=5, rows=3)
logo(cv, 110, 100, 78)
hf, sf = F('ExtraBold', 112), F('Medium', 44)
y = 360
for ln in ['Your Law Firm,', 'in Your Pocket']:
    text_sh(cv, (110, y), ln, hf, 'ls'); y += 128
text_sh(cv, (110, y + 6), 'Cases, hearings, tasks and invoices in one app.', sf, 'ls', a=40, blur=10)
ps.chips(cv, y + 60, [('gavel', 'Cases'), ('calendar_month', 'Hearings'), ('receipt_long', 'Invoices')], 1.0) if False else None
# chips left-aligned: draw on a temp canvas row
tmp = Image.new('RGB', (1100, 140)); 
def row(cv, x, y, items, k=1.0):
    from PIL import ImageDraw
    lf = F('Bold', 34); isz = 54; pad = 30; gap = 18; h = 100
    from store2 import rr_mask, drop_shadow
    for ic, t in items:
        w = round(pad + isz + 14 + lf.getlength(t) + pad)
        lay = Image.new('RGBA', (w, h), (0, 0, 0, 0)); lay.putalpha(rr_mask(w, h, h // 2))
        drop_shadow(cv, lay, (x, y), 22, 90, 10)
        cv.paste((255, 255, 255), (x, y), rr_mask(w, h, h // 2))
        d = ImageDraw.Draw(cv)
        d.text((x + pad + isz // 2, y + h // 2), chr(ps.IC[ic]), font=ps.icon_font(isz), fill=ps.ORANGE, anchor='mm')
        d.text((x + pad + isz + 14, y + h // 2 + 1), t, font=lf, fill=(30, 26, 24), anchor='lm')
        x += w + gap
row(cv, 110, y + 90, [('gavel', 'Cases'), ('calendar_month', 'Hearings'), ('receipt_long', 'Invoices')])
def shot(k): return Image.open(os.path.join(ps.SRC, k + '.png')).convert('RGB')
ps.phone(cv, shot('cases'), 1500, 80, 900, 1.0)
ps.phone(cv, shot('light'), 1810, 230, 900, 1.0)
out = cv.resize((1024, 500), Image.LANCZOS)
od = os.path.join(ROOT, 'store', 'google-play-feature-graphic'); os.makedirs(od, exist_ok=True)
out.save(os.path.join(od, 'feature-graphic_1024x500.png'), optimize=True)
print(out.size)
