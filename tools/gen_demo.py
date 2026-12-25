#!/usr/bin/env python3
"""
產生操作示範動畫 docs/images/demo.gif: 塗鴉模式選紅色畫一個愛心，再換到算術模式算 10 / 3。

  python tools/gen_demo.py

1. sim/tb_ui.v 跑整段操作 (停留選取、下筆、筆刷、數字辨識、計算)，每秒存下 5 次畫面狀態
2. sim/tb_demo.v 用顯示電路把每個狀態轉成 HDMI 影格，相機畫面由 gen_scene.py 畫出
3. 合成 GIF，每張只存和前一張不同的部分；使用手冊的步驟圖 (gen_manual.py) 要用的影格另外存在 build/demo/
"""
import os
import shutil
import struct
import sys
import time
from concurrent.futures import ThreadPoolExecutor

import numpy as np

import gen_manual as M
import gen_pictures as G
import gen_play as P
import gen_scene as S
import receive
import run_tests as R

DIR = os.path.join(R.ROOT, 'build', 'sim', 'demo')
SHOTS = 3                                                       # 每 3 個相機影格存一張 (5 fps)
JOBS = 3


# ------------------------------------------------------------------ 操作
class Demo(P.Play):
    def __init__(self, *a):
        super().__init__(*a)
        self.tips = []

    def tick(self):
        n, tip = self.n, self.w[-2:]
        super().tick()
        if self.n > n:
            self.tips.append(tip)


def play():
    t = np.linspace(0, 2 * np.pi, 15)
    heart = np.stack([96 + 34 * np.sin(t)**3, 116 - 2.1 * (13 * np.cos(t) - 5 * np.cos(2 * t) - 2 * np.cos(3 * t) - np.cos(4 * t))], 1)
    a = np.radians(np.linspace(-80, -440, 13))
    p = Demo(5, 1, SHOTS)
    p.react, p.p = 0, np.array([60., 60.])
    p.stay(.4)
    p.key('doodle', 'R')
    p.strokes([G.line(heart, 9)])
    p.bottom(0, 1.3)
    p.strokes([G.line([(222, 66), (221, 100), (222, 140)], 9)]); p.stay(1.3)
    p.strokes([G.line(np.stack([226 + 27 * np.cos(a), 106 + 41 * np.sin(a)], 1), 9)]); p.stay(1.3)
    p.key('calc', '/')
    p.strokes([G.line(G.THREE[0][2][::3], 9)]); p.stay(1.3)
    p.key('calc', '='); p.check(1, '10/3', '=3.33')
    p.go(600, 300); p.stay(.6)
    return p


# ------------------------------------------------------------------ 狀態 -> HDMI 影格
def render(job):
    ids, tips, xbin = job
    d = f'{DIR}_{ids[0]}'
    shutil.rmtree(d, ignore_errors=True)
    os.makedirs(d)
    shutil.copy(os.path.join(R.ROOT, 'rtl', 'glyphs.mem'), d)
    for k in ids:
        cam = S.rgb565(S.scene(np.random.default_rng(8), tips[k], 16, 'green', noise=0, clutter=5))
        with open(os.path.join(d, f'cam_{k}.hex'), 'w', newline='\n') as f:
            f.write('\n'.join(map('%04x'.__mod__, cam.ravel().tolist())))
        for n in ('state', 'ink', 'cur'):
            shutil.move(os.path.join(DIR, f'{n}_{k}.hex'), d)
    with open(os.path.join(d, 'range.hex'), 'w') as f:
        f.write('%x\n%x\n' % (ids[0], ids[-1]))
    p, snap = lambda *a: os.path.join(R.ROOT, *a), f'demo_{ids[0]}_{os.getpid()}'
    src = [p('rtl', f + '.v') for f in ('cam_fb', 'ink_mem', 'screen')] + [p('sim', 'tb_demo.v')]
    log = R.call([os.path.join(xbin, 'xvlog.bat'), '-sv', '-work', 'w_' + snap, '-i', p('rtl'), *src], d, 200)
    log += R.call([os.path.join(xbin, 'xelab.bat'), f'w_{snap}.tb_demo', '-s', snap, '-O3', '--timescale', '1ns/1ps'], d, 200)
    log += R.call([os.path.join(xbin, 'xsim.bat'), snap, '-R'], d, 1200)
    if 'PASS' not in log:
        sys.exit(log[-1500:])
    out = [np.fromfile(os.path.join(d, f'out_{k}.rgb'), np.uint8).reshape(480, 640, 3) for k in ids]
    shutil.rmtree(d, ignore_errors=True)
    return out


