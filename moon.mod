// BIFF8 (.xls) 只读解析器（纯 MoonBit 实现）
// 分层：CFB 容器层（F1–F9）→ BIFF8 记录层（F10–F15）→ 字符串层（F16–F22）
// → 数值与类型层（F23–F28）→ 日期判定层（F29–F33）→ 输出与工程层（F34–F40）

name = "Xcsa-ee/moonxls"

version = "0.1.0"

readme = "README.md"

repository = "https://github.com/Xcsa-ee/moonxls"

license = "Apache-2.0"

keywords = [ "xls", "biff8", "excel", "parser", "cfb", "ole2" ]

preferred_target = "wasm-gc"

description = "纯 MoonBit 实现的 BIFF8（Excel 97-2003 .xls）只读解析库：单元格值、类型与日期判定"

import {
  "moonbitlang/x@0.5.7",
}
