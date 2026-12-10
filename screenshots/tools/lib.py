import numpy as np
from PIL import Image, ImageDraw, ImageFont

S = 3306 / 2380
FD = '/Volumes/MrinmoySSD/ArtimsInfotech/Projects/Avdok/assets/google_fonts/Inter-%s.ttf'

def D(b):
    return tuple(int(round(v * S)) for v in b)

def F(w, size):
    return ImageFont.truetype(FD % w, size)

class Ed:
    def __init__(self, path):
        self.img = Image.open(path).convert('RGB')
        self.arr = np.array(self.img)

    def sync(self):
        self.arr = np.array(self.img)

    # ---------- measuring ----------
    def ink(self, box, thr=30):
        x0, y0, x1, y1 = D(box)
        reg = self.arr[y0:y1, x0:x1].astype(int)
        bg = (reg[:, :3].mean(1) + reg[:, -3:].mean(1)) / 2
        d = np.abs(reg - bg[:, None, :]).sum(2)
        mask = d > thr
        ys, xs = np.where(mask)
        if len(xs) == 0:
            raise ValueError('no ink in %s' % (box,))
        sel = d[mask]
        k = max(1, len(sel) // 8)
        idx = np.argsort(sel)[-k:]
        cols = reg[mask][idx].mean(0)
        return dict(x0=x0 + xs.min(), y0=y0 + ys.min(), x1=x0 + xs.max() + 1, y1=y0 + ys.max() + 1,
                    color=tuple(int(c) for c in cols))

    def calib(self, ink, ref, w, mode='w'):
        lo, hi = 6.0, 300.0
        target = (ink['x1'] - ink['x0']) if mode == 'w' else (ink['y1'] - ink['y0'])
        for _ in range(30):
            mid = (lo + hi) / 2
            l, t, r, b = F(w, mid).getbbox(ref, anchor='ls')
            cur = (r - l) if mode == 'w' else (b - t)
            if cur < target:
                lo = mid
            else:
                hi = mid
        return (lo + hi) / 2

    def erase(self, x0, y0, x1, y1, pad=3):
        x0 -= pad; y0 -= pad; x1 += pad; y1 += pad
        a = self.arr.astype(float)
        L = a[y0:y1, x0 - 2:x0].mean(1)
        R = a[y0:y1, x1:x1 + 2].mean(1)
        t = np.linspace(0, 1, x1 - x0)[None, :, None]
        fill = L[:, None, :] * (1 - t) + R[:, None, :] * t
        self.arr[y0:y1, x0:x1] = fill.astype(np.uint8)

    def flush(self):
        self.img = Image.fromarray(self.arr)

    # ---------- text ----------
    def _prep(self, box, ref, w, calib='w', thr=30, base=None):
        ink = self.ink(box, thr)
        size = self.calib(ink, ref, w, calib)
        l, t, r, b = F(w, size).getbbox(ref, anchor='ls')
        baseline = (ink['y1'] - b) if base is None else base
        return dict(ink=ink, size=size, w=w, l=l, baseline=baseline)

    def _draw(self, p, new, align='l', fit=False, color=None, scale=1.0):
        ink = p['ink']
        size = p['size'] * scale
        f = F(p['w'], size)
        l, t, r, b = f.getbbox(new, anchor='ls')
        maxw = ink['x1'] - ink['x0']
        if fit and (r - l) > maxw:
            size *= maxw / (r - l)
            f = F(p['w'], size)
            l, t, r, b = f.getbbox(new, anchor='ls')
        c = color or ink['color']
        d = ImageDraw.Draw(self.img)
        if align == 'l':
            x = ink['x0'] - l
        elif align == 'r':
            x = ink['x1'] - r
        else:
            x = (ink['x0'] + ink['x1']) / 2 - (l + r) / 2
        d.text((x, p['baseline']), new, font=f, fill=c, anchor='ls')
        return x + r

    def text(self, box, new, ref, w='Regular', align='l', fit=False, calib='w', thr=30, base=None, color=None, scale=1.0, pad=3):
        p = self._prep(box, ref, w, calib, thr, base)
        i = p['ink']
        self.erase(i['x0'], i['y0'], i['x1'], i['y1'], pad)
        self.flush()
        self._draw(p, new, align, fit, color, scale)
        self.sync()
        return p

    def row(self, parts, pad=3):
        """parts: ('t', box, new, ref, weight[, kw]) or ('c', box)"""
        meas = []
        for pt in parts:
            if pt[0] == 't':
                kw = pt[5] if len(pt) > 5 else {}
                p = self._prep(pt[1], pt[3], pt[4], kw.get('calib', 'w'))
                p['new'] = pt[2]
                meas.append(('t', p))
            else:
                i = self.ink(pt[1])
                crop = self.img.crop((i['x0'] - 2, i['y0'] - 2, i['x1'] + 2, i['y1'] + 2))
                meas.append(('c', dict(ink=i, crop=crop)))
        ux0 = min(m[1]['ink']['x0'] for m in meas); ux1 = max(m[1]['ink']['x1'] for m in meas)
        uy0 = min(m[1]['ink']['y0'] for m in meas); uy1 = max(m[1]['ink']['y1'] for m in meas)
        self.erase(ux0, uy0, ux1, uy1, pad)
        self.flush()
        x = ux0
        for k, (kind, p) in enumerate(meas):
            gap = (meas[k + 1][1]['ink']['x0'] - p['ink']['x1']) if k + 1 < len(meas) else 0
            if kind == 't':
                f = F(p['w'], p['size'])
                l, t, r, b = f.getbbox(p['new'], anchor='ls')
                d = ImageDraw.Draw(self.img)
                d.text((x - l, p['baseline']), p['new'], font=f, fill=p['ink']['color'], anchor='ls')
                x += (r - l) + gap
            else:
                self.img.paste(p['crop'], (int(x) - 2, p['ink']['y0'] - 2))
                x += (p['ink']['x1'] - p['ink']['x0']) + gap
        self.sync()

    def copy_region(self, box, dx, dy, clip_bottom=None):
        x0, y0, x1, y1 = D(box)
        crop = self.img.crop((x0, y0, x1, y1))
        ny0 = y0 + int(round(dy * S)); nx0 = x0 + int(round(dx * S))
        if clip_bottom is not None:
            cb = int(round(clip_bottom * S))
            h = min(crop.height, cb - ny0)
            crop = crop.crop((0, 0, crop.width, h))
        self.img.paste(crop, (nx0, ny0))
        self.sync()

    def save(self, path):
        self.flush()
        self.img.save(path, optimize=True)

def text_ul(e, box, new, ref, w='Regular', ul_gap=3, ul_th=2, ul_extra=8):
    p = e._prep(box, ref, w)
    i = p['ink']
    e.erase(i['x0'], i['y0'], i['x1'], i['y1'] + ul_extra, 3)
    e.flush()
    xr = e._draw(p, new)
    f = F(p['w'], p['size'])
    l, t, r, b = f.getbbox(new, anchor='ls')
    x0 = i['x0']
    yy = int(p['baseline'] + ul_gap + 2)
    d = ImageDraw.Draw(e.img)
    d.rectangle((x0, yy, x0 + (r - l), yy + ul_th - 1), fill=i['color'])
    e.sync()
