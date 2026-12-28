#!/usr/bin/env python3
"""
電腦端接收工具 (選用，板子不接電腦也能正常操作)

  pip install pyserial numpy
  python tools/receive.py COM4                # 塗鴉模式選「存圖」-> 存成 PNG
  python tools/receive.py --auto              # 自己找板子，拔掉再插回來會繼續接收 (tools/autostart.ps1 設定登入後自動執行)
  python tools/receive.py COM4 --label 7      # 算術模式一直寫 7 -> 收集成訓練樣本
  python tools/receive.py --file putty.log    # 轉換 PuTTY 存下的紀錄 (Logging 選 All session output)，不需要 pyserial

圖片存到 drawings/，樣本存到 samples/ (tools/train_digits.py 會自動拿來訓練)。
直接接收時要先關掉 PuTTY 等佔用序列埠的程式。
"""
import argparse
import os
import struct
import sys
import time
import zlib

import numpy as np

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
W, H = 320, 240
PALETTE = np.array([(255, 255, 255), (230, 30, 30), (245, 125, 10), (250, 205, 0),
                    (20, 160, 40), (40, 90, 230), (150, 50, 200), (0, 0, 0)], np.uint8)   # 空白 紅 橙 黃 綠 藍 紫 黑
OLD = np.array([0, 1, 4, 5])                                                  # 舊版只有 空白 紅 綠 藍


def write_png(path, rgb):
    """不需要額外套件的 PNG 寫檔"""
    h, w, _ = rgb.shape
    raw = b''.join(b'\0' + rgb[y].tobytes() for y in range(h))
    chunk = lambda t, d: struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d))
    with open(path, 'wb') as f:
        f.write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) +
                chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b''))


def decode_drawing(data):
    """畫布 (38400 bytes 每點 4 bit，或舊版的 19200 bytes 每點 2 bit) -> 640x1280x3 影像 (只留畫布區 y = 40..199，放大 4 倍並把鋸齒磨平)"""
    b = np.frombuffer(data, np.uint8)
    px = np.stack([b >> 4 & 7, b & 7], 1) if len(b) == 38400 else OLD[np.stack([(b >> s) & 3 for s in (6, 4, 2, 0)], 1)]
    px = px.reshape(H, W)[40:200]

    def smooth(m, axis):                                # 沿一個方向模糊 (1 4 6 4 1)，再線性內插放大 4 倍
        n = m.shape[axis]
        m = sum(k * m.take(np.arange(o, n + o).clip(0, n - 1), axis) for o, k in zip(range(-2, 3), (1, 4, 6, 4, 1))) / 16
        t = ((np.arange(4 * n) + .5) / 4 - .5).clip(0, n - 1)
        i = np.minimum(t.astype(int), n - 2)
        f = (t - i).reshape((-1, 1) if axis == 0 else (1, -1))
        return m.take(i, axis) * (1 - f) + m.take(i + 1, axis) * f

    w = np.stack([smooth(smooth((px == c).astype(float), 0), 1) for c in range(8)], 2) ** 6      # 每種顏色的比重
    return (w @ PALETTE.astype(float) / w.sum(2, keepdims=True)).round().astype(np.uint8)


def packets(read):
    """從位元組來源取出封包: ('IMC', 38400 bytes)、舊版的 ('IMG', 19200 bytes) 或 ('DIG', 401 bytes)"""
    buf = b''
    while True:
        c = read(1)
        if not c:
            return
        buf = (buf + c)[-5:]
        if buf[:2] == b'\x55\xaa' and buf[2:] in (b'IMC', b'IMG', b'DIG'):
            kind = buf[2:].decode()
            n = {'IMC': 38400, 'IMG': 19200, 'DIG': 401}[kind]
            data = b''
            while len(data) < n:
                c = read(n - len(data))
                if not c:
                    return
                data += c
            buf = b''
            yield kind, data


def save_drawing(out, data, count):
    os.makedirs(out, exist_ok=True)
    path = os.path.join(out, time.strftime('drawing_%Y%m%d_%H%M%S') + f'_{count}.png')
    write_png(path, decode_drawing(data))
    return os.path.abspath(path)


