"""Paint demo data over the raw phone captures (store/Phone) -> screenshots/phone_demo/*.png.
Same demo cast as the desktop shots (Rajesh Kumar vs Kapoor Realty, Sunita Devi vs Mehta Constructions; 148/112/36)."""
import os, numpy as np
from PIL import Image, ImageDraw, ImageFont
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..'))
PROJ = os.path.abspath(os.path.join(ROOT, '..'))
FD = os.path.join(PROJ, 'assets/google_fonts/Inter-%s.ttf')
RAW = os.path.join(ROOT, 'store', 'Phone')
OUT = os.path.join(ROOT, 'phone_demo')
SRC = {'invoice': 'WhatsApp Image 2026-12-10 at 16.28.38 (1).jpeg', 'dark': 'WhatsApp Image 2026-12-10 at 16.28.38.jpeg',
       'calendar': 'WhatsApp Image 2026-12-10 at 16.28.39 (1).jpeg', 'cases': 'WhatsApp Image 2026-12-10 at 16.28.39 (2).jpeg',
       'files': 'WhatsApp Image 2026-12-10 at 16.28.39.jpeg', 'light': 'WhatsApp Image 2026-12-10 at 16.28.40.jpeg'}

def F(w, s): return ImageFont.truetype(FD % w, s)
def tw(font, t, tr): return font.getlength(t) + tr * (len(t) - 1)

