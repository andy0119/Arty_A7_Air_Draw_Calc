#!/usr/bin/env python3
"""
訓練空中手寫數字的小型卷積神經網路，量化成 8 bit 後輸出給 FPGA。只需要 numpy。

  python tools/datasets.py                # 第一次：下載公開資料集到 data/
  python tools/train_digits.py            # 訓練 (約 30 分鐘)，更新 rtl/ 裡的權重
  python tools/train_digits.py --test     # 不訓練，只用測試資料檢查目前的權重

訓練資料都轉成和 FPGA 前處理 (rtl/digit_recog.v) 相同的 20x20 格式：
  1. 真人書寫的軌跡 (用筆寫的 70 人、用手在空中寫的 3000 筆)，隨機改變大小、角度、速度
  2. 程式產生的筆跡：依筆順畫出各種寫法
     1 和 2 都再模擬「相機 15 fps 取樣 + 手抖 + 游標平滑 + 圓形筆刷」，和板子上畫出來的一樣
  3. MNIST 真人手寫數字圖片，隨機旋轉、傾斜、改變比例與粗細
另外混入少量不是數字的筆跡 (橫線、亂畫)，讓電路遇到不小心畫到的線時回報「認不出來」。
samples/ 裡如果有自己收集的樣本 (tools/receive.py 存的 .npz)，會一起拿來訓練。

輸出: rtl/nn_w.mem  rtl/nn_b.mem  rtl/nn_params.vh  tools/model.npz
"""
import glob
import os
import sys
import time
from multiprocessing import Pool

import numpy as np

import datasets as D

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
G = 20                      # 影像邊長 (每格再取 4x4 個點)
N_IN = G * G
N_SYN, EPOCHS = 120000, 12  # 合成筆數、訓練輪數
N_PEN, N_UJI, N_AIR, N_MNIST = 24, 60, 10, 2               # 其他資料每一筆的變化次數
PEN_TRAIN = 26              # pendigits 的 30 人中，編號較大的留作驗證
C1, C2, FC = 8, 32, 32      # 兩層 5x5 卷積的張數、全連接層的神經元數 (都要是 8 的倍數)
R = 5                       # 算術模式筆刷半徑 (與 rtl/top.v 的 R_CALC 一致)
CLIP_Y = (40, 199)          # 畫布的 y 範圍
STILL = 12                  # 停留的判定範圍 (rtl/ui_ctrl.v 的 STILL)


# ------------------------------------------------------------------ 數字筆順
def arc(cx, cy, rx, ry, a0, a1, n=9):
    """角度 0 = 右、90 = 下 (y 向下)，單位：度"""
    a = np.radians(np.linspace(a0, a1, n))
    return np.stack([cx + rx * np.cos(a), cy + ry * np.sin(a)], 1)


def pts(*p):
    return np.array(p, float)


