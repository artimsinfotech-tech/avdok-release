"""Modern store screenshots: per-slide gradient backgrounds, two alternating layouts, floating feature chips, tilted window."""
import os, numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageFilter

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..'))
PROJ = os.path.abspath(os.path.join(ROOT, '..'))
FD = os.path.join(PROJ, 'assets/google_fonts/Inter-%s.ttf')
def F(w, s): return ImageFont.truetype(FD % w, round(s))
W = 3840

PAL = {
 'o1': ((232, 92, 18), [(.12, .08, .60, (255, 176, 64), .85), (.95, .95, .75, (178, 44, 6), .85), (.85, .15, .35, (255, 140, 40), .5)]),
 'o2': ((236, 96, 20), [(.90, .10, .60, (255, 182, 70), .85), (.05, .95, .75, (170, 40, 6), .85), (.20, .20, .35, (255, 146, 48), .5)]),
 'o3': ((228, 88, 16), [(.50, .00, .70, (255, 170, 56), .80), (.10, .90, .65, (176, 42, 6), .80), (.95, .85, .55, (196, 52, 8), .70)]),
 'o4': ((238, 100, 22), [(.10, .90, .60, (255, 184, 72), .80), (.92, .12, .70, (180, 46, 6), .85), (.50, .50, .40, (250, 120, 30), .4)]),
 'orange':  ((232, 92, 18),  [(.12, .08, .60, (255, 176, 64), .85), (.95, .95, .75, (178, 44, 6), .85), (.85, .15, .35, (255, 140, 40), .5)]),
 'charcoal':((18, 15, 14),   [(.15, .95, .60, (255, 112, 24), .60), (.9, .05, .55, (110, 46, 8), .55), (.5, .5, .5, (40, 30, 26), .5)]),
 'split':   ((232, 92, 18),  [(.08, .08, .60, (255, 178, 70), .85), (.95, .95, .85, (18, 14, 12), 1.0), (.85, .25, .50, (48, 24, 10), .75)]),
 'blue':    ((29, 78, 216),  [(.12, .08, .60, (96, 165, 250), .85), (.95, .95, .75, (20, 32, 120), .9)]),
 'teal':    ((15, 118, 110), [(.12, .08, .60, (45, 212, 191), .75), (.95, .95, .75, (4, 56, 54), .9)]),
 'purple':  ((126, 34, 206), [(.12, .08, .60, (196, 140, 252), .8), (.95, .95, .75, (56, 6, 96), .9)]),
 'rose':    ((190, 18, 60),  [(.12, .08, .60, (251, 113, 133), .8), (.95, .95, .75, (72, 4, 24), .9)]),
 'emerald': ((4, 120, 87),   [(.12, .08, .60, (52, 211, 153), .75), (.95, .95, .75, (2, 42, 32), .9)]),
 'indigo':  ((67, 56, 202),  [(.12, .08, .60, (129, 140, 248), .85), (.95, .95, .75, (28, 24, 100), .9)]),
 'amber':   ((180, 83, 9),   [(.12, .08, .60, (252, 196, 48), .8), (.95, .95, .75, (66, 24, 2), .9)]),
}
# file, verb, descriptor, eyebrow, subhead, palette, chips[(title, sub)]
SLIDES = [
 ('01-dashboard-light.png', 'TRACK', 'EVERY CASE AT A GLANCE', 'DASHBOARD', 'Live case counts, upcoming hearings, tasks and appointments on one clean screen.', 'o1', [('148 cases', 'Total in your firm'), ('2 today', 'Appointments')]),
 ('02-dashboard-dark.png', 'STAY', 'FOCUSED IN DARK MODE', 'DARK MODE', 'A refined dark theme that is easy on the eyes through long days and late nights.', 'o2', [('Dark theme', 'Easy on the eyes'), ('Synced', 'Across devices')]),
 ('03-dashboard-light-dark-split.png', 'WORK', 'IN LIGHT OR DARK MODE', 'LIGHT & DARK', 'Switch themes in one tap. Avdok looks sharp in both.', 'o3', [('2 themes', 'Light and dark'), ('Same app', 'Every screen')]),
 ('04-cases.png', 'MANAGE', 'ALL YOUR CASES IN ONE PLACE', 'CASE MANAGEMENT', 'Search, filter and open any case with its parties, court, case type and next hearing.', 'o4', [('112 ongoing', 'Out of 148 cases'), ('Import cases', 'Bring your data in')]),
 ('05-calendar.png', 'NEVER', 'MISS A HEARING DATE', 'CALENDAR', 'Every hearing and appointment on one calendar, marked day by day.', 'o1', [('3 hearings', 'On the selected day'), ('2 appointments', 'Same day')]),
 ('06-tasks.png', 'ASSIGN', 'TASKS TO YOUR TEAM', 'TASKS', 'Create tasks, assign them to employees and review every submission.', 'o2', [('1 / 1 submitted', 'Live task progress'), ('Redo', 'Send work back')]),
 ('07-invoices.png', 'SEND', 'PROFESSIONAL INVOICES', 'INVOICING', 'Print, email and track every invoice with clear paid, partial and unpaid status.', 'o3', [('₹118,500', 'Invoice total'), ('Paid · Unpaid', 'Status tracking')]),
 ('08-new-invoice.png', 'CREATE', 'GST INVOICES IN SECONDS', 'BILLING', 'Add services, discounts, GST and TDS. Totals are calculated for you.', 'o4', [('GST + TDS', 'Calculated for you'), ('One click', 'Save and generate')]),
 ('09-reports.png', 'GET', 'GST & LEDGER REPORTS', 'REPORTS', 'General ledger, sales analysis, profit and loss, GSTR-1, GSTR-3B and GSTR-9.', 'o1', [('GSTR-1 · 3B · 9', 'GST reports'), ('PDF · Excel', 'Export or email')]),
 ('10-invoice-settings.png', 'DESIGN', 'YOUR OWN INVOICE LOOK', 'CUSTOMIZATION', 'Choose a template, accent colour and font, then add your UPI QR code.', 'o2', [('6 templates', 'Pick your style'), ('UPI QR', 'Scan to pay')]),
 ('11-file-manager.png', 'KEEP', 'ALL FILES ORGANIZED', 'FILE MANAGER', 'Cases, clients and employee documents, stored in one searchable place.', 'o3', [('100 GB', 'Cloud storage'), ('Folders', 'Cases · Clients')]),
 ('12-approvals.png', 'APPROVE', 'REQUESTS INSTANTLY', 'APPROVALS', 'Review expense, invoice and case requests from your team in one inbox.', 'o4', [('6 pending', 'Awaiting you'), ('Approve / Deny', 'In one tap')]),
]

