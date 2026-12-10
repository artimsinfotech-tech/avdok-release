"""App Store extras: header banner (1920x1080) and search-result card (1920x1080)."""
import os
from PIL import Image, ImageDraw
import store2 as s2, store3 as s3
from store2 import F, logo, text_sh, rr_mask, drop_shadow, rounded, ROOT, PROJ
import phone_store as ps

CW, CH = 1920, 1080
s2.W = CW; s3.W = CW
OUT = os.path.join(ROOT, 'store', 'app-store-extras'); os.makedirs(OUT, exist_ok=True)
def shot(k): return ps.split_shot() if k == 'split' else Image.open(os.path.join(ps.SRC, k + '.png')).convert('RGB')

def row(cv, x, y, items):
    lf = F('Bold', 32); isz = 50; pad = 28; gap = 16; h = 94
    for ic, t in items:
        w = round(pad + isz + 12 + lf.getlength(t) + pad)
        lay = Image.new('RGBA', (w, h), (0, 0, 0, 0)); lay.putalpha(rr_mask(w, h, h // 2))
        drop_shadow(cv, lay, (x, y), 22, 90, 10)
        cv.paste((255, 255, 255), (x, y), rr_mask(w, h, h // 2))
        d = ImageDraw.Draw(cv)
        d.text((x + pad + isz // 2, y + h // 2), chr(ps.IC[ic]), font=ps.icon_font(isz), fill=ps.ORANGE, anchor='mm')
        d.text((x + pad + isz + 12, y + h // 2 + 1), t, font=lf, fill=(30, 26, 24), anchor='lm')
        x += w + gap

def header():
    cv = s2.make_bg(CH, 'o1').convert('RGB'); ps.textures(cv, 1.1, 5, cols=5, rows=3)
    logo(cv, 100, 90, 72)
    hf, sf = F('ExtraBold', 104), F('Medium', 42)
    y = 380
    for ln in ['Your Law Firm,', 'in Your Pocket']:
        text_sh(cv, (100, y), ln, hf, 'ls'); y += 120
    text_sh(cv, (100, y + 6), 'Cases, hearings, tasks and invoices in one app.', sf, 'ls', a=40, blur=10)
    row(cv, 100, y + 70, [('gavel', 'Cases'), ('calendar_month', 'Hearings'), ('receipt_long', 'Invoices')])
    ps.phone(cv, shot('cases'), 1330, 70, 940, 1.0)
    ps.phone(cv, shot('light'), 1640, 190, 940, 1.0)
    cv.save(os.path.join(OUT, 'header-banner_1920x1080.png'), optimize=True)

def search():
    cv = s2.make_bg(CH, 'o2').convert('RGB'); ps.textures(cv, 1.1, 9, cols=5, rows=3)
    cx0, cy0, cw, ch = 160, 90, 1600, 900
    lay = Image.new('RGBA', (cw, ch), (0, 0, 0, 0)); lay.putalpha(rr_mask(cw, ch, 56))
    drop_shadow(cv, lay, (cx0, cy0), 50, 120, 24)
    cv.paste((255, 255, 255), (cx0, cy0), rr_mask(cw, ch, 56))
    d = ImageDraw.Draw(cv)
    ic = Image.open(os.path.join(PROJ, 'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png')).convert('RGB').resize((190, 190), Image.LANCZOS)
    cv.paste(rounded(ic, 44), (cx0 + 60, cy0 + 56), rounded(ic, 44))
    d.text((cx0 + 290, cy0 + 120), 'Avdok', font=F('ExtraBold', 70), fill=(24, 24, 27), anchor='ls')
    d.text((cx0 + 290, cy0 + 178), 'Law firm management', font=F('Medium', 38), fill=(110, 110, 118), anchor='ls')
    d.text((cx0 + 290, cy0 + 232), '★★★★★  Cases · Hearings · Invoices', font=F('Medium', 30), fill=(150, 150, 158), anchor='ls') if False else None
    gw, gh = 190, 76; gx, gy = cx0 + cw - 60 - gw, cy0 + 113
    d.rounded_rectangle((gx, gy, gx + gw, gy + gh), radius=gh // 2, fill=ps.ORANGE)
    d.text((gx + gw // 2, gy + gh // 2 + 1), 'GET', font=F('ExtraBold', 36), fill=(255, 255, 255), anchor='mm')
    # three screenshots, top part
    sw, sh_ = 490, 560; gap = 45; x = cx0 + (cw - (3 * sw + 2 * gap)) // 2; y = cy0 + 290
    for k in ('split', 'cases', 'calendar'):
        im = shot(k); w = sw; h = round(im.height * sw / im.width)
        im = im.resize((w, h), Image.LANCZOS).crop((0, 0, sw, sh_))
        m = rr_mask(sw, sh_, 36)
        # square bottom corners get faded by card edge: keep all corners round
        sh = Image.new('RGBA', (sw, sh_), (0, 0, 0, 0)); sh.putalpha(m)
        drop_shadow(cv, sh, (x, y), 18, 70, 8)
        cv.paste(im, (x, y), m)
        d.rounded_rectangle((x, y, x + sw - 1, y + sh_ - 1), radius=36, outline=(225, 225, 230), width=2)
        x += sw + gap
    cv.save(os.path.join(OUT, 'search-result_1920x1080.png'), optimize=True)

header(); search(); print('ok')
