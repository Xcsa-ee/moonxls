# moonxls

一个纯 MoonBit 实现的 **BIFF8（Excel 97-2003 `.xls`）只读解析器**：从 CFB/OLE2 容器里取出 `Workbook` 流，
逐记录读出单元格的**值**、**类型**与**日期判定**，输出结构化表格。不做写入、不做公式求值、不做样式渲染。

实现依据是 `../BIFF8-xls-实现规格.md` 的 F1–F40 功能清单，每个源文件头部注释标了它负责的编号。

## 构建与运行

工具链：MoonBit `0.1.20261104`，主目标 `wasm-gc`。

    moon check --target wasm-gc --deny-warn
    moon test  --target wasm-gc
    moon run   cmd/xls2csv --target wasm-gc -- tests/fixtures/05-sheets.xls

为什么只给 wasm-gc 的跑法（实测结论，不是偏好）：

- `--target native` 需要 MSVC 链接器，环境缺 MSVC 时构建直接失败；
- `--target js` 能编译，但 `moonbitlang/x` 的 `@fs.read_file_to_bytes` 在该后端返回错误字节数
  （26112 字节的样本读成 237543 字节），读二进制不可用；
- `--target wasm-gc` + `moonrun` 读二进制正常，是唯一跑得通的路径。

## CLI（F38）

    xls2csv <in.xls> [-o out.csv] [--sheet NAME] [--json] [-h]

- 默认输出 CSV：每张表前一行 `# sheet: 名字`，随后列字母表头行（`A..IV`）；字段含 `,`、`"`、换行时加引号并把内部引号翻倍。
- `--sheet NAME` 只输出指定表（表名区分大小写）。
- `--json` 输出 `{datemode, sheets:[{name, rows, cols, cells:[{r,c,type,value}]}]}`，
  `type ∈ text/number/date/bool/error/empty`，`date` 的 `value` 是 `YYYY-MM-DD[ HH:MM:SS]`。
- `-o` 写文件，否则打到 stdout。
- `-h` / `--help` 打印用法并正常退出（退出码 0），不会被当成输入文件名。
- 退出码：成功 0；读不到文件、解析失败、`--sheet` 指定的表不存在、写文件失败均为 1。
  脚本里可以直接 `xls2csv a.xls || handler`。

示例：

    $ moon run cmd/xls2csv --target wasm-gc -- tests/fixtures/05-sheets.xls
    # sheet: 第一页
    A
    一
    # sheet: Sheet2
    A
    2

## 库用法（F37）

    import { "Xcsa-ee/moonxls/src/xls" }

    let wb = try @xls.parse(bytes) catch { e => { println(e.message()); return } }
    println("datemode = " + wb.datemode.to_string()) // 0 = 1900 系统，1 = 1904
    for sheet in wb.sheets {
      println(sheet.name() + ": " + sheet.rows().to_string() + " x " + sheet.cols().to_string())
      for entry in sheet.entries() {
        let (row, col, cell) = entry
        let text = match cell {
          Empty => ""
          Number(v) => v.to_string()
          Date(d) => d.to_text() // 2020-02-29 / 2024-06-01 12:34:56
          Bool(b) => if b { "TRUE" } else { "FALSE" }
          Text(s) => s
          Error(code) => @xls.Cell::error_text(code) // #NULL! / #DIV/0! ...
        }
        println(row.to_string() + "," + col.to_string() + " = " + text)
      }
    }

公开面只有 `parse(bytes) -> Workbook`、`Workbook.sheets` / `Workbook.datemode` / `Workbook::sheet(name)`、
`Sheet::name/rows/cols/cell/entries`、`Cell`、`CellDate::to_text`、`Cell::error_text`，以及 8 个显式错误
（F36 的 7 个 + 为 FILEPASS 补的 `EncryptedWorkbook`）。
完整索引见 `src/xls/pkg.generated.mbti`；F4 的 `u8_at/u16_at/u32_at/u64_at/f64_at/slice` 也公开，方便排查字节。

## 测试（F39 / F40）

- **单元测试** 44 条，全部用合成字节，不读文件、不依赖 Excel，覆盖 F1–F34 的每条功能
  （含 DIFAT 超过 109 项、MiniFAT 小流、CONTINUE 中途切换字符宽度、RK 四种组合、FORMULA 四种特殊缓存值、行列边界、
  图表/宏表子流过滤、FILEPASS 加密拒绝、畸形 MulRk 载荷）。
