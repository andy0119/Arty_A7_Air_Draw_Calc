#!/usr/bin/env python3
"""
下載並讀取公開的手寫數字資料集 (給 tools/train_digits.py 用)，只需要 numpy。

  python tools/datasets.py            # 下載到 data/ (約 45 MB)，並列出內容

  mnist      手寫數字圖片 28x28，60000 + 10000 張          (Y. LeCun, C. Cortes, C. Burges)
  pendigits  44 人用筆寫的軌跡，30 人訓練、14 人測試       (E. Alpaydin, F. Alimoglu；UCI，CC BY 4.0)
  inair      用手在空中寫的軌跡 5000 筆，Kinect 錄製       (B. Alwaely, C. Abhayaratne；Univ. of Sheffield，CC BY 4.0)
  uji        60 人用筆寫的軌跡 1200 筆，40 人訓練、20 人測試 (D. Llorens 等；UCI，CC BY 4.0)

軌跡資料的格式是 [(數字, [筆畫, ...], 書寫者編號), ...]，每一筆是 (點數, 2) 的座標，y 向下。
不知道是誰寫的時候編號是 -1。
"""
import gzip
import hashlib
import io
import os
import struct
import sys
import urllib.request
import zipfile
import zlib

import numpy as np

DATA = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'data')
UCI = 'https://archive.ics.uci.edu/ml/machine-learning-databases/'
FILES = {       # 檔名: (網址, MD5)
    'mnist/train-images-idx3-ubyte.gz': ('https://ossci-datasets.s3.amazonaws.com/mnist/train-images-idx3-ubyte.gz', 'f68b3c2dcbeaaa9fbdd348bbdeb94873'),
    'mnist/train-labels-idx1-ubyte.gz': ('https://ossci-datasets.s3.amazonaws.com/mnist/train-labels-idx1-ubyte.gz', 'd53e105ee54ea40749a09fcbcd1e9432'),
    'mnist/t10k-images-idx3-ubyte.gz': ('https://ossci-datasets.s3.amazonaws.com/mnist/t10k-images-idx3-ubyte.gz', '9fb629c4189551a2d022fa330f9573f3'),
    'mnist/t10k-labels-idx1-ubyte.gz': ('https://ossci-datasets.s3.amazonaws.com/mnist/t10k-labels-idx1-ubyte.gz', 'ec29112dd5afa0611ce80d1b7f02629c'),
    'pendigits/pendigits-orig.tra.Z': (UCI + 'pendigits/pendigits-orig.tra.Z', '3b787bf0b7d176bf5fb5cc426928723b'),
    'pendigits/pendigits-orig.tes.Z': (UCI + 'pendigits/pendigits-orig.tes.Z', 'c6f04c5ebf111a4d90a99dd2d29e7397'),
    'sheffield/InAirNumberShapeDataset.zip': ('https://ndownloader.figshare.com/files/13651310', '700a119d7e67e0677f8eab94a798e084'),
    'uji/ujipenchars2.txt': (UCI + 'uji-penchars/version2/ujipenchars2.txt', '28d884529d6c70e39b1bd12a86d8f45a'),
}


def read(name, download=False):
    """讀出檔案內容；內容和 MD5 不符就當作沒有下載"""
    path, (url, md5) = os.path.join(DATA, *name.split('/')), FILES[name]
    if os.path.exists(path):
        with open(path, 'rb') as f:
            b = f.read()
        if md5 in (None, hashlib.md5(b).hexdigest()):
            return b
    if not download:
        sys.exit(f'缺少 data/{name}，請先執行: python tools/datasets.py')
    print('下載', url, flush=True)
    with urllib.request.urlopen(url, timeout=120) as r:
        b = r.read()
    if md5 not in (None, hashlib.md5(b).hexdigest()):
        sys.exit(f'{url} 的內容和預期不同，可能下載不完整，請再試一次')
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'wb') as f:
        f.write(b)
    return b


# ------------------------------------------------------------------ 檔案格式
def unlzw(b):
    """解開 Unix compress (.Z)"""
    assert b[:2] == b'\x1f\x9d' and b[2] & 128, '不是 .Z 檔'
    top, n, pos, base = b[2] & 31, 9, 24, 24                    # 碼長、目前位元位置、這一段的起點
    tab, out, old, end = [bytes([i]) for i in range(256)] + [b''], [], b'', len(b) * 8
    while pos + n <= end:
        c = (int.from_bytes(b[pos >> 3:(pos >> 3) + 3], 'little') >> (pos & 7)) & ((1 << n) - 1)
        pos += n
        if c == 256:                                            # 清除字典；換碼長時要跳到 8 個碼一組的邊界
            pos = base = base - (base - pos) // (8 * n) * 8 * n
            del tab[257:]
            n, old = 9, b''
            continue
        s = tab[c] if c < len(tab) else old + old[:1]
        out.append(s)
        if old and len(tab) < 1 << top:
            tab.append(old + s[:1])
            if len(tab) == 1 << n and n < top:
                pos = base = base - (base - pos) // (8 * n) * 8 * n
                n += 1
        old = s
    return b''.join(out)


