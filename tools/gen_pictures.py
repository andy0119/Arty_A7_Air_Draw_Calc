#!/usr/bin/env python3
"""
產生說明文件用的 HDMI 模擬畫面 (docs/images/sim_*.png)。

  python tools/gen_pictures.py            # 全部
  python tools/gen_pictures.py doodle     # 只產生名稱符合的

相機畫面由 gen_scene.py 畫出，其餘 (找色筆、筆刷、平滑、工具列、文字) 都是 rtl/ 的電路用 xsim 跑出來的結果。
"""
import os
import re
import shutil
import sys
from concurrent.futures import ThreadPoolExecutor

import numpy as np

import gen_scene as S
import receive
import run_tests as R
import train_digits as T

ID = {m[0]: int(m[1]) for m in re.findall(r"\[6:0\] (\w+) = 7'd(\d+)", open(os.path.join(R.ROOT, 'rtl', 'glyph_ids.vh'), encoding='utf-8').read())}
HALF = {'+': 'H_ADD', '-': 'H_SUB', '*': 'H_MUL', '/': 'H_DIV', '=': 'H_EQ', '.': 'H_DOT'}
KEYS = ['mode', 'setup', 'color', 'size', 'pen', 'hold', 'cell', 'prog', 'has_ans', 'msg', 'empty', 'no_sig']
RED, ORANGE, YELLOW, GREEN, BLUE, PURPLE, BLACK, CALC = range(1, 9)     # CALC = 算術畫布


def line(p, step=8, curved=True):
    """控制點 -> 每隔 step 點取樣的筆劃"""
    p = np.array(p, float)
    q = T.smooth(p, 200) if curved else T.resample(p, 200)
    return np.rint(T.resample(q, max(3, int(np.hypot(*np.diff(q, axis=0).T).sum() / step)))).astype(int)


def ring(x, y, r, n=9, a0=0):
    a = a0 + np.linspace(0, 2 * np.pi, n)
    return line(np.stack([x + r * np.cos(a), y + r * np.sin(a)], 1), 5)


def drawing():
    """房子、草地、花、太陽、小鳥，最後一筆是還沒畫完的愛心"""
    t = np.linspace(0, 2 * np.pi, 15)
    heart = np.stack([236 + 24 * np.sin(t)**3, 84 - 1.5 * (13 * np.cos(t) - 5 * np.cos(2 * t) - 2 * np.cos(3 * t) - np.cos(4 * t))], 1)
    return [(BLUE, 2, line([(26, 128), (26, 184), (92, 184), (92, 128)], curved=False)), (BLUE, 2, line([(50, 184), (50, 156), (68, 156), (68, 184)], curved=False)),
            (RED, 2, line([(16, 132), (59, 96), (102, 132), (16, 132)], curved=False)),
            (GREEN, 2, line([(8, 192), (40, 188), (80, 193), (120, 189), (160, 193), (200, 189), (240, 193), (280, 188), (312, 192)])),
            (GREEN, 2, line([(268, 190), (266, 170), (268, 150)])), (PURPLE, 2, ring(268, 138, 13)), (ORANGE, 2, ring(268, 138, 5)),
            (GREEN, 2, line([(267, 176), (278, 166), (288, 166), (280, 176), (267, 178)])),
            (YELLOW, 4, ring(34, 66, 9)), *[(ORANGE, 2, line([(34 + 17 * np.cos(a), 66 + 17 * np.sin(a)), (34 + 23 * np.cos(a), 66 + 23 * np.sin(a))], 3, False)) for a in np.arange(8) * np.pi / 4],
            (BLACK, 2, line([(84, 66), (92, 58), (100, 66), (108, 58), (116, 66)], 3)), (BLACK, 1, line([(104, 84), (110, 78), (116, 84), (122, 78), (128, 84)], 3)),
            (RED, 2, line(heart[:13]))]


