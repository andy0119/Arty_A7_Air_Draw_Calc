#!/usr/bin/env python3
"""
閘級測試: 把合成後的電路 (Vivado 真正會放進 FPGA 的邏輯閘) 拿來模擬，和原始碼的結果比對。

  python tools/gate_test.py             # 合成 + 兩邊都模擬 + 比對 (很久，合成後的電路跑得慢)
  python tools/gate_test.py --keep      # 用上次合成的結果，只重跑模擬

情境寫在 sim/tb_gate.v: 相機腳位送入影像，在空中寫「7」，從 HDMI 腳位解碼開機後的第一張畫面。
兩邊的 HDMI 畫面要每個像素都相同，結果放在 build/gate/。
"""
import glob
import os
import shutil
import sys
import time
from concurrent.futures import ThreadPoolExecutor

import numpy as np

import run_tests as R
from gen_scene import rgb565, scene

OUT = os.path.join(R.ROOT, 'build', 'gate')
PATH = [(460, 110), (560, 110), (530, 170), (500, 230)]           # 「7」的轉折點 (畫面座標)
TCL = """set root {%s}
set_param general.maxThreads 4
read_verilog [glob $root/rtl/*.v]
read_mem     [glob $root/rtl/*.mem]
read_xdc     [list $root/constraints/arty_a7_100t.xdc]
synth_design -top top -part xc7a100tcsg324-1 -include_dirs [list $root/rtl] -generic MS_CYC=100
opt_design
write_verilog -force -mode funcsim netlist.v
puts SYNTH_OK
"""


def sim(name, src, define):
    d, t0 = os.path.join(OUT, name), time.time()
    shutil.rmtree(d, ignore_errors=True)
    os.makedirs(d)
    for f in glob.glob(os.path.join(R.ROOT, 'rtl', '*.mem')) + glob.glob(os.path.join(OUT, 'cam*.hex')):
        shutil.copy(f, d)
    xbin, tb, no_limit = R.vivado(), os.path.join(R.ROOT, 'sim', 'tb_gate.v'), 10**6
    inc = ['-i', os.path.join(R.ROOT, 'rtl')]
    out = R.call([os.path.join(xbin, 'xvlog.bat'), '-sv', *define, *inc, *src, tb], d, no_limit)
    out += R.call([os.path.join(xbin, 'xelab.bat'), '-L', 'unisims_ver', '-L', 'secureip', 'work.tb_gate', 'work.glbl', '-s', 'tb', '-O3', '--timescale', '1ns/1ps'], d, no_limit)
    out += R.call([os.path.join(xbin, 'xsim.bat'), 'tb', '-R'], d, no_limit)
    with open(os.path.join(d, 'result.log'), 'w', encoding='utf-8') as f:
        f.write(out)
    ok = any(x.startswith('PASS') for x in out.splitlines())
    print(f'{"通過" if ok else "失敗"}  {name}  {time.time() - t0:.0f} 秒', flush=True)
    print('\n'.join('      ' + x for x in out.splitlines() if x.startswith(('ok', 'FAIL', 'PASS', 'ERROR', '     '))), flush=True)
    return ok


def main():
    sys.stdout.reconfigure(encoding='utf-8')
    os.makedirs(OUT, exist_ok=True)
    if '--keep' not in sys.argv:
        with open(os.path.join(OUT, 'synth.tcl'), 'w', encoding='utf-8') as f:
            f.write(TCL % R.ROOT.replace('\\', '/'))
        log = R.call([os.path.join(R.vivado(), 'vivado.bat'), '-mode', 'batch', '-notrace', '-source', 'synth.tcl'], OUT, 10**6)
        if 'SYNTH_OK' not in log:
            sys.exit(log[-3000:])
    for k, (x, y) in enumerate(PATH):                              # 畫面像鏡子，所以相機的 x 要反過來
        with open(os.path.join(OUT, f'cam{k}.hex'), 'w') as f:
            f.write('\n'.join('%04x' % v for v in rgb565(scene(np.random.default_rng(5), (639 - x, y))).ravel()))
    glbl = os.path.join(os.path.dirname(R.vivado()), 'data', 'verilog', 'src', 'glbl.v')
    rtl = sorted(glob.glob(os.path.join(R.ROOT, 'rtl', '*.v')))
    with ThreadPoolExecutor(2) as ex:
        jobs = [ex.submit(sim, 'rtl', rtl + [glbl], []), ex.submit(sim, 'netlist', [os.path.join(OUT, 'netlist.v')], ['-d', 'NETLIST'])]
        ok = all([j.result() for j in jobs])
    a, b = (open(os.path.join(OUT, n, 'frame.ppm'), 'rb').read() if os.path.exists(os.path.join(OUT, n, 'frame.ppm')) else b'' for n in ('rtl', 'netlist'))
    same = len(a) > 900000 and a == b
    print('HDMI 畫面:', '每個像素都相同' if same else f'不同 ({sum(x != y for x, y in zip(a, b))} 個位元組)')
    sys.exit(0 if ok and same else 1)


if __name__ == '__main__':
    main()
