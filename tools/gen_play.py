#!/usr/bin/env python3
"""
產生 sim/tb_ui.v 的操作劇本：一支色筆在空中移動，寫數字、停在按鈕上選取、按板上的按鍵。

  python tools/gen_play.py <calc|fast|rest|lead|edge|btn|edit|doodle|colors|undo|save> <輸出資料夾> [亂數種子] [手抖程度 0-3] [每幾格存一次畫面]

play.hex 每行一個 32 bit 數值，每個指令後面接固定個數的參數:
  1 x y        一個相機影格，色筆在畫面座標 (x, y) (640x480)
  2 n          色筆停在原地 n 個影格 (有輕微手抖)
  3 n          n 個影格看不到色筆
  4 mask       按一下板上的按鍵 (bit0 = BTN0 ...)
  5 sw         設定開關
  6 mode color size msg <24 字算式> <24 字答案>   檢查點，和畫面內容比對 (字元 0 = 空白)
  7 id         存下目前的畫面狀態 (state_<id>.hex、ink_<id>.hex)，可以再轉成 HDMI 畫面
  8 color n    檢查塗鴉畫布: 顏色 color 的點數至少 n (n = 0 表示必須完全沒有)
  9 mask v     檢查 LED 與筆的狀態: {stuck, pen, vis, led[3:0]} & mask == v
  10 k         k = 0: 記住塗鴉畫布；k = 1: 檢查塗鴉畫布和記住的一樣
  11 0         等存圖傳完，檢查電腦端收到的圖和記住的畫布一樣
  0            結束
"""
import os
import sys

import numpy as np

import train_digits as T

TOP = {'calc': dict(zip('+-*/.=<C', range(8))), 'doodle': dict(zip(['R', 'O', 'Y', 'G', 'B', 'P', 'K', 'E', 'mode', 'save', 'undo', 'thin', 'mid', 'thick', 'C'], range(15)))}      # 8 以上 = 下排
FPS = 15


class Play:
    def __init__(self, seed, shake=0, shots=0):
        self.w, self.g, self.p, self.n, self.shots, self.t = [], np.random.default_rng(seed), np.array([420., 445.]), 0, shots, 0
        # 手抖: 每格的抖動與慢慢飄移 (像素)；反應時間的中位數 (秒)，0 = 固定 0.5 秒
        self.jit, self.drift, self.react = [(.8, 0, 0), (1.5, 4, .4), (2.5, 7, .5), (4, 10, .6)][shake]
        self.d = np.zeros(2)

    def tick(self):
        self.t += 1
        if self.shots and self.t % self.shots == 0:
            self.w += [7, self.n]
            self.n += 1

    def at(self, x, y):
        self.p = np.array([x, y], float)
        if self.drift:
            self.d = self.d * .9 + self.g.normal(0, self.drift * .436, 2)
        q = np.rint(self.p + self.d + self.g.normal(0, self.jit, 2)).astype(int).clip(0, (639, 479))
        self.w += [1, int(q[0]), int(q[1])]
        self.tick()

    def go(self, x, y, speed=60):
        """移動到 (x, y)，先加速再減速"""
        a, b = self.p.copy(), np.array([x, y], float)
        n = max(2, int(np.hypot(*(b - a)) / speed) + 1)
        for k in range(1, n + 1):
            f = k / n
            self.at(*(a + (b - a) * (f * f * (3 - 2 * f))))

    def stay(self, sec):
        for _ in range(max(1, round(sec * FPS))):
            self.at(*self.p)

    def hide(self, sec):
        for _ in range(round(sec * FPS)):
            self.w += [3, 1]
            self.tick()

    def button(self, b):
        self.w += [4, 1 << b]

    def sw(self, v):
        self.w += [5, v]

    def key(self, mode, k):
        """停在按鈕上選取"""
        i = TOP[mode][k]
        if i > 7:
            return self.bottom(i - 8, 1.4 if k == 'C' else .9)
        self.go(i * 80 + 40 + self.g.uniform(-12, 12), 46 + self.g.uniform(-6, 6))
        self.stay(1.4 if k == 'C' else .9)

    def bottom(self, i, sec=1.4):
        self.go(i * 80 + 40, 440)
        self.stay(sec)

    def strokes(self, st, wait=.5):
        """空中寫字: 移到起筆點 -> 停一下下筆 -> 畫 -> 停一下提筆。接在一起的筆畫一筆寫完；wait = 第一筆等多久才會下筆 (秒)"""
        one = []
        for s in st:
            s = np.asarray(s, float)
            if one and np.hypot(*(s[0] - one[-1][-1])) < 8:
                one[-1] = np.vstack([one[-1], s])
            else:
                one.append(s)
        for s in one:
            s = s * 2
            self.go(*s[0])
            self.stay(wait + (min(1.3, self.g.lognormal(np.log(self.react), .35)) if self.react else .4))      # 等下筆，再加上反應時間
            wait = .5
            for q in s[1:]:
                self.at(*q)
            self.stay(1.1 if not self.react else 1.7)

    def digit(self, d, seed=None, x=None, wait=.5, after=2.1, via=None):
        g = np.random.default_rng(seed) if seed is not None else self.g
        while True:
            st = T.make_strokes(d, g)
            c = np.vstack(st)
            if np.ptp(c[:, 1]) > 60 and c[:, 1].max() < 192 and c[:, 1].min() > 48:
                break
        dx = 0 if x is None else x - c[:, 0].mean()
        if via:                                                    # 先在起筆點旁邊停頓 (不小心下筆)
            self.go(*(st[0][0] + (dx, 0) + via) * 2); self.stay(.8)
        self.strokes([s + (dx, 0) for s in st], wait)
        self.stay(after)                                           # 寫完停著不動，等自動辨識 (沒把握時會多等 1 秒)

    def check(self, mode, expr='', ans='', color=0, size=1, msg=0):
        t = lambda s: [ord(c) for c in s.ljust(24, '\0')]
        self.stay(.15)
        self.w += [6, mode, color, size, msg] + t(expr) + t(ans)

    def save(self, name):
        with open(name, 'w', newline='\n') as f:
            f.write('\n'.join('%X' % v for v in self.w + [0]) + '\n')
        print(f"{name}: {self.t} 個影格 ({self.t / FPS:.0f} 秒)")


