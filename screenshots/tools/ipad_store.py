"""iPad 13" store renders (2752x2064 landscape). Same orange design as the phone renders; wide-layout captures in a neutral tablet frame.
The app uses its wide layout from 1000 pt (ResponsiveLayout in adaptive_home_page.dart), which a 13" iPad (1032 pt portrait) hits,
so the desktop demo captures in screenshots/*.png are representative. Run: PYTHONPATH=. python3 ipad_store.py [index ...]"""
import os, sys
from PIL import Image, ImageDraw
import store2 as s2
from store2 import F, wrap, rounded, drop_shadow, rr_mask, logo, text_sh, ROOT
import store3 as s3
import phone_store as ps

SIZE = (2752, 2064)
OUT = 'ipad-13in_2752x2064'
SLIDES = [
 ('03-dashboard-light-dark-split.png', 'Work in Light or Dark Mode', 'Switch themes in one tap. Avdok looks sharp in both.', 'o1',
  [('light_mode', 'Light mode'), ('dark_mode', 'Dark mode'), ('swap_horiz', 'One-tap switch')], '01-dashboard-light-dark-split.png'),
 ('04-cases.png', 'Manage All Your Cases in One Place', 'Search, filter and open any case with its parties, court and next hearing.', 'o2',
  [('search', 'Quick search'), ('filter_list', 'Smart filters'), ('gavel', 'Case details')], '02-cases.png'),
 ('05-calendar.png', 'Never Miss a Hearing Date', 'Day-wise hearings and appointments in one clean calendar.', 'o3',
  [('calendar_month', 'Month view'), ('event_available', 'Hearings'), ('today', 'Appointments')], '03-calendar.png'),
 ('07-invoices.png', 'Bill Clients in Minutes', 'GST invoices, receipts and client balances together.', 'o1',
  [('receipt_long', 'GST invoices'), ('payments', 'Receipts'), ('account_balance', 'Client ledger')], '04-invoices.png'),
 ('09-reports.png', 'Reports You Can Share', 'Billed, received and pending at a glance, ready to send.', 'o4',
  [('bar_chart', 'Live reports'), ('picture_as_pdf', 'PDF export'), ('email', 'Share')], '05-reports.png'),
 ('11-file-manager.png', 'Keep All Files Organized', 'Case, client and employee folders with cloud storage included.', 'o2',
  [('folder', 'Folders'), ('search', 'Search files'), ('storage', 'Cloud storage')], '06-files.png'),
]

def split_src(fn):
    # 03 is already the split light/dark capture; plain 01 + 02 would be needed to rebuild it
    return Image.open(os.path.join(ROOT, fn)).convert('RGB')

def tablet(cv, shot, cx, top, sw, k):
    sh_ = round(sw * shot.height / shot.width)
    bez = round(26 * k); r = round(46 * k)
    x0 = cx - sw // 2 - bez; ow, oh = sw + 2 * bez, sh_ + 2 * bez
    lay = Image.new('RGBA', (ow, oh), (0, 0, 0, 0)); lay.putalpha(rr_mask(ow, oh, r + bez))
    drop_shadow(cv, lay, (x0, top), round(70 * k), 150, round(46 * k))
    d = ImageDraw.Draw(cv)
    d.rounded_rectangle((x0, top, x0 + ow, top + oh), radius=r + bez, fill=(22, 22, 26), outline=(92, 92, 100), width=max(2, round(3 * k)))
    scr = rounded(shot.resize((sw, sh_), Image.LANCZOS), r)
    cv.paste(scr, (x0 + bez, top + bez), scr)

def render(i):
    CW, CH = SIZE; k = 1.45
    src, head, sub, pal, items, _ = SLIDES[i]
    s2.W = CW; s3.W = CW
    cv = s2.make_bg(CH, pal).convert('RGB')
    ps.textures(cv, k, 31 + i, cols=5, rows=4)
    logo(cv, round(90 * k), round(70 * k), round(58 * k))
    sf = F('Medium', 41 * k); hs = 112 * k
    hf = F('ExtraBold', hs)
    while hf.getlength(head) > CW - round(360 * k): hs -= 4; hf = F('ExtraBold', hs)
    y = round(290 * k)
    text_sh(cv, (CW // 2, y), head, hf, 'ms')
    y += round(70 * k)
    for ln in wrap(sub, sf, CW - round(400 * k))[:2]:
        text_sh(cv, (CW // 2, y), ln, sf, 'ms', a=40, blur=10); y += round(56 * k)
    y = ps.chips(cv, y - round(56 * k) + round(40 * k), items, k)
    top = y + round(50 * k)
    bez = round(26 * k)
    avail_h = CH - top - bez + round(70 * k)          # bleeds off the bottom edge
    shot = split_src(src)
    sw = min(round(avail_h * shot.width / shot.height), CW - round(260 * k))
    tablet(cv, shot, CW // 2, top, sw, k)
    return cv

if __name__ == '__main__':
    only = [int(a) for a in sys.argv[1:]]
    od = os.path.join(ROOT, 'store', OUT); os.makedirs(od, exist_ok=True)
    for i in (only or range(len(SLIDES))):
        render(i).save(os.path.join(od, SLIDES[i][5]), optimize=True); print(SLIDES[i][5], flush=True)
