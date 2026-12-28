#!/usr/bin/env python3
"""
統計「在空中寫一次數字，就被正確認出」的比例，包含手抖、下筆、提筆、等待時間的影響。

  python tools/ui_model.py [字數] [手抖程度 0-3]          預設 1000 個字，手抖程度 1 (一般) 和 2 (抖得厲害)
  python tools/ui_model.py --manual [字數] [手抖程度]     改用使用手冊建議的寫法
  python tools/ui_model.py --rtl [字數] [手抖程度]        同樣的操作也用電路模擬跑一次，逐字比對 (需要 Vivado)

除了 --manual，用的都是沒有參與訓練的人寫的字，要先執行 python tools/datasets.py 下載。
這是算術模式的快速模型，規則和 rtl/ui_ctrl.v、rtl/calc_ctrl.v 相同，但每秒可以跑幾百個字，
所以要調整下筆、提筆的規則時，可以先改這裡的數字看效果，再改電路。
"""
import os
import re
import sys
from concurrent.futures import ThreadPoolExecutor

import numpy as np

import train_digits as T

FRAME = 1000 / 15                                               # 一個相機影格 (毫秒)
STILL, NEXT, RISE, SKEW, SLIP = 12, 8, 24, 16, 4                # 點、點、點、點、影格 (意義見 rtl/ui_ctrl.v)
DOWN, READY, UP, UPM = 370, 1500, 700, 1000                     # 停多久下筆、下筆後等多久、停多久提筆、做過記號時停多久提筆 (毫秒)
TRY1, TRY2, TRY2N = 1400, 1000, 1500                            # 提筆後多久第一次辨識，沒把握時再等多久 (毫秒)
LATE = 1                                                        # 電路數完最後 1 毫秒才動作，剛好是影格時間的整數倍時會晚一個影格
NET = dict(np.load(os.path.join(T.ROOT, 'tools', 'model.npz')))


