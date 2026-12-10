"""Builds store-style marketing screenshots (solid brand background + headline + window bleeding off the bottom)."""
import os, sys
from PIL import Image, ImageDraw, ImageFont, ImageFilter

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..'))
FONT = os.path.abspath(os.path.join(ROOT, '..', 'assets/google_fonts/Inter-ExtraBold.ttf'))
BG = (242, 106, 27)          # Avdok brand orange, solid
SRC_W, S = 3306, 3306 / 2380  # S: display->original coords

SHOTS = [  # file, verb, descriptor, optional breakout box (display coords)
    ('01-dashboard-light.png', 'TRACK', 'EVERY CASE AT A GLANCE', None),
    ('02-dashboard-dark.png', 'STAY', 'FOCUSED IN DARK MODE', None),
    ('03-dashboard-light-dark-split.png', 'WORK', 'IN LIGHT OR DARK MODE', None),
    ('04-cases.png', 'MANAGE', 'ALL YOUR CASES IN ONE PLACE', None),
    ('05-calendar.png', 'NEVER', 'MISS A HEARING DATE', None),
    ('06-tasks.png', 'ASSIGN', 'TASKS TO YOUR TEAM', None),
    ('07-invoices.png', 'SEND', 'PROFESSIONAL INVOICES', None),
    ('08-new-invoice.png', 'CREATE', 'GST INVOICES IN SECONDS', None),
    ('09-reports.png', 'GET', 'GST & LEDGER REPORTS', None),
    ('10-invoice-settings.png', 'DESIGN', 'YOUR OWN INVOICE LOOK', None),
    ('11-file-manager.png', 'KEEP', 'ALL FILES ORGANIZED', None),
    ('12-approvals.png', 'APPROVE', 'REQUESTS INSTANTLY', None),
]

def rounded(img, r):
    m = Image.new('L', img.size, 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, img.width - 1, img.height - 1), radius=r, fill=255)
    out = img.convert('RGBA'); out.putalpha(m); return out

def shadow(canvas, box, r, blur, alpha, dy):
    x0, y0, x1, y1 = box
    pad = blur * 3
    sh = Image.new('RGBA', (x1 - x0 + 2 * pad, y1 - y0 + 2 * pad), (0, 0, 0, 0))
    ImageDraw.Draw(sh).rounded_rectangle((pad, pad, pad + x1 - x0, pad + y1 - y0), radius=r, fill=(0, 0, 0, alpha))
    sh = sh.filter(ImageFilter.GaussianBlur(blur))
    canvas.alpha_composite(sh, (x0 - pad, y0 - pad + dy))

def build(src, verb, desc, breakout, CW, CH, win_frac, out):
    k = CH / 1800
    cv = Image.new('RGBA', (CW, CH), BG + (255,))
    d = ImageDraw.Draw(cv)
    fv, fd = ImageFont.truetype(FONT, round(162 * k)), ImageFont.truetype(FONT, round(72 * k))
    d.text((CW / 2, 253 * k), verb, font=fv, fill='white', anchor='ms')
    size = 72 * k
    while fd.getlength(desc) > CW * 0.70:   # keep inside the safe area
        size -= 2; fd = ImageFont.truetype(FONT, round(size))
    d.text((CW / 2, 355 * k), desc, font=fd, fill='white', anchor='ms')
    im = Image.open(os.path.join(ROOT, src)).convert('RGB')
    w = round(CW * win_frac); h = round(w * im.height / im.width)
    x0, y0 = (CW - w) // 2, round(423 * k)
    win = rounded(im.resize((w, h), Image.LANCZOS), round(30 * k))
    shadow(cv, (x0, y0, x0 + w, y0 + h), round(30 * k), round(34 * k), 120, round(18 * k))
    cv.alpha_composite(win, (x0, y0))
    if breakout:
        sc = w / SRC_W * S                         # display px -> canvas px
        bx0, by0, bx1, by1 = breakout; p = 14
        crop = im.crop((round((bx0 - p) * S), round((by0 - p) * S), round((bx1 + p) * S), round((by1 + p) * S)))
        b = 1.28
        pw, ph = round(crop.width / SRC_W * w * b), round(crop.height / SRC_W * w * b)
        px = round(x0 + (bx0 - p + (bx1 - bx0 + 2 * p) / 2) * sc - pw / 2)
        py = round(y0 + (by0 - p + (by1 - by0 + 2 * p) / 2) * sc - ph / 2)
        pn = rounded(crop.resize((pw, ph), Image.LANCZOS), round(34 * k))
        shadow(cv, (px, py, px + pw, py + ph), round(34 * k), round(26 * k), 150, round(22 * k))
        cv.alpha_composite(pn, (px, py))
    cv.convert('RGB').save(out, optimize=True)

if __name__ == '__main__':
    sets = {'mac-app-store_2880x1800': (2880, 1800, 0.80), 'microsoft-store_3840x2160': (3840, 2160, 0.74)}
    for name, (CW, CH, wf) in sets.items():
        od = os.path.join(ROOT, 'store', name); os.makedirs(od, exist_ok=True)
        for src, verb, desc, bo in SHOTS:
            build(src, verb, desc, bo, CW, CH, wf, os.path.join(od, src))
            print(name, src)
