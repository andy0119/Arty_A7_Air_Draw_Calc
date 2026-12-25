#!/usr/bin/env python3
"""
產生使用手冊的圖 (docs/images/manual_*.png)。

  python tools/gen_manual.py            # 全部
  python tools/gen_manual.py board      # 只產生名稱符合的

圖用 SVG 畫，再用 Windows 內建的 Edge 轉成 PNG。畫面說明用的底圖是 docs/images/sim_*.png (先跑 gen_pictures.py)，
步驟圖用的是 gen_demo.py 存在 build/demo/ 的影格 (先跑 gen_demo.py)。
"""
import base64
import os
import subprocess
import sys

import numpy as np

import train_digits as T

ROOT = T.ROOT
IMG = os.path.join(ROOT, 'docs', 'images')
TMP = os.path.join(ROOT, 'build', 'manual')
EDGE = [r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe', r'C:\Program Files\Microsoft\Edge\Application\msedge.exe']
INK, SUB, LINE, BLUE, RED, PALE = '#1F2328', '#57606A', '#8C959F', '#0969DA', '#CF222E', '#F6F8FA'


class Fig:
    def __init__(self, w, h):
        self.w, self.h, self.s = w, h, []

    def add(self, s):
        self.s.append(s)

    def rect(self, x, y, w, h, fill='none', stroke='none', sw=2, r=0, more=''):
        self.add(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{fill}" stroke="{stroke}" stroke-width="{sw}" {more}/>')

    def circle(self, x, y, r, fill='none', stroke='none', sw=2, more=''):
        self.add(f'<circle cx="{x}" cy="{y}" r="{r}" fill="{fill}" stroke="{stroke}" stroke-width="{sw}" {more}/>')

    def path(self, d, stroke=LINE, sw=2, fill='none', more=''):
        self.add(f'<path d="{d}" stroke="{stroke}" stroke-width="{sw}" fill="{fill}" stroke-linecap="round" stroke-linejoin="round" {more}/>')

    def line(self, *p, stroke=LINE, sw=2, more=''):
        self.path('M' + ' L'.join(f'{x:.1f} {y:.1f}' for x, y in p), stroke, sw, more=more)

    def text(self, x, y, s, size=22, fill=INK, bold=False, at='start'):
        """s 可以有好幾行；(x, y) = 第一行的基準線"""
        for k, t in enumerate(s.split('\n')):
            self.add(f'<text x="{x}" y="{y + k * size * 1.4:.1f}" font-size="{size}" fill="{fill}" text-anchor="{at}" font-weight="{700 if bold else 400}">{t}</text>')

    def image(self, x, y, w, h, path, more=''):
        b = base64.b64encode(open(path, 'rb').read()).decode()
        self.add(f'<image x="{x}" y="{y}" width="{w}" height="{h}" href="data:image/png;base64,{b}" preserveAspectRatio="none" {more}/>')

    def arrow(self, *p, stroke=LINE, sw=3, head=11):
        self.line(*p, stroke=stroke, sw=sw)
        (x0, y0), (x, y) = p[-2:]
        a = np.arctan2(y - y0, x - x0)
        q = [(x + head * np.cos(a + t), y + head * np.sin(a + t)) for t in (2.6, -2.6)]
        self.path(f'M{q[0][0]:.1f} {q[0][1]:.1f} L{x:.1f} {y:.1f} L{q[1][0]:.1f} {q[1][1]:.1f}', stroke, sw)

    def save(self, name, scale=1.5):
        os.makedirs(TMP, exist_ok=True)
        page, out = os.path.join(TMP, name + '.html'), os.path.join(IMG, f'manual_{name}.png')
        with open(page, 'w', encoding='utf-8') as f:
            f.write(f'<!DOCTYPE html><meta charset="utf-8"><body style="margin:0;background:#fff"><svg xmlns="http://www.w3.org/2000/svg" width="{self.w}" height="{self.h}" '
                    f'viewBox="0 0 {self.w} {self.h}" style="display:block" font-family="Microsoft JhengHei, Noto Sans TC, sans-serif">' + '\n'.join(self.s) + '</svg>')
        edge = next((e for e in EDGE if os.path.exists(e)), None) or sys.exit('找不到 Edge')
        if os.path.exists(out):
            os.remove(out)
        subprocess.run([edge, '--headless=new', '--disable-gpu', '--no-first-run', '--hide-scrollbars', '--disable-extensions', '--user-data-dir=' + os.path.join(TMP, 'edge'),
                        f'--force-device-scale-factor={scale}', f'--window-size={self.w},{self.h}', '--screenshot=' + out, 'file:///' + page.replace('\\', '/').replace(' ', '%20')],
                       stdin=subprocess.DEVNULL, capture_output=True, timeout=100)
        if not os.path.exists(out):
            sys.exit(f'{name}: Edge 沒有產生圖片')
        print(f'已產生 {os.path.relpath(out, ROOT)} ({os.path.getsize(out) / 1e3:.0f} KB)', flush=True)


# ------------------------------------------------------------------ 接線圖 (零件位置依照實際的板子，比例是示意)
def board():
    f = Fig(1200, 960)
    bx, by, bw, bh = 235, 290, 760, 610
    f.rect(bx, by, bw, bh, '#FBFBFA', '#AFB8C1', 3, 10)
    # 兩個模組與線
    f.path('M543 0 L543 60', '#2D333B', 30)
    f.rect(507, 34, 72, 76, '#2D333B', r=6)
    f.rect(500, 104, 86, 40, '#B7BDC4', '#6E7781', 2, 4)
    f.rect(484, 132, 118, 158, '#1C2128', '#000', 2, 6)
    f.text(543, 196, 'PMOD', 21, '#fff', True, 'middle'); f.text(543, 224, 'HDMI', 21, '#fff', True, 'middle')
    f.rect(646, 60, 284, 230, '#1C2128', '#000', 2, 6)
    f.rect(757, 84, 62, 62, '#30363D', '#8C959F', 2, 8); f.circle(788, 115, 22, '#0D1117', '#6E7781', 4); f.circle(788, 115, 9, '#22406B')
    f.path('M775 146 L775 176 L801 176 L801 146', '#C08A2E', 2, '#D29922')
    f.text(788, 214, 'PMOD-CAMERA', 23, '#fff', True, 'middle'); f.text(788, 243, '鏡頭在這一面', 19, '#C9D1D9', False, 'middle')
    # Pmod 插座
    for n, x in (('JA', 319), ('JB', 488), ('JC', 651), ('JD', 808)):
        f.rect(x, by, 114, 54, '#30363D', r=3)
        f.text(x + 57, by + 35, n, 25, '#fff' if n != 'JA' else '#8C959F', True, 'middle')
    # 左上 PROG、右上 RESET 與跳線
    f.rect(256, 306, 34, 34, '#D0D7DE', '#8C959F', 2, 4); f.circle(273, 323, 10, '#B4545A'); f.text(273, 364, 'PROG', 15, SUB, False, 'middle')
    f.rect(944, 306, 34, 34, '#D0D7DE', '#8C959F', 2, 4); f.circle(961, 323, 10, RED); f.text(934, 364, 'RESET', 17, INK, True)
    f.rect(944, 388, 40, 18, '#1F6FEB', r=3); f.text(964, 430, 'JP1', 17, INK, True, 'middle')
    f.rect(944, 494, 40, 18, '#1F6FEB', r=3); f.text(964, 534, 'JP2', 15, SUB, False, 'middle')
    # 左邊: USB、網路、電源
    f.path('M0 446 L190 446', '#2D333B', 16); f.rect(150, 424, 58, 44, '#2D333B', r=6)
    f.rect(206, 430, 26, 32, '#B7BDC4', '#6E7781', 2, 2); f.rect(232, 422, 40, 48, '#D0D7DE', '#6E7781', 2, 3); f.text(280, 453, 'USB', 19, INK, True)
    f.rect(212, 538, 128, 122, '#D8DEE4', '#8C959F', 2, 4); f.text(276, 606, '網路孔', 17, SUB, False, 'middle')
    f.rect(222, 712, 116, 76, '#30363D', r=4); f.text(280, 757, '電源孔', 17, '#C9D1D9', False, 'middle')
    # FPGA
    f.add('<g transform="rotate(45 700 600)">'); f.rect(645, 545, 110, 110, '#2D333B', '#57606A', 3, 5); f.add('</g>')
    f.text(700, 608, 'FPGA', 24, '#fff', True, 'middle')
    # LED
    for k in range(4):
        x = 306 + k * 52
        f.rect(x - 9, 812, 18, 10, '#2DA44E', r=2); f.text(x, 806, f'LD{7 - k}', 15, INK, False, 'middle')
        f.rect(x - 9, 848, 18, 18, '#fff', '#8C959F', 2, 3); f.circle(x, 857, 5, ('#8250DF', '#0969DA', '#CF222E', '#2DA44E')[k]); f.text(x, 886, f'LD{3 - k}', 15, INK, False, 'middle')
    # 開關、按鍵
    for k in range(4):
        x = 538 + k * 58
        f.rect(x - 17, 772, 34, 96, '#24292F', r=4); f.rect(x - 11, 824, 22, 36, '#6E7781', r=3); f.text(x, 889, f'SW{3 - k}', 17, INK, True, 'middle')
        x = 788 + k * 56
        f.rect(x - 20, 812, 40, 40, '#D0D7DE', '#8C959F', 2, 4); f.circle(x, 832, 12, '#24292F'); f.text(x, 889, f'BTN{3 - k}', 15, INK, True, 'middle')
    # 說明
    f.text(330, 40, '① HDMI 模組插 JB', 25, BLUE, True, 'middle'); f.text(330, 72, 'HDMI 線接到螢幕', 20, SUB, False, 'middle')
    f.line((440, 50), (500, 50), stroke=BLUE, sw=2)
    f.text(1065, 92, '② 相機模組', 25, BLUE, True, 'middle'); f.text(1065, 126, '插 JC + JD', 25, BLUE, True, 'middle')
    f.line((985, 100), (934, 100), stroke=BLUE, sw=2)
    f.text(14, 352, '③ micro-USB', 25, BLUE, True); f.text(14, 384, '供電、燒錄、存圖', 20, SUB); f.line((100, 394), (100, 434), stroke=BLUE, sw=2)
    f.text(1012, 318, 'RESET', 21, INK, True); f.text(1012, 346, '按住半秒\n重新啟動', 19, SUB); f.line((984, 323), (1004, 316))
    f.text(1012, 422, 'JP1（MODE）', 21, INK, True); f.text(1012, 450, '插著才會從\nFlash 啟動', 19, SUB); f.line((988, 397), (1006, 412))
    f.path('M296 918 L296 928 L472 928 L472 918'); f.text(384, 953, '燈號', 21, INK, True, 'middle')
    f.path('M521 918 L521 928 L729 928 L729 918'); f.text(625, 953, '開關：往上撥 = 1', 21, INK, True, 'middle')
    f.path('M768 918 L768 928 L976 928 L976 918'); f.text(872, 953, '按鍵', 21, INK, True, 'middle')
    f.save('board')


# ------------------------------------------------------------------ 畫面說明: 工具列分組標示
X0, K = 150, 1.25                                               # 畫面左邊留 X0，放大 K 倍


def screen(name, top, bottom, side, right=150):
    """top / bottom: (第幾格開始, 到第幾格, 名稱, 小字)；side: (文字, 小字, 文字位置, 指到畫面上的點)"""
    Y0 = 92 if top else 12
    f = Fig(X0 + 800 + right, Y0 + 600 + (94 if bottom else 12))
    f.image(X0, Y0, 640 * K, 480 * K, os.path.join(IMG, f'sim_{name}.png'), 'style="image-rendering:pixelated"')
    f.rect(X0, Y0, 640 * K, 480 * K, stroke=LINE)
    side = [(t, s, (x, yy + Y0), p) for t, s, (x, yy), p in side]
    for a, b, t, s in top:
        x0, x1 = X0 + a * 80 * K + 6, X0 + b * 80 * K - 6
        f.path(f'M{x0} {Y0 - 8} L{x0} {Y0 - 18} L{x1} {Y0 - 18} L{x1} {Y0 - 8}', BLUE)
        f.text((x0 + x1) / 2, Y0 - (52 if s else 30), t, 22, INK, True, 'middle')
        f.text((x0 + x1) / 2, Y0 - 27, s, 18, SUB, False, 'middle')
    y = Y0 + 480 * K
    for a, b, t, s in bottom:
        x0, x1 = X0 + a * 80 * K + 6, X0 + b * 80 * K - 6
        f.path(f'M{x0} {y + 8} L{x0} {y + 18} L{x1} {y + 18} L{x1} {y + 8}', BLUE)
        f.text((x0 + x1) / 2, y + 46, t, 22, INK, True, 'middle')
        f.text((x0 + x1) / 2, y + 73, s, 18, SUB, False, 'middle')
    for t, s, (x, yy), (px, py) in side:
        px, py = X0 + px * K, Y0 + py * K
        left = x < X0
        f.text(x, yy, t, 22, INK, True); f.text(x, yy + 28, s, 18, SUB)
        x1 = X0 - 8 if left else X0 + 640 * K + 8
        f.line((x1, yy - 7), (px, py), stroke='#fff', sw=5); f.line((x1, yy - 7), (px, py), stroke=BLUE, sw=2.5); f.circle(px, py, 5, BLUE, '#fff', 2)
    return f


def doodle():
    screen('doodle', [(0, 3, '筆的顏色', ''), (3, 4, '橡皮擦', ''), (4, 7, '粗細', ''), (7, 8, '清空', '停 1 秒')],
           [(0, 1, '換模式', '停 1 秒'), (1, 2, '存圖', '傳到電腦'), (2, 3, '復原', '收回一筆'), (3.05, 8, '白字：目前的模式　黃字：現在該做什麼', '不知道下一步時，看黃色的提示就好')],
           [('白框', '目前選的', (30, 96), (4, 60)), ('畫布', '畫在這個\n範圍裡', (30, 316), (30, 300)), ('游標', '跟著筆尖\n移動', (970, 166), (468, 133))]).save('doodle', 2 / K)


def calc():
    screen('calc_write', [(0, 4, '加、減、乘、除', ''), (4, 5, '小數點', ''), (5, 6, '算答案', ''), (6, 7, '刪一個', ''), (7, 8, '全部清除', '停 1 秒')],
           [(0, 1, '換模式', '停 1 秒'), (3.05, 8, '白字：算式　　黃字：提示或答案', '寫好的數字和選好的符號會排在這裡')],
           [('畫布', '一次寫\n一個數字', (30, 316), (30, 300)), ('筆跡', '白色的線', (970, 166), (520, 150))]).save('calc', 2 / K)


def setup():
    screen('setup', [], [], [('洋紅色', '抓到的筆尖', (30, 196), (244, 206)), ('追蹤的顏色、門檻', '用 BTN0、BTN1、BTN2 調整', (970, 470), (478, 422)),
                             ('對焦、晶片溫度', '對焦的數字越大越清楚', (970, 562), (524, 458))], 262).save('setup', 2 / K)


# ------------------------------------------------------------------ 下筆流程
def cursor(f, x, y, k, inside='none', dot=0, color='#FF3838', bg=None):
    """和電路畫的游標一樣: 白圈，內外各有一圈黑邊。inside = 圈內的顏色，dot = 圈內圓點的半徑"""
    if bg:
        f.circle(x, y, 10 * k, bg)
    f.circle(x, y, 10 * k, inside)
    if dot:
        f.circle(x, y, dot * k, color)
    f.circle(x, y, 11 * k, stroke='#000', sw=2 * k); f.circle(x, y, 13.2 * k, stroke='#fff', sw=2.6 * k); f.circle(x, y, 15.2 * k, stroke='#000', sw=1.5 * k)


def pen():
    f, red, k = Fig(1200, 372), '#FF3838', 2.1
    bg = '#C9C2B8'
    names = [('空心', '還沒下筆'), ('顏色變大', '快要下筆，先別動'), ('實心', '移動就會畫線'), ('黑點變大', '快要提筆，先別動'), ('空心', '已提筆，可以移開')]
    w, gap = 172, 85
    xs = [i * (w + gap) for i in range(5)]
    for i, x in enumerate(xs):
        f.rect(x, 46, w, 200, bg, r=12)
        if i >= 2:
            f.path(f'M{x + 22} 206 C{x + 30} 120 {x + 60} 210 {x + w / 2} 146', red, 13)
        c = (x + w / 2, 146)
        if i == 1:
            cursor(f, *c, k, bg, 6, red, bg)
        elif i == 2:
            cursor(f, *c, k, red)
        elif i == 3:
            cursor(f, *c, k, red, 6, '#000')
        else:
            cursor(f, *c, k, bg, bg=bg)
        f.circle(x + 24, 46, 19, BLUE); f.text(x + 24, 54, str(i + 1), 22, '#fff', True, 'middle')
        f.text(x + w / 2, 284, names[i][0], 25, INK, True, 'middle'); f.text(x + w / 2, 316, names[i][1], 19, SUB, False, 'middle')
    for i, t in enumerate(('停住', '0.4 秒', '畫完停住', '0.7 秒')):
        x = xs[i] + w
        f.arrow((x + 10, 146), (x + gap - 10, 146), stroke=BLUE, sw=4, head=14); f.text(x + gap / 2, 126, t, 17, BLUE, True, 'middle')
    f.text(600, 358, '還不想下筆或提筆時，動一下就會重新計時', 19, SUB, False, 'middle')
    f.save('pen')


# ------------------------------------------------------------------ 建議的數字寫法
def shapes():
    """每個數字的筆劃 (單位 = 字高，y 向下)"""
    a, p, v = T.arc, T.pts, np.vstack
    line = lambda *q: T.resample(p(*q), 60)
    return {
        0: [T.smooth(a(.5, .5, .36, .5, -80, -440, 13), 80)],
        1: [line((.5, 0), (.5, 1))],
        2: [v([T.smooth(v([a(.48, .27, .38, .27, -170, 20, 7), p((.55, .68), (.28, .86), (.08, 1))]), 80), line((.08, 1), (.92, 1))])],
        3: [T.smooth(v([a(.45, .25, .38, .25, -150, 85, 7), a(.43, .73, .44, .27, -80, 150, 8)]), 80)],
        4: [line((.6, 0), (.05, .66), (.98, .66)), line((.7, .3), (.7, 1))],
        5: [v([line((.88, 0), (.2, 0), (.16, .44)), T.smooth(v([p((.16, .44)), a(.45, .69, .43, .31, -95, 150, 8)]), 80)])],
        6: [T.smooth(v([p((.75, 0), (.32, .25), (.1, .55)), a(.48, .72, .4, .28, 175, -170, 11)]), 80)],
        7: [line((.08, 0), (.92, 0), (.4, 1))],
        8: [T.smooth(v([a(.5, .24, .34, .24, -40, -270, 8), a(.5, .74, .42, .26, -90, 270, 11), a(.5, .24, .34, .24, 90, -45, 6)]), 100)],
        9: [T.smooth(v([a(.45, .28, .38, .28, -25, -365, 12), p((.83, .5), (.8, .75), (.72, 1))]), 80)],
    }


WAY = {0: [.17], 1: [.5], 2: [.24], 3: [.2], 4: [.22, .55], 5: [.07], 6: [.22], 7: [.25], 8: [.13], 9: [.2]}      # 箭頭畫在筆劃的哪裡


def digits():
    f, w, h = Fig(1200, 520), 224, 224
    for d, st in shapes().items():
        x0, y0 = 16 + (d % 5) * (w + 12), 16 + (d // 5) * (h + 12)
        f.rect(x0, y0, w, h, '#24292F', r=12)
        ox, oy, k = x0 + 48, y0 + 44, 132
        for n, s in enumerate(st):
            q = s * k + (ox, oy)
            f.line(*q, stroke='#fff', sw=17)
        for n, s in enumerate(st):
            q = T.resample(s, 200) * k + (ox, oy)
            m, n1 = int(WAY[d][n] * 200), int(34 / np.hypot(*np.diff(q, axis=0).T).sum() * 200)       # 箭頭長 34 點
            f.arrow(*q[m:m + n1 + 1:max(1, n1 // 4)], stroke=BLUE, sw=5, head=14)
            f.circle(*q[0].round(1), 13, '#2DA44E'); f.text(q[0][0], q[0][1] + 6.5, str(n + 1), 18, '#fff', True, 'middle')
    f.text(600, 506, '綠點 = 起筆的位置，藍色箭頭 = 方向。只有 4 要分兩筆，其他都可以一筆寫完', 20, SUB, False, 'middle')
    f.save('digits')


# ------------------------------------------------------------------ 算 10 / 3 的步驟
STEPS = [(38, '停在起筆點，游標變實心'), (44, '由上往下寫 1'), (56, '停住約 2 秒，1 排進算式'), (83, '寫好 0 之後，停在 ÷ 上'), (99, '寫 3，等它排進算式'), (118, '停在 ＝ 上，答案就出現')]


def steps():
    w, h, g = 384, 288, 24
    f = Fig(3 * w + 2 * g, 2 * (h + 62) + 12)
    for i, (n, t) in enumerate(STEPS):
        x, y = (i % 3) * (w + g), (i // 3) * (h + 74)
        f.image(x, y, w, h, os.path.join(ROOT, 'build', 'demo', f'{n}.png'))
        f.circle(x + 20, y + h + 33, 17, BLUE); f.text(x + 20, y + h + 40, str(i + 1), 20, '#fff', True, 'middle'); f.text(x + 46, y + h + 41, t, 22, INK, True)
    f.save('steps')


FIGS = dict(board=board, doodle=doodle, calc=calc, setup=setup, pen=pen, digits=digits, steps=steps)


def main():
    sys.stdout.reconfigure(encoding='utf-8')
    for k, fn in FIGS.items():
        if len(sys.argv) < 2 or any(a in k for a in sys.argv[1:]):
            fn()


if __name__ == '__main__':
    main()
