///|
/// F21–F28 数值与类型层：Number / RK / MulRk / BoolErr / Blank / MulBlank / Formula / LabelSst。

///|
let rec_number : Int32 = 0x0203

///|
let rec_rk : Int32 = 0x027E

///|
let rec_mulrk : Int32 = 0x00BD

///|
let rec_boolerr : Int32 = 0x0205

///|
let rec_blank : Int32 = 0x0201

///|
let rec_mulblank : Int32 = 0x00BE

///|
let rec_formula : Int32 = 0x0006

///|
let rec_labelsst : Int32 = 0x00FD

///|
let rec_string : Int32 = 0x0207

///|
/// F34 行列上限 65536 × 256；越界数据判为损坏（归入 CorruptChain）。
fn check_bounds(row : Int32, col : Int32) -> Unit raise XlsError {
  if row < 0 || row > 65535 || col < 0 || col > 255 {
    raise CorruptChain
  }
}

///|
/// F24 RK 解压：bit0 = fX100，bit1 = fInt（剩余 30 位是有符号整数，否则是 double 高 30 位）。
fn rk_value(rk : UInt32) -> Double {
  let raw = rk.reinterpret_as_int()
  let mut v = if (raw & 0x02) != 0 {
    (raw >> 2).to_double()
  } else {
    let mask : UInt32 = 0xFFFFFFFC
    ((rk & mask).to_uint64() << 32).reinterpret_as_double()
  }
  if (raw & 0x01) != 0 {
    v = v / 100.0
  }
  v
}

///|
/// F23/F32 数值 → 数值或日期单元格。
fn classify_number(
  g : Globals,
  ixfe : Int32,
  value : Double,
) -> Cell raise XlsError {
  if g.is_date_cell(ixfe) {
    match serial_to_date(value, g.datemode) {
      Some(d) => Date(d)
      None => Number(value)
    }
  } else {
    Number(value)
  }
}

///|
/// 逐条把单元格记录写进工作表；公式的字符串结果依赖紧随的 STRING(0x0207)。
fn parse_sheet(
  records : Array[Record],
  sec : Section,
  g : Globals,
  name : String,
) -> Sheet raise XlsError {
  let sheet = Sheet::new(name)
  let mut pending : (Int32, Int32)? = None
  let mut i = sec.start + 1
  while i < sec.stop {
    let rec = records[i]
    let p = rec.payload()
    match rec.rectype {
      n if n == rec_number => {
        let row = u16_at(p, 0)
        let col = u16_at(p, 2)
        let ixfe = u16_at(p, 4)
        check_bounds(row, col)
        sheet.put(row, col, classify_number(g, ixfe, f64_at(p, 6)))
      }
      n if n == rec_rk => {
        let row = u16_at(p, 0)
        let col = u16_at(p, 2)
        let ixfe = u16_at(p, 4)
        check_bounds(row, col)
        sheet.put(row, col, classify_number(g, ixfe, rk_value(u32_at(p, 6))))
      }
      n if n == rec_mulrk => {
        let row = u16_at(p, 0)
        let col_first = u16_at(p, 2)
        // 载荷至少要有 row/colFirst(4) + 一个 RK(6) + colLast(2)；不足 6 字节的记录是畸形，
        // 不能靠 (len - 6) / 6 静默算成 0 条而丢掉整条记录。
        if p.length() < 6 {
          raise TruncatedRecord
        }
        let count = (p.length() - 6) / 6
        let mut k = 0
        while k < count {
          let off = 4 + k * 6
          let col = col_first + k
          check_bounds(row, col)
          sheet.put(
            row,
            col,
            classify_number(g, u16_at(p, off), rk_value(u32_at(p, off + 2))),
          )
          k = k + 1
        }
      }
      n if n == rec_boolerr => {
        let row = u16_at(p, 0)
        let col = u16_at(p, 2)
        let flag = u8_at(p, 7)
        check_bounds(row, col)
        let raw = u8_at(p, 6)
        sheet.put(row, col, if flag == 0 { Bool(raw != 0) } else { Error(raw) })
      }
      n if n == rec_blank => {
        let row = u16_at(p, 0)
        let col = u16_at(p, 2)
        check_bounds(row, col)
      }
      n if n == rec_mulblank => {
        let row = u16_at(p, 0)
        let col_first = u16_at(p, 2)
        let col_last = u16_at(p, p.length() - 2)
        check_bounds(row, col_first)
        check_bounds(row, col_last)
      }
      n if n == rec_formula => {
        let row = u16_at(p, 0)
        let col = u16_at(p, 2)
        let ixfe = u16_at(p, 4)
        check_bounds(row, col)
        let hi_tag = u16_at(p, 12)
        if hi_tag == 0xFFFF {
          match u8_at(p, 6) {
            0 =>
              // 字符串结果：真正的串在紧接着的 STRING(0x0207) 里（F22）。
              pending = Some((row, col))
            1 => sheet.put(row, col, Bool(u8_at(p, 8) != 0))
            2 => sheet.put(row, col, Error(u8_at(p, 8)))
            _ => ()
          }
        } else {
          sheet.put(row, col, classify_number(g, ixfe, f64_at(p, 6)))
        }
      }
      n if n == rec_labelsst => {
        let row = u16_at(p, 0)
        let col = u16_at(p, 2)
        let isst = u32_at(p, 6).reinterpret_as_int()
        check_bounds(row, col)
        if isst < 0 || isst >= g.sst.length() {
          raise BadSstIndex
        }
        sheet.put(row, col, Text(g.sst[isst]))
      }
      n if n == rec_string =>
        match pending {
          Some((row, col)) => {
            sheet.put(
              row,
              col,
              Text(read_xl_unicode_rich_string(SegCursor::new(rec.segments))),
            )
            pending = None
          }
          None => ()
        }
      _ => ()
    }
    i = i + 1
  }
  sheet
}
