"""Store screenshots, reference-style: orange textured bg, centred headline, straight laptop mockup, icon callout cards with dotted arrows."""
import os, math, random, numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageFilter
import store2 as s2
from store2 import W, F, wrap, rounded, drop_shadow, rr_mask, logo, text_sh, SLIDES, ROOT, PROJ

ICON_FONT = os.path.join(os.path.dirname(__file__), 'MaterialIcons-Regular.otf')
def icon_font(size): return ImageFont.truetype(ICON_FONT, round(size))
IC = dict(gavel=0xe2d3, folder_open=0xe2a4, bar_chart=0xe0cc, event=0xe23e, today=0xe66a, dark_mode=0xe1b0, search=0xe567,
          how_to_reg=0xe32b, pending_actions=0xe485, light_mode=0xe37a, swap_horiz=0xe625, brightness_6=0xe10a, filter_list=0xe280,
          description=0xe1bf, calendar_month=0xf06bb, event_available=0xe23f, task_alt=0xe646, person_search=0xe49c, history=0xe314,
          email=0xe22a, print=0xe4ea, add_circle=0xe04f, receipt_long=0xe50d, calculate=0xe121, currency_rupee=0xf04e1, payments=0xe482,
          summarize=0xe61c, pie_chart=0xe4c3, picture_as_pdf=0xe4c0, table_chart=0xe63a, palette=0xe46b, style=0xe613, qr_code_2=0xe4f6,
          folder=0xe2a3, storage=0xe609, upload_file=0xe696, cloud=0xe16f, inbox=0xe33a, fact_check=0xe256, groups=0xe2ee, restart_alt=0xe531,
          check_circle=0xe159, balance=0xf04c6, account_balance=0xe040, work=0xe6f2, inventory_2=0xe34a, done_all=0xe1f7, format_paint=0xe2bb)
BG_ICONS = ['gavel', 'balance', 'calendar_month', 'description', 'work', 'receipt_long', 'folder', 'task_alt', 'account_balance',
            'payments', 'pie_chart', 'groups', 'check_circle', 'cloud', 'qr_code_2', 'inventory_2']
ORANGE = (242, 106, 27)

HEADLINES = ['Track Every Case at a Glance', 'Stay Focused in Dark Mode', 'Work in Light or Dark Mode', 'Manage All Your Cases in One Place',
             'Never Miss a Hearing Date', 'Assign Tasks to Your Team', 'Send Professional Invoices', 'Create GST Invoices in Seconds',
             'Get GST & Ledger Reports', 'Design Your Own Invoice Look', 'Keep All Files Organized', 'Approve Requests Instantly']

