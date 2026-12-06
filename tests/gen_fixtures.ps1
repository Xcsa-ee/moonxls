# 生成回归语料（F39/F40）：用 Excel COM 产出真实 .xls + 期望 JSON。
# 期望值来自本脚本写入的源数据（不是解析结果），因此与实现相互独立。
# 用法：pwsh -File tests/gen_fixtures.ps1
$ErrorActionPreference = "Stop"
$outDir = Join-Path $PSScriptRoot "fixtures"
if (-not (Test-Path $outDir)) { New-Item -ItemType Directory -Path $outDir | Out-Null }

$excel = New-Object -ComObject Excel.Application
$excel.Visible = $false
$excel.DisplayAlerts = $false
$excel.ScreenUpdating = $false

function Addr([int]$r, [int]$c) {
  $name = ""
  $n = $c
  while ($n -gt 0) {
    $rem = ($n - 1) % 26
    $name = [string][char](65 + $rem) + $name
    $n = [int][Math]::Floor(($n - 1) / 26)
  }
  return $name + $r
}
function CellAt($ws, [int]$r, [int]$c) { return $ws.Range((Addr $r $c)) }
function Set-Text($ws, [int]$r, [int]$c, [string]$s) {
  $a = CellAt $ws $r $c
  $a.NumberFormat = "@"
  $a.Value2 = $s
}
function Set-Num($ws, [int]$r, [int]$c, $v) { (CellAt $ws $r $c).Value2 = [double]$v }
function Set-Formula($ws, [int]$r, [int]$c, [string]$f) { (CellAt $ws $r $c).Formula = $f }
function Set-Date($ws, [int]$r, [int]$c, [datetime]$dt, [string]$fmt) {
  $a = CellAt $ws $r $c
  $a.NumberFormat = $fmt
  $a.Value2 = $dt
}

