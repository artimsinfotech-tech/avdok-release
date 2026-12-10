"""App Store header banner at the two sizes App Store Connect accepts:
5244x2950 (16:9) and 3840x1646 (~21:9). Designed on a 1920-wide grid, rendered natively at scale S."""
import os
from PIL import Image, ImageDraw
import store2 as s2
from store2 import F, logo, text_sh, rr_mask, drop_shadow, ROOT
import phone_store as ps

OUT = os.path.join(ROOT, 'store', 'app-store-extras')
def shot(k): return ps.split_shot() if k == 'split' else Image.open(os.path.join(ps.SRC, k + '.png')).convert('RGB')

def row(cv, x, y, items, S, m=1.0):
    lf = F('Bold', 32 * m * S); isz = round(50 * m * S); pad = round(28 * m * S); gap = round(16 * m * S); h = round(94 * m * S)
    for ic, t in items:
        w = round(pad + isz + 12 * m * S + lf.getlength(t) + pad)
        lay = Image.new('RGBA', (w, h), (0, 0, 0, 0)); lay.putalpha(rr_mask(w, h, h // 2))
        drop_shadow(cv, lay, (x, y), round(22 * S), 90, round(10 * S))
        cv.paste((255, 255, 255), (x, y), rr_mask(w, h, h // 2))
        d = ImageDraw.Draw(cv)
        d.text((x + pad + isz // 2, y + h // 2), chr(ps.IC[ic]), font=ps.icon_font(isz), fill=ps.ORANGE, anchor='mm')
        d.text((x + pad + isz + round(12 * m * S), y + h // 2 + S), t, font=lf, fill=(30, 26, 24), anchor='lm')
        x += w + gap

def banner(W, H, name, L):
    """L: layout in 1920-wide design units"""
    S = W / 1920; s2.W = W
    cv = s2.make_bg(H, 'o1').convert('RGB'); ps.textures(cv, 1.1 * S, 5, cols=5, rows=3)
    P = lambda v: round(v * S)
    logo(cv, P(100), P(L['logo_y']), P(L['logo_s']))
    hf, sf = F('ExtraBold', L['hf'] * S), F('Medium', L['sf'] * S)
    y = L['y0']
    for ln in ['Your Law Firm,', 'in Your Pocket']:
        text_sh(cv, (P(100), P(y)), ln, hf, 'ls', blur=14 * S); y += L['step']
    text_sh(cv, (P(100), P(y + 6)), 'Cases, hearings, tasks and invoices in one app.', sf, 'ls', a=40, blur=10 * S)
    row(cv, P(100), P(y + L['row_dy']), [('gavel', 'Cases'), ('calendar_month', 'Hearings'), ('receipt_long', 'Invoices')], S, L['m'])
    for key, cx, top in L['phones']:
        ps.phone(cv, shot(key), P(cx), P(top), P(L['ph']), S)
    assert cv.size == (W, H), cv.size
    cv.save(os.path.join(OUT, name), optimize=True)
    print(name, cv.size)

banner(5244, 2950, 'header-banner_5244x2950.png', dict(
    logo_y=90, logo_s=72, hf=104, sf=42, y0=380, step=120, row_dy=70, m=1.0, ph=940,
    phones=[('cases', 1330, 70), ('light', 1640, 190)]))
# 3840x1646 -> 1920 x 823 design units
banner(3840, 1646, 'header-banner_3840x1646.png', dict(
    logo_y=80, logo_s=60, hf=88, sf=36, y0=300, step=100, row_dy=60, m=0.85, ph=740,
    phones=[('cases', 1340, 45), ('light', 1640, 135)]))
