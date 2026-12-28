# 產生 HDMI 畫面用的 32x32 點陣字型
#   powershell -ExecutionPolicy Bypass -File tools/gen_glyphs.ps1
# 輸出: rtl/glyphs.mem     128 字 x 32 列，每列 32 bit，最高位 = 最左邊
#       rtl/glyph_ids.vh   每個字的編號 (Verilog 用名稱引用，加字時不必手動改編號)
# 半形字只用左半邊 16 點；編號 127 固定是空白
Add-Type -AssemblyName System.Drawing
$half = "0123456789+−×÷=.?"                     # 0..9 = 數字，之後依序 H_ADD H_SUB H_MUL H_DIV H_EQ H_DOT H_Q
$halfNames = "H_ADD","H_SUB","H_MUL","H_DIV","H_EQ","H_DOT","H_Q"
$full = [ordered]@{                              # 名稱 -> 字
    RED="紅"; GREEN="綠"; BLUE="藍"; YELLOW="黃"; XIANG="橡"; PI="皮"; QING="清"; CHU="除"; MO="模"; SHI="式"
    CUN="存"; TU="圖"; TUI="退"; GE="格"; TU2="塗"; YA="鴉"; SUAN="算"; SHU="術"; THIN="細"; MID="中"; THICK="粗"
    ZHUI="追"; ZONG="蹤"; MEN="門"; KAN="檻"; DUI="對"; JIAO="焦"; CHUAN="傳"; SONG="送"; TING="停"; YI="一"; XIA="下"
    TI="提"; BI="筆"; XUAN="選"; QU="取"; ZHAO="找"; BU="不"; DAO="到"; SE="色"; KANX="看"; DONG="懂"; QING2="請"
    CHONG="重"; XIE="寫"; AN="按"; ZHU="住"; NIU="鈕"; NENG="能"; YI3="以"; DA="答"; AN2="案"; TAI="太"; DA4="大"
    ZUI="最"; DUO="多"; WEI="位"; SHU4="數"; XIAO="小"; MEI="沒"; YOU="有"; XIANG4="相"; JI="機"; HUA="畫"; MIAN="面"; DENG="等"; BIAN="辨"; SHI2="識"; FU="復"; YUAN="原"
    YI2="移"; DONG2="動"; JIU="就"; HUI="會"
    QI3="起"; DIAN="點"; WEN="溫"; DU="度"; XIAN="先"; KAI="開"; ZAI="再"; ORANGE="橙"; PURPLE="紫"; BLACK="黑"
}
$out = New-Object System.Collections.Generic.List[string]
$ids = New-Object System.Collections.Generic.List[string]
$ids.Add("// 由 tools/gen_glyphs.ps1 產生，請勿手動修改")

function New-Canvas { $b = New-Object System.Drawing.Bitmap 32, 32; $g = [System.Drawing.Graphics]::FromImage($b); $g.Clear([System.Drawing.Color]::Black); return $b, $g }
function Save-Glyph($bmp, $g) {
    for ($y = 0; $y -lt 32; $y++) {
        [uint32]$v = 0
        for ($x = 0; $x -lt 32; $x++) { if ($bmp.GetPixel($x, $y).R -gt 120) { $v = $v -bor ([uint32]1 -shl (31 - $x)) } }
        $out.Add($v.ToString("X8"))
    }
    $g.Dispose(); $bmp.Dispose()
}
function Add-Text([string]$ch, [int]$w, [string]$font, [int]$px, [single]$tall = 1) {
    $bmp, $g = New-Canvas
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
    $f = New-Object System.Drawing.Font $font, $px, ([System.Drawing.FontStyle]::Bold), ([System.Drawing.GraphicsUnit]::Pixel)
    $sf = New-Object System.Drawing.StringFormat ([System.Drawing.StringFormat]::GenericTypographic)
    $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
    # 不可有 LineLimit: 正黑體行高大於 32，會整行不畫
    $sf.FormatFlags = [System.Drawing.StringFormatFlags]::NoClip -bor [System.Drawing.StringFormatFlags]::NoWrap
    if ($tall -ne 1) { $g.TranslateTransform(0, 16); $g.ScaleTransform(1, $tall); $g.TranslateTransform(0, -16) }
    $g.DrawString($ch, $f, [System.Drawing.Brushes]::White, (New-Object System.Drawing.RectangleF 0, 0, $w, 33), $sf)
    Save-Glyph $bmp $g
}
# 工具列的大運算符號: 直接畫，比字型清楚
function Add-Op([string]$op) {
    $bmp, $g = New-Canvas
    $w = [System.Drawing.Brushes]::White
    switch ($op) {
        "ADD" { $g.FillRectangle($w, 4, 13, 24, 6); $g.FillRectangle($w, 13, 4, 6, 24) }
        "SUB" { $g.FillRectangle($w, 4, 13, 24, 6) }
        "MUL" { $g.SmoothingMode = 'AntiAlias'; $p = New-Object System.Drawing.Pen ([System.Drawing.Color]::White), 6.5
                $g.DrawLine($p, 6, 6, 25, 25); $g.DrawLine($p, 25, 6, 6, 25) }
        "DIV" { $g.FillRectangle($w, 3, 13, 26, 6); $g.SmoothingMode = 'AntiAlias'
                $g.FillEllipse($w, 12, 2, 7.6, 7.6); $g.FillEllipse($w, 12, 22, 7.6, 7.6) }
        "DOT" { $g.SmoothingMode = 'AntiAlias'; $g.FillEllipse($w, 10.5, 16.5, 10.5, 10.5) }
        "EQ"  { $g.FillRectangle($w, 4, 8, 24, 6); $g.FillRectangle($w, 4, 18, 24, 6) }
    }
    Save-Glyph $bmp $g
}

$n = 0
foreach ($c in $half.ToCharArray()) {
    Add-Text ([string]$c) 16 "Consolas" 28 $(if ($n -lt 10 -or $c -eq "?") { 1.3 } else { 1 })      # 數字拉高，和中文字一樣大
    if ($n -ge 10) { $ids.Add("localparam [6:0] $($halfNames[$n - 10]) = 7'd$n;   // 半形 $c") }
    $n++
}
foreach ($op in "ADD","SUB","MUL","DIV","DOT","EQ") { Add-Op $op; $ids.Add("localparam [6:0] F_$op = 7'd$n;"); $n++ }
foreach ($k in $full.Keys) {
    Add-Text $full[$k] 32 "Microsoft JhengHei" 28
    $ids.Add("localparam [6:0] C_$k = 7'd$n;   // $($full[$k])"); $n++
}
if ($n -gt 127) { throw "字太多: $n" }
while ($out.Count -lt 4096) { $out.Add("00000000") }
$ids.Add("localparam [6:0] BLANK = 7'd127;")
$rtl = Join-Path $PSScriptRoot "..\rtl"
[System.IO.File]::WriteAllText((Join-Path $rtl "glyphs.mem"), ($out -join "`n") + "`n")
[System.IO.File]::WriteAllText((Join-Path $rtl "glyph_ids.vh"), ($ids -join "`n") + "`n")
"共 $n 字"