def matlab(b):
    """讀 MATLAB v5 檔裡的第一個數值矩陣"""
    types = {1: 'i1', 2: 'u1', 3: 'i2', 4: 'u2', 5: 'i4', 6: 'u4', 7: 'f4', 9: 'f8'}

    def element(b, p):
        t, n = struct.unpack_from('<II', b, p)
        if t >> 16:                                             # 4 bytes 以內的資料直接放在標頭裡
            return t & 0xFFFF, b[p + 4:p + 4 + (t >> 16)], p + 8
        return t, b[p + 8:p + 8 + n], p + 8 + (n + 7) // 8 * 8

    t, m, _ = element(b, 128)
    if t == 15:
        _, m, _ = element(zlib.decompress(m), 0)
    _, _, p = element(m, 0)
    _, dims, p = element(m, p)
    _, _, p = element(m, p)
    t, v, _ = element(m, p)
    return np.frombuffer(v, '<' + types[t]).reshape(np.frombuffer(dims, '<i4'), order='F').astype(float)


# ------------------------------------------------------------------ 資料集
def mnist(dl=False):
    """回傳 (訓練圖, 標籤, 測試圖, 標籤)"""
    f = lambda n, h: np.frombuffer(gzip.decompress(read('mnist/' + n, dl)), np.uint8, offset=h)
    return (f('train-images-idx3-ubyte.gz', 16).reshape(-1, 28, 28), f('train-labels-idx1-ubyte.gz', 8).astype(int),
            f('t10k-images-idx3-ubyte.gz', 16).reshape(-1, 28, 28), f('t10k-labels-idx1-ubyte.gz', 8).astype(int))


def pendigits(split, dl=False):
    """split = 'tra' (30 人) 或 'tes' (另外 14 人)"""
    out, cur = [], None
    for s in unlzw(read(f'pendigits/pendigits-orig.{split}.Z', dl)).decode('latin-1').splitlines():
        if s.startswith('.SEGMENT'):
            out.append([int(s.split('"')[1]), [], -1])
        elif s.startswith('.COMMENT') and out:                  # 數字 書寫者 流水號
            out[-1][2] = int(s.split()[2])
        elif s.startswith('.PEN_DOWN'):
            cur = []
            out[-1][1].append(cur)
        elif s.startswith('.'):
            cur = None
        elif cur is not None and s.strip():
            x, y = s.split()[:2]
            cur.append((float(x), -float(y)))
    return clean(out)


def inair(dl=False):
    """回傳 (訓練, 測試)；檔案按錄製順序排列，每個數字的前 60% 訓練、後 40% 測試"""
    z = zipfile.ZipFile(io.BytesIO(read('sheffield/InAirNumberShapeDataset.zip', dl)))
    x, y, d = (matlab(z.read(f'Numbers/Matlab/{n}.mat')) for n in ('X', 'Y', 'label'))
    tr, te = [], []
    for k in range(10):
        i = np.flatnonzero(d[:, 0] == k)
        for part, idx in ((tr, i[:len(i) * 6 // 10]), (te, i[len(i) * 6 // 10:])):
            for a, b in zip(x[idx], y[idx]):
                m = (a != 0) | (b != 0)                         # 後面補 0
                part.append((k, [np.stack([a[m], -b[m]], 1)], -1))
    return clean(tr), clean(te)


def uji(dl=False):
    """回傳 (訓練, 測試)，兩邊是不同的人"""
    out, cur, who = [], None, {}
    for s in read('uji/ujipenchars2.txt', dl).decode('latin-1').splitlines():
        w = s.split()
        if w and w[0] == 'WORD':
            cur = [] if w[1].isdigit() else None
            if cur is not None:
                out.append((int(w[1]), cur, who.setdefault(w[2][4:].split('-')[0], len(who))))
        elif w and w[0] == 'POINTS' and cur is not None:
            cur.append(np.array(w[3:], float).reshape(-1, 2))
    out = clean(out)
    return [a for a in out if a[2] % 3 != 2], [a for a in out if a[2] % 3 == 2]


def clean(data):
    """去掉重複的點與只有一點的筆畫"""
    out = []
    for d, st, who in data:
        st = [np.array(p, float) for p in st if len(p) > 1]
        st = [p[np.r_[True, np.any(np.diff(p, axis=0) != 0, 1)]] for p in st]
        st = [p for p in st if len(p) > 1]
        if st:
            out.append((d, st, who))
    return out


if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8')
    a = mnist(True)
    print(f'mnist      訓練 {len(a[1])}、測試 {len(a[3])} 張')
    a, b = pendigits('tra', True), pendigits('tes', True)
    n = lambda v: len({who for _, _, who in v})
    print(f'pendigits  訓練 {len(a)} 筆 ({n(a)} 人)、測試 {len(b)} 筆 ({n(b)} 人)')
    a, b = inair(True)
    print(f'inair      訓練 {len(a)}、測試 {len(b)} 筆')
    a, b = uji(True)
    print(f'uji        訓練 {len(a)} 筆 ({n(a)} 人)、測試 {len(b)} 筆 ({n(b)} 人)')