def template(d, g):
    """回傳筆畫清單，每一筆是 (曲線?, 控制點)"""
    v = g.random()
    if d == 0:
        s, w = g.uniform(-130, -50), g.choice([-1, 1], p=[0.8, 0.2])
        a = g.uniform(285, 335) if v < .3 else g.uniform(335, 425)          # 三成沒有收口
        return [(1, arc(.5, .5, g.uniform(.26, .48), .5, s, s + w * a, 12))]
    if d == 1:
        if v < .6:
            return [(0, pts((.5, 0), (.5, 1)))]
        if v < .9:
            return [(0, pts((.5 - g.uniform(.1, .28), g.uniform(.12, .3)), (.5, 0), (.5, 1)))]
        return [(0, pts((.3, .2), (.5, 0), (.5, 1))), (0, pts((.22, 1), (.78, 1)))]
    if d == 2:
        top = arc(.48, .27, .38, .27, g.uniform(-190, -160), 20, 7)
        if v < .1:                                                          # 像 Z
            return [(0, pts((.08, g.uniform(0, .1)), (.88, 0), (.08, 1), (.92, 1)))]
        if v < .72:
            return [(1, np.vstack([top, pts((.55, .68), (.28, .86), (.08, 1))])),
                    (0, pts((.08, 1), (.92, g.uniform(.95, 1.02))), 'join')]
        return [(1, np.vstack([top, pts((.5, .72), (.2, .95), (.1, .88), (.25, .8), (.5, .92), (.92, 1))]))]
    if d == 3:
        a = arc(.45, .25, .38, .25, g.uniform(-170, -130), 85, 7)
        b = arc(.43, .73, .44, .27, -80, g.uniform(130, 165), 8)
        if v < .85:
            return [(1, np.vstack([a, b]))]
        return [(0, pts((.1, 0), (.85, 0), (.42, .4))), (1, np.vstack([pts((.42, .4)), b]), 'join')]
    if d == 4:
        x = g.uniform(.6, .75)
        y = g.uniform(.58, .72)
        if v < .45:
            return [(0, pts((x - g.uniform(0, .2), 0), (.05, y), (.98, y))), (0, pts((x, g.uniform(0, .5)), (x, 1)))]
        if v < .75:
            return [(0, pts((.12, 0), (.08, y), (.95, y))), (0, pts((x + .1, 0), (x + .06, 1)))]
        return [(0, pts((x, 0), (.05, y), (.98, y))), (0, pts((.98, y), (x, .05), (x, 1)), 'join')] if v < .9 \
            else [(0, pts((.9, y), (.05, y), (x, 0), (x, 1)))]
    if d == 5:
        b = np.vstack([pts((.16, .44)), arc(.45, .69, .43, .31, -95, g.uniform(130, 165), 8)])
        if v < .5:
            return [(0, pts((.88, 0), (.2, 0), (.16, .44))), (1, b, 'join')]
        return [(0, pts((.2, .02), (.16, .44))), (1, b, 'join'), (0, pts((g.uniform(.12, .34), g.uniform(-.03, .04)), (.92, 0)))]
    if d == 6:
        k = g.uniform(.6, .9)
        return [(1, np.vstack([pts((k, 0), (.32, .25), (.1, .55)),
                               arc(.48, .72, .4, .28, 175, g.uniform(-190, -150), 11)]))]
    if d == 7:
        x = g.uniform(.25, .55)
        if v < .35:                                                         # 左邊先寫一小撇
            return [(0, pts((g.uniform(.04, .14), g.uniform(.12, .42)), (.1, 0), (.92, 0), (x, 1)))]
        if v < .45:                                                         # 圓角
            return [(1, pts((.08, .04), (.5, 0), (.88, .06), (.62, .45), (x, 1)))]
        s = [(0, pts((.08, 0), (.92, 0), (x, 1)))]
        return s + [(0, pts((.3, .5), (.88, .5)))] if v > .82 else s        # 中間多一橫
    if d == 8:
        if v < .6:
            a = arc(.5, .24, .34, .24, -40, -270, 8)
            b = arc(.5, .74, .42, .26, -90, 270, 11)
            c = arc(.5, .24, .34, .24, 90, g.uniform(0, 35) if v < .1 else -45, 6)
            return [(1, np.vstack([a, b, c]))]
        return [(1, arc(.5, .24, .34, .25, -90, 270, 11)), (1, arc(.5, .74, .42, .27, -90, 270, 11), 'join')]
    # 9
    if v < .1:                                                              # 圈沒有收口
        c = arc(.45, .28, .38, .28, -60, -g.uniform(300, 330), 9)
        return [(1, np.vstack([c, pts((.84, .12), (.82, .5), (g.uniform(.6, .85), 1))]))]
    c = arc(.45, .28, .38, .28, g.uniform(-40, 0), -350, 11)
    if v < .25:                                                             # 像 g
        return [(1, np.vstack([c, pts((.83, .5), (.82, .78)), arc(.5, .8, .32, .2, 0, g.uniform(100, 170), 6)]))]
    if v < .6:
        return [(1, c), (0, pts((.83, .2), (g.uniform(.6, .85), 1)), 'join')]
    return [(1, np.vstack([c, pts((.84, .35), (.8, .75), (.62, .96), (.3, g.uniform(.9, 1)))]))]


def smooth(p, n):
    """Catmull-Rom 內插"""
    q = np.vstack([2 * p[0] - p[1], p, 2 * p[-1] - p[-2]])
    t = np.linspace(0, len(p) - 1 - 1e-9, n)
    i = t.astype(int)
    f = (t - i)[:, None]
    a, b, c, d = q[i], q[i + 1], q[i + 2], q[i + 3]
    return .5 * (2 * b + (c - a) * f + (2 * a - 5 * b + 4 * c - d) * f**2 + (3 * b - a - 3 * c + d) * f**3)


def resample(p, n):
    s = np.concatenate([[0], np.cumsum(np.hypot(*np.diff(p, axis=0).T))])
    t = np.linspace(0, s[-1], n)
    return np.stack([np.interp(t, s, p[:, k]) for k in (0, 1)], 1)


JUNK = 10                   # 標籤 10 = 不是數字


