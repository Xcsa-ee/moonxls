///|
/// F37 公开 API：parse(bytes) -> Workbook；Workbook.sheets / Sheet.name / Sheet.rows /
/// Sheet.cell(r, c)。整条链路上的错误都是显式 XlsError（F36）。

///|
/// F15 用 lbPlyPos 直接定位该表 BOF 所在的子流，不顺序扫描全流。
fn section_at_offset(
  records : Array[Record],
  secs : Array[Section],
  offset : Int32,
) -> Section raise XlsError {
  for s in secs {
    if records[s.start].offset == offset {
      return s
    }
  }
  raise CorruptChain
}

///|
/// 解析一份 .xls（BIFF8）字节流。
pub fn parse(bytes : Bytes) -> Workbook raise XlsError {
  let cfb = Cfb::open(bytes)
  let stream = cfb.workbook_stream()
  let records = parse_records(stream)
  let secs = sections(records)
  let mut globals_sec : Section? = None
  for s in secs {
    if s.dt == 0x0005 {
      globals_sec = Some(s)
    }
  }
  let g = match globals_sec {
    Some(s) => parse_globals(records, s)
    None => raise CorruptChain
  }
  let sheets : Array[Sheet] = []
  for bs in g.sheets {
    // BoundSheet8.dt 与 BOF.dt 是两套编码，别混用：
    //   BoundSheet8.dt = 0x00 工作表/对话框、0x01 宏表、0x02 图表、0x06 VBA 模块；
    //   BOF.dt        = 0x0005 全局区、0x0010 工作表、0x0020 图表、0x0040 宏表。
    // 先用前者挡掉明确的图表/宏表/模块（省一次定位），再以目标子流 BOF.dt 为准：
    // 只有 0x0010 才当工作表解析，否则图表子流会被读成一张同名空表。
    if bs.dt == 0x0001 || bs.dt == 0x0002 || bs.dt == 0x0006 {
      continue
    }
    let sec = section_at_offset(records, secs, bs.pos)
    if sec.dt != 0x0010 {
      continue
    }
    sheets.push(parse_sheet(records, sec, g, bs.name))
  }
  { sheets, datemode: g.datemode, }
}

///|
/// 按名字取表（表名区分大小写，与 Excel 一致）。
pub fn Workbook::sheet(self : Workbook, name : String) -> Sheet? {
  for s in self.sheets {
    if s.name() == name {
      return Some(s)
    }
  }
  None
}
