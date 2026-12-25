#!/usr/bin/env python3
"""
產生 sim/tb_recog.v 的測試資料：筆畫 -> 用和硬體完全相同的整數運算算出 20x20 影像與辨識結果。

  python tools/gen_vectors.py <輸出資料夾> [個數] [亂數種子] [lead]      lead = 每個字前面都多一條移到起筆點的線

vec.hex 每行 32 bit:  筆畫 = {4'h1, 起點 x[8:0], 起點 y[7:0], ...} 太寬，所以拆成多個字:
  00000001 x0 y0 x1 y1   畫一條線
  00000002 <400 個值> <digit> <ok> <tiny> <第一名與第二名的分數差> <flat>   辨識並比對
  00000003               到目前為止畫的線做記號 (可能只是移到起筆點的路徑)
  00000000   結束
"""
import os
import sys

import numpy as np

import train_digits as T


def stamp_line(cv, x0, y0, x1, y1, r):
    """rtl/pen_draw.v 的整數版本"""
    dx, dy = abs(x1 - x0), -abs(y1 - y0)
    sx, sy = (1 if x1 >= x0 else -1), (1 if y1 >= y0 else -1)
    err, x, y, r2 = dx + dy, x0, y0, r * r + r // 2
    while True:
        for oy in range(-r, r + 1):
            for ox in range(-r, r + 1):
                px, py = x + ox, y + oy
                if ox * ox + oy * oy <= r2 and 0 <= px < 320 and 40 <= py < 200:
                    cv[py, px] = 1
        if (x, y) == (x1, y1):
            return
        e2 = 2 * err
        if e2 >= dy:
            err += dy; x += sx
        if e2 <= dx:
            err += dx; y += sy


def prep(cv):
    """rtl/digit_recog.v 前處理的整數版本，回傳 (20x20, 邊長, 是不是扁平的)"""
    ys, xs = np.flatnonzero(cv.any(1)), np.flatnonzero(cv.any(0))
    x0, x1, y0, y1 = int(xs[0]), int(xs[-1]), int(ys[0]), int(ys[-1])
    s = max(x1 - x0, y1 - y0) + 1
    out = np.zeros((T.G, T.G), int)
    n = 4 * T.G
    pos = lambda c: [((c + 1 << 14) + (2 * u - n + 1) * s * 205) >> 15 for u in range(n)]
    px, py = pos(x0 + x1), pos(y0 + y1)
    for v in range(n):
        for u in range(n):
            if 0 <= px[u] < 320 and 40 <= py[v] < 200:
                out[v // 4, u // 4] += cv[py[v], px[u]]
    return out, s, 2 * (x1 - x0 + 1) >= 3 * (y1 - y0 + 1)


def score(m, im):
    d, gap = T.decide(T.infer(m, im.reshape(1, T.N_IN)))
    return int(d[0]), int(gap[0])


def main():
    d, n, seed = sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 10, int(sys.argv[3]) if len(sys.argv) > 3 else 1
    os.makedirs(d, exist_ok=True)
    m = dict(np.load(os.path.join(T.ROOT, 'tools', 'model.npz')))
    g, leads = np.random.default_rng(seed), 'lead' in sys.argv
    W, stat = [], []
    for k in range(n):
        cv, mk = np.zeros((2, 240, 320), int)               # 筆跡、做過記號的線
        digit = (k + seed) % 10
        if k == n - 1:                                      # 最後一個: 故意只點一小點
            st = [np.array([[160, 120], [163, 121]])]
        elif k == n - 2:                                    # 亂塗，多半會被拒絕
            st = [np.stack([g.integers(5, 315, 9), g.integers(40, 200, 9)], 1)]
        else:
            st = [s.astype(int) for s in T.make_strokes(digit, g)]
            if k % 4 == 3:                                  # 貼到畫布邊緣
                st = [np.stack([(s[:, 0] - 150).clip(0, 319), s[:, 1]], 1) for s in st]
        if leads and k < n - 1:
            p = q = st[0][0]
            while np.abs(p - q).max() < 40:
                q = np.array([g.integers(20, 300), g.integers(45, 195)])
            c = [int(v) for v in (*q, *p)]
            stamp_line(mk, *c, T.R)
            W += [1] + c + [3]
        for s in st:
            for a, b in zip(s[:-1], s[1:]):
                c = [int(a[0]), int(a[1]), int(b[0]), int(b[1])]
                stamp_line(cv, *c, T.R)
                W += [1] + c
        im, side, flat = prep(cv | mk)
        y, gap = score(m, im)
        used = False
        if mk.any():                                        # 不看做過記號的線，再辨識一次
            im2, side2, _ = prep(cv)
            y2, gap2 = score(m, im2) if side2 >= 24 else (0, 0)
            used = gap2 > gap + (gap >> 2) and not (y2 == 1 and gap >= int(m['thr']))
            if used:
                y, gap = y2, gap2
        tiny = side < 24
        ok = gap >= int(m['thr']) and not tiny
        W += [2] + im.ravel().tolist() + [y, int(ok), int(tiny), gap, int(flat)]
        stat.append((digit, y, ok, tiny, used))
    W.append(0)
    with open(os.path.join(d, 'vec.hex'), 'w', newline='\n') as f:
        f.write('\n'.join(f'{v:08X}' for v in W) + '\n')
    print(len(W), 'words;', stat)


if __name__ == '__main__':
    main()