# (side, icon, title, description, target point in display coords of the screenshot [2380x1544])
CALL = [
 [('L', 'folder_open', 'Case Overview', 'Total, ongoing and closed cases at a glance.', (650, 262)), ('L', 'bar_chart', 'Weekly Activity', 'Hearings and appointments for the week.', (800, 620)),
  ('R', 'gavel', 'Next Hearings', 'Upcoming hearing dates with court details.', (1860, 640)), ('R', 'today', "Today's Appointments", 'Client appointments with time and phone.', (1860, 1330))],
 [('L', 'dark_mode', 'Dark Theme', 'Easy on the eyes, day or night.', (200, 330)), ('L', 'search', 'Quick Search', 'Search across Avdok instantly.', (1810, 57)),
  ('R', 'how_to_reg', 'Approvals Inbox', 'Review requests from your team.', (2070, 57)), ('R', 'pending_actions', 'Pending Tasks', 'Assigned work with live status.', (900, 1180))],
 [('L', 'light_mode', 'Light Mode', 'Clean and bright for the office.', (700, 290)), ('L', 'swap_horiz', 'One-Tap Switch', 'Change the theme any time.', (1190, 800)),
  ('R', 'dark_mode', 'Dark Mode', 'Comfortable for late nights.', (1900, 290)), ('R', 'brightness_6', 'Same Features', 'Every screen in both themes.', (1900, 1200))],
 [('L', 'search', 'Search & Filter', 'Find any case in seconds.', (720, 428)), ('L', 'gavel', 'Case Cards', 'Parties, court and next hearing date.', (700, 700)),
  ('R', 'description', 'Case Details', 'Status, type and number in one view.', (1860, 880)), ('R', 'upload_file', 'Import Cases', 'Bring in existing cases in bulk.', (1985, 180))],
 [('L', 'calendar_month', 'Month View', 'Hearings and appointments by day.', (790, 700)), ('L', 'event_available', 'Colour Dots', 'Red for hearings, green for appointments.', (890, 572)),
  ('R', 'today', 'Day Summary', 'Counts for the selected day.', (1480, 300)), ('R', 'gavel', 'Hearing List', 'Case, court and advocate details.', (1750, 670))],
 [('L', 'task_alt', 'Task List', 'Created tasks with live status.', (890, 600)), ('L', 'search', 'Smart Search', 'Search tasks, assignees and types.', (740, 362)),
  ('R', 'groups', 'Assignees', 'See who submitted and when.', (1860, 880)), ('R', 'restart_alt', 'Redo Option', 'Send work back for rework.', (2215, 861))],
 [('L', 'receipt_long', 'Invoice Cards', 'Number, client, amount and status.', (720, 520)), ('L', 'check_circle', 'Payment Status', 'Paid, partial and unpaid at a glance.', (964, 419)),
  ('R', 'email', 'Email & Print', 'Share a bill in one click.', (1453, 636)), ('R', 'add_circle', 'New Invoice', 'Create a bill in a few clicks.', (2217, 180))],
 [('L', 'person_search', 'Pick a Client', 'Select the client you are billing.', (740, 460)), ('L', 'receipt_long', 'Auto Numbering', 'Invoice numbers are generated for you.', (1680, 459)),
  ('R', 'add_circle', 'Add Services', 'Items, quantity, rate, discount and GST.', (1300, 720)), ('R', 'calculate', 'Totals & TDS', 'GST and grand total calculated for you.', (2050, 1315))],
 [('L', 'summarize', 'Report Library', 'Ledger, sales, expenses and cash flow.', (730, 600)), ('L', 'fact_check', 'GST Reports', 'GSTR-1, GSTR-3B and GSTR-9.', (730, 1300)),
  ('R', 'account_balance', 'Client Ledger', 'Billed, received and balance per client.', (1700, 505)), ('R', 'picture_as_pdf', 'Export', 'Download PDF or Excel, or email it.', (2150, 630))],
 [('L', 'style', 'Six Templates', 'Classic, Minimalist, Professional and more.', (880, 490)), ('L', 'palette', 'Accent & Fonts', 'Pick colours and typography.', (700, 735)),
  ('R', 'description', 'Live Preview', 'See the invoice as you edit.', (1860, 800)), ('R', 'qr_code_2', 'UPI QR Code', 'Let clients scan and pay.', (1908, 1280))],
 [('L', 'folder', 'Folders', 'Cases, clients and employees.', (700, 440)), ('L', 'storage', 'Cloud Storage', '100 GB of storage included.', (260, 600)),
  ('R', 'upload_file', 'Upload Files', 'Add documents and images.', (1985, 211)), ('R', 'search', 'Search Files', 'Find any document quickly.', (1240, 128))],
 [('L', 'inbox', 'Approval Inbox', 'Requests from your team in one place.', (510, 430)), ('L', 'filter_list', 'Filter & Search', 'Narrow down pending requests.', (410, 310)),
  ('R', 'fact_check', 'Request Details', 'See exactly what is being approved.', (1530, 800)), ('R', 'done_all', 'Approve or Deny', 'Decide in one tap.', (1228, 1377))],
]

# arrow routing: top cards point at upper targets, bottom cards at lower targets (short, uncluttered arrows)
CALL[1] = [('L', 'dark_mode', 'Dark Theme', 'Easy on the eyes, day or night.', (200, 330)), ('L', 'pending_actions', 'Pending Tasks', 'Assigned work with live status.', (900, 1180)),
           ('R', 'how_to_reg', 'Approvals Inbox', 'Review requests from your team.', (2070, 57)), ('R', 'gavel', 'Next Hearings', 'Upcoming dates, easy to read in dark.', (1860, 640))]