- **端到端对拍** 9 组真实 `.xls`：`tests/fixtures/*.xls` 与同名 `.expected.json` 入库，
  `python tests/diff.py` 只依赖 `moon` + Python，不需要 Excel（CI 跑的就是这一层）。
  其中 08-chart 含真实图表页（`BoundSheet8.dt = 0x02`，不进 sheets）、09-macro 含真实 Excel4 宏表
  （`dt = 0x01`，不进 sheets）；VBA 模块（`dt = 0x06`）没有真实语料，只有合成字节测试。

      $ moon test --target wasm-gc
      Total tests: 44, passed: 44, failed: 0.
      $ python tests/diff.py
      OK   01-types.xls: 1 sheet(s), 22 cell(s)
      OK   02-longstr.xls: 1 sheet(s), 3 cell(s)
      OK   03-dates-1900.xls: 1 sheet(s), 12 cell(s)
      OK   04-dates-1904.xls: 1 sheet(s), 4 cell(s)
      OK   05-sheets.xls: 3 sheet(s), 3 cell(s)
      OK   06-rk.xls: 1 sheet(s), 55 cell(s)
      OK   07-big.xls: 1 sheet(s), 14400 cell(s)
      OK   08-chart.xls: 2 sheet(s), 2 cell(s)
      OK   09-macro.xls: 1 sheet(s), 1 cell(s)

语料由 `tests/gen_fixtures.ps1` 用 Excel COM 生成（需要 Excel 16.0），期望值取 Excel 自己写下/显示的内容，
与解析器完全独立。除非要重建语料，平时不用跑它。

## 文件 ↔ 功能编号

| 文件 | 对应规格条目 |
|---|---|
| `moon.mod`、`src/xls/moon.pkg`、`cmd/xls2csv/moon.pkg` | 工程骨架（F39/F40 的前置），`preferred_target = "wasm-gc"` |
| `src/xls/error.mbt` | F36 七个显式错误 + FILEPASS 的 `EncryptedWorkbook`（第 8 个）+ `message()` |
| `src/xls/bin_le.mbt` | F4 偏移/越界读取、F10 载荷切片、F23/F28 的 f64、F35 的稀疏键 |
| `src/xls/cfb.mbt` | F1 签名、F2 文件头、F3 其余头字段、F4 扇区寻址、F5 FAT 链与环检测、F6 DIFAT、F7 目录项、F8 Mini 流、F9 定位 Workbook/Book |
| `src/xls/record.mbt` | F10 记录帧、F11 8224 上限与 CONTINUE 合并、F12 BOF vers/dt、F13 子流切分 |
| `src/xls/strings.mbt` | F14 表名 ShortXLUnicodeString、F16 SST、F17 串头、F18 压缩位、F19 续接标志字节、F20 富文本/音注跳过 |
| `src/xls/globals.mbt` | F13 全局区聚合、F14 BoundSheet8、F29 DATEMODE、F30 XF→ifmt、F31 FORMAT 表、F32 日期判定入口 |
| `src/xls/cells.mbt` | F21 LabelSst、F22 公式字符串、F23 Number、F24 RK、F25 MulRk、F26 BOOLERR、F27 BLANK/MULBLANK、F28 FORMULA 缓存值、F34 行列边界 |
| `src/xls/date.mbt` | F32 内置/自定义日期格式识别、F33 序列号转日历日期（两套日期系统） |
| `src/xls/model.mbt` | F35 单元格模型与 Sheet/Workbook、F26/F28 错误码文本 |
| `src/xls/api.mbt` | F15 按 lbPlyPos 跳表、F14 dt 过滤（只解析 `0x0010` 工作表）、F37 公开 API |
| `src/xls/*_wbtest.mbt` | F39 单元测试：`container`(F1–F9)、`record`(F10–F13)、`strings`(F14/F16–F22)、`numbers`(F21–F28/F34)、`date`(F29–F33)、`model`(F35–F37)、`parse`(F13/F14/F15/F37 端到端) |
| `cmd/xls2csv/main.mbt` | F38 可运行示例（CSV / `--json` / `--sheet` / `-o` / `-h`） |
| `tests/gen_fixtures.ps1` | F39 语料生成（Excel COM），F40 期望值与 `.xls` 一同入库 |
| `tests/diff.py` | F40 回归对拍（不依赖 Excel） |
| `tests/fixtures/*.xls`、`*.expected.json` | F40 回归语料（9 组，含图表页 08 与宏表 09） |
| `src/xls/pkg.generated.mbti` | F37 公开 API 索引（`moon info` 生成） |
| `.github/workflows/xls.yml` | F40 CI：格式/零告警/单测/对拍 |

## 风险与已知限制

**F33 的序列号基准是实测结论，不是推断。** 用 Excel 16.0 写 `.xls` 后读回 Excel 自己的显示文本（`Range.Text`）作为真值：