def calc(p):
    """10 / 3 = 3.33，再用答案乘 3"""
    p.stay(.4)
    p.bottom(0)                                             # 模式 -> 算術
    p.check(1)
    p.digit(1); p.check(1, '1')
    p.digit(0); p.check(1, '10')
    p.key('calc', '/'); p.check(1, '10/')
    p.digit(3); p.check(1, '10/3')
    p.key('calc', '='); p.check(1, '10/3', '=3.33')
    p.key('calc', '*'); p.check(1, '3.33*')
    p.digit(3); p.key('calc', '='); p.check(1, '3.33*3', '=9.99')


def fast(p):
    """寫完不等辨識，提筆後直接去選符號"""
    p.button(3); p.stay(.3)
    p.digit(7, after=0); p.key('calc', '+'); p.check(1, '7+')
    p.digit(5, after=0); p.key('calc', '='); p.check(1, '7+5', '=12')
    p.key('calc', '-'); p.digit(3, after=0); p.key('calc', '='); p.check(1, '12-3', '=9')


def rest(p):
    """每次寫字前先在畫布下方停頓 (不小心下筆)，再移到起筆點: 移動時多出來的線要自動消失"""
    p.button(3); p.stay(.3)
    s = ''
    for d in (7, 4, 2, 0):
        a = p.p                                             # 停頓的位置要離上一個字的終點遠一點，才會不小心下筆
        while np.abs(a - p.p).max() < 80: a = np.array([p.g.uniform(180, 460), p.g.uniform(340, 375)])
        p.go(*a); p.stay(.8); p.w += [9, 0x20, 0x20]
        p.digit(d); s += str(d); p.check(1, s)


def lead(p):
    """寫字前先在起筆點的左邊、右邊或斜上方停頓 (不小心下筆)，再移過去寫: 多出來的線會留著，但不能影響辨識"""
    p.button(3); p.stay(.3)
    p.react, s = 0, ''
    for d, via in ((3, (-75, 0)), (8, (70, -8)), (2, (80, 6)), (9, (-80, 8)), (7, (-60, -10))):
        p.digit(d, wait=.15, via=via); s += str(d); p.check(1, s)


