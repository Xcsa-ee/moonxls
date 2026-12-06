///|
/// F13–F16、F29–F31 全局区：BoundSheet8、DATEMODE、XF、FORMAT、SST。

///|
let rec_boundsheet : Int32 = 0x0085

///|
let rec_datemode : Int32 = 0x0022

///|
let rec_xf : Int32 = 0x00E0

///|
let rec_format : Int32 = 0x041E

///|
let rec_sst : Int32 = 0x00FC

///|
let rec_filepass : Int32 = 0x002F

///|
/// F14 一条 BoundSheet8：lbPlyPos 是该表 BOF 在流中的绝对字节偏移；
/// dt 是 **BoundSheet8 自己的**子流类型（0x00 工作表/对话框、0x01 宏表、0x02 图表、0x06 VBA 模块），
/// 与 BOF.dt 的 0x0010/0x0020/0x0040 不是同一套编码，由 api 层结合两者筛子流。
priv struct BoundSheet {
  pos : Int32
  dt : Int32
  name : String
}

///|
/// 全局区的解析结果，供单元格层做类型与日期判定。
priv struct Globals {
  datemode : Int32
  xfs : Array[Int32]
  formats : Map[Int32, String]
  sst : Array[String]
  sheets : Array[BoundSheet]
}

///|
/// F14 BoundSheet8 载荷：lbPlyPos(u32) hsState(u8) dt(u8) + ShortXLUnicodeString。
fn parse_boundsheet(rec : Record) -> BoundSheet raise XlsError {
  let payload = rec.payload()
  let pos = u32_at(payload, 0).reinterpret_as_int()
  let _hs_state = u8_at(payload, 4)
  let dt = u8_at(payload, 5)
  let cur = SegCursor::new(rec.segments)
  cur.skip(6)
  let name = read_short_xl_unicode(cur)
  { pos, dt, name, }
}

///|
/// F30 XF 记录里 ifmt 位于载荷偏移 2。
fn xf_ifmt(rec : Record) -> Int32 raise XlsError {
  u16_at(rec.payload(), 2)
}

///|
/// F31 FORMAT：ifmt(u16) + XLUnicodeString。
fn parse_format(rec : Record) -> (Int32, String) raise XlsError {
  let ifmt = u16_at(rec.payload(), 0)
  let cur = SegCursor::new(rec.segments)
  cur.skip(2)
  (ifmt, read_xl_unicode_rich_string(cur))
}

///|
/// F13 解析全局区（DT=0x0005 的子流）。
fn parse_globals(
  records : Array[Record],
  sec : Section,
) -> Globals raise XlsError {
  let xfs : Array[Int32] = []
  let formats : Map[Int32, String] = Map([])
  let sst : Array[String] = []
  let sheets : Array[BoundSheet] = []
  let mut datemode = 0
  let mut i = sec.start + 1
  while i < sec.stop {
    let rec = records[i]
    match rec.rectype {
      n if n == rec_boundsheet => sheets.push(parse_boundsheet(rec))
      n if n == rec_datemode => datemode = u16_at(rec.payload(), 0)
      n if n == rec_xf => xfs.push(xf_ifmt(rec))
      n if n == rec_format => {
        let (ifmt, text) = parse_format(rec)
        formats.set(ifmt, text)
      }
      n if n == rec_sst =>
        for s in parse_sst(rec) {
          sst.push(s)
        }
      n if n == rec_filepass => raise EncryptedWorkbook
      _ => ()
    }
    i = i + 1
  }
  { datemode, xfs, formats, sst, sheets, }
}

///|
/// F30 单元格 ixfe → XF → ifmt；越界报 BadXfIndex。
fn Globals::ifmt_of(self : Globals, ixfe : Int32) -> Int32 raise XlsError {
  if ixfe < 0 || ixfe >= self.xfs.length() {
    raise BadXfIndex
  }
  self.xfs[ixfe]
}

///|
/// F32 数值单元格是否按日期解释。
fn Globals::is_date_cell(self : Globals, ixfe : Int32) -> Bool raise XlsError {
  let ifmt = self.ifmt_of(ixfe)
  if ifmt < 164 {
    is_builtin_date_fmt(ifmt)
  } else {
    match self.formats.get(ifmt) {
      Some(fmt) => format_has_date_token(fmt)
      None => false
    }
  }
}