function New-Book([bool]$date1904) {
  $wb = $excel.Workbooks.Add()
  while ($wb.Worksheets.Count -gt 1) { $wb.Worksheets.Item($wb.Worksheets.Count).Delete() }
  $wb.Date1904 = $date1904
  return $wb
}
function Fmt-Date($dt) {
  if ($dt.Hour -eq 0 -and $dt.Minute -eq 0 -and $dt.Second -eq 0) { return $dt.ToString("yyyy-MM-dd") }
  return $dt.ToString("yyyy-MM-dd HH:mm:ss")
}
function Canon-Date($ws, [int]$r, [int]$c, [double]$v, [string]$fmt) {
  $a = CellAt $ws $r $c
  $a.NumberFormat = "yyyy-mm-dd hh:mm:ss"
  $a.Value2 = [double]$v
  $t = ([string]$a.Text).Trim()
  if ($t.EndsWith(" 00:00:00")) { $t = $t.Substring(0, $t.Length - 9) }
  $a.NumberFormat = $fmt
  return $t
}
function Add-Cell($se, [int]$r, [int]$c, [string]$type, $value) {
  $se.cells += [ordered]@{ r = $r; c = $c; type = $type; value = $value }
}
# SaveAs writes the current Windows account name into the WRITEACCESS record (0x005C):
# payload = cch(2) + grbit(1) + user name. Rewrite it in place with a neutral placeholder
# so regenerating the corpus never re-introduces the account name.
#
# 注意 WRITEACCESS 在 CFB 容器的 Workbook 流里，不能拿整个 .xls 文件当 BIFF 记录序列扫：
# 文件头是 CFB 签名，按记录步进会落到压缩数据里，既擦不到名字，又会写坏记录边界
# （曾经把一条记录写成 type=0x6F00 len=28160，解析器直接 F10 报错）。所以这里先解析容器，
# 找到 Workbook/Book 流，再按 BIFF 记录走位，最后照流偏移回算文件偏移、只改名字那几个字节。
function Get-U16([byte[]]$b, [int]$o) {
  return ([int]$b[$o]) -bor ([int]$b[$o + 1] -shl 8)
}
function Get-U32([byte[]]$b, [int]$o) {
  return [long]$b[$o] -bor ([long]$b[$o + 1] -shl 8) -bor ([long]$b[$o + 2] -shl 16) -bor ([long]$b[$o + 3] -shl 24)
}
function Get-Chain([long]$start, $table) {
  $out = New-Object System.Collections.Generic.List[long]
  $s = $start
  while ($s -lt 4294967290 -and $out.Count -lt 200000) { $out.Add($s); $s = $table[[int]$s] }
  return , $out
}
function Get-ChainBytes([byte[]]$b, [long]$start, $table, [int]$ssz) {
  $ms = New-Object System.IO.MemoryStream
  # 先落到变量再 foreach：Get-Chain 用 `, $list` 返回，直接 foreach 只会拿到 list 本身
  $chain = Get-Chain $start $table
  foreach ($s in $chain) { $ms.Write($b, [int](512 + $s * $ssz), $ssz) }
  return , $ms.ToArray()
}
function Scrub-UserName([string]$path) {
  $bytes = [System.IO.File]::ReadAllBytes($path)
  if ($bytes.Length -lt 512 -or $bytes[0] -ne 0xD0 -or $bytes[1] -ne 0xCF -or $bytes[2] -ne 0x11 -or $bytes[3] -ne 0xE0) {
    throw "not a CFB file: $path"
  }
  $ssz = [int][Math]::Pow(2, (Get-U16 $bytes 0x1E))
  $mssz = [int][Math]::Pow(2, (Get-U16 $bytes 0x20))
  $dirStart = Get-U32 $bytes 0x30
  $miniCut = Get-U32 $bytes 0x38
  $minifatStart = Get-U32 $bytes 0x3C
  $difatStart = Get-U32 $bytes 0x44

  # FAT 扇区列表：头部 109 项，超出部分沿 DIFAT 链
  $fatSects = New-Object System.Collections.Generic.List[long]
  for ($k = 0; $k -lt 109; $k++) {
    $v = Get-U32 $bytes (0x4C + $k * 4)
    if ($v -ge 4294967290) { break }
    $fatSects.Add($v)
  }
  $d = $difatStart
  $guard = 0
  while ($d -lt 4294967290 -and $guard -lt 4096) {
    $base = [int](512 + $d * $ssz)
    for ($k = 0; $k -lt ($ssz / 4 - 1); $k++) {
      $v = Get-U32 $bytes ($base + $k * 4)
      if ($v -ge 4294967290) { break }
      $fatSects.Add($v)
    }
    $d = Get-U32 $bytes ($base + $ssz - 4)
    $guard++
  }
  $fat = New-Object System.Collections.Generic.List[long]
  foreach ($fs in $fatSects) {
    $base = [int](512 + $fs * $ssz)
    for ($k = 0; $k -lt ($ssz / 4); $k++) { $fat.Add((Get-U32 $bytes ($base + $k * 4))) }
  }

  # 目录项：找 Workbook/Book（type=2），并记住 Root Entry（type=5）供 MiniFAT 用
  $dir = (Get-ChainBytes $bytes $dirStart $fat $ssz)
  $rootStart = [long]-1
  $wbStart = [long]-1
  $wbSize = 0
  for ($i = 0; $i -lt [int]($dir.Length / 128); $i++) {
    $o = $i * 128
    $nlen = ([int]$dir[$o + 0x40]) -bor ([int]$dir[$o + 0x41] -shl 8)
    if ($nlen -lt 2 -or ($nlen % 2) -ne 0) { continue }
    $name = [System.Text.Encoding]::Unicode.GetString($dir, $o, $nlen - 2)
    $etype = $dir[$o + 0x42]
    $start = Get-U32 $dir ($o + 0x74)
    $size = [int](Get-U32 $dir ($o + 0x78))
    if ($etype -eq 5) { $rootStart = $start }
    elseif ($etype -eq 2 -and ($name -eq "Workbook" -or $name -eq "Book")) {
      $wbStart = $start
      $wbSize = $size
      break
    }
  }
  if ($wbStart -lt 0) { throw "no Workbook stream in $path" }

  # 取 Workbook 流（>= miniCut 走 FAT，否则走 MiniFAT）与「流偏移 → 文件偏移」的映射
  $isMini = $wbSize -lt $miniCut
  if (-not $isMini) {
    $stream = New-Object byte[] $wbSize
    [Array]::Copy((Get-ChainBytes $bytes $wbStart $fat $ssz), $stream, $wbSize)
    $chain = Get-Chain $wbStart $fat
    $absOf = { param($o) [int](512 + $chain[[int]($o / $ssz)] * $ssz + ($o % $ssz)) }
  }
  else {
    if ($rootStart -lt 0) { throw "no Root Entry for MiniFAT in $path" }
    $rootBytes = (Get-ChainBytes $bytes $rootStart $fat $ssz)
    $rootChain = Get-Chain $rootStart $fat
    $minifatBytes = (Get-ChainBytes $bytes $minifatStart $fat $ssz)
    $minifat = New-Object System.Collections.Generic.List[long]
    for ($k = 0; $k -lt [int]($minifatBytes.Length / 4); $k++) { $minifat.Add((Get-U32 $minifatBytes ($k * 4))) }
    $chain = Get-Chain $wbStart $minifat
    $stream = New-Object byte[] $wbSize
    for ($k = 0; $k -lt $chain.Count; $k++) {
      $copy = [int][Math]::Min($mssz, $wbSize - $k * $mssz)
      [Array]::Copy($rootBytes, [int]($chain[$k] * $mssz), $stream, $k * $mssz, $copy)
    }
    $absOf = {
      param($o)
      $pos = $chain[[int]($o / $mssz)] * $mssz + ($o % $mssz)
      [int](512 + $rootChain[[int]($pos / $ssz)] * $ssz + ($pos % $ssz))
    }
  }

  # 在 Workbook 流里走 BIFF 记录，命中 WRITEACCESS 就原地写占位名
  $off = 0
  $patched = $false
  while ($off + 4 -le $wbSize) {
    $t = ([int]$stream[$off]) -bor ([int]$stream[$off + 1] -shl 8)
    $len = ([int]$stream[$off + 2]) -bor ([int]$stream[$off + 3] -shl 8)
    if ($len -gt 8224 -or $off + 4 + $len -gt $wbSize) { break }  # 走位失真就不再改文件
    if ($t -eq 0x005C) {
      $cch = ([int]$stream[$off + 4]) -bor ([int]$stream[$off + 5] -shl 8)
      $flags = $stream[$off + 6]
      $width = if (($flags -band 0x01) -ne 0) { 1 } else { 2 }
      if ($off + 7 + $cch * $width -gt $wbSize) { break }
      $fill = "anon"
      for ($k = 0; $k -lt $cch; $k++) {
        $ch = [int][char]$fill[$k % $fill.Length]
        $at = (& $absOf ($off + 7 + $k * $width))
        $bytes[$at] = [byte]($ch -band 0xFF)
        if ($width -eq 2) { $bytes[$at + 1] = 0 }
      }
      $patched = $true
      break
    }
    $off += 4 + $len
  }
  if (-not $patched) { Write-Warning ("WRITEACCESS not found in " + $path) }
  [System.IO.File]::WriteAllBytes($path, $bytes)

  # 后验：账户名不得以 UTF-16 形式残留在文件里
  $uname = [Environment]::UserName
  if ($uname) {
    $flag = [System.Text.Encoding]::Unicode.GetString($bytes)
    if ($flag.Contains($uname)) { throw "account name still present in $path" }
  }
}
function Save-Book($wb, [string]$name, $exp) {
  $path = Join-Path $outDir $name
  if (Test-Path $path) { Remove-Item $path -Force }
  $wb.SaveAs($path, 56)
  $wb.Close($false)
  Scrub-UserName $path
  $json = $exp | ConvertTo-Json -Depth 8
  $target = Join-Path $outDir ($name -replace '\.xls$', '.expected.json')
  [System.IO.File]::WriteAllText($target, $json, (New-Object System.Text.UTF8Encoding($false)))
  Write-Host ("wrote " + $name)
}