def junk(g):
    """不是數字的筆跡: 接近水平的線或淺弧 (移動時不小心畫到)、來回亂畫"""
    size, c = g.uniform(50, 150), (160, 120) + g.normal(0, 4, 2)
    if g.random() < .6:
        a, b = np.radians(g.uniform(-35, 35)) + (g.random() < .5) * np.pi, g.uniform(-.18, .18)
        u, v = np.array([np.cos(a), np.sin(a)]), np.array([-np.sin(a), np.cos(a)])
        p = smooth(np.stack([-.5 * u, b * v, .5 * u]), 60)
    else:
        p = smooth(g.uniform(-.5, .5, (g.integers(6, 12), 2)), 80)
    n = max(4, int(np.hypot(*np.diff(p * size, axis=0).T).sum() / g.uniform(6, 26)))
    p = resample(p * size, n) + c
    p[:, 1] = p[:, 1].clip(*CLIP_Y)
    return [np.rint(p)]


def make_strokes(d, g):
    """產生一個數字的筆畫 (畫布座標，每筆為相機每格的取樣點)"""
    if d == JUNK:
        return junk(g)
    sh = g.uniform(40, 145)
    asp = g.uniform(.4, 1.15)
    rot, shear = np.radians(g.normal(0, 12)), g.normal(.03, .2)
    A = np.array([[np.cos(rot), -np.sin(rot)], [np.sin(rot), np.cos(rot)]]) @ np.array([[asp, -shear], [0, 1]])
    ph, fq, am = g.uniform(0, 6.28, 2), g.uniform(2, 6, 2), g.uniform(0, .07, 2)
    out = []
    tpl = template(d, g)
    if len(tpl) > 1 and g.random() < .35:           # 沒有提筆就接著寫: 兩筆之間多一條連線
        tpl = [s for a, b in zip(tpl, tpl[1:] + [None]) for s in ([a] if b is None or len(b) == 3 else [a, (0, pts(a[1][-1], b[1][0]), 'join')])]
        tpl = [tpl[0]] + [(*s[:2], 'join') for s in tpl[1:]]
    for st in tpl:
        p = st[1] + g.normal(0, g.uniform(.01, .045), st[1].shape)
        if len(st) == 3:                            # 接在上一筆後面 (少數沒有接好)
            p[0] = last + g.normal(0, .02, 2) * (g.random() < .5)
        p = smooth(p, 60) if st[0] else resample(p, 60)
        last = p[-1].copy()
        if st is tpl[-1] and g.random() < .2:       # 遮住筆尖時外框中心會偏移，在結尾留下小勾
            p = np.vstack([p, p[-1] + g.normal(0, .06, 2)])
        p = p + np.stack([am[0] * np.sin(fq[0] * p[:, 1] + ph[0]), am[1] * np.sin(fq[1] * p[:, 0] + ph[1])], 1)
        out.append((p @ A.T) * sh)
    return pace(out, g)


def pace(strokes, g):
    """筆畫形狀 (單位 = 畫布像素) -> 置中，並依書寫速度取出相機每格看到的點"""
    c = np.vstack(strokes)
    c0 = (c.min(0) + c.max(0)) / 2
    ln = [np.hypot(*np.diff(p, axis=0).T).sum() for p in strokes]
    speed = np.clip(sum(ln) / (15 * g.uniform(.7, 2.6)), 4, 28)     # 寫一個字 0.7 ~ 2.6 秒 -> 每格移動幾個像素
    ease = g.uniform(0, .8)                                         # 起筆與收筆比較慢
    res = []
    for p, l in zip(strokes, ln):
        n = max(3, int(l / speed) + 1)
        q = resample(p, 200)
        t = np.linspace(0, 1, n)
        t = (t + ease * (t * t * (3 - 2 * t) - t)) * 199
        q = np.stack([np.interp(t, np.arange(200), q[:, k]) for k in (0, 1)], 1) - c0 + (160, 120) + g.normal(0, .5, (n, 2))
        q[:, 1] = q[:, 1].clip(*CLIP_Y)
        res.append(np.rint(q))
    return res


WARP = .06                  # 扭曲的最大幅度 (單位 = 字高)


def human(strokes, g, var=1.):
    """真人書寫的軌跡 -> 隨機改變大小、角度、傾斜、寬窄，並輕微扭曲 (var = 變化幅度)，三成五不提筆連著寫"""
    a = np.vstack(strokes)
    lo, hi = a.min(0), a.max(0)
    size = max(hi[1] - lo[1], (hi[0] - lo[0]) * .6, 1)
    rot, shear = np.radians(g.normal(0, 8 * var)), g.normal(0, .1 * var)
    asp = np.exp(g.normal(0, .12 * var))
    A = np.array([[np.cos(rot), -np.sin(rot)], [np.sin(rot), np.cos(rot)]]) @ np.array([[asp, -shear], [0, 1]])
    sh = g.uniform(45, 145)
    ph, fq, am = g.uniform(0, 6.28, 2), g.uniform(2, 6, 2), g.uniform(0, WARP * var, 2)
    out = []
    for p in strokes:
        p = (p - lo) / size
        p = p + np.stack([am[0] * np.sin(fq[0] * p[:, 1] + ph[0]), am[1] * np.sin(fq[1] * p[:, 0] + ph[1])], 1)
        out.append(p @ A.T * sh)
    if len(out) > 1 and g.random() < .35:
        out = [np.vstack(out)]
    return pace(out, g)