def ink(img, box, thr=40):
    a = np.array(img.crop(box)).astype(int)
    edge = np.concatenate([a[0], a[-1], a[:, 0], a[:, -1]])
    bg = np.median(edge, 0)
    m = np.abs(a - bg).sum(2) > thr
    ys, xs = np.where(m)
    x0, y0 = box[0], box[1]
    sel = a[m]; k = max(1, len(sel) // 10)
    col = sel[np.argsort(np.abs(sel - bg).sum(1))[-k:]].mean(0)
    return (x0 + xs.min(), y0 + ys.min(), x0 + xs.max() + 1, y0 + ys.max() + 1), tuple(int(v) for v in bg), tuple(int(v) for v in col)

def fit(old, w, bb):
    """font size (and tracking) so `old` in weight w matches ink bbox (w,h)"""
    lo, hi = 8, 200
    for _ in range(24):
        mid = (lo + hi) / 2
        l, t, r, b = F(w, round(mid)).getbbox(old, anchor='ls')
        if (b - t) < bb: lo = mid
        else: hi = mid
    return round(lo)

def draw_t(d, x, base, text, font, fill, tr):
    for ch in text:
        d.text((x, base), ch, font=font, fill=fill, anchor='ls'); x += font.getlength(ch) + tr
    return x

def meas(img, box, old, w, size=None):
    (x0, y0, x1, y1), bg, col = ink(img, box)
    sz = size or fit(old, w, y1 - y0 - 3)
    f = F(w, sz)
    l, t, r, b = f.getbbox(old, anchor='ls')
    tr = max(0.0, ((x1 - x0) - (r - l)) / max(1, len(old) - 1))
    return dict(x0=x0, y0=y0, x1=x1, y1=y1, bg=bg, col=col, f=f, tr=tr, base=y1 - b)

def erase(img, m, pad=4):
    ImageDraw.Draw(img).rectangle((m['x0'] - pad, m['y0'] - pad, m['x1'] + pad, m['y1'] + pad), fill=m['bg'])

def put(img, m, new, sx=None, align='l', fill=None):
    nw = tw(m['f'], new, m['tr'])
    if sx is None:
        sx = {'l': m['x0'], 'r': m['x1'] - nw, 'c': (m['x0'] + m['x1']) / 2 - nw / 2}[align]
    draw_t(ImageDraw.Draw(img), sx, m['base'], new, m['f'], fill or m['col'], m['tr'])
    return sx + nw

def swap(img, box, old, new, w, align='l', fill=None, size=None, sx=None, tr=None):
    m = meas(img, box, old, w, size)
    if tr is not None: m['tr'] = tr
    erase(img, m)
    return put(img, m, new, sx, align, fill)

def pill_swap(img, pill, text_box, old, new, w='SemiBold', r=None, padx=24):
    """change text inside a pill and resize the pill (left aligned)"""
    (px0, py0, px1, py1), bg0, _ = ink(img, (pill[0] - 8, pill[1] - 8, pill[2] + 8, pill[3] + 8), 12)
    d = ImageDraw.Draw(img)
    fill = tuple(img.getpixel((px0 + 6, (py0 + py1) // 2)))
    (x0, y0, x1, y1), _, col = ink(img, text_box)
    sz = fit(old, w, y1 - y0); f = F(w, sz)
    l, t, r_, b = f.getbbox(old, anchor='ls')
    tr = ((x1 - x0) - (r_ - l)) / max(1, len(old) - 1)
    base = y1 - b
    outer = tuple(img.getpixel((px0 - 6, (py0 + py1) // 2)))
    d.rectangle((px0 - 3, py0 - 3, px1 + 3, py1 + 3), fill=outer)
    nw = tw(f, new, tr)
    d.rounded_rectangle((px0, py0, px0 + nw + 2 * padx, py1), radius=(py1 - py0) // 4, fill=fill)
    draw_t(d, px0 + padx, base, new, f, col, tr)

def load(k): return Image.open(os.path.join(RAW, SRC[k])).convert('RGB')

def title_row(img, left, star, vs, right, new_left, new_right, weight='Bold', gap=(18, 22, 20), star_first=True):
    """'<A> ★ vs <B>' row: re-lay out with new names. boxes: left/right text, star icon, 'vs'."""
    mL = meas(img, left, 'x' * 1, weight) if False else None

def clean(k, f):
    im = load(k); f(im)
    os.makedirs(OUT, exist_ok=True)
    im.save(os.path.join(OUT, k + '.png')); return im

def cases(im):
    # counters
    swap(im, (100, 600, 300, 690), '451', '148', 'Bold')
    swap(im, (500, 600, 700, 690), '451', '112', 'Bold')
    swap(im, (900, 600, 1000, 690), '0', '36', 'Bold')
    # card 1
    pill_swap(im, (111, 1101, 348, 1158), (130, 1110, 335, 1150), 'SA 114/2026', 'CS-1482/26')
    mA = meas(im, (100, 1190, 790, 1260), 'MR NIJAMUL ISLAM AND ANR', 'Bold')
    mV = meas(im, (800, 1200, 860, 1250), 'vs', 'Medium')
    erase(im, mA); erase(im, mV)
    x = put(im, mA, 'Rajesh Kumar')
    mV['tr'] = 1.0; put(im, mV, 'vs', sx=x + 22)
    star = im.crop((428, 1280, 478, 1335))
    mB = meas(im, (100, 1280, 420, 1345), 'Axis Bank Ltd', 'Bold')
    erase(im, mB); im.paste(star.resize(star.size), (428, 1280)) if False else None
    ImageDraw.Draw(im).rectangle((425, 1278, 482, 1338), fill=mB['bg'])
    x = put(im, mB, 'Kapoor Realty Pvt Ltd')
    im.paste(star, (int(x + 18), 1280))
    adv_swap(im, (392, 1752, 700, 1805), 'Anil Mukherjee')
    # card 2
    pill_swap(im, (111, 2040, 303, 2097), (130, 2050, 290, 2090), '169/2026', 'OS-215/26')
    y0, y1 = 2135, 2200
    mL = meas(im, (100, y0, 428, y1), 'ICICI Bank Ltd', 'Bold')
    star = im.crop((436, 2140, 484, 2190))
    mV = meas(im, (495, y0, 548, y1), 'vs', 'Medium')
    mR = meas(im, (552, y0, 1100, y1), 'DEBABRATA MONDAL', 'Bold')
    for m in (mL, mV, mR): erase(im, m)
    ImageDraw.Draw(im).rectangle((432, 2136, 490, 2196), fill=mL['bg'])
    x = put(im, mL, 'Sunita Devi')
    im.paste(star, (int(x + 16), 2140)); x += 16 + 48 + 20
    mV['tr'] = 1.0; x = put(im, mV, 'vs', sx=x) + 20
    put(im, mR, 'Mehta Constructions', sx=x)

def name_rows(im, y_name1, y_name2, pill, ptxt, newpill, first, second):
    """calendar card: line1 'A vs', line2 'B ★' (card 1)"""

def adv_swap(im, box, name):
    m = meas(im, box, 'Not assigned', 'Regular', size=None)
    m['f'] = F('Regular', m['f'].size + 3); m['tr'] = 0.9; erase(im, m); put(im, m, name); return m

def calendar(im):
    # card 1: "ARJUN PAUL AND ANR vs / Aditya Birla Housing Finance Ltd *"
    pill_swap(im, (117, 957, 289, 1013), (130, 970, 280, 1002), '15/2026', 'CS-1482/26')
    mA = meas(im, (108, 1140, 640, 1200), 'ARJUN PAUL AND ANR', 'SemiBold')
    mV = meas(im, (645, 1140, 700, 1195), 'vs', 'Medium'); mV['tr'] = 1.0
    star = im.crop((858, 1225, 906, 1275))
    mB = meas(im, (108, 1220, 850, 1285), 'Aditya Birla Housing Finance Ltd', 'SemiBold')
    for m in (mA, mV, mB): m['tr'] = 0.7 if m is not mV else 1.0; erase(im, m)
    ImageDraw.Draw(im).rectangle((855, 1222, 910, 1280), fill=mB['bg'])
    x = put(im, mA, 'Rajesh Kumar'); put(im, mV, 'vs', sx=x + 22)
    x = put(im, mB, 'Kapoor Realty Pvt Ltd'); im.paste(star, (int(x + 16), 1225))
    # card 2: "HDFC Bank Ltd * vs / M/S MANASHA MARKETING"
    o = 1750
    pill_swap(im, (117, o + 74, 309, o + 131), (130, o + 85, 295, o + 118), '136/2023', 'OS-215/26')
    mA = meas(im, (108, o + 255, 455, o + 320), 'HDFC Bank Ltd', 'SemiBold')
    star = im.crop((466, o + 265, 508, o + 308))
    mV = meas(im, (520, o + 262, 575, o + 312), 'vs', 'Medium'); mV['tr'] = 1.0
    mB = meas(im, (108, o + 335, 765, o + 395), 'M/S MANASHA MARKETING', 'SemiBold')
    for m in (mA, mV, mB): m['tr'] = 0.7 if m is not mV else 1.0; erase(im, m)
    ImageDraw.Draw(im).rectangle((462, o + 260, 512, o + 312), fill=mA['bg'])
    x = put(im, mA, 'Sunita Devi'); im.paste(star, (int(x + 16), o + 265)); x += 16 + 44 + 18
    put(im, mV, 'vs', sx=x)
    put(im, mB, 'Mehta Constructions')
    # advocate lines (calendar card 1 fully visible, card 2 partly under the nav bar)
    m1 = adv_swap(im, (395, 1620, 700, 1672), 'Anil Mukherjee')
    nav = im.crop((0, 2526, 1290, 2796)).copy()
    bg = tuple(im.getpixel((720, 2505)))
    ImageDraw.Draw(im).rectangle((392, 2486, 760, 2526), fill=bg)
    m2 = dict(m1); m2['base'] = 2524
    put(im, m2, 'Meera Banerjee', sx=m1['x0'])
    im.paste(nav, (0, 2526))

def dash(im, a, b):
    swap(im, (100, 720, 300, 800), '451', '112', 'Bold')
    print(ink(im, (270, 1035, 1100, 1095))[0])
    swap(im, (270, 1035, 1100, 1095), '113 cases have no next hearing date', '7 cases have no next hearing date', 'Bold')

def invoice(im):
    d = ImageDraw.Draw(im); f = F('Regular', 15)
    d.rectangle((286, 663, 560, 679), fill=(255, 255, 255)); draw_t(d, 288, 674, 'accounts@uvlawfirm.example', f, (18, 18, 18), 0.25)
    d.rectangle((286, 681, 400, 696), fill=(255, 255, 255)); draw_t(d, 288, 693, '9830012345', f, (18, 18, 18), 0.25)
    swap(im, (930, 845, 1130, 872), '19AAAUCA4952G1Z6', '19ABCDE1234F1Z5', 'Bold', tr=0.2)

def files(im):
    swap(im, (270, 1495, 420, 1545), 'Test', 'Contracts', 'SemiBold', tr=0.7)
    swap(im, (270, 1730, 460, 1790), 'Testing', 'Court Orders', 'SemiBold', tr=0.7)
    swap(im, (270, 1960, 400, 2030), 'tst', 'Templates', 'SemiBold', tr=0.7)
    m = meas(im, (270, 895, 460, 955), '451 items', 'Regular', size=29)
    m['tr'] = 1.9; erase(im, m); put(im, m, '148 items')

if __name__ == '__main__':
    clean('cases', cases); clean('calendar', calendar); clean('dark', lambda im: dash(im,0,0)); clean('light', lambda im: dash(im,0,0)); clean('files', files)
    clean('invoice', invoice)
