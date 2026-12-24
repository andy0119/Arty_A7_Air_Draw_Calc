#!/usr/bin/env python3
"""
產生測試用的相機畫面 (640x480 RGB565，未左右翻轉)：房間、人、手上拿著有顏色筆尖的筆。

  python tools/gen_scene.py <資料夾> [種子] [SW3~SW0 的值]

輸出: cam.hex     每行一個像素 (16 進位)
      expect.hex  筆尖中心 x、y、半徑、開關 (給 sim/tb_top.v)
可以當模組用: scene(g, tip, ...) 回傳 (480, 640, 3) 的 0..255 影像
"""
import os
import sys

import numpy as np

W, H = 640, 480
YY, XX = np.mgrid[0:H, 0:W].astype(np.float32)
TIP = {'red': (215, 40, 45), 'green': (45, 175, 70), 'blue': (35, 85, 205), 'yellow': (235, 205, 40)}


def ell(a, cx, cy, rx, ry, col, rot=0.0, soft=1.2, shade=0.0):
    """橢圓；shade > 0 時像球面，邊緣比較暗"""
    m = max(rx, ry) + 2
    ys, xs = slice(int(max(cy - m, 0)), int(max(cy + m + 1, 0))), slice(int(max(cx - m, 0)), int(max(cx + m + 1, 0)))
    x, y, c, s = XX[ys, xs] - cx, YY[ys, xs] - cy, np.cos(rot), np.sin(rot)
    if x.size == 0:
        return
    u, v = (x * c + y * s) / rx, (-x * s + y * c) / ry
    d = np.sqrt(u * u + v * v)
    k = np.clip((1 - d) * min(rx, ry) / soft + .5, 0, 1)[..., None]
    f = 1 - shade * np.clip(d, 0, 1) ** 2 + shade * .5 * np.clip(-u * .5 - v * .7, -1, 1) if shade else np.ones_like(d)
    a[ys, xs] += k * (np.array(col, np.float32) * f[..., None] - a[ys, xs])


def rect(a, x0, y0, x1, y1, col):
    a[int(max(y0, 0)):int(max(y1, 0)), int(max(x0, 0)):int(max(x1, 0))] = col


def room(g, clutter):
    a = np.stack([206 - .05 * XX - .04 * YY, 202 - .05 * XX - .05 * YY, 190 - .05 * XX - .05 * YY], -1)     # 牆
    rect(a, 60, 40, 200, 190, (150, 170, 188)); rect(a, 66, 46, 127, 184, (212, 224, 232)); rect(a, 133, 46, 194, 184, (205, 218, 228))
    for _ in range(clutter):
        base = g.uniform(50, 200); col = np.clip(base * (1 + g.uniform(-.16, .16, 3)), 0, 255)
        x, y, w, h = g.uniform(0, 600), g.uniform(180, 400), g.uniform(20, 110), g.uniform(20, 120)
        if g.random() < .5:
            rect(a, x, y, x + w, y + h, col)
        else:
            ell(a, x, y, w / 2, h / 2, col, g.uniform(0, 3), shade=.25)
    rect(a, 0, 420, 640, 480, (142, 104, 72))                                                                  # 桌面
    ell(a, 330, 470, 150, 150, (62, 74, 104), shade=.2)                                                         # 衣服
    ell(a, 330, 205, 78, 96, (46, 36, 32)); ell(a, 330, 228, 60, 80, (222, 178, 150), shade=.22)               # 頭髮、臉
    ell(a, 306, 214, 7, 5, (48, 36, 32)); ell(a, 354, 214, 7, 5, (48, 36, 32)); ell(a, 330, 270, 18, 5, (184, 104, 98))
    return a


def scene(g, tip, r=18, color='green', light=1.0, tint=(1, 1, 1), noise=2.5, clutter=8, decoy=(), blur=(0, 0), glare=.5, back=None):
    """
    tip/r  筆尖中心與半徑 (像素)       color  筆尖顏色
    light  整體亮度                    tint   白平衡偏差 (R, G, B 倍率)
    noise  感光元件雜訊 (標準差)       clutter 背景雜物數量 (飽和度不高)
    decoy  干擾物 [(x, y, r, (R, G, B)), ...]     blur 一格之間移動的距離 (動態模糊)
    back   用現成的照片當背景 (480, 640, 3)
    """
    a = room(g, clutter) if back is None else back.astype(np.float32)
    for x, y, q, col in decoy:
        ell(a, x, y, q, q, col, shade=.3)
    tx, ty = tip
    ell(a, tx + 40, ty + 110, 30, 90, (214, 168, 140), -.35, shade=.25); ell(a, tx + 20, ty + 66, 30, 24, (222, 178, 150), .4, shade=.2)
    ell(a, tx + 8, ty + 30, 7, 34, (40, 42, 48), -.24)                                                          # 筆桿
    b = a.copy()
    ell(b, tx, ty, r, r, TIP[color], shade=.45)
    if glare:
        ell(b, tx - r * .35, ty - r * .4, r * .22, r * .22, np.array(TIP[color]) * (1 - glare) + 255 * glare)
    n = int(max(abs(blur[0]), abs(blur[1])) // 3) + 1
    if n > 1:                                                                                                  # 動態模糊
        d = np.zeros_like(a)
        for k in range(n):
            f = k / (n - 1) - .5
            d += np.roll(b, (int(round(blur[1] * f)), int(round(blur[0] * f))), (0, 1))
        b = d / n
    b = (b + np.roll(b, 1, 0) + np.roll(b, 1, 1) + np.roll(np.roll(b, 1, 0), 1, 1)) / 4                         # 鏡頭輕微模糊
    b[0], b[:, 0] = b[1], b[:, 1]                                                                               # 不要從另一側捲過來
    b = b * np.array(tint, np.float32) * light
    return np.clip(b + g.standard_normal(b.shape, np.float32) * noise, 0, 255)


def rgb565(a):
    a = a.astype(int)
    return (a[..., 0] >> 3 << 11) | (a[..., 1] >> 2 << 5) | (a[..., 2] >> 3)


def main():
    out, seed, sw = sys.argv[1], *[int(v) for v in (sys.argv[2:] + ['1', '0'][len(sys.argv) - 2:])]
    g = np.random.default_rng(seed)
    os.makedirs(out, exist_ok=True)
    tip = (int(g.integers(60, 580)), int(g.integers(100, 330)))
    r = int(g.integers(14, 24))
    p = rgb565(scene(g, tip, r))
    with open(os.path.join(out, 'cam.hex'), 'w') as f:
        f.write('\n'.join('%04x' % v for v in p.ravel()))
    with open(os.path.join(out, 'expect.hex'), 'w') as f:
        f.write('\n'.join('%x' % v for v in (*tip, r, sw)))
    print(f'{out}: 筆尖 {tip}，半徑 {r}')


if __name__ == '__main__':
    main()
