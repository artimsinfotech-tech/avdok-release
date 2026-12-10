"""Phone store renders (iOS + Android share one design): orange textured bg, logo, headline, feature chips, neutral phone mockup.
Sources: screenshots/phone_demo/*.png (made by phone_edit.py from store/Phone raw captures).
Outputs: store/ios-6.9in_1290x2796, store/android-phone_1080x1920."""
import os, random, numpy as np
from PIL import Image, ImageDraw, ImageFilter
import store2 as s2
from store2 import F, wrap, rounded, drop_shadow, rr_mask, logo, text_sh, ROOT
import store3 as s3
from store3 import icon_font, IC, BG_ICONS, ORANGE

SLIDES = [
 ('split', '01-dashboard-light-dark-split.png', 'Work in Light or Dark Mode', 'Switch themes in one tap. Avdok looks sharp in both.', 'o1',
  [('light_mode', 'Light mode'), ('dark_mode', 'Dark mode'), ('swap_horiz', 'One-tap switch')]),
 ('cases', '02-cases.png', 'Manage All Your Cases in One Place', 'Search, filter and open any case with its parties, court and next hearing.', 'o2',
  [('search', 'Quick search'), ('filter_list', 'Smart filters'), ('gavel', 'Case cards')]),
 ('calendar', '03-calendar.png', 'Never Miss a Hearing Date', 'Day-wise hearings and appointments in one clean calendar.', 'o3',
  [('calendar_month', 'Week view'), ('event_available', 'Hearings'), ('today', 'Appointments')]),
 ('files', '04-files.png', 'Keep All Files Organized', 'Case, client and employee folders with cloud storage included.', 'o4',
  [('folder', 'Folders'), ('search', 'Search files'), ('storage', 'Cloud storage')]),
 ('invoice', '05-invoice-settings.png', 'Design Your Own Invoice Look', 'Pick a template and watch the invoice update live as you edit.', 'o1',
  [('style', 'Six templates'), ('description', 'Live preview'), ('receipt_long', 'GST invoices')]),
]
IC['briefcase'] = 0xe6f2  # work
SIZES = {'ios-6.9in_1290x2796': (1290, 2796), 'android-phone_1080x1920': (1080, 1920)}
SRC = os.path.join(ROOT, 'phone_demo')