THREE = [(CALC, 5, line([(206, 70), (236, 60), (256, 76), (246, 96), (226, 104), (254, 112), (262, 136), (240, 156), (206, 148)]))]
SCENES = {                                              # 名稱: (筆尖位置 = None 表示在最後一筆的結尾, 狀態, 筆劃, 算式, 答案)
    'doodle': (None, dict(color=0, size=1, pen=1, cell=15), drawing(), '', ''),
    'calc_write': (None, dict(mode=1, pen=1, cell=15), THREE, '10/', ''),
    'calc_select': ((280, 46), dict(mode=1, cell=3, prog=74), [], '10', ''),
    'calc_result': ((440, 46), dict(mode=1, cell=5, has_ans=1), [], '10/3', '=3.33'),
    'setup': ((250, 200), dict(setup=1, cell=15), [], '', ''),
}


def text(s):
    return [2 * (int(c) if c.isdigit() else ID[HALF[c]]) for c in s] + [2 * ID['BLANK']] * (24 - len(s))


def make(name, xbin):
    tip, state, ink, expr, ans = SCENES[name]
    tip = tip or tuple(int(v) * 2 for v in ink[-1][2][-1])
    d = os.path.join(R.ROOT, 'build', 'sim', 'picture_' + name)
    os.makedirs(d, exist_ok=True)
    for f in ('glyphs.mem',):
        shutil.copy(os.path.join(R.ROOT, 'rtl', f), d)
    cam = S.rgb565(S.scene(np.random.default_rng(8), tip, 16, 'green', noise=1.5, clutter=5))
    words = {'cam': cam.ravel(), 'scene': [state.get(k, 0) for k in KEYS] + text(expr) + text(ans) + [int(bool(ink)), state.get('fresh', 0), state.get('lifted', 0), 0],
             'ink': [v for c, r, p in ink for a, b in zip(p[:-1], p[1:]) for v in ((2, 3, r, *a, *b) if c == CALC else (1, c, r, *a, *b))] + [0]}
    for k, w in words.items():
        with open(os.path.join(d, k + '.hex'), 'w', newline='\n') as f:
            f.write('\n'.join('%X' % int(v) for v in w) + '\n')
    p = lambda *a: os.path.join(R.ROOT, *a)
    snap = f'pic_{name}_{os.getpid()}'
    src = [p('rtl', f + '.v') for f in ('marker_detect', 'bg_mask', 'blob_tracker', 'cam_fb', 'pen_draw', 'ink_mem', 'ui_text', 'screen')]
    R.call([os.path.join(xbin, 'xvlog.bat'), '-sv', '-work', 'w_' + snap, '-i', p('rtl'), *src, p('sim', 'xilinx_stubs.v'), p('sim', 'tb_screen.v')], d, 200)
    log = R.call([os.path.join(xbin, 'xelab.bat'), f'w_{snap}.tb_screen', '-s', snap, '-O3', '--timescale', '1ns/1ps'], d, 200)
    log += R.call([os.path.join(xbin, 'xsim.bat'), snap, '-R'], d, 200)
    shutil.rmtree(os.path.join(d, 'xsim.dir'), ignore_errors=True)
    if 'PASS' not in log:
        return name + ' 失敗\n' + log[-1500:]
    b = open(os.path.join(d, 'frame.ppm'), 'rb').read()
    out = p('docs', 'images', f'sim_{name}.png')
    os.makedirs(os.path.dirname(out), exist_ok=True)
    receive.write_png(out, np.frombuffer(b[-640 * 480 * 3:], np.uint8).reshape(480, 640, 3))
    return '已產生 ' + os.path.relpath(out, R.ROOT)


def main():
    sys.stdout.reconfigure(encoding='utf-8')
    names = [k for k in SCENES if len(sys.argv) < 2 or any(a in k for a in sys.argv[1:])]
    xbin = R.vivado()
    with ThreadPoolExecutor(4) as ex:
        for r in ex.map(lambda n: make(n, xbin), names):
            print(r, flush=True)


if __name__ == '__main__':
    main()