# ---------- 01 类型覆盖 ----------
$wb = New-Book $false
$ws = $wb.Worksheets.Item(1)
$ws.Name = "Types"
$exp = [ordered]@{ datemode = 0; sheets = @() }
$se = [ordered]@{ name = "Types"; cells = @() }

$texts = @("Hello", "中文测试", ([char]::ConvertFromUtf32(0x1F600) + [char]::ConvertFromUtf32(0x1F680)), 'a,b"c', "123", "line1`nline2")
for ($i = 0; $i -lt $texts.Count; $i++) {
  Set-Text $ws 1 ($i + 1) $texts[$i]
  Add-Cell $se 0 $i "text" $texts[$i]
}

$nums = @(42, -17, 3.14159, 1234567890, 0.1, 0.0000000001, 123.456789, -0.5, 0.30000000000000004)
for ($i = 0; $i -lt $nums.Count; $i++) {
  Set-Num $ws 2 ($i + 1) $nums[$i]
  Add-Cell $se 1 $i "number" $nums[$i]
}

Set-Formula $ws 3 1 "=1+2"; Add-Cell $se 2 0 "number" 3
Set-Formula $ws 3 2 '="abc"&"def"'; Add-Cell $se 2 1 "text" "abcdef"
Set-Formula $ws 3 3 "=1>0"; Add-Cell $se 2 2 "bool" $true
Set-Formula $ws 3 4 "=1/0"; Add-Cell $se 2 3 "error" 7
Set-Formula $ws 3 5 "=NA()"; Add-Cell $se 2 4 "error" 42
Set-Formula $ws 3 6 "=SUM(A2:B2)"; Add-Cell $se 2 5 "number" 25
Set-Formula $ws 3 7 "=FALSE()"; Add-Cell $se 2 6 "bool" $false