class Model:
    def __init__(self):
        self.fx = self.ax = None                                # 游標 (1/4 像素)、停留基準點
        self.pen = self.first = self.nudge = self.moving = self.tried = self.just = self.steps = self.marked = 0
        self.armed, self.f = 1, 0
        self.hold = self.idle = self.edge = 0.
        self.leads, self.canvas, self.line = [], [], []         # 可能只是移動路徑的線、寫好的筆畫、正在寫的這一筆
        self.expr, self.msg = '', 0

    def clear(self):
        self.expr, self.msg, self.just = '', 0, 0
        self.erase()

    def erase(self):
        self.leads, self.canvas, self.tried, self.idle = [], [], 0, 0.
        if self.nudge:                                          # 只移動了一點點: 當作沒有移動過
            self.pen = self.nudge = self.armed = self.first = 0
            self.hold, (self.ax, self.ay) = 0., self.c

    def start(self):
        self.at, self.line = self.c, []
        self.origin()

    def origin(self):
        """從這裡開始計算走過的範圍: x、y、x+y、x-y"""
        self.org = self.four()
        self.box = [[v, v] for v in self.org]

    def four(self):
        return self.c[0], self.c[1], self.c[0] + self.c[1], self.c[0] - self.c[1]

    def lift(self, drop):
        if len(self.line) > 1 and not drop:
            self.canvas.append(self.line)
        self.pen, self.line, self.marked = 0, [], 0

    def travel(self):
        """一路往上的直線 = 移到起筆點的路徑，不是筆畫"""
        (ox, oy), (cx, cy) = self.org[:2], self.c
        return not self.canvas and not self.leads and oy >= cy + RISE and 4 * (oy - cy) >= abs(cx - ox) and self.inside(STILL)

    def inside(self, *tol):
        return all(b[0] + k >= min(o, c) and b[1] <= max(o, c) + k for b, o, c, k in zip(self.box, self.org, self.four(), tol * 2))

    def maybe(self):
        """任何方向的直線: 可能是移到起筆點的路徑，也可能是數字的一部分"""
        far = max(abs(self.c[0] - self.org[0]), abs(self.c[1] - self.org[1])) >= RISE
        return not self.canvas and far and self.inside(STILL, STILL, SKEW, SKEW)

    @staticmethod
    def look(strokes):
        """辨識一次，回傳 (寬, 高, 數字, 把握)"""
        st = [np.array(s, float) for s in strokes]
        a = np.vstack(st)
        lo, hi = a.min(0) - T.R, a.max(0) + T.R
        d, gap = T.decide(T.infer(NET, T.render(st).reshape(1, -1)))
        return hi[0] - lo[0] + 1, min(hi[1], T.CLIP_Y[1]) - max(lo[1], T.CLIP_Y[0]) + 1, d[0], gap[0]

    def recognise(self):
        w, h, d, gap = self.look(self.leads + self.canvas)
        if self.leads and self.canvas:                          # 不看移動路徑時更有把握，就採用
            w2, h2, d2, gap2 = self.look(self.canvas)
            if max(w2, h2) >= 24 and gap2 > gap + gap // 4 and not (d2 == 1 and gap >= NET['thr']):
                d, gap = d2, gap2
        self.msg = 0
        if max(w, h) < 24:                                      # 不小心點到
            self.erase()
        elif gap >= NET['thr'] * (1 if self.tried else 3):
            self.expr, self.just = self.expr + str(d), 1
            self.erase()
        elif not self.tried:                                    # 可能還沒寫完: 留著筆跡再等等看
            self.tried = 1
        else:
            self.msg = 0 if self.just and 2 * w >= 3 * h else 1
            self.erase()

    def frame(self, x, y):
        """相機看到筆尖在 (x, y)"""
        self.f += 1
        x, y, fast = int(x) * 4, int(y) * 4, 0
        if self.fx is None:
            self.fx, self.fy = x, y
        else:
            ex, ey = x - self.fx, y - self.fy
            e = max(abs(ex), abs(ey))
            k = 2 if e < 16 else 1 if e < 48 else 0
            fast = k == 0
            self.fx += (ex + k) >> k
            self.fy += (ey + k) >> k
        cx, cy = self.c = self.fx >> 3, self.fy >> 3
        top, bot = cy < 40, cy >= 200
        cell = cx // 40 if top else 8 if bot and cx < 40 else 15
        still = self.pen and not fast and self.ax is not None and max(abs(cx - self.ax), abs(cy - self.ay)) <= STILL
        self.edge = self.edge + FRAME if cell != 15 and still else 0.                      # 筆劃超出畫布、在按鈕上停住多久
        inside = not top and not bot or self.pen and 28 <= cy < 212 and self.edge <= 384

        # 畫線: 離開下筆的位置才開始
        if self.pen:
            lx, ly = abs(cx - self.at[0]), abs(cy - self.at[1])
            if lx > 80 or ly > 80:
                self.at = self.c
            elif self.line or lx > STILL or ly > STILL:
                self.line += [self.c] if self.line else [self.at, self.c]
                self.at, self.idle, self.tried = self.c, 0., 0
            self.box = [[min(b[0], v), max(b[1], v)] for b, v in zip(self.box, self.four())]
            if not self.first and not top and not bot:
                self.steps += 1

        # 停留基準點
        if not inside:
            if self.pen:
                self.lift((top or bot) and self.steps <= 12)
            self.hold, self.ax, self.armed, self.first, self.nudge = 0., None, 1, 0, 0
        else:
            d = 999 if self.ax is None else max(abs(cx - self.ax), abs(cy - self.ay))
            if d > STILL:
                self.marked = 0
                self.ax, self.ay, self.hold, self.armed, self.first, self.nudge = cx, cy, 0., 1, 0, 0
            elif d > NEXT and (self.canvas or self.leads) and not self.armed:
                self.armed = self.nudge = 1
            elif not self.armed:
                if self.f % SLIP == 0:
                    self.ax, self.ay = self.ax + np.sign(cx - self.ax), self.ay + np.sign(cy - self.ay)
            elif fast and not self.first and not self.nudge and self.hold < 100:
                self.ax, self.ay, self.hold = cx, cy, 0.

        # 到下一個影格之前的計時
        moving = self.armed and not self.nudge
        if moving and not self.moving:
            self.idle = 0.
        self.moving = moving
        left = FRAME                                            # 提筆或下筆之後，這個影格剩下的時間
        if self.armed and inside:
            self.hold += FRAME
            limit = (DOWN if not self.pen else READY if self.first else UPM if self.marked else UP) + LATE
            over = self.hold - DOWN - LATE
            if self.pen and not self.first and over >= 0 and self.travel():
                self.first, self.hold, self.steps, self.ax, self.ay = 1, min(over, FRAME), 0, cx, cy      # 丟掉這一筆，從這裡重新下筆
                self.start()
            elif self.pen and not self.first and 0 <= over < FRAME and self.maybe():
                self.leads, self.line = self.leads + [self.line], [self.at]                 # 做記號，從這裡繼續寫
                self.origin()
                self.marked = 1
            elif self.hold >= limit:
                left = self.hold - limit
                self.ax, self.ay = cx, cy
                if self.pen:
                    self.lift(False)
                    self.hold = 0.
                    self.first = self.nudge = self.armed = 0
                else:
                    self.pen = self.first = 1
                    self.hold, self.steps = left, 0
                    self.start()
        if (self.canvas or self.leads) and not self.line:
            if self.nudge:
                run = left if not self.pen or self.first else 0
            elif self.pen:
                run = min(FRAME, self.hold - 700) if self.first else 0
            else:
                run = left if self.hold == 0 else 0
            self.idle += max(run, 0)
            wait = ((TRY2N if self.nudge else TRY2) if self.tried else TRY1) + LATE
            if self.idle >= wait and (not self.pen or self.nudge):
                self.idle -= wait
                self.recognise()


