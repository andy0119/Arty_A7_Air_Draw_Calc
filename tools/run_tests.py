#!/usr/bin/env python3
"""
跑模擬測試 (Vivado 內建的 xsim)。

  python tools/run_tests.py                 # 全部
  python tools/run_tests.py calc ui_save    # 只跑指定的 (可以只寫開頭，例如 ui)
  python tools/run_tests.py -l              # 列出所有測試
  -j N  同時跑幾個 (預設 4)     -v  顯示完整輸出     -t S  每個測試最多幾秒 (預設 300)
  -d NAME  定義 Verilog 巨集 (ui 測試可以用 TRACE，在 result.log 列出每一格的狀態)

每個測試在 build/sim/<名稱>/ 裡執行，輸出記錄在該資料夾的 result.log。
找不到 Vivado 時，用環境變數 VIVADO 指定安裝資料夾 (裡面有 bin/xsim.bat 的那一層)。
"""
import argparse
import glob
import os
import shutil
import subprocess
import sys
import time
import zlib
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
DISPLAY = ['hdmi_phy', 'cam_fb', 'screen', 'clk_gen']           # 由 sim/stubs_display.v 取代
CAMERA = ['ov5640_ctrl', 'sccb_master']                         # 由 sim/stubs_camera.v 取代


def ui(play, seed=1, shake=0):
    return dict(tb='tb_ui', skip=DISPLAY + CAMERA, extra=['stubs_display', 'stubs_camera'], gen=['gen_play.py', play, '{d}', str(seed), str(shake)])


def rec(seed, *more):
    return dict(tb='tb_recog', only=['digit_recog', 'pen_draw', 'ink_mem'], gen=['gen_vectors.py', '{d}', '11', str(seed), *more])


def top(seed, sw):
    return dict(tb='tb_top', skip=['clk_gen'], extra=['stubs_clock'], gen=['gen_scene.py', '{d}', str(seed), str(sw)])


def camera(part):
    return dict(tb='tb_camera', skip=DISPLAY, extra=['stubs_display', 'ov5640_model'], files={'part.txt': str(part)})