# 有格式的空单元格（F27）：写格式后清空内容，不应产出值
(CellAt $ws 5 3).NumberFormat = "0.00"
(CellAt $ws 5 3).ClearContents() | Out-Null

$exp.sheets += $se
Save-Book $wb "01-types.xls" $exp

# ---------- 02 长字符串 / CONTINUE ----------
$wb = New-Book $false
$ws = $wb.Worksheets.Item(1)
$ws.Name = "LongStr"
$exp = [ordered]@{ datemode = 0; sheets = @() }
$se = [ordered]@{ name = "LongStr"; cells = @() }
$longs = @(
  ("abcdefghij" * 2000),
  ("中文测试字符" * 1500),
  ("abc中文" * 1250 + [char]::ConvertFromUtf32(0x1F600))
)
for ($i = 0; $i -lt $longs.Count; $i++) {
  Set-Text $ws ($i + 1) 1 $longs[$i]
  Add-Cell $se $i 0 "text" $longs[$i]
}
$exp.sheets += $se
Save-Book $wb "02-longstr.xls" $exp

# ---------- 03 日期（1900 系统） ----------
# 说明：1900 系统里 serial 60 是虚构的 1900-02-29（Excel 显示如此）。
# 期望日期一律取自 Excel 对该单元格的显示文本（先按 yyyy-mm-dd hh:mm:ss 读，再改回原格式），
# 因此期望值不依赖任何第三方日期换算约定。1900 年 1-2 月不要用 COM 写 DateTime：
# COM 按 OLE 基准 1899-12-30 换算，会与 Excel 的显示口径相差一天，只能写序列号。
$wb = New-Book $false
$ws = $wb.Worksheets.Item(1)
$ws.Name = "Dates1900"
$ws.Columns.Item(1).ColumnWidth = 24
$exp = [ordered]@{ datemode = 0; sheets = @() }
$se = [ordered]@{ name = "Dates1900"; cells = @() }

