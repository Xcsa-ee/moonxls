///|
/// F35 单元格模型与工作表/工作簿容器。

///|
/// 日期 + 时间（F33 的产物）。1900-02-29 这类虚构日期原样保留，与 Excel 显示一致。
pub struct CellDate {
  year : Int32
  month : Int32
  day : Int32
  hour : Int32
  minute : Int32
  second : Int32
  millis : Int32
}

///|
/// F35 统一单元格枚举：Empty / Number / Date / Bool / Text / Error。
pub enum Cell {
  Empty
  Number(Double)
  Date(CellDate)
  Bool(Bool)
  Text(String)
  Error(Int32)
}

///|
/// F26/F28 错误码 → Excel 显示文本。
pub fn Cell::error_text(code : Int32) -> String {
  match code {
    0x00 => "#NULL!"
    0x07 => "#DIV/0!"
    0x0F => "#VALUE!"
    0x17 => "#REF!"
    0x1D => "#NAME?"
    0x24 => "#NUM!"
    0x2A => "#N/A"
    0x2B => "#GETTING_DATA"
    _ => "#ERR"
  }
}

///|
pub fn CellDate::to_text(self : CellDate) -> String {
  let date = self.year.to_string() +
    "-" +
    pad2(self.month) +
    "-" +
    pad2(self.day)
  let time = pad2(self.hour) + ":" + pad2(self.minute) + ":" + pad2(self.second)
  if self.hour == 0 && self.minute == 0 && self.second == 0 && self.millis == 0 {
    date
  } else {
    date + " " + time
  }
}

///|
fn pad2(v : Int32) -> String {
  if v < 10 {
    "0" + v.to_string()
  } else {
    v.to_string()
  }
}

///|
/// F35 一张工作表：稀疏存储，按 (row, col) 有序输出。
pub struct Sheet {
  name : String
  cells : Map[Int32, Cell]
  mut nrows : Int32
  mut ncols : Int32
}

///|
fn Sheet::new(name : String) -> Sheet {
  { name, cells: Map([]), nrows: 0, ncols: 0, }
}

///|
pub fn Sheet::name(self : Sheet) -> String {
  self.name
}

///|
/// 行数（最大行号 + 1）。
pub fn Sheet::rows(self : Sheet) -> Int32 {
  self.nrows
}

///|
/// 列数（最大列号 + 1）。
pub fn Sheet::cols(self : Sheet) -> Int32 {
  self.ncols
}

///|
/// F37 取单元格；表外一律 Empty。
pub fn Sheet::cell(self : Sheet, row : Int32, col : Int32) -> Cell {
  match self.cells.get(cell_key(row, col)) {
    Some(c) => c
    None => Empty
  }
}

///|
fn Sheet::put(self : Sheet, row : Int32, col : Int32, cell : Cell) -> Unit {
  self.cells.set(cell_key(row, col), cell)
  if row + 1 > self.nrows {
    self.nrows = row + 1
  }
  if col + 1 > self.ncols {
    self.ncols = col + 1
  }
}

///|
/// 按 (row, col) 升序给出全部非空单元格。
pub fn Sheet::entries(self : Sheet) -> Array[(Int32, Int32, Cell)] {
  let keys : Array[Int32] = []
  for k, c in self.cells {
    let _ = c
    keys.push(k)
  }
  keys.sort()
  let out : Array[(Int32, Int32, Cell)] = []
  for k in keys {
    let c = self.cells.get(k).unwrap()
    out.push((k >> 8, k & 0xFF, c))
  }
  out
}

///|
/// F37 工作簿：sheets + 日期系统。
pub struct Workbook {
  sheets : Array[Sheet]
  datemode : Int32
}