def edge(p):
    """容易斷掉的筆劃: 第二筆就從旁邊開始、第一筆是往上斜的橫線、稍微超出畫布上緣或下緣"""
    path = lambda c, step=9: T.resample(T.smooth(np.array(c, float), 200), int(np.hypot(*np.diff(T.smooth(np.array(c, float), 200), axis=0).T).sum() / step))
    body = lambda x, y: path([(x, y), (x - 6, y + 32), (x + 20, y + 26), (x + 40, y + 46), (x + 30, y + 72), (x, y + 76), (x - 14, y + 68)])
    p.strokes([path([(60, 190), (160, 204), (260, 190)])]); p.w += [8, 1, 600]             # 塗鴉: 中間一段在畫布下緣外面，後半段還在
    p.strokes([path([(300, 185), (180, 206), (60, 185)], 4)]); p.check(0); p.w += [8, 1, 1100]    # 畫得很慢，在下排按鈕上緣經過 1 秒以上也不會斷，也不會選到按鈕
    p.button(3); p.stay(.3); p.check(1)
    p.strokes([path([(204, 72), (152, 76)]), body(162, 82)], wait=1.2); p.stay(2.1); p.check(1, '5')   # 第二筆的起點離前一筆的終點 10 點
    p.strokes([path([(146, 88), (196, 70)]), body(152, 90)]); p.stay(2.1); p.check(1, '55')   # 斜橫線不能當成移動路徑丟掉
    p.strokes([path([(160, 62), (160, 206)], 12)]); p.stay(2.1); p.check(1, '551')
    p.strokes([path([(116, 46), (158, 36), (202, 46)]).tolist() + path([(202, 46), (166, 100), (150, 160)]).tolist()[1:]]); p.stay(2.1); p.check(1, '5517')
    p.w += [9, 0x40, 0]; p.stay(2.2); p.w += [9, 0x40, 0x40]                             # 停在原地太久: 提示先移開
    p.go(p.p[0] + 40, p.p[1]); p.stay(.2); p.w += [9, 0x40, 0]


def btn(p):
    """按 BTN0 下筆: 使用者自己決定要畫，往上的直線、很快就移進工具列的線都要留著"""
    p.go(320, 260); p.button(0); p.w += [9, 0x20, 0x20]; p.go(320, 60, 25); p.stay(.45); p.w += [9, 0x20, 0, 8, 1, 200]    # 塗鴉: 0.6 秒內就移進工具列
    p.button(3); p.stay(.3)
    p.go(300, 360); p.button(0); p.go(306, 130, 25); p.stay(3); p.check(1, '1')            # 算術: 由下往上寫「1」，停住等自動提筆
    p.go(420, 360); p.button(0); p.go(424, 130, 25); p.button(0); p.stay(2.1); p.check(1, '11')    # 再按一次 BTN0 提筆


def edit(p):
    """小數、退格、除以 0、板上按鍵、清除、按鈕下筆"""
    p.button(3); p.stay(.3); p.check(1)                      # BTN3 切換到算術
    p.digit(7); p.key('calc', '.'); p.check(1, '7.')
    p.digit(5); p.check(1, '7.5')
    p.key('calc', '-'); p.digit(2); p.check(1, '7.5-2')
    p.go(320, 300); p.button(1); p.stay(.3); p.check(1, '7.5-')   # BTN1 = 退格
    p.key('calc', '/'); p.digit(0); p.key('calc', '='); p.check(1, '7.5/0', msg=4)
    p.key('calc', '<'); p.check(1, '7.5/')
    p.go(320, 300); p.button(2); p.stay(.3); p.check(1)      # BTN2 = 清除
    p.sw(1); p.stay(.3)                                      # SW0: 按住 BTN0 才畫 (這裡沒有按，停著也不會下筆)
    p.go(300, 200); p.stay(1.5); p.w += [9, 0x20, 0]
    p.sw(0)


def doodle(p):
    """換顏色與粗細、畫圖、橡皮擦、遮住筆尖、清除、存圖"""
    a = np.linspace(0, 2 * np.pi, 26)
    p.w += [9, 0x1F, 0x01]                                   # 還沒看到色筆，筆色 = 紅
    p.stay(.4); p.w += [9, 0x10, 0x10]
    p.key('doodle', 'G'); p.check(0, color=3); p.w += [9, 0x0F, 0x04]
    p.key('doodle', 'thick'); p.check(0, color=3, size=2)
    p.strokes([np.stack([160 + 45 * np.cos(a), 120 + 45 * np.sin(a)], 1)])
    p.stay(.2); p.w += [8, 4, 2000, 8, 1, 0]
    p.key('doodle', 'B'); p.key('doodle', 'thin')
    p.strokes([[(30 + 13 * k, 90 + 6 * (k % 2)) for k in range(20)]]); p.check(0, color=4, size=0)
    p.w += [8, 5, 500]
    p.go(320, 300); p.button(1); p.go(260, 320); p.check(0, color=4, size=1)     # BTN1 = 換粗細
    p.go(200, 330); p.stay(.9); p.w += [9, 0x20, 0x20]       # 停一下 -> 已下筆
    p.hide(.4); p.w += [9, 0x30, 0, 10, 0]                   # 遮住筆尖 -> 提筆
    p.go(500, 330); p.stay(.9); p.w += [9, 0x20, 0x20]       # 停一下 -> 不小心下筆，接著直接移去選橡皮擦
    p.key('doodle', 'E'); p.check(0, color=7, size=1); p.w += [9, 0x0F, 0x08, 10, 1]      # 路過的那一筆不會留下
    p.strokes([[(18 + 13 * k, 93) for k in range(22)], [(88, 165), (100, 165), (112, 165)]]); p.stay(.2); p.w += [8, 5, 0]    # 藍線擦乾淨