def air(strokes, g, jit=None, drift=None):
    """空中書寫: 手抖 -> 相機量測 -> 游標平滑 -> 下筆 / 提筆，回傳實際畫在畫布上的筆劃 (規則和 rtl/ui_ctrl.v 相同)"""
    jit = g.uniform(.3, 2.5) if jit is None else jit                # 手抖與慢慢飄移的幅度 (畫面像素)
    drift = g.uniform(0, 8) if drift is None else drift
    joined = []
    for s in strokes:                                               # 接在一起的筆畫一筆寫完
        s = np.asarray(s, float)
        if joined and np.hypot(*(s[0] - joined[-1][-1])) < 8:
            joined[-1] = np.vstack([joined[-1], s])
        else:
            joined.append(s)
    d, out = g.normal(0, drift, 2), []
    for s in joined:
        rest = int(g.integers(10, 16))                              # 停住等提筆的影格數
        p = np.vstack([s[:1], s, np.repeat(s[-1:], rest, 0)]) * 2
        nd, nj = g.normal(0, drift * .436, p.shape), g.normal(0, jit, p.shape)
        x = y = None
        o = []
        for k in range(len(p)):
            d = d * .9 + nd[k]
            mx, my = (int(round(v)) * 4 for v in p[k] + d + nj[k])
            if x is None:
                x, y = mx, my
            else:
                ex, ey = mx - x, my - y
                e = max(abs(ex), abs(ey))
                if e < 16:
                    x += (ex + 2) >> 2; y += (ey + 2) >> 2
                elif e < 48:
                    x += (ex + 1) >> 1; y += (ey + 1) >> 1
                else:
                    x, y = mx, my
            c = (x >> 3, y >> 3)
            if len(o) != 1 or abs(c[0] - o[0][0]) > STILL or abs(c[1] - o[0][1]) > STILL:      # 離開下筆的位置才開始畫
                o.append(c)
        if len(o) > 1:
            o = np.array(o, float)
            o[:, 1] = o[:, 1].clip(*CLIP_Y)
            out.append(o)
    return out


OFS = (2 * np.arange(4 * G) - (4 * G - 1)) / (8 * G)      # 取樣點相對於中心的位置，單位 = 外框邊長


def render(strokes, r=R):
    """20x20，每格 0..16 (4x4 取樣點落在筆跡內的個數)。與 rtl/digit_recog.v 相同的取樣位置"""
    a = np.vstack([s[:-1] for s in strokes]) + .5
    b = np.vstack([s[1:] for s in strokes]) + .5
    al = np.vstack(strokes)
    x0, x1 = al[:, 0].min() - r, al[:, 0].max() + r
    y0, y1 = max(al[:, 1].min() - r, CLIP_Y[0]), min(al[:, 1].max() + r, CLIP_Y[1])
    s = max(x1 - x0, y1 - y0) + 1
    o = OFS * s
    px, py = (x0 + x1 + 1) / 2 + o, (y0 + y1 + 1) / 2 + o
    hit = np.zeros((4 * G, 4 * G), bool)
    rr = (r + .3)**2
    for (ax, ay), (bx, by) in zip(a, b):
        dx, dy = bx - ax, by - ay
        ix = np.flatnonzero((px > min(ax, bx) - r - 1) & (px < max(ax, bx) + r + 1))
        iy = np.flatnonzero((py > min(ay, by) - r - 1) & (py < max(ay, by) + r + 1))
        if not len(ix) or not len(iy):
            continue
        X, Y = px[ix][None, :] - ax, py[iy][:, None] - ay
        t = ((X * dx + Y * dy) / max(dx * dx + dy * dy, 1e-6)).clip(0, 1)
        hit[iy[0]:iy[-1] + 1, ix[0]:ix[-1] + 1] |= (X - t * dx)**2 + (Y - t * dy)**2 <= rr
    hit &= ((py >= CLIP_Y[0]) & (py < CLIP_Y[1] + 1))[:, None]
    return hit.reshape(G, 4, G, 4).sum((1, 3)).astype(np.uint8)