def tracked(d, xy, text, font, fill, track, anchor='l'):
    total = sum(font.getlength(c) + track for c in text) - track
    x, y = xy
    if anchor == 'm': x -= total / 2
    for c in text:
        d.text((x, y), c, font=font, fill=fill, anchor='ls'); x += font.getlength(c) + track
    return total

def wrap(text, font, maxw):
    lines, cur = [], ''
    for wd in text.split():
        t = (cur + ' ' + wd).strip()
        if font.getlength(t) <= maxw or not cur: cur = t
        else: lines.append(cur); cur = wd
    return lines + [cur]

def balanced(text, font, maxw):
    lines = wrap(text, font, maxw)
    if len(lines) != 2: return lines
    wd = text.split(); best = None
    for k in range(1, len(wd)):
        a, b = ' '.join(wd[:k]), ' '.join(wd[k:])
        m = max(font.getlength(a), font.getlength(b))
        if m <= maxw and (best is None or m < best[0]): best = (m, [a, b])
    return best[1] if best else lines

def make_bg(H, pal):
    base, blobs = PAL[pal]
    sw, sh = W // 8, H // 8
    yy, xx = np.mgrid[0:sh, 0:sw]
    x = xx / sw; y = yy / sh * (H / W)
    a = np.zeros((sh, sw, 3)); a[:] = base
    for bx, by, r, col, s in blobs:
        d2 = ((x - bx) ** 2 + (y - by * H / W) ** 2) / (r * r)
        wgt = (s * np.exp(-d2 * 1.6))[..., None]
        a = a * (1 - wgt) + np.array(col) * wgt
    im = Image.fromarray(np.clip(a, 0, 255).astype(np.uint8)).resize((W, H), Image.BICUBIC)
    n = np.random.default_rng(7).normal(0, 1.6, (H, W, 1))
    im = Image.fromarray(np.clip(np.array(im).astype(float) + n, 0, 255).astype(np.uint8))
    # soft decorative rings
    ring = Image.new('L', (W // 2, H // 2), 0); rd = ImageDraw.Draw(ring)
    for cx, cy, r in ((.93, .06, 520), (.93, .06, 760), (.93, .06, 1000), (.04, .98, 600), (.04, .98, 860)):
        rd.ellipse((cx * W / 2 - r / 2, cy * H / 2 - r / 2, cx * W / 2 + r / 2, cy * H / 2 + r / 2), outline=255, width=2)
    ring = ring.resize((W, H), Image.LANCZOS).point(lambda v: v * 34 // 255)
    im.paste((255, 255, 255), (0, 0), ring)
    return im

def rounded(img, r):
    m = Image.new('L', img.size, 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, img.width - 1, img.height - 1), radius=r, fill=255)
    out = img.convert('RGBA'); out.putalpha(m); return out

def coeffs(out_pts, src_pts):
    A, B = [], []
    for (x, y), (u, v) in zip(out_pts, src_pts):
        A.append([x, y, 1, 0, 0, 0, -u * x, -u * y]); B.append(u)
        A.append([0, 0, 0, x, y, 1, -v * x, -v * y]); B.append(v)
    return np.linalg.solve(np.array(A, float), np.array(B, float))

def window_layer(path, w, h, tilt=0.0, ss=2):
    im = Image.open(path).convert('RGB').resize((w * ss, h * ss), Image.LANCZOS)
    lay = rounded(im, 34 * ss)
    ov = Image.new('RGBA', lay.size, (0, 0, 0, 0))
    ImageDraw.Draw(ov).rounded_rectangle((0, 0, lay.width - 1, lay.height - 1), radius=34 * ss, outline=(255, 255, 255, 120), width=4 * ss)
    lay = Image.alpha_composite(lay, ov)
    if tilt:
        Wd, Hd = lay.size; t = tilt * Hd
        out = [(0, 0), (Wd, t), (Wd, Hd - t), (0, Hd)]
        src = [(0, 0), (Wd, 0), (Wd, Hd), (0, Hd)]
        lay = lay.transform((Wd, Hd), Image.PERSPECTIVE, coeffs(out, src), Image.BICUBIC)
    return lay.resize((w, h), Image.LANCZOS)

def drop_shadow(cv, layer, pos, blur, alpha, dy, color=(0, 0, 0)):
    pad = blur * 3
    a = Image.new('L', (layer.width + 2 * pad, layer.height + 2 * pad), 0)
    a.paste(layer.split()[3], (pad, pad))
    a = a.filter(ImageFilter.GaussianBlur(blur)).point(lambda v: v * alpha // 255)
    cv.paste(Image.new('RGB', a.size, color), (pos[0] - pad, pos[1] - pad + dy), a)


def rr_mask(w, h, r):
    m = Image.new('L', (w, h), 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, w - 1, h - 1), radius=r, fill=255)
    return m

def glass_panel(cv, box, r, blur=26, tint=46, border=130):
    x0, y0, x1, y1 = [int(v) for v in box]
    w, h = x1 - x0, y1 - y0
    bg = cv.crop((x0, y0, x1, y1)).filter(ImageFilter.GaussianBlur(blur))
    bg = Image.blend(bg, Image.new('RGB', bg.size, (255, 255, 255)), 0.10)
    cv.paste(bg, (x0, y0), rr_mask(w, h, r))
    ov = Image.new('RGBA', (w, h), (0, 0, 0, 0)); d = ImageDraw.Draw(ov)
    d.rounded_rectangle((0, 0, w - 1, h - 1), radius=r, fill=(255, 255, 255, tint), outline=(255, 255, 255, border), width=3)
    d.rounded_rectangle((6, 6, w - 7, h - 7), radius=max(r - 6, 4), outline=(255, 255, 255, 38), width=2)
    cv.paste(ov, (x0, y0), ov)

def chip(cv, x, y, title, sub, accent):
    ft, fs = F('Bold', 48), F('Medium', 32)
    tw = max(ft.getlength(title), fs.getlength(sub))
    w, h = int(tw + 28 + 88 + 26 + 44), 148
    m = rr_mask(w, h, 44); lay = Image.new('RGBA', (w, h), (0, 0, 0, 0)); lay.putalpha(m)
    drop_shadow(cv, lay, (x, y), 26, 80, 14)
    glass_panel(cv, (x, y, x + w, y + h), 44, blur=26, tint=52, border=140)
    d = ImageDraw.Draw(cv); cx, cy = x + 28 + 44, y + h // 2
    d.ellipse((cx - 44, cy - 44, cx + 44, cy + 44), fill=(255, 255, 255))
    d.line([(cx - 20, cy + 1), (cx - 6, cy + 16), (cx + 22, cy - 15)], fill=accent, width=10, joint='curve')
    tx = x + 28 + 88 + 26
    d.text((tx, y + h // 2 - 4), title, font=ft, fill=(255, 255, 255), anchor='ls')
    d.text((tx, y + h // 2 + 38), sub, font=fs, fill=(255, 240, 228), anchor='ls')
    return w, h

def fwd(src_pts, out_pts):
    c = coeffs(src_pts, out_pts)
    def f(x, y):
        den = c[6] * x + c[7] * y + 1
        return ((c[0] * x + c[1] * y + c[2]) / den, (c[3] * x + c[4] * y + c[5]) / den)
    return f

def gloss(lay):
    w, h = lay.size
    yy, xx = np.mgrid[0:h, 0:w]
    t = np.clip(1 - (xx / w * 0.9 + yy / h * 0.75) / 0.95, 0, 1) ** 1.6
    a = (t * 70).astype(np.uint8)
    g = Image.new('RGBA', (w, h), (255, 255, 255, 0)); g.putalpha(Image.fromarray(a))
    g.putalpha(Image.fromarray(np.minimum(np.array(g.split()[3]), np.array(lay.split()[3]))))
    return Image.alpha_composite(lay, g)

def window3d(path, quad_w, hl, hr, drop, ss=2):
    """Perspective-warped window. Returns (layer, forward-mapping to layer coords, source size)."""
    ws, hs = round(hl * 3306 / 2144), hl
    im = Image.open(path).convert('RGB').resize((ws * ss, hs * ss), Image.LANCZOS)
    lay = rounded(im, 34 * ss)
    ov = Image.new('RGBA', lay.size, (0, 0, 0, 0))
    ImageDraw.Draw(ov).rounded_rectangle((0, 0, lay.width - 1, lay.height - 1), radius=34 * ss, outline=(255, 255, 255, 150), width=5 * ss)
    lay = gloss(Image.alpha_composite(lay, ov))
    ty = (hl - hr) / 2 + drop
    out = [(0, 0), (quad_w, ty), (quad_w, ty + hr), (0, hl)]
    Ld = (quad_w, round(max(hl, ty + hr)))
    big_out = [(x * ss, y * ss) for x, y in out]
    src = [(0, 0), (lay.width, 0), (lay.width, lay.height), (0, lay.height)]
    warped = lay.transform((Ld[0] * ss, Ld[1] * ss), Image.PERSPECTIVE, coeffs(big_out, src), Image.BICUBIC)
    warped = warped.resize(Ld, Image.LANCZOS)
    f = fwd([(0, 0), (ws, 0), (ws, hs), (0, hs)], out)
    return warped, f, ws

def extrude(cv, layer, pos, depth=20):
    a = layer.split()[3].point(lambda v: 255 if v > 90 else 0)
    for n in range(depth, 0, -1):
        t = n / depth
        col = tuple(int(46 + (214 - 46) * (1 - t) ** 1.4 * 0.9 + 0) for _ in range(3))
        cv.paste(Image.new('RGB', a.size, (col[0], int(col[1] * .93), int(col[2] * .9))), (pos[0] - round(1.0 * n), pos[1] + round(1.7 * n)), a)

def lens(cv, path, region_disp, f_map, ws, pos, H, accent_glow):
    S_ = 3306 / 2380
    x0, y0, x1, y1 = [int(round(v * S_)) for v in region_disp]
    rw, rh = x1 - x0, y1 - y0
    sc = min(1.08, 1500 / rw, 900 / rh)
    cw, ch = round(rw * sc), round(rh * sc)
    crop = Image.open(path).convert('RGB').crop((x0, y0, x1, y1)).resize((cw, ch), Image.LANCZOS)
    cxs, cys = f_map((x0 + x1) / 2 * ws / 3306, (y0 + y1) / 2 * ws / 3306)
    cx, cy = pos[0] + cxs, pos[1] + cys
    pad = 28
    fw, fh = cw + 2 * pad, ch + 2 * pad
    cx = min(max(cx, 1180 + fw / 2), W - 50 - fw / 2); cy = min(max(cy, 110 + fh / 2), H - 110 - fh / 2)
    bx, by = int(cx - fw / 2), int(cy - fh / 2)
    m = rr_mask(fw, fh, 60); lay = Image.new('RGBA', (fw, fh), (0, 0, 0, 0)); lay.putalpha(m)
    drop_shadow(cv, lay, (bx, by), 90, 110, 0, accent_glow)
    drop_shadow(cv, lay, (bx, by), 40, 150, 34)
    glass_panel(cv, (bx, by, bx + fw, by + fh), 60, blur=34, tint=70, border=170)
    cv.paste(crop, (bx + pad, by + pad), rr_mask(cw, ch, 36))
    ImageDraw.Draw(cv).rounded_rectangle((bx + pad, by + pad, bx + pad + cw - 1, by + pad + ch - 1), radius=36, outline=(255, 255, 255, 90), width=2)

def logo(cv, x, y, size):
    lg = Image.open(os.path.join(PROJ, 'assets/logo/logo_dark_mode.png')).convert('L')
    bb = lg.point(lambda v: 255 if v > 40 else 0).getbbox(); lg = lg.crop(bb)
    s = size / lg.height; lg = lg.resize((round(lg.width * s), size), Image.LANCZOS)
    cv.paste((255, 255, 255), (x, y), lg)
    d = ImageDraw.Draw(cv)
    tracked(d, (x + lg.width + 26, y + size * 0.86), 'AVDOK', F('ExtraBold', size * 0.8), (255, 255, 255), 9)

def eyebrow(cv, x, y, text, anchor='l'):
    f = F('Bold', 34); tr = 7
    tw = sum(f.getlength(c) + tr for c in text) - tr
    w, h = int(tw + 84), 72
    if anchor == 'm': x = int(x - w / 2)
    ov = Image.new('RGBA', (w, h), (0, 0, 0, 0)); d = ImageDraw.Draw(ov)
    d.rounded_rectangle((0, 0, w - 1, h - 1), radius=36, fill=(255, 255, 255, 46), outline=(255, 255, 255, 110), width=2)
    cv.paste(ov, (x, y), ov)
    tracked(ImageDraw.Draw(cv), (x + 42, y + 49), text, f, (255, 255, 255), tr)
    return w, h

def text_sh(cv, xy, text, font, anchor, fill=(255, 255, 255), a=70, blur=14):
    sh = Image.new('L', cv.size, 0)
    ImageDraw.Draw(sh).text((xy[0], xy[1] + 8), text, font=font, fill=255, anchor=anchor)
    sh = sh.filter(ImageFilter.GaussianBlur(blur)).point(lambda v: v * a // 255)
    cv.paste((0, 0, 0), (0, 0), sh)
    ImageDraw.Draw(cv).text(xy, text, font=font, fill=fill, anchor=anchor)

VERB_B = 200
for _v in [s[1] for s in SLIDES]:
    while F('ExtraBold', VERB_B).getlength(_v) > 1020: VERB_B -= 2


REGIONS = {0: (418, 154, 1357, 372), 1: (1398, 488, 2332, 770), 2: (790, 154, 1590, 372), 3: (443, 492, 1332, 815), 4: (418, 235, 1167, 780), 5: (1428, 347, 2296, 720), 6: (418, 380, 1032, 987), 7: (1822, 1123, 2302, 1470), 8: (1116, 447, 2296, 990), 9: (1477, 377, 2248, 1000), 10: (433, 300, 1400, 900), 11: (905, 350, 2165, 745)}

def render(i, H):
    src, verb, desc, eb, sub, pal, chips = SLIDES[i]
    cv = make_bg(H, pal)
    accent = (242, 106, 27)
    glow = (255, 196, 120)
    path = os.path.join(ROOT, src)
    # ---- left text column (every slide) ----
    sf = F('Medium', 46); sl = wrap(sub, sf, 1000)
    df = F('Bold', 76); dl = balanced(desc, df, 1020)
    total = 66 + 80 + 72 + 56 + round(VERB_B * .73) + 44 + len(dl) * 100 + 28 + len(sl) * 66 + 70 + 148 * 2 + 28
    y = (H - total) // 2 + 10
    logo(cv, 200, y, 66); y += 66 + 80
    eyebrow(cv, 200, y, eb); y += 72 + 56 + round(VERB_B * .73)
    text_sh(cv, (200, y), verb, F('ExtraBold', VERB_B), 'ls'); y += 44 + 66
    for ln in dl: text_sh(cv, (200, y), ln, df, 'ls', a=50); y += 100
    y += 8
    for ln in sl: text_sh(cv, (200, y), ln, sf, 'ls', a=40, blur=10); y += 66
    y += 40
    # ---- 3D window ----
    qw, hl, hr = 2480, 1600, 1360
    x0 = W - 50 - qw; wy = (H - hl) // 2 + 10
    lay, f_map, ws = window3d(path, qw, hl, hr, drop=-20)
    drop_shadow(cv, lay, (x0, wy), 120, 130, 0, glow)
    drop_shadow(cv, lay, (x0, wy), 64, 170, 54)
    extrude(cv, lay, (x0, wy))
    cv.paste(lay, (x0, wy), lay)
    # ---- chips (glass) ----
    for t, s_ in chips:
        _, ch = chip(cv, 200, y, t, s_, accent); y += ch + 28
    # ---- zoom lens ----
    lens(cv, path, REGIONS[i], f_map, ws, (x0, wy), H, glow)
    return cv

if __name__ == '__main__':
    import sys
    only = [int(a) for a in sys.argv[1:]]
    for name, (OW, OH, VH) in {'microsoft-store_3840x2160': (3840, 2160, 2160), 'mac-app-store_2880x1800': (2880, 1800, 2400)}.items():
        od = os.path.join(ROOT, 'store', name); os.makedirs(od, exist_ok=True)
        for i in (only or range(len(SLIDES))):
            im = render(i, VH)
            if im.size != (OW, OH): im = im.resize((OW, OH), Image.LANCZOS)
            im.save(os.path.join(od, SLIDES[i][0]), optimize=True); print(name, SLIDES[i][0])