$ser1900 = @(
  @{ r = 1; v = 43890.0; fmt = "yyyy-mm-dd"; kind = "date" },
  @{ r = 2; v = 1.0; fmt = "yyyy-mm-dd"; kind = "date" },
  @{ r = 3; v = 59.0; fmt = "yyyy-mm-dd"; kind = "date" },
  @{ r = 4; v = 60.0; fmt = "yyyy-mm-dd"; kind = "date" },
  @{ r = 5; v = 61.0; fmt = "yyyy-mm-dd"; kind = "date" },
  @{ r = 6; v = 45444.5242592593; fmt = "yyyy-mm-dd h:mm:ss"; kind = "date" },
  @{ r = 7; v = 1.57326388888889; fmt = "h:mm:ss"; kind = "date" },
  @{ r = 8; v = 1.5; fmt = "[h]:mm"; kind = "date" },
  @{ r = 9; v = 44270.0; fmt = 'yyyy"年"m"月"d"日"'; kind = "date" },
  @{ r = 10; v = 5.0; fmt = '0.00"y"'; kind = "number" },
  @{ r = 11; v = 43890.0; fmt = "0.00"; kind = "number" },
  @{ r = 12; v = 1234.5678; fmt = "#,##0.00"; kind = "number" }
)
foreach ($d in $ser1900) {
  if ($d.kind -eq "date") {
    $t = Canon-Date $ws $d.r 1 $d.v $d.fmt
    Add-Cell $se ($d.r - 1) 0 "date" $t
  } else {
    Set-Num $ws $d.r 1 $d.v
    (CellAt $ws $d.r 1).NumberFormat = $d.fmt
    Add-Cell $se ($d.r - 1) 0 "number" $d.v
  }
}
$exp.sheets += $se
Save-Book $wb "03-dates-1900.xls" $exp

# ---------- 04 日期（1904 系统） ----------
$wb = New-Book $true
$ws = $wb.Worksheets.Item(1)
$ws.Name = "Dates1904"
$ws.Columns.Item(1).ColumnWidth = 24
$exp = [ordered]@{ datemode = 1; sheets = @() }
$se = [ordered]@{ name = "Dates1904"; cells = @() }
$ser1904 = @(
  @{ r = 1; v = 0.0; fmt = "yyyy-mm-dd" },
  @{ r = 2; v = 1.0; fmt = "yyyy-mm-dd" },
  @{ r = 3; v = 42428.0; fmt = "yyyy-mm-dd" },
  @{ r = 4; v = 43982.5242592593; fmt = "yyyy-mm-dd h:mm:ss" }
)
foreach ($d in $ser1904) {
  $t = Canon-Date $ws $d.r 1 $d.v $d.fmt
  Add-Cell $se ($d.r - 1) 0 "date" $t
}
$exp.sheets += $se
Save-Book $wb "04-dates-1904.xls" $exp

# ---------- 05 多表 / 表名 ----------
$wb = New-Book $false
$ws = $wb.Worksheets.Item(1)
$ws.Name = "第一页"
Set-Text $ws 1 1 "一"
$ws2 = $wb.Worksheets.Add([System.Reflection.Missing]::Value, $wb.Worksheets.Item($wb.Worksheets.Count))
$ws2.Name = "Sheet2"
Set-Num $ws2 1 1 2
$ws3 = $wb.Worksheets.Add([System.Reflection.Missing]::Value, $wb.Worksheets.Item($wb.Worksheets.Count))
$ws3.Name = "数据表"
Set-Text $ws3 2 3 "c3"
$ws3.Visible = 0

$exp = [ordered]@{ datemode = 0; sheets = @() }
$s1 = [ordered]@{ name = "第一页"; cells = @() }; Add-Cell $s1 0 0 "text" "一"
$s2 = [ordered]@{ name = "Sheet2"; cells = @() }; Add-Cell $s2 0 0 "number" 2
$s3 = [ordered]@{ name = "数据表"; cells = @() }; Add-Cell $s3 1 2 "text" "c3"
$exp.sheets += $s1; $exp.sheets += $s2; $exp.sheets += $s3
Save-Book $wb "05-sheets.xls" $exp