CALL[3] = [CALL[3][0], CALL[3][1], CALL[3][3], CALL[3][2]]
CALL[4] = [('L', 'event_available', 'Colour Dots', 'Red for hearings, green for appointments.', (890, 572)), ('L', 'calendar_month', 'Month View', 'Hearings and appointments by day.', (790, 1000)),
           CALL[4][2], CALL[4][3]]
CALL[5] = [('L', 'search', 'Smart Search', 'Search tasks, assignees and types.', (740, 362)), ('L', 'task_alt', 'Task List', 'Created tasks with live status.', (890, 900)), CALL[5][2], CALL[5][3]]
CALL[6] = [CALL[6][0], CALL[6][1], CALL[6][3], CALL[6][2]]
CALL[7] = [CALL[7][0], ('L', 'add_circle', 'Add Services', 'Items, quantity, rate, discount and GST.', (900, 720)), ('R', 'receipt_long', 'Auto Numbering', 'Invoice numbers are generated for you.', (1680, 459)), CALL[7][3]]
CALL[8] = [CALL[8][0], CALL[8][1], CALL[8][3], ('R', 'account_balance', 'Client Ledger', 'Billed, received and balance per client.', (1700, 900))]
CALL[10] = [CALL[10][0], CALL[10][1], CALL[10][2], ('R', 'event', 'Dates at a Glance', 'Created and modified dates shown.', (2150, 350))]
CALL[11] = [('L', 'filter_list', 'Filter & Search', 'Narrow down pending requests.', (410, 310)), ('L', 'inbox', 'Approval Inbox', 'Requests from your team in one place.', (510, 900)), CALL[11][2], CALL[11][3]]

# brand-orange palettes with a soft spotlight behind the laptop
for k in ('o1', 'o2', 'o3', 'o4'):
    base, blobs = s2.PAL[k]
    s2.PAL[k] = (base, blobs + [(.5, .62, .42, (255, 196, 120), .55)])