def textures(cv, k, seed, cols=3, rows=6):
    W, H = cv.size; rng = random.Random(seed)
    g = max(24, round(40 * k * 1.3))
    m = Image.new('L', (W, H), 0); d = ImageDraw.Draw(m)
    for gy in range(g // 2, H, g):
        for gx in range(g // 2, W, g):
            d.ellipse((gx - 2, gy - 2, gx + 2, gy + 2), fill=255)
    cv.paste((255, 255, 255), (0, 0), m.point(lambda v: v * 30 // 255))
    st = Image.new('L', (W, H), 0); sd = ImageDraw.Draw(st)
    for x in range(-H, W, round(32 * k * 1.3)):
        sd.line([(x, 0), (x + H, H)], fill=255, width=2)
    corner = Image.new('L', (W, H), 0); cd = ImageDraw.Draw(corner)
    cd.polygon([(W, 0), (W - 700 * k, 0), (W, 700 * k)], fill=255); cd.polygon([(0, H), (700 * k, H), (0, H - 700 * k)], fill=255)
    corner = corner.filter(ImageFilter.GaussianBlur(80 * k))
    sm = Image.fromarray((np.array(st).astype(float) * np.array(corner).astype(float) / 255 * 0.16).astype(np.uint8))
    cv.paste((255, 255, 255), (0, 0), sm)
    names = BG_ICONS[:]; rng.shuffle(names)
    n = 0
    for r in range(rows):
        for c in range(cols):
            nm = names[n % len(names)]; n += 1
            size = round(rng.randint(150, 230) * k)
            x = (c + .5) * W / cols + rng.randint(-80, 80); y = (r + .5) * H / rows + rng.randint(-90, 90)
            gl = Image.new('L', (size * 2, size * 2), 0)
            ImageDraw.Draw(gl).text((size, size), chr(IC[nm]), font=icon_font(size), fill=255, anchor='mm')
            gl = gl.rotate(rng.randint(-22, 22), resample=Image.BICUBIC).point(lambda v: v * 30 // 255)
            cv.paste((255, 255, 255), (int(x - size), int(y - size)), gl)

def chips(cv, y, items, k):
    W = cv.size[0]
    lf = F('Bold', 34 * k); isz = round(54 * k); pad = round(30 * k); gap = round(18 * k); h = round(100 * k)
    ws = [pad + isz + round(14 * k) + lf.getlength(t) + pad for _, t in items]
    tot = sum(ws) + gap * (len(ws) - 1)
    x = (W - tot) / 2
    for (ic, t), w in zip(items, ws):
        w = round(w); xi = round(x)
        lay = Image.new('RGBA', (w, h), (0, 0, 0, 0)); lay.putalpha(rr_mask(w, h, h // 2))
        drop_shadow(cv, lay, (xi, y), round(22 * k), 90, round(10 * k))
        cv.paste((255, 255, 255), (xi, y), rr_mask(w, h, h // 2))
        d = ImageDraw.Draw(cv)
        d.text((xi + pad + isz // 2, y + h // 2), chr(IC[ic]), font=icon_font(isz), fill=ORANGE, anchor='mm')
        d.text((xi + pad + isz + round(14 * k), y + h // 2 + round(1 * k)), t, font=lf, fill=(30, 26, 24), anchor='lm')
        x += w + gap
    return y + h

def phone(cv, shot, cx, top, sh_, k):
    sw = round(sh_ * shot.width / shot.height)
    bez = round(20 * k); r = round(sw * 0.085)
    x0 = cx - sw // 2 - bez
    ow, oh = sw + 2 * bez, sh_ + 2 * bez
    lay = Image.new('RGBA', (ow, oh), (0, 0, 0, 0)); lay.putalpha(rr_mask(ow, oh, r + bez))
    drop_shadow(cv, lay, (x0, top), round(60 * k), 150, round(40 * k))
    d = ImageDraw.Draw(cv)
    d.rounded_rectangle((x0, top, x0 + ow, top + oh), radius=r + bez, fill=(22, 22, 26), outline=(92, 92, 100), width=max(2, round(3 * k)))
    # side buttons
    for by, bh in ((top + oh * .22, oh * .05), (top + oh * .30, oh * .08)):
        d.rounded_rectangle((x0 - round(6 * k), by, x0, by + bh), radius=3, fill=(60, 60, 68))
    d.rounded_rectangle((x0 + ow, top + oh * .27, x0 + ow + round(6 * k), top + oh * .27 + oh * .10), radius=3, fill=(60, 60, 68))
    scr = rounded(shot.resize((sw, sh_), Image.LANCZOS), r)
    cv.paste(scr, (x0 + bez, top + bez), scr)

def split_shot():
    """left half light dashboard, right half dark dashboard, divider with a handle"""
    a = Image.open(os.path.join(SRC, 'light.png')).convert('RGB'); b = Image.open(os.path.join(SRC, 'dark.png')).convert('RGB')
    w, h = a.size; mx = w // 2
    out = a.copy(); out.paste(b.crop((mx, 0, w, h)), (mx, 0))
    d = ImageDraw.Draw(out); cy = round(h * 0.5)
    d.rectangle((mx - 3, 0, mx + 3, h), fill=(255, 255, 255))
    d.ellipse((mx - 50, cy - 50, mx + 50, cy + 50), fill=(255, 255, 255), outline=(38, 38, 42), width=6)
    d.polygon([(mx - 12, cy), (mx - 30, cy - 14), (mx - 30, cy + 14)], fill=(38, 38, 42))
    d.polygon([(mx + 12, cy), (mx + 30, cy - 14), (mx + 30, cy + 14)], fill=(38, 38, 42))
    return out

def render(i, size):
    CW, CH = size; k = CW / 1290
    key, fn, head, sub, pal, items = SLIDES[i]
    s2.W = CW; s3.W = CW
    cv = s2.make_bg(CH, pal).convert('RGB')
    textures(cv, k, 21 + i)
    logo(cv, round(70 * k), round(80 * k), round(58 * k))
    hf, sf = F('ExtraBold', 112 * k), F('Medium', 41 * k)
    lines = wrap(head, hf, CW - round(140 * k))
    y = round(330 * k)
    for ln in lines:
        text_sh(cv, (CW // 2, y), ln, hf, 'ms'); y += round(124 * k)
    y += round(-124 * k) + round(80 * k)
    for ln in wrap(sub, sf, CW - round(200 * k))[:2]:
        text_sh(cv, (CW // 2, y), ln, sf, 'ms', a=40, blur=10); y += round(56 * k)
    y = chips(cv, y - round(56 * k) + round(54 * k), items, k)
    top = y + round(56 * k)
    shot = split_shot() if key == 'split' else Image.open(os.path.join(SRC, key + '.png')).convert('RGB')
    bez = round(20 * k)
    sh_ = CH - top - bez + round(50 * k)       # slight bleed off the bottom edge
    phone(cv, shot, CW // 2, top, sh_, k)
    return cv

if __name__ == '__main__':
    import sys
    only = [int(a) for a in sys.argv[1:]]
    for name, size in SIZES.items():
        od = os.path.join(ROOT, 'store', name); os.makedirs(od, exist_ok=True)
        if not only:
            for f in os.listdir(od):
                if f.endswith('.png'): os.remove(os.path.join(od, f))
        for i in (only or range(len(SLIDES))):
            render(i, size).save(os.path.join(od, SLIDES[i][1]), optimize=True); print(name, SLIDES[i][1], flush=True)