ARGS = {1: 2, 2: 1, 3: 1, 4: 1, 5: 1, 6: 52, 7: 1, 8: 2, 9: 2, 10: 1, 11: 1}


def replay(w):
    """用模型跑一份劇本 (格式見 gen_play.py)，回傳每個檢查點的 (訊息, 算式, 預期的算式)"""
    m, out, i = Model(), [], 0
    while i < len(w):
        c, a = w[i], w[i + 1:i + 1 + ARGS[w[i]]]
        i += 1 + ARGS[c]
        if c == 1:
            m.frame(*a)
        elif c == 4 and a[0] == 4:                              # BTN2 = 清除
            m.clear()
        elif c == 6:
            out.append((m.msg, m.expr, ''.join(chr(v) for v in a[4:28] if v)))
    return out[1:]


def script(n, shake, seed, manual=False):
    """劇本: 切換到算術模式，然後一個一個寫真人的字 (manual = 手冊建議的寫法)，寫完等 3.2 秒再檢查並清除"""
    import datasets as D
    import gen_manual as M
    import gen_play as P
    g = np.random.default_rng(seed)
    if manual:
        data = [(d, [s * 100 for s in st]) for d, st in M.shapes().items()]
    else:
        data = [(d, s) for d, s, _ in D.pendigits('tes')] + [(d, s) for d, s, _ in D.uji()[1]] * 9
    p = P.Play(seed, shake)
    p.stay(.4); p.bottom(0); p.check(1)
    for _ in range(n):
        d, st = data[g.integers(len(data))]
        st = T.human(st, g, 1. if manual else .5)
        if np.abs(st[0][0] * 2 - p.p).max() < 44:               # 起點就在現在的位置旁邊: 看到提示後先移開
            p.go(p.p[0] + (90 if p.p[0] < 320 else -90), p.p[1])
        p.strokes(st); p.stay(3.2); p.check(1, str(d)); p.button(2)
    return p


def show(name, res):
    n = len(res)
    ok, no = sum(e == w for _, e, w in res), sum(e == '' for _, e, _ in res)
    print(f'{name}: {n} 個字，答對 {100 * ok / n:.1f}%，沒認出來 {100 * no / n:.1f}%，認錯 {100 * (n - ok - no) / n:.1f}%', flush=True)


def rtl(n, shake):
    import run_tests as R
    size, xbin = 8, R.vivado()
    for s in range(-(-n // size)):
        R.TESTS[f'human{s}'] = (dict(R.ui('x'), gen=[os.path.abspath(__file__), '--play', '{d}', str(size), str(shake), str(s)]), '')
    with ThreadPoolExecutor(3) as ex:
        logs = list(ex.map(lambda s: R.run(f'human{s}', xbin, 900)[3], range(-(-n // size))))
    hw = [(int(m), e) for t in logs for m, e in re.findall(r"^(?:ok  |FAIL) frame \d+: mode 1 color \d size \d msg (\d) '(\S*)' ''", t, re.M)[1:]]
    sw = [r for s in range(-(-n // size)) for r in replay(script(size, shake, s).w)]
    if len(hw) != len(sw):
        sys.exit('電路模擬沒有跑完:\n' + '\n'.join(t[-600:] for t in logs))
    show('電路', [(m, e, w[2]) for (m, e), w in zip(hw, sw)])
    show('模型', sw)
    print(f'逐字比對: {sum(a == b[:2] for a, b in zip(hw, sw))} / {len(sw)} 相同')


def main():
    sys.stdout.reconfigure(encoding='utf-8')
    a = sys.argv[1:]
    manual = a[:1] == ['--manual'] and bool(a.pop(0))
    if a[:1] == ['--play']:
        script(*map(int, a[2:5])).save(os.path.join(a[1], 'play.hex'))
    elif a[:1] == ['--rtl']:
        rtl(int(a[1]) if len(a) > 1 else 24, int(a[2]) if len(a) > 2 else 1)
    else:
        n = int(a[0]) if a else 1000
        for shake in [int(a[1])] if len(a) > 1 else [1, 2]:
            show(f'手抖程度 {shake}', [r for k in range(0, n, 100) for r in replay(script(min(100, n - k), shake, 1000 + k, manual).w)])


if __name__ == '__main__':
    main()