def textures(cv, H, seed):
    rng = random.Random(seed)
    # dot grid
    m = Image.new('L', (W, H), 0); d = ImageDraw.Draw(m)
    for gy in range(34, H, 68):
        for gx in range(34, W, 68):
            d.ellipse((gx - 3, gy - 3, gx + 3, gy + 3), fill=255)
    cv.paste((255, 255, 255), (0, 0), m.point(lambda v: v * 30 // 255))
    # faint diagonal stripes band (top-right and bottom-left corners)
    st = Image.new('L', (W, H), 0); sd = ImageDraw.Draw(st)
    for k in range(-H, W, 46):
        sd.line([(k, 0), (k + H, H)], fill=255, width=3)
    corner = Image.new('L', (W, H), 0)
    ImageDraw.Draw(corner).polygon([(W, 0), (W - 1100, 0), (W, 1100)], fill=255)
    ImageDraw.Draw(corner).polygon([(0, H), (1100, H), (0, H - 1100)], fill=255)
    corner = corner.filter(ImageFilter.GaussianBlur(120))
    sm = Image.fromarray((np.array(st).astype(float) * np.array(corner).astype(float) / 255 * 0.16).astype(np.uint8))
    cv.paste((255, 255, 255), (0, 0), sm)
    # scattered icons
    names = BG_ICONS[:]; rng.shuffle(names)
    cols, rows = 7, 4
    k = 0
    for r in range(rows):
        for c in range(cols):
            nm = names[k % len(names)]; k += 1
            size = rng.randint(170, 260)
            x = (c + .5) * W / cols + rng.randint(-120, 120); y = (r + .5) * H / rows + rng.randint(-110, 110)
            g = Image.new('L', (size * 2, size * 2), 0)
            ImageDraw.Draw(g).text((size, size), chr(IC[nm]), font=icon_font(size), fill=255, anchor='mm')
            g = g.rotate(rng.randint(-22, 22), resample=Image.BICUBIC).point(lambda v: v * 30 // 255)
            cv.paste((255, 255, 255), (int(x - size), int(y - size)), g)

def laptop(cv, shot, cx, y0, lw=2100):
    bez = 26
    sw = lw - 2 * bez; sh = round(sw * 2144 / 3306)
    lh = sh + 2 * bez
    x0 = cx - lw // 2
    lay = Image.new('RGBA', (lw + 240, lh + 90), (0, 0, 0, 0))
    drop_shadow(cv, Image.new('RGBA', (lw + 160, lh + 70), (0, 0, 0, 255)), (x0 - 80, y0 + 40), 70, 120, 50)
    d = ImageDraw.Draw(cv)
    d.rounded_rectangle((x0, y0, x0 + lw, y0 + lh), radius=46, fill=(28, 28, 32), outline=(86, 86, 94), width=3)
    scr = rounded(shot.resize((sw, sh), Image.LANCZOS), 14)
    cv.paste(scr, (x0 + bez, y0 + bez), scr)
    d.ellipse((cx - 7, y0 + 9, cx + 7, y0 + 23), fill=(52, 52, 62))
    # base
    by = y0 + lh
    base = Image.new('RGBA', (lw + 200, 46), (0, 0, 0, 0)); bd = ImageDraw.Draw(base)
    for yy in range(46):
        t = yy / 45; col = tuple(int(a + (b - a) * t) for a, b in zip((214, 217, 223), (142, 146, 154)))
        bd.line([(0, yy), (lw + 200, yy)], fill=col + (255,))
    mask = Image.new('L', base.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, -40, base.width - 1, 45), radius=28, fill=255)
    base.putalpha(mask)
    cv.paste(base, (x0 - 100, by), base)
    d.rounded_rectangle((cx - 190, by, cx + 190, by + 14), radius=7, fill=(120, 124, 132))
    d.line([(x0 + 10, by + 1), (x0 + lw - 10, by + 1)], fill=(40, 40, 46), width=4)
    return x0 + bez, y0 + bez, sw, sh

def bezier(p0, p1, p2, p3, n=400):
    t = np.linspace(0, 1, n)[:, None]
    return ((1 - t) ** 3) * p0 + 3 * ((1 - t) ** 2) * t * p1 + 3 * (1 - t) * t * t * p2 + t ** 3 * p3

def dotted_arrow(cv, start, end, bend):
    p0, p3 = np.array(start, float), np.array(end, float)
    dx = p3[0] - p0[0]
    p1 = p0 + np.array([dx * .55, bend * .6]); p2 = p3 - np.array([dx * .45, bend * -.6 * 0 + 0])
    pts = bezier(p0, p1, p2, p3)
    seg = np.hypot(*np.diff(pts, axis=0).T); cum = np.concatenate([[0], np.cumsum(seg)])
    total = cum[-1]; d = ImageDraw.Draw(cv)
    pos = 14.0
    while pos < total - 52:
        i = np.searchsorted(cum, pos); x, y = pts[min(i, len(pts) - 1)]
        d.ellipse((x - 7.5, y - 7.5, x + 7.5, y + 7.5), fill=(255, 255, 255))
        d.ellipse((x - 4.8, y - 4.8, x + 4.8, y + 4.8), fill=(30, 22, 18))
        pos += 24
    # arrow head
    a, b = pts[-8], pts[-1]; ang = math.atan2(b[1] - a[1], b[0] - a[0])
    tip = (float(b[0]), float(b[1])); L, Wd = 44, 26
    pl = [tip, (tip[0] - L * math.cos(ang) + Wd * math.sin(ang), tip[1] - L * math.sin(ang) - Wd * math.cos(ang)),
          (tip[0] - L * math.cos(ang) - Wd * math.sin(ang), tip[1] - L * math.sin(ang) + Wd * math.cos(ang))]
    d.polygon(pl, fill=(255, 255, 255)); 
    c = (tip[0] - 14 * math.cos(ang), tip[1] - 14 * math.sin(ang))
    inner = [(tip[0] - 4 * math.cos(ang), tip[1] - 4 * math.sin(ang)),
             (tip[0] - (L - 8) * math.cos(ang) + (Wd - 8) * math.sin(ang), tip[1] - (L - 8) * math.sin(ang) - (Wd - 8) * math.cos(ang)),
             (tip[0] - (L - 8) * math.cos(ang) - (Wd - 8) * math.sin(ang), tip[1] - (L - 8) * math.sin(ang) + (Wd - 8) * math.cos(ang))]
    d.polygon(inner, fill=(30, 22, 18))

def card(cv, x, y, w, h, icon, title, desc):
    lay = Image.new('RGBA', (w, h), (0, 0, 0, 0)); lay.putalpha(rr_mask(w, h, 38))
    drop_shadow(cv, lay, (x, y), 34, 105, 18)
    cv.paste((255, 255, 255), (x, y), rr_mask(w, h, 38))
    d = ImageDraw.Draw(cv)
    d.text((x + w // 2, y + 36 + 78), chr(IC[icon]), font=icon_font(150), fill=ORANGE, anchor='mm')
    tf, df = F('Bold', 50), F('Regular', 34)
    ty = y + 36 + 156 + 56
    for ln in wrap(title, tf, w - 70)[:2]:
        d.text((x + w // 2, ty), ln, font=tf, fill=(24, 24, 27), anchor='ms'); ty += 60
    ty += 4
    for ln in wrap(desc, df, w - 80)[:3]:
        d.text((x + w // 2, ty + 28), ln, font=df, fill=(100, 100, 108), anchor='ms'); ty += 46

def render(i, H):
    src = SLIDES[i][0]; pal = s2.SLIDES[i][5]
    cv = s2.make_bg(H, pal).convert('RGB')
    textures(cv, H, 11 + i)
    logo(cv, 130, 100, 70)
    d = ImageDraw.Draw(cv)
    text_sh(cv, (W // 2, 330 + (H - 2160) * .25), HEADLINES[i], F('ExtraBold', 132), 'ms')
    text_sh(cv, (W // 2, 330 + (H - 2160) * .25 + 92), SLIDES[i][4], F('Medium', 46), 'ms', a=40, blur=10)
    shot = Image.open(os.path.join(ROOT, src)).convert('RGB')
    ly = 590 + round((H - 2160) * .55)
    sx, sy, sw, sh = laptop(cv, shot, W // 2, ly)
    cw, ch = 560, 500
    cy1 = sy + 70; cy2 = sy + sh - ch - 70
    pos = {0: (120, cy1), 1: (120, cy2), 2: (W - 120 - cw, cy1), 3: (W - 120 - cw, cy2)}
    for k, (side, ic, title, desc, tgt) in enumerate(CALL[i]):
        cx_, cy_ = pos[k]
        tx = sx + tgt[0] / 2380 * sw; ty_ = sy + tgt[1] / 1544 * sh
        start = (cx_ + cw if side == 'L' else cx_, cy_ + ch / 2)
        bend = 0
        dotted_arrow(cv, start, (tx, ty_), bend)
    for k, (side, ic, title, desc, tgt) in enumerate(CALL[i]):
        card(cv, pos[k][0], pos[k][1], cw, ch, ic, title, desc)
    return cv

if __name__ == '__main__':
    import sys
    only = [int(a) for a in sys.argv[1:]]
    for name, (OW, OH, VH) in {'microsoft-store_3840x2160': (3840, 2160, 2160), 'mac-app-store_2880x1800': (2880, 1800, 2400)}.items():
        od = os.path.join(ROOT, 'store', name); os.makedirs(od, exist_ok=True)
        for i in (only or range(len(SLIDES))):
            im = render(i, VH)
            if im.size != (OW, OH): im = im.resize((OW, OH), Image.LANCZOS)
            im.save(os.path.join(od, SLIDES[i][0]), optimize=True); print(name, SLIDES[i][0], flush=True)
