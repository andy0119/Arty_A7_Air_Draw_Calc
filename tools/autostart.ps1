# 設定登入 Windows 後自動在背景接收塗鴉 (tools/receive.py --auto)，並立刻開始
#   powershell -ExecutionPolicy Bypass -File tools/autostart.ps1            設定
#   powershell -ExecutionPolicy Bypass -File tools/autostart.ps1 -Remove    取消，並停止正在執行的
param([switch]$Remove)
$ErrorActionPreference = 'Stop'
$script = (Resolve-Path (Join-Path $PSScriptRoot 'receive.py')).Path
$link = Join-Path ([Environment]::GetFolderPath('Startup')) 'Arty Air Draw 自動存圖.lnk'
Get-CimInstance Win32_Process -Filter "Name = 'pythonw.exe'" |
    Where-Object { $_.CommandLine -like "*$script*--auto*" } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
if ($Remove) {
    if (Test-Path -LiteralPath $link) { Remove-Item -LiteralPath $link }
    'AUTOSTART_REMOVED'
    exit
}
$py = Join-Path (python -c "import sys, serial, numpy; print(sys.base_prefix if sys.prefix == sys.base_prefix else sys.prefix)") 'pythonw.exe'
if (-not (Test-Path -LiteralPath $py)) { throw "找不到 pythonw.exe，或還沒安裝套件: pip install pyserial numpy" }
$s = (New-Object -ComObject WScript.Shell).CreateShortcut($link)
$s.TargetPath = $py; $s.Arguments = "`"$script`" --auto"; $s.WorkingDirectory = Split-Path (Split-Path $script)
$s.Save()
Start-Process -FilePath $py -ArgumentList "`"$script`" --auto" -WorkingDirectory $s.WorkingDirectory
'AUTOSTART_OK'