def make(a):
    """(亂數種子, 種類, 資料) -> (N x 400 影像, 標籤)
       syn    程式產生的筆跡，資料 = 筆數
       human  真人軌跡，資料 = ([(數字, 筆畫, 書寫者), ...], 變化幅度)
       inair  真的在空中寫的軌跡，資料 = [(數字, 筆畫, 書寫者), ...]，保留錄下來的書寫速度 (30 fps)"""
    seed, kind, data = a
    g = np.random.default_rng(seed)
    X, Y, var = [], [], None
    if kind == 'syn':
        data = [(int(d), None, 0) for d in np.where(g.random(data) < .05, JUNK, g.integers(0, 10, data))]
    elif kind == 'human':
        data, var = data
    for d, st, _ in data:
        if kind == 'syn':
            s = []
            while not s:                                            # 寫得太小會沒有筆跡，重寫
                s = air(make_strokes(d, g), g)
        elif kind == 'human':
            s = air(human(st, g, var), g)
        else:
            p = st[0]
            lo, hi = p.min(0), p.max(0)
            q = (p[g.integers(0, 2)::2] - (lo + hi) / 2) * g.uniform(50, 140) / max(hi[1] - lo[1], (hi[0] - lo[0]) * .7, 1)
            q += (160, 120) + g.normal(0, 3, 2)
            q[:, 1] = q[:, 1].clip(*CLIP_Y)
            s = air([q], g, 1.5, 4)
        if s:
            X.append(render(s, g.uniform(3, 9) if kind == 'syn' else R))    # 合成的筆刷粗細隨機，模擬寫得特別大或特別小
            Y.append(d)
    return np.stack(X).reshape(-1, N_IN), np.array(Y)


# ------------------------------------------------------------------ MNIST
def mnist_prep(a):
    """灰階 28x28 -> 放大 4 倍、二值化 -> 依外框置中取樣，得到與 FPGA 相同的 0..16 格式。seed < 0 = 不做變化"""
    seed, im = a
    n = len(im)
    g = np.random.default_rng(abs(seed))
    P = np.pad(im, ((0, 0), (3, 3), (3, 3))).astype(np.float32)
    o = (np.arange(112, dtype=np.float32) + .5) / 4 - 14
    X, Y = (v.ravel()[None, :] for v in np.meshgrid(o, o))
    if seed < 0:
        A = np.tile(np.eye(2, dtype=np.float32), (n, 1, 1))
        thr = np.full((n, 1), 110, np.float32)
    else:
        t, k = np.radians(g.normal(0, 9, n)), g.normal(0, .15, n)
        sx, sy = g.uniform(.9, 1.35, n), g.uniform(.95, 1.15, n)
        A = np.stack([np.cos(t) * sx, (k - np.sin(t)) * sy, np.sin(t) * sx, np.cos(t) * sy], 1)
        A = A.reshape(n, 2, 2).astype(np.float32)
        thr = g.uniform(50, 185, (n, 1)).astype(np.float32)     # 改變筆畫粗細
    sx = (A[:, 0, :1] * X + A[:, 0, 1:] * Y + 16.5).clip(0, 32.99)
    sy = (A[:, 1, :1] * X + A[:, 1, 1:] * Y + 16.5).clip(0, 32.99)
    ix, iy = sx.astype(np.int64), sy.astype(np.int64)
    fx, fy = sx - ix, sy - iy
    F = P.reshape(n, -1)
    at = lambda dy, dx: np.take_along_axis(F, (iy + dy) * 34 + ix + dx, 1)
    v = (at(0, 0) * (1 - fx) + at(0, 1) * fx) * (1 - fy) + (at(1, 0) * (1 - fx) + at(1, 1) * fx) * fy
    m = (v > thr).reshape(n, 112, 112)
    out = np.zeros((n, N_IN), np.uint8)
    for i in range(n):
        ys, xs = np.flatnonzero(m[i].any(1)), np.flatnonzero(m[i].any(0))
        if not len(ys):
            continue
        s = max(xs[-1] - xs[0], ys[-1] - ys[0]) + 1
        q = OFS * s
        px = np.floor((xs[0] + xs[-1] + 1) / 2 + q).astype(int)
        py = np.floor((ys[0] + ys[-1] + 1) / 2 + q).astype(int)
        ok = ((py >= 0) & (py < 112))[:, None] & ((px >= 0) & (px < 112))[None, :]
        c = m[i][py.clip(0, 111)[:, None], px.clip(0, 111)[None, :]] & ok
        out[i] = c.reshape(G, 4, G, 4).sum((1, 3)).ravel()
    return out