def auto(out):
    """一直等板子: 找到 Arty 的序列埠就接收，拔掉或被其他程式占用時每 2 秒再試。紀錄寫在 receive.log"""
    import serial
    from serial.tools import list_ports
    os.makedirs(out, exist_ok=True)

    def log(s):
        with open(os.path.join(out, 'receive.log'), 'a', encoding='utf-8') as f:
            f.write(time.strftime('%Y-%m-%d %H:%M:%S ') + s + '\n')
        if sys.stdout:
            print(s, flush=True)

    log('開始等待板子')
    count = 0
    while True:
        for p in [p.device for p in list_ports.comports() if (p.vid, p.pid) == (0x0403, 0x6010)]:      # Arty 上的 USB 晶片
            try:
                with serial.Serial(p, 921600) as port:
                    log(f'已連上 {p}')
                    for kind, data in packets(port.read):
                        if kind == 'DIG':
                            log(f'辨識結果 {data[0] & 15}' + (' (沒把握)' if data[0] & 128 else ''))
                        else:
                            count += 1
                            log('已儲存 ' + save_drawing(out, data, count))
                log(f'{p} 中斷')
            except serial.SerialException as e:
                if 'could not open' not in str(e):                       # 打不開 = 其他程式正在使用，安靜地再試
                    log(f'{p} 中斷')
        time.sleep(2)


def main():
    if sys.stdout:                                      # 用 pythonw 在背景執行時沒有輸出視窗
        sys.stdout.reconfigure(encoding='utf-8')
    ap = argparse.ArgumentParser(description="接收 FPGA 傳來的塗鴉與數字")
    ap.add_argument('port', nargs='?', help="序列埠，例如 COM4")
    ap.add_argument('--file', help="改成讀取存下來的資料檔")
    ap.add_argument('--out', default=os.path.join(ROOT, 'drawings'), help="圖片存放的資料夾")
    ap.add_argument('--label', type=int, choices=range(10), help="目前正在寫的數字 (收集樣本用)")
    ap.add_argument('--auto', action='store_true', help="自己找板子並一直接收")
    a = ap.parse_args()
    if a.auto:
        return auto(a.out)
    if a.file:
        src = open(a.file, 'rb')
    elif a.port:
        try:
            import serial
        except ImportError:
            sys.exit("缺少 pyserial，請先執行: pip install pyserial")
        try:
            src = serial.Serial(a.port, 921600)
        except serial.SerialException as e:
            sys.exit(f"打不開 {a.port}，請確認編號正確、沒有其他程式 (PuTTY、自動接收等) 正在使用\n{e}")
        print("等待 FPGA 傳資料，按 Ctrl+C 結束")
    else:
        ap.error("請指定序列埠 (例如 COM4) 或 --file")
    xs, count = [], 0
    name = time.strftime('%Y%m%d_%H%M%S')
    with src as port:
        try:
            for kind, data in packets(port.read):
                if kind != 'DIG':
                    count += 1
                    print("已儲存", save_drawing(a.out, data, count))
                else:
                    img = np.frombuffer(data[1:], np.uint8).reshape(20, 20)
                    print('\n'.join(''.join(' .:*#'[min(4, (v + 3) // 4)] for v in r) for r in img))
                    print("辨識結果:", data[0] & 15, "(沒把握)" if data[0] & 128 else "")
                    if a.label is not None:
                        xs.append(img)
                        print(f"已收集 {len(xs)} 個 {a.label}")
        except KeyboardInterrupt:
            pass
    if a.file and not count and not xs:
        print("檔案裡沒有找到圖片")
    if xs:
        os.makedirs(os.path.join(ROOT, 'samples'), exist_ok=True)
        path = os.path.join(ROOT, 'samples', f'{a.label}_{name}.npz')
        np.savez_compressed(path, x=np.array(xs), y=np.full(len(xs), a.label))
        print("樣本存到", os.path.abspath(path))


if __name__ == '__main__':
    main()