# ---------- 06 RK / MulRk ----------
$wb = New-Book $false
$ws = $wb.Worksheets.Item(1)
$ws.Name = "RK"
$exp = [ordered]@{ datemode = 0; sheets = @() }
$se = [ordered]@{ name = "RK"; cells = @() }
$vals = @(42, 12.34, 1.5, -7, 3000000000, 0.25, 123456, -0.01, 99, 2.5, 88.88, -12345, 0, 1, 999999)
for ($i = 0; $i -lt $vals.Count; $i++) {
  Set-Num $ws 1 ($i + 1) $vals[$i]
  Add-Cell $se 0 $i "number" $vals[$i]
}
for ($i = 0; $i -lt 40; $i++) {
  $v = $i * 3.25
  Set-Num $ws 3 ($i + 1) $v
  Add-Cell $se 2 $i "number" $v
}
$exp.sheets += $se
Save-Book $wb "06-rk.xls" $exp

# ---------- 07 较大文件（多条 FAT 扇区链） ----------
$wb = New-Book $false
$ws = $wb.Worksheets.Item(1)
$ws.Name = "Big"
$exp = [ordered]@{ datemode = 0; sheets = @() }
$se = [ordered]@{ name = "Big"; cells = @() }
$rows = 1200
$cols = 12
for ($r = 1; $r -le $rows; $r++) {
  for ($c = 1; $c -le $cols; $c++) {
    $s = "r{0}c{1}-text" -f $r, $c
    Set-Text $ws $r $c $s
    Add-Cell $se ($r - 1) ($c - 1) "text" $s
  }
}
$exp.sheets += $se
Save-Book $wb "07-big.xls" $exp

# ---------- 08 图表子表（BoundSheet8.dt=0x02 / BOF.dt=0x0020） ----------
# 图表的 dt 只有 1 字节，编码是 0x02，不是 BOF 的 0x0020；解析器必须按「非工作表」跳过，
# 否则会多出一张同名空表。工作表在图表前后各放一张，确保过滤不是靠位置。
$miss = [System.Reflection.Missing]::Value
$wb = New-Book $false
$ws = $wb.Worksheets.Item(1)
$ws.Name = "WsOne"
Set-Num $ws 1 1 7
$ch = $wb.Sheets.Add($miss, $wb.Sheets.Item($wb.Sheets.Count), 1, 2)
$ch.Name = "ChOne"
$ws2 = $wb.Worksheets.Add($miss, $wb.Sheets.Item($wb.Sheets.Count), 1, -4167)
$ws2.Name = "WsTwo"
Set-Text $ws2 1 1 "after"

$exp = [ordered]@{ datemode = 0; sheets = @() }
$s1 = [ordered]@{ name = "WsOne"; cells = @() }; Add-Cell $s1 0 0 "number" 7
$s2 = [ordered]@{ name = "WsTwo"; cells = @() }; Add-Cell $s2 0 0 "text" "after"
$exp.sheets += $s1; $exp.sheets += $s2
Save-Book $wb "08-chart.xls" $exp

# ---------- 09 宏表（BoundSheet8.dt=0x01 / BOF.dt=0x0040） ----------
# Excel4 宏表是 Sheets.Add 的 type=3；它的 BOF 是 0x0040，与工作表的 0x0010 不同，同样要跳过。
$wb = New-Book $false
$ws = $wb.Worksheets.Item(1)
$ws.Name = "WsOne"
Set-Num $ws 1 1 7
$mac = $wb.Sheets.Add($miss, $wb.Sheets.Item($wb.Sheets.Count), 1, 3)
$mac.Name = "Macro1"
$mac.Range("A1").Formula = "=1+1"

$exp = [ordered]@{ datemode = 0; sheets = @() }
$s1 = [ordered]@{ name = "WsOne"; cells = @() }; Add-Cell $s1 0 0 "number" 7
$exp.sheets += $s1
Save-Book $wb "09-macro.xls" $exp

$excel.Quit()
[System.Runtime.InteropServices.Marshal]::ReleaseComObject($excel) | Out-Null
Write-Host "fixtures written to $outDir"