# ------------------------------------------------------------------ 卷積網路
#   20x20 -> 5x5 卷積 C1 張 -> ReLU -> 2x2 取最大 -> 5x5 卷積 C2 張 -> ReLU -> 2x2 取最大 -> FC -> ReLU -> 10
#   每層權重的形狀 = (輸入個數, 輸出個數)，卷積的輸入順序 = 列、行、張
def patches(x, n):
    """每個輸出點看到的 5x5 範圍: (N, n, n, C) -> (N*n*n, 25*C)，圖外補 0"""
    N, C = len(x), x.shape[3]
    p = np.zeros((N, n + 4, n + 4, C), x.dtype)
    p[:, 2:-2, 2:-2] = x
    out = np.empty((N * n * n, 25, C), x.dtype)
    for k in range(25):
        out[:, k] = p[:, k // 5:k // 5 + n, k % 5:k % 5 + n].reshape(-1, C)
    return out.reshape(N * n * n, 25 * C)


def pool(h, n):
    """2x2 取最大: (N*n*n, C) -> (N, n/2, n/2, C)，另外回傳是哪一格被選中 (反向傳播用)"""
    h = h.reshape(-1, n // 2, 2, n // 2, 2, h.shape[1])
    m = h.max((2, 4))
    return m, (h == m[:, :, None, :, None]) & (h > 0)


def unpool(d, sel):
    return (d[:, :, None, :, None] * sel).reshape(-1, d.shape[-1])


def gradients(P, x, T, g, drop=.25):
    """x = (N, 400)，T = 目標機率；回傳每個參數的梯度"""
    W1, B1, W2, B2, W3, B3, W4, B4 = P
    N = len(x)
    a1 = patches(x.reshape(N, G, G, 1), 20)
    m1, s1 = pool(np.maximum(a1 @ W1 + B1, 0), 20)
    a2 = patches(m1, 10)
    m2, s2 = pool(np.maximum(a2 @ W2 + B2, 0), 10)
    f = m2.reshape(N, -1)
    h = np.maximum(f @ W3 + B3, 0)
    m = (g.random(h.shape, np.float32) >= drop).astype(x.dtype) / (1 - drop)    # dropout
    z = (h * m) @ W4 + B4
    p = np.exp(z - z.max(1, keepdims=True))
    p /= p.sum(1, keepdims=True)

    d4 = (p - T) / N
    d3 = d4 @ W4.T * m * (h > 0)
    d2 = unpool((d3 @ W3.T).reshape(m2.shape), s2)
    e = (d2 @ W2.T).reshape(N, 10, 10, 25, -1)                                  # 把 patches 反過來加回去
    q = np.zeros((N, 14, 14, m1.shape[3]), x.dtype)
    for k in range(25):
        q[:, k // 5:k // 5 + 10, k % 5:k % 5 + 10] += e[:, :, :, k]
    d1 = unpool(q[:, 2:-2, 2:-2], s1)
    return [a1.T @ d1, d1.sum(0), a2.T @ d2, d2.sum(0), f.T @ d3, d3.sum(0), (h * m).T @ d4, d4.sum(0)]


def train(X, Y, epochs, g, bs=128):
    size = [25, C1, 25 * C1, C2, 25 * C2, FC, FC, 10]
    P = []
    for i in range(4):
        n, o = size[2 * i:2 * i + 2]
        P += [g.normal(0, np.sqrt(2 / n) * (.3 if i == 3 else 1), (n, o)).astype(np.float32), np.zeros(o, np.float32)]
    M = [np.zeros_like(p) for p in P]
    V = [np.zeros_like(p) for p in P]
    T = np.full((11, 10), .05 / 9, np.float32)
    T[np.arange(10), np.arange(10)] = .95
    T[JUNK] = .1                                                # 不是數字: 每個答案都沒把握
    n = len(X)
    steps, t, t0 = epochs * (n // bs), 0, time.time()
    for ep in range(epochs):
        o = g.permutation(n)
        for k in range(n // bs):
            i = o[k * bs:(k + 1) * bs]
            grad = gradients(P, X[i].astype(np.float32) / 16, T[Y[i]], g)
            t += 1
            lr = np.float32(2e-3 * min(1, t / 200) * .5 * (1 + np.cos(np.pi * t / steps)) + 1e-5)
            for j in range(8):                                  # Adam
                M[j] += np.float32(.1) * (grad[j] - M[j])
                V[j] += np.float32(.001) * (grad[j]**2 - V[j])
                P[j] -= lr * (M[j] / np.float32(1 - .9**t)) / (np.sqrt(V[j] / np.float32(1 - .999**t)) + np.float32(1e-8))
            if t == steps * 8 // 10:
                avg = [p.copy() for p in P]
            elif t > steps * 8 // 10:                           # 最後兩成步數取移動平均，結果比較穩定
                for a, p in zip(avg, P):
                    a += np.float32(.002) * (p - a)
        print(f"  第 {ep + 1}/{epochs} 輪，{time.time() - t0:.0f} 秒", flush=True)
    return avg


# ------------------------------------------------------------------ 量化與整數推論
def layers(q, X, stop=4):
    """與 rtl/digit_recog.v 位元一致的整數運算；stop = 停在第幾層還沒移位的總和"""
    z = X.reshape(-1, G, G, 1).astype(np.float64)               # 用浮點數矩陣乘法比較快，2^53 以內的整數沒有誤差
    for l, n in ((1, 20), (2, 10), (3, 0), (4, 0)):
        a = (patches(z, n) if n else z.reshape(len(X), -1)) @ q[f'w{l}'] + q[f'b{l}']
        if l == stop:
            return a
        z = (np.maximum(a, 0) // 2**int(q[f'sh{l}'])).clip(0, 255)
        if n:
            z = pool(z, n)[0]


def infer(q, X):
    """回傳 10 個分數"""
    return np.vstack([layers(q, X[i:i + 500]) for i in range(0, len(X), 500)]).astype(np.int64)


def quantize(P, X):
    """輸入 0..16、權重 8 bit、每層輸出 0..255；總和右移 sh 位元，先加半格就是四捨五入"""
    q, s = {}, 16.
    for l in range(1, 5):
        w, b = P[2 * l - 2].astype(np.float64), P[2 * l - 1].astype(np.float64)
        t = 127 / np.percentile(np.abs(w), 99.98 if l < 4 else 100)
        s *= t
        q[f'w{l}'], q[f'b{l}'] = np.rint(w * t).clip(-127, 127), np.rint(b * s)
        if l < 4:
            a = layers(q, X, l)
            sh = max(1, int(np.ceil(np.log2(np.percentile(a[a > 0], 99.9) / 255))))
            q[f'sh{l}'] = sh
            q[f'b{l}'] += 2**(sh - 1)
            s /= 2**sh
    return q


def decide(z):
    s = np.sort(z, 1)
    return z.argmax(1), s[:, -1] - s[:, -2]


def export(q, thr, folder=None):
    rtl = folder or os.path.join(ROOT, 'rtl')
    write = lambda name, lines: open(os.path.join(rtl, name), 'w', encoding='utf-8', newline='\n').write('\n'.join(lines) + '\n')
    W, B = [], []
    for l in range(1, 5):
        w, b = q[f'w{l}'].astype(np.int64), q[f'b{l}'].astype(np.int64)
        fill = -w.shape[1] % 8                                  # 每 8 個輸出一組，不足的補 0
        w, b = np.pad(w, ((0, 0), (0, fill))), np.pad(b, (0, fill))
        W += [''.join(f'{v & 255:02X}' for v in row[::-1]) for i in range(0, w.shape[1], 8) for row in w[:, i:i + 8]]
        B += [f'{int(v) & 0xFFFFFFFF:08X}' for v in b]
    write('nn_w.mem', W)
    write('nn_b.mem', B)
    val = dict(NN_C1=q['w1'].shape[1], NN_C2=q['w2'].shape[1], NN_FC=q['w3'].shape[1], NN_SH1=q['sh1'], NN_SH2=q['sh2'], NN_SH3=q['sh3'])
    write('nn_params.vh', ["// 由 tools/train_digits.py 產生，請勿手動修改"] + [f"localparam integer {k} = {int(v)};" for k, v in val.items()] +
          [f"localparam signed [31:0] NN_THR = 32'sd{int(thr)};       // 第一名與第二名差距太小就回報認不出來"])
    if not folder:
        np.savez(os.path.join(ROOT, 'tools', 'model.npz'), thr=int(thr), **q)


# ------------------------------------------------------------------ 主程式
CPU = max(1, (os.cpu_count() or 4) // 2)


def split(data, var, seed, kind='human', n=100):
    """切成小批次給多個行程處理"""
    return [(seed + i, kind, (data[i:i + n], var) if kind == 'human' else data[i:i + n]) for i in range(0, len(data), n)]


def run(pool, jobs):
    r = pool.map(make, jobs, chunksize=1)
    return np.vstack([a for a, _ in r]), np.concatenate([b for _, b in r])


def mnist_set(pool, x, y, rep=0):
    """rep = 每張圖的變化次數，0 = 保持原樣"""
    cut = [x[i:i + 100] for i in range(0, len(x), 100)]
    return np.vstack(pool.map(mnist_prep, [(k * 1000 + i + 1 if rep else -1, c) for k in range(max(rep, 1)) for i, c in enumerate(cut)], chunksize=1)), np.tile(y, max(rep, 1))


def test(pool, q, thr):
    """用沒有參與訓練的資料測試，計算方式和 FPGA 完全相同"""
    mn = D.mnist()
    sets = [('用筆寫的軌跡 14 人', run(pool, split(D.pendigits('tes'), .5, 10**6))),
            ('用筆寫的軌跡 20 人', run(pool, [j for k in range(5) for j in split(D.uji()[1], .5, 2 * 10**6 + k * 1000)])),
            ('空中手寫', run(pool, split(D.inair()[1], 0, 3 * 10**6, 'inair'))),
            ('MNIST 圖片', mnist_set(pool, *mn[2:])),
            ('程式產生的筆跡', run(pool, [(4 * 10**6 + i, 'syn', 500) for i in range(10)]))]
    print(f"門檻 {thr}；以下是沒有參與訓練的資料，用 FPGA 的整數運算計算")
    for name, (x, lab) in sets:
        y, m = decide(infer(q, x))
        j, keep = lab != JUNK, m >= thr
        ok = (y == lab) & keep
        print(f"{name}: 答對 {100 * ok[j].mean():.2f}%  認錯 {100 * (keep & ~ok)[j].mean():.2f}%  認不出來 {100 * (~keep)[j].mean():.2f}%   ({j.sum()} 筆)")
        print("     每個數字答對 %", ' '.join(f"{d}:{100 * ok[lab == d].mean():.1f}" for d in range(10)))
        if not j.all():
            print(f"     不是數字的筆跡: {100 * (~keep)[~j].mean():.0f}% 回報認不出來")


def main():
    sys.stdout.reconfigure(encoding='utf-8')
    t0 = time.time()
    with Pool(CPU) as pool:
        if '--test' in sys.argv:
            q = dict(np.load(os.path.join(ROOT, 'tools', 'model.npz')))
            return test(pool, q, int(q['thr']))
        pen, uji, air_tr, mn = D.pendigits('tra'), D.uji()[0], D.inair()[0], D.mnist()
        val = {w for _, _, w in pen if w > PEN_TRAIN}                       # 留幾個人作驗證 (決定門檻)
        parts = [run(pool, [(i, 'syn', 500) for i in range(N_SYN // 500)]),
                 run(pool, [j for k in range(N_PEN) for j in split([a for a in pen if a[2] not in val], 1, 10**7 + k * 10**5)]),
                 run(pool, [j for k in range(N_UJI) for j in split(uji, 1, 3 * 10**7 + k * 10**5)]),
                 run(pool, [j for k in range(N_AIR) for j in split(air_tr, 1, 2 * 10**7 + k * 10**5)]),
                 mnist_set(pool, mn[0][:-5000], mn[1][:-5000], N_MNIST)]
        vals = [run(pool, [(5 * 10**6 + i, 'syn', 500) for i in range(10)]), mnist_set(pool, mn[0][-5000:], mn[1][-5000:])] + \
               [run(pool, [j for k in range(3) for j in split([a for a in pen if a[2] in val], .5, 6 * 10**6 + k * 10**5)])] * 2
        for f in glob.glob(os.path.join(ROOT, 'samples', '*.npz')):         # 自己收集的樣本，重複 20 次加重
            z = np.load(f)
            parts.append((np.tile(z['x'].reshape(-1, N_IN), (20, 1)), np.tile(z['y'], 20)))
            print("加入", f, len(z['y']))
        X, Y = np.vstack([a for a, _ in parts]), np.concatenate([b for _, b in parts])
        print("訓練資料", ' + '.join(str(len(b)) for _, b in parts), f"筆，{time.time() - t0:.0f} 秒", flush=True)
        g = np.random.default_rng(7)
        q = quantize(train(X, Y, EPOCHS, g), X[g.permutation(len(X))[:2000]])

        # 門檻: 認錯要退格再重寫，當作比「認不出來」麻煩 3 倍，選總代價最小的
        y, m = decide(infer(q, np.vstack([a for a, _ in vals])))
        lab = np.concatenate([b for _, b in vals])
        o = np.argsort(m)
        bad = (y != lab)[o]
        thr = int(m[o][np.argmin(np.arange(len(o)) + 3 * bad[::-1].cumsum()[::-1])])
        export(q, thr)
        test(pool, q, thr)
    print(f"完成，共 {time.time() - t0:.0f} 秒")


if __name__ == '__main__':
    main()