| serial | 0 | 1 | 59 | 60 | 61 | 43890 |
|---|---|---|---|---|---|---|
| 1900 系统 | 1900-01-00（无法表达） | 1900-01-01 | 1900-02-28 | **1900-02-29（虚构）** | 1900-03-01 | 2020-02-29 |

因此实现取：`serial >= 61` 以 1899-12-30 为原点、`serial <= 59` 以 1899-12-31 为原点、`serial == 60` 直接给虚构的 1900-02-29；
`serial < 1` 落到 1899-12-31（Excel 显示 `1900-01-00`，没有合法日历日期可对应，这里做了显式取舍）。
1904 系统 `serial 0 = 1904-01-01`，同样由显示文本核实（1462 = 1904-01-02，不是 1904-01-01）。

另一个会坑人的点：**不要用 COM 的 `DateTime` 往 1900 年 1–2 月的格子里写值**。COM 按 OLE 基准 1899-12-30 换算，
`1900-01-01` 会存成 serial 2（Excel 显示 1900-01-02），与 UI 口径差一天；1904 系统的簿里它也不做基准换算，
写 `1904-01-01` 会落成 serial 1462（按 1904 基准显示 1908-01-02）。所以 `tests/gen_fixtures.ps1` 里这段时间只写序列号，
期望值一律取 Excel 自己的显示文本。

**F32 日期识别是保守策略，存在误判面。** 内置日期格式号取 `14–22 / 27–36 / 45–47 / 50–58`；自定义格式串按
「出现未转义的 `y m d h s`」判定，跳过 `"..."` 引号字面量、`\` `_` `*` 转义与填充符，`[h]/[m]/[s]`（经过时间）算日期、
其它 `[...]`（颜色/条件）不算。已知误判：含 `m` 的纯数值格式（如 `0.00m`）会被当日期；区域化内置格式（27–36）
在别的区制下语义可能不同。判定为日期但换算失败（负数、超过 9999-12-31）时保留为数值，不丢数据。

**行列越界统一映射到 `CorruptChain`（F34）。** 列号 > 255 借 `CorruptChain` 上报，不新增「越界」变体；
行字段本身是 u16，不可能超过 65535。`BLANK`/`MULBLANK` 只校验边界、不产出值，因此不贡献 `rows()`/`cols()` 维度。
错误枚举一共 8 个：F36 的 7 个加 `EncryptedWorkbook`——加密不是损坏，必须与 `CorruptChain` 区分（见下一条）。

**BoundSheet8.dt 与 BOF.dt 是两套编码，别混用（F14）。** `BoundSheet8.dt` 只有 1 字节，取值
`0x00` 工作表/对话框、`0x01` 宏表、`0x02` 图表、`0x06` VBA 模块；`BOF.dt` 是 2 字节，取值
`0x0005` 全局区、`0x0010` 工作表、`0x0020` 图表、`0x0040` 宏表。用 Excel 16.0 存一份「工作表 + 图表页」的簿实测：
BoundSheet8 里两条分别是 `dt=0x00` 与 `dt=0x02`（不是 0x0010/0x0020）。
所以 `parse` 先按 BoundSheet8.dt 挡掉宏表/图表/模块，再按目标子流 BOF.dt 是否等于 `0x0010` 做最终判定——
只认 `0x0010` 才解析成 `Sheet`。不筛的后果是图表子流被读成一张同名空表，`--sheet` 与 `diff.py` 的按表对比都会错位。

**未支持的记录与场景**：`LABEL(0x0204)`、`RSTRING(0x00D6)`、数组/共享公式的额外缓存结构（只取 FORMULA 的 8 字节缓存值）、
加密工作簿（见到 `FILEPASS(0x002F)` 立刻报 `EncryptedWorkbook`，不做解密、也不假装能读）、
BIFF5/7（BOF `vers != 0x0600` 直接报 `UnsupportedBiffVersion`）、图表/宏/样式渲染。

## 依据

- [MS-XLS] Excel Binary File Format (.xls) Structure — https://learn.microsoft.com/en-us/openspecs/office_file_formats/ms-xls/cd03cb5f-ca02-4934-a391-bb674cb8aa06
- [MS-CFB] Compound File Header — https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-cfb/05060311-bfce-4b12-874d-71fd4ce63aea
- BIFF8 records / strings / cells（fileformats.org）— https://fileformats.org/document/spreadsheet/xls/biff8/records
- The Microsoft Excel File Format（OpenOffice 整理版）— https://www.openoffice.org/sc/excelfileformat.pdf
- MS-KB 207475：CONTINUE 说明不完整 — https://ftp.zx.net.nz/pub/archive/ftp.microsoft.com/MISC/KB/en-us/207/475.HTM
- Excel 日期系统（1900/1904）— https://support.microsoft.com/en-us/excel/date-systems-in-excel