# ------------------------------------------------------------------ GIF
def palette(frames, n):
    """依照實際用到的顏色選出 n 色 (每次把差異最大的一群切成兩半)，回傳調色盤與 RGB555 -> 色號的對照表"""
    s = np.concatenate([f[::2, ::2].reshape(-1, 3) for f in frames[::3]]).astype(int)
    key = (s >> 3) @ (1024, 32, 1)
    cnt = np.bincount(key, minlength=32768)
    u = np.flatnonzero(cnt)
    col = np.stack([np.bincount(key, s[:, c], 32768)[u] / cnt[u] for c in range(3)], 1)
    w = np.sqrt(cnt[u])                                         # 開根號: 面積小的顏色 (文字、筆跡) 也分得到
    var = lambda b: (w[b, None] * (col[b] - np.average(col[b], 0, w[b])) ** 2).sum(0)
    box = [np.arange(len(u))]
    v = [var(box[0])]
    while len(box) < n and max(x.max() for x in v) > 0:
        i = int(np.argmax([x.max() for x in v]))
        b, ax = box[i], int(np.argmax(v[i]))
        lo = col[b, ax] <= np.average(col[b, ax], 0, w[b])
        box[i:i + 1] = [b[lo], b[~lo]]
        v[i:i + 1] = [var(b[lo]), var(b[~lo])]
    pal = np.array([np.average(col[b], 0, w[b]) for b in box])
    k = np.arange(32768)
    c = np.stack([k >> 10, k >> 5 & 31, k & 31], 1) * 8 + 4
    lut = np.concatenate([((c[i:i + 4096, None] - pal[None]) ** 2).sum(2).argmin(1) for i in range(0, 32768, 4096)])
    return np.rint(pal).astype(np.uint8), lut.astype(np.uint8)


def lzw(data):
    out, acc, nb, tab, nxt, size, cur = bytearray(), 256, 9, {}, 258, 9, data[0]
    for c in data[1:]:
        k = cur << 8 | c
        if k in tab:
            cur = tab[k]
            continue
        acc |= cur << nb
        nb += size
        if nxt < 4096:
            size += nxt == 1 << size
            tab[k] = nxt
            nxt += 1
        else:                                                   # 字典滿了就清掉重來
            acc |= 256 << nb
            nb += 12
            tab, nxt, size = {}, 258, 9
        while nb >= 8:
            out.append(acc & 255)
            acc >>= 8
            nb -= 8
        cur = c
    acc |= cur << nb
    nb += size
    size += nxt == 1 << size and size < 12
    acc |= 257 << nb
    nb += size
    return bytes(out) + acc.to_bytes((nb + 7) // 8, 'little')


def write_gif(path, frames, delay, last):
    """delay / last: 每張與最後一張停留的時間 (1/100 秒)"""
    pal, lut = palette(frames, 255)                             # 色號 255 = 透明 (和前一張相同)
    h, w = frames[0].shape[:2]
    items, prev = [], None                                      # [位置, 影像, 時間]
    for f in frames:
        q = lut[(f.astype(int) >> 3) @ (1024, 32, 1)]
        if prev is None:
            items.append([0, 0, q, delay])
        else:
            d = q != prev
            ys, xs = np.flatnonzero(d.any(1)), np.flatnonzero(d.any(0))
            if len(ys) == 0:
                items[-1][3] += delay
                continue
            b = np.s_[ys[0]:ys[-1] + 1, xs[0]:xs[-1] + 1]
            items.append([int(xs[0]), int(ys[0]), np.where(d[b], q[b], 255).astype(np.uint8), delay])
        prev = q
    items[-1][3] += last
    with open(path, 'wb') as f:
        f.write(b'GIF89a' + struct.pack('<HHBBB', w, h, 0xF7, 0, 0) + pal.tobytes() + bytes(3 * (256 - len(pal))))
        f.write(b'\x21\xFF\x0BNETSCAPE2.0\x03\x01\x00\x00\x00')
        for x, y, q, t in items:
            c = lzw(q.tobytes())
            f.write(struct.pack('<BBBBHBB', 0x21, 0xF9, 4, 5, t, 255, 0) + struct.pack('<BHHHHBB', 0x2C, x, y, q.shape[1], q.shape[0], 0, 8))
            f.write(b''.join(bytes([len(c[i:i + 255])]) + c[i:i + 255] for i in range(0, len(c), 255)) + b'\0')
        f.write(b';')


def main():
    sys.stdout.reconfigure(encoding='utf-8')
    if sys.argv[1:2] == ['play']:                               # 由 run_tests 呼叫，產生操作劇本
        play().save(os.path.join(sys.argv[2], 'play.hex'))
        return
    t0, xbin = time.time(), R.vivado()
    R.TESTS['demo'] = (dict(R.ui('demo'), gen=['gen_demo.py', 'play', '{d}']), '')
    ok, out = R.run('demo', xbin, 300)[1::2]
    if not ok:
        sys.exit('操作模擬失敗\n' + out)
    tips = play().tips
    print(f'操作模擬完成，{len(tips)} 張，{time.time() - t0:.0f} 秒', flush=True)
    with ThreadPoolExecutor(JOBS) as ex:
        r = list(ex.map(render, [(c.tolist(), tips, xbin) for c in np.array_split(np.arange(len(tips)), JOBS)]))
    frames = sum(r, [])
    print(f'HDMI 影格完成，{time.time() - t0:.0f} 秒', flush=True)
    os.makedirs(os.path.join(R.ROOT, 'build', 'demo'), exist_ok=True)
    for k, _ in M.STEPS:
        receive.write_png(os.path.join(R.ROOT, 'build', 'demo', f'{k}.png'), frames[k])
    path = os.path.join(R.ROOT, 'docs', 'images', 'demo.gif')
    os.makedirs(os.path.dirname(path), exist_ok=True)
    write_gif(path, frames, 100 * SHOTS // P.FPS, 250)
    print(f'已產生 {os.path.relpath(path, R.ROOT)} ({os.path.getsize(path) / 1e6:.1f} MB)，共 {time.time() - t0:.0f} 秒')


if __name__ == '__main__':
    main()