def png_check(d):
    """把模擬中序列埠送出的資料交給 tools/receive.py，確認存成的 PNG 和傳出的畫布相同"""
    b = bytes(int(x, 16) for x in open(os.path.join(d, 'uart.hex')))
    with open(os.path.join(d, 'uart.bin'), 'wb') as f:
        f.write(b)
    for f in glob.glob(os.path.join(d, 'drawing_*.png')):
        os.remove(f)
    out = call([sys.executable, os.path.join(ROOT, 'tools', 'receive.py'), '--file', 'uart.bin', '--out', '.'], d, 60)
    png = glob.glob(os.path.join(d, 'drawing_*.png'))
    if len(png) != 1:
        return out + '\nFAIL receive.py'
    c = open(png[0], 'rb').read()
    rgb = zlib.decompress(c[c.index(b'IDAT') + 4:c.index(b'IEND') - 8])
    img = b[b.index(b'\x55\xaaIMC') + 5:]
    cv = [[img[(y * 320 + x) // 2] >> (4 - 4 * (x % 2)) & 7 for x in range(320)] for y in range(40, 200)]
    color = [(255, 255, 255), (230, 30, 30), (245, 125, 10), (250, 205, 0), (20, 160, 40), (40, 90, 230), (150, 50, 200), (0, 0, 0)]
    bad = 0
    for y in range(1, 159):                                     # 邊緣會磨平，所以只比對周圍一圈都同色的點
        for x in range(1, 319):
            p = (y * 4 + 1) * (1 + 1280 * 3) + 1 + (x * 4 + 1) * 3
            if len({cv[j][i] for j in (y - 1, y, y + 1) for i in (x - 1, x, x + 1)}) == 1:
                bad += any(abs(u - v) > 12 for u, v in zip(rgb[p:p + 3], color[cv[y][x]]))
    return out + (f'\nFAIL PNG: {bad} wrong pixels' if bad else '\nok   PNG matches the canvas')


TESTS = {
    'calc': (dict(tb='tb_calc', only=['calc_core', 'calc_ctrl']), '計算機: 按鍵操作、四則運算、進位、錯誤訊息'),
    'recog1': (rec(1), '數字辨識: 和 Python 模型逐位元比對'),
    'recog2': (rec(2), '同上，另一組筆跡'),
    'recog3': (rec(3, 'lead'), '同上，字的前面多一條移到起筆點的線'),
    'marker': (dict(tb='tb_marker', only=['marker_detect', 'bg_mask', 'blob_tracker']), '找色筆: 形狀、尺寸、忽略不動的背景'),
    'temp': (dict(tb='tb_temp', only=['chip_temp']), '晶片溫度換算'),
    'cam_init': (dict(tb='tb_cam_init', skip=DISPLAY, extra=['stubs_display']), '相機開機: 自動判斷接法、寫入設定、斷線重試'),
    'cam_map0': (camera(0), '相機模型接上整顆設計: 從上電到看見色筆'),
    'cam_again': (camera(1), '同上，隨時按下重新初始化都能恢復'),
    'cam_map1': (camera(2), '同上，上下兩排腳位對調'),
    'cam_power': (camera(3), '同上，相機瞬間斷電後自己恢復'),
    'cam_nack': (camera(4), '同上，相機偶爾或完全不回應時會重試，腳位不會對撞'),
    'cam_plug': (camera(5), '同上，開機後才插上相機'),
    'top': (top(1, 0), '整條路徑: 相機腳位 -> HDMI 腳位 (鏡像)'),
    'top_rot': (top(2, 6), '同上，畫面轉 180 度'),
    'top_setup': (top(3, 8), '同上，設定模式'),
    'ui_calc1': (ui('calc', 1), '空中操作: 10 / 3 = 3.33，再 * 3 = 9.99'),
    'ui_calc2': (ui('calc', 2), '同上，另一種筆跡'),
    'ui_calc3': (ui('calc', 3), '同上，另一種筆跡'),
    'ui_shake1': (ui('calc', 4, 1), '同上，手會抖、反應有快有慢'),
    'ui_shake2': (ui('calc', 6, 2), '同上，抖得更厲害'),
    'ui_fast': (ui('fast', 1, 1), '空中操作: 寫完不等辨識，直接去選符號'),
    'ui_rest1': (ui('rest', 1), '空中操作: 寫字前先停頓，移到起筆點的線自動消失'),
    'ui_rest2': (ui('rest', 2, 1), '同上，手會抖'),
    'ui_lead1': (ui('lead', 2), '空中操作: 在起筆點旁邊停頓再移過去，多出來的線不影響辨識'),
    'ui_lead2': (ui('lead', 3, 1), '同上，手會抖'),
    'ui_edge': (ui('edge'), '空中操作: 第二筆就在旁邊、斜橫線、筆劃稍微超出畫布'),
    'ui_btn': (ui('btn', 1, 1), '空中操作: 按 BTN0 下筆，線條不會自動丟掉'),
    'ui_edit': (ui('edit'), '空中操作: 小數點、退格、除以 0、清除'),
    'ui_doodle': (ui('doodle'), '空中操作: 選色、粗細、畫圖、橡皮擦、路過不留線'),
    'ui_colors': (ui('colors'), '空中操作: 七種顏色與三種粗細、清除'),
    'ui_undo': (ui('undo'), '空中操作: 復原最後一筆 (包含橡皮擦)'),
    'ui_save': (dict(ui('save'), post=png_check), '存圖: 傳出的圖和畫布相同、電腦端轉成 PNG，途中不能清除'),
}


def vivado():
    c = [os.environ['VIVADO']] if 'VIVADO' in os.environ else []
    c += sorted(glob.glob('C:/AMDDesignTools/*/Vivado') + glob.glob('C:/Xilinx/*/Vivado') + glob.glob('C:/Xilinx/Vivado/*'), reverse=True)
    for p in c:
        if os.path.exists(os.path.join(p, 'bin', 'xsim.bat')):
            return os.path.join(p, 'bin')
    sys.exit('找不到 Vivado，請設定環境變數 VIVADO')


def call(cmd, cwd, limit):
    """執行並回傳輸出；失敗時多一行 ERROR，逾時就停掉這個程序和它的子程序"""
    env = {**os.environ, 'PYTHONIOENCODING': 'utf-8'}
    p = subprocess.Popen(cmd, cwd=cwd, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, encoding='utf-8', errors='replace')
    try:
        out = p.communicate(timeout=limit)[0]
        return out + (f'\nERROR: {os.path.basename(cmd[0])} 結束代碼 {p.returncode}\n' if p.returncode else '')
    except subprocess.TimeoutExpired:
        subprocess.run(['taskkill', '/T', '/F', '/PID', str(p.pid)], capture_output=True)
        return p.communicate()[0] + f'\nTIMEOUT ({limit} s)\n'


def run(name, xbin, limit, define=()):
    t0, t = time.time(), TESTS[name][0]
    d = os.path.join(ROOT, 'build', 'sim', name)
    shutil.rmtree(d, ignore_errors=True)                                          # 不能用到上次留下來的測試資料
    os.makedirs(d, exist_ok=True)
    for f in glob.glob(os.path.join(ROOT, 'rtl', '*.mem')):
        shutil.copy(f, d)
    for f, s in t.get('files', {}).items():
        with open(os.path.join(d, f), 'w') as h:
            h.write(s)
    out = ''
    if 'gen' in t:
        out += call([sys.executable, os.path.join(ROOT, 'tools', t['gen'][0])] + [a.format(d=d) for a in t['gen'][1:]], d, limit)
    rtl = sorted(glob.glob(os.path.join(ROOT, 'rtl', '*.v')))
    base = lambda f: os.path.splitext(os.path.basename(f))[0]
    if 'only' in t:
        rtl = [f for f in rtl if base(f) in t['only']]
    rtl = [f for f in rtl if base(f) not in t.get('skip', [])]
    src = rtl + [os.path.join(ROOT, 'sim', s + '.v') for s in ['xilinx_stubs', *t.get('extra', []), t['tb']]]
    snap = f'{name}_{os.getpid()}'                                                # 每次用不同名稱，不受上次殘留的檔案影響
    inc = ['-i', os.path.join(ROOT, 'rtl'), '-i', os.path.join(ROOT, 'sim')]
    log = call([os.path.join(xbin, 'xvlog.bat'), '-sv', '-work', 'w_' + snap, *sum((['-d', x] for x in define), []), *inc, *src], d, limit)
    log += call([os.path.join(xbin, 'xelab.bat'), f'w_{snap}.{t["tb"]}', '-s', snap, '-O3', '--timescale', '1ns/1ps'], d, limit)
    out += '\n'.join(x for x in log.splitlines() if 'ERROR' in x or 'WARNING' in x) + '\n'
    if os.path.isdir(os.path.join(d, 'xsim.dir', snap)):
        out += call([os.path.join(xbin, 'xsim.bat'), snap, '-R'], d, limit)
        if 'post' in t:
            out += t['post'](d)
    out = '\n'.join(x for x in out.splitlines() if x.strip() and not x.startswith(('****', '#', 'INFO', 'run ', 'source ', 'exit', '  **', '    **', 'Time res')))
    shutil.rmtree(os.path.join(d, 'xsim.dir'), ignore_errors=True)
    with open(os.path.join(d, 'result.log'), 'w', encoding='utf-8') as f:
        f.write(out + '\n')
    ok = any(x.startswith('PASS') for x in out.splitlines()) and not any(x.startswith(('FAIL', 'TIMEOUT', 'ERROR')) or 'cannot be opened' in x for x in out.splitlines())
    return name, ok, time.time() - t0, out


def main():
    a = argparse.ArgumentParser(description='跑模擬測試')
    a.add_argument('names', nargs='*')
    a.add_argument('-j', type=int, default=4)
    a.add_argument('-t', type=int, default=300)
    a.add_argument('-d', action='append', default=[])
    a.add_argument('-l', action='store_true')
    a.add_argument('-v', action='store_true')
    a = a.parse_args()
    if a.l:
        for k, (_, s) in TESTS.items():
            print(f'  {k:10s} {s}')
        return
    names = [k for k in TESTS if not a.names or any(k.startswith(n) for n in a.names)]
    if not names:
        sys.exit('沒有符合的測試，用 -l 列出名稱')
    xbin, t0, bad = vivado(), time.time(), []
    with ThreadPoolExecutor(a.j) as ex:
        for f in [ex.submit(run, n, xbin, a.t, a.d) for n in names]:
            name, ok, dt, out = f.result()
            print(f'{"通過" if ok else "失敗"}  {name:10s} {dt:5.0f} 秒  {TESTS[name][1]}', flush=True)
            if not ok:
                bad.append(name)
            if a.v or not ok:
                print('\n'.join('      ' + x for x in out.splitlines()[-40:]), flush=True)
    print(f'{len(names) - len(bad)} / {len(names)} 通過，共 {time.time() - t0:.0f} 秒' + (f'；失敗: {" ".join(bad)}' if bad else ''))
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8')
    main()
