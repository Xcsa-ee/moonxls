///|
/// F38 可运行示例：xls2csv <in.xls> [-o out.csv] [--sheet NAME] [--json]
/// 默认输出 CSV（每个表前一行 `# sheet: 名字`，随后是列字母表头行）；
/// --json 输出结构化结果，供 tests/diff.py 与 Excel 基准对拍。

///|
fn usage() -> Unit {
  println("usage: xls2csv <in.xls> [-o out.csv] [--sheet NAME] [--json] [-h]")
}

///|
/// 列号 → 列字母（0 → A，25 → Z，26 → AA，255 → IV）。
fn col_letter(col : Int32) -> String {
  let letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
  let mut n = col + 1
  let buf : Array[Char] = []
  while n > 0 {
    let rem = (n - 1) % 26
    buf.push(letters[rem].to_char().unwrap())
    n = (n - 1) / 26
  }
  let sb = StringBuilder()
  let mut i = buf.length() - 1
  while i >= 0 {
    sb.write_char(buf[i])
    i = i - 1
  }
  sb.to_string()
}

///|
/// 整数值去掉小数点，其余走 Double 的默认最短表示。
fn format_number(v : Double) -> String {
  if v == v.floor() && v.abs() < 1000000000.0 {
    v.floor().to_int().to_string()
  } else {
    v.to_string()
  }
}

///|
fn cell_text(cell : @xls.Cell) -> String {
  match cell {
    Empty => ""
    Number(v) => format_number(v)
    Date(d) => d.to_text()
    Bool(b) => if b { "TRUE" } else { "FALSE" }
    Text(s) => s
    Error(code) => @xls.Cell::error_text(code)
  }
}

///|
/// CSV 字段转义：含逗号/引号/换行时加引号，内部引号翻倍。
fn csv_field(s : String) -> String {
  if s.contains_char(',') ||
    s.contains_char('"') ||
    s.contains_char('\n') ||
    s.contains_char('\r') {
    let sb = StringBuilder()
    sb.write_char('"')
    for c in s {
      if c == '"' {
        sb.write_string("\"\"")
      } else {
        sb.write_char(c)
      }
    }
    sb.write_char('"')
    sb.to_string()
  } else {
    s
  }
}

///|
fn sheet_to_csv(sheet : @xls.Sheet) -> String {
  let sb = StringBuilder()
  sb.write_string("# sheet: " + sheet.name() + "\n")
  let cols = sheet.cols()
  if cols > 0 {
    let mut c = 0
    while c < cols {
      if c > 0 {
        sb.write_string(",")
      }
      sb.write_string(col_letter(c))
      c = c + 1
    }
    sb.write_string("\n")
  }
  let entries = sheet.entries()
  let total_rows = sheet.rows()
  let mut row_no = 0
  while row_no < total_rows {
    let mut col_no = 0
    while col_no < cols {
      if col_no > 0 {
        sb.write_string(",")
      }
      sb.write_string(csv_field(cell_text(sheet.cell(row_no, col_no))))
      col_no = col_no + 1
    }
    sb.write_string("\n")
    row_no = row_no + 1
  }
  let _ = entries
  sb.to_string()
}

///|
fn cell_json(r : Int32, c : Int32, cell : @xls.Cell) -> @json.Json {
  let m : Map[String, @json.Json] = Map([])
  m.set("r", @json.Json::number(r.to_double()))
  m.set("c", @json.Json::number(c.to_double()))
  match cell {
    Empty => m.set("type", @json.Json::string("empty"))
    Number(v) => {
      m.set("type", @json.Json::string("number"))
      m.set("value", @json.Json::number(v))
    }
    Date(d) => {
      m.set("type", @json.Json::string("date"))
      m.set("value", @json.Json::string(d.to_text()))
    }
    Bool(b) => {
      m.set("type", @json.Json::string("bool"))
      m.set("value", @json.Json::boolean(b))
    }
    Text(s) => {
      m.set("type", @json.Json::string("text"))
      m.set("value", @json.Json::string(s))
    }
    Error(code) => {
      m.set("type", @json.Json::string("error"))
      m.set("value", @json.Json::number(code.to_double()))
    }
  }
  @json.Json::object(m)
}

///|
fn workbook_to_json(wb : @xls.Workbook) -> @json.Json {
  let root : Map[String, @json.Json] = Map([])
  root.set("datemode", @json.Json::number(wb.datemode.to_double()))
  let sheets : Array[@json.Json] = []
  for sheet in wb.sheets {
    let sm : Map[String, @json.Json] = Map([])
    sm.set("name", @json.Json::string(sheet.name()))
    sm.set("rows", @json.Json::number(sheet.rows().to_double()))
    sm.set("cols", @json.Json::number(sheet.cols().to_double()))
    let cells : Array[@json.Json] = []
    for e in sheet.entries() {
      let (r, c, cell) = e
      cells.push(cell_json(r, c, cell))
    }
    sm.set("cells", @json.Json::array(cells))
    sheets.push(@json.Json::object(sm))
  }
  root.set("sheets", @json.Json::array(sheets))
  @json.Json::object(root)
}

///|
fn main {
  let args = @env.args()
  let mut input = ""
  let mut output = ""
  let mut json_mode = false
  let mut want_sheet = ""
  let mut i = 1
  while i < args.length() {
    let a = args[i]
    // --help / -h 是求助，不是文件名：打印用法后正常退出（退回码 0），不报 cannot read。
    if a == "--help" || a == "-h" {
      usage()
      return
    }
    if a == "-o" && i + 1 < args.length() {
      output = args[i + 1]
      i = i + 2
      continue
    }
    if a == "--json" {
      json_mode = true
      i = i + 1
      continue
    }
    if a == "--sheet" && i + 1 < args.length() {
      want_sheet = args[i + 1]
      i = i + 2
      continue
    }
    if input == "" {
      input = a
    }
    i = i + 1
  }
  if input == "" {
    usage()
    return
  }
  let bytes = @fs.read_file_to_bytes(input) catch {
    _ => {
      println("xls2csv: cannot read \"" + input + "\"")
      @env.exit(1)
    }
  }
  let wb = @xls.parse(bytes) catch {
    e => {
      println("xls2csv: " + e.message())
      @env.exit(1)
    }
  }
  let text = if json_mode {
    workbook_to_json(wb).stringify(indent=2) + "\n"
  } else if want_sheet != "" {
    match wb.sheet(want_sheet) {
      Some(s) => sheet_to_csv(s)
      None => {
        println("xls2csv: no sheet named \"" + want_sheet + "\"")
        @env.exit(1)
      }
    }
  } else {
    let sb = StringBuilder()
    for s in wb.sheets {
      sb.write_string(sheet_to_csv(s))
    }
    sb.to_string()
  }
  if output == "" {
    println(text)
  } else {
    @fs.write_string_to_file(output, text) catch {
      _ => {
        println("xls2csv: cannot write \"" + output + "\"")
        @env.exit(1)
      }
    }
  }
}