def colors(p):
    """七種顏色各畫一條線，三種粗細，最後用下排的「清除」清空"""
    n = [0] * 8
    for i, (c, s) in enumerate(zip('ROYGBPK', ('thin', 'mid', 'thick', 'mid', 'thin', 'thick', 'mid'))):
        p.key('doodle', c); p.key('doodle', s); p.check(0, color=i, size=('thin', 'mid', 'thick').index(s)); p.w += [9, 0x0F, i + 1]
        p.strokes([[(60 + 12 * k, 56 + 20 * i) for k in range(17)]])
        n[i + 1] = {'thin': 500, 'mid': 900, 'thick': 1600}[s]
        for j in range(1, 8):
            p.w += [8, j, n[j]]                              # 前面畫的都還在，還沒畫的顏色沒有出現
    p.go(600, 440); p.stay(1.5); p.check(0, color=6, size=1); p.w += [8, 7, 900]       # 右下角是提示，不是按鈕
    p.key('doodle', 'C')
    for j in range(1, 8):
        p.w += [8, j, 0]


def undo(p):
    """復原: 收回最後一筆 (包含橡皮擦)，只能收回一筆；換模式後就不能收回"""
    line = lambda x, y, n=8: [[(x + 10 * k, y + 2 * k) for k in range(n)]]
    p.key('doodle', 'G'); p.strokes(line(60, 80)); p.w += [8, 4, 150, 10, 0]
    p.key('doodle', 'B'); p.strokes(line(60, 130)); p.w += [8, 5, 150]
    p.bottom(2, .9); p.w += [8, 5, 0, 10, 1]                 # 藍線收回，綠線還在
    p.go(260, 440); p.bottom(2, .9); p.w += [10, 1]          # 再按一次沒有作用
    p.key('doodle', 'E'); p.strokes([[(48 + 11 * k, 78 + 2.2 * k) for k in range(10)]]); p.w += [8, 4, 0]      # 擦掉綠線
    p.bottom(2, .9); p.w += [10, 1]                          # 收回橡皮擦，綠線回來
    p.key('doodle', 'R'); p.strokes(line(180, 100)); p.w += [8, 1, 150, 10, 0]
    p.button(3); p.stay(.2); p.button(3)                     # 換到算術再換回來: 紅線已經併入畫布
    p.bottom(2, .9); p.w += [10, 1]


def save(p):
    """存圖: 傳送途中按清除不會有作用，收到的圖和畫布一樣；傳完再清除"""
    p.key('doodle', 'thick'); p.strokes([[(60 + 12 * k, 80 + 5 * k) for k in range(12)]])
    p.key('doodle', 'G'); p.strokes([[(200 - 12 * k, 80 + 5 * k) for k in range(12)]])
    p.key('doodle', 'O'); p.strokes([[(60 + 12 * k, 160) for k in range(5)]]); p.key('doodle', 'Y'); p.strokes([[(150 + 12 * k, 160) for k in range(5)]])
    p.key('doodle', 'B'); p.strokes([[(240 + 12 * k, 160) for k in range(5)]]); p.key('doodle', 'P'); p.strokes([[(240 + 12 * k, 120) for k in range(5)]])
    p.key('doodle', 'K'); p.strokes([[(240 + 12 * k, 80) for k in range(5)]])
    p.stay(.8); p.w += [x for c in range(1, 8) for x in (8, c, 300)] + [10, 0]           # 確定已經提筆、併入畫布
    p.bottom(1); p.button(2); p.w += [11, 0, 10, 1]
    p.go(600, 440); p.button(2); p.stay(.5); p.w += [x for c in range(1, 8) for x in (8, c, 0)]


def main():
    sys.stdout.reconfigure(encoding='utf-8')
    name, out = sys.argv[1], sys.argv[2]
    seed = int(sys.argv[3]) if len(sys.argv) > 3 else 1
    shake = int(sys.argv[4]) if len(sys.argv) > 4 else 0
    shots = int(sys.argv[5]) if len(sys.argv) > 5 else 0
    os.makedirs(out, exist_ok=True)
    p = Play(seed, shake, shots)
    {'calc': calc, 'fast': fast, 'rest': rest, 'lead': lead, 'edge': edge, 'btn': btn, 'edit': edit, 'doodle': doodle, 'colors': colors, 'undo': undo, 'save': save}[name](p)
    p.save(os.path.join(out, 'play.hex'))


if __name__ == '__main__':
    main()
