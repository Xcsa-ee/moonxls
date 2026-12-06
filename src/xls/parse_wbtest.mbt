///|
/// F13/F14/F15/F37 端到端：合成一份最小 BIFF8 工作簿（全局区 + 一张表），
/// 从 CFB 一路解析到 Workbook/Sheet/Cell，验证公开 API。
/// 真实 .xls 的回归由 tests/diff.py 负责（F39/F40）。

///|
/// lb_ply < 0 时用真实 lbPlyPos，否则把 BoundSheet8 的 lbPlyPos 改成该值（用于 F15 反例）。
fn e2e_stream(lb_ply : Int32) -> Bytes {
  let g = TBuf::new()
  // ---- 全局区 ----
  g.append(framed(0x0809, bof_payload(0x0600, 0x0005)))
  let dm = TBuf::new()
  dm.u16(0)
  g.append(framed(0x0022, dm.to_bytes()))
  // XF0 = General（ifmt 0），XF1 = 内置日期（ifmt 14）
  g.append(framed(0x00E0, xf_payload(0)))
  g.append(framed(0x00E0, xf_payload(14)))
  // SST：一个非压缩串 "文本"
  let sst = TBuf::new()
  sst.u32(1U)
  sst.u32(1U)
  sst.append(wide_str("文本"))
  g.append(framed(0x00FC, sst.to_bytes()))
  // BoundSheet8：lbPlyPos 先占位
  let lb_pos_at = g.data.length() + 4
  let bs = TBuf::new()
  bs.u32(0U)
  bs.u8(0)
  bs.u8(0x00)
  bs.u8(6)
  bs.u8(0)
  for ch in "Sheet1".to_array() {
    bs.u8(ch.to_int())
  }
  g.append(framed(0x0085, bs.to_bytes()))
  g.append(framed(0x000A, Bytes::make(0, b'\x00')))
  // ---- 工作表区 ----
  let sheet_off = g.data.length()
  g.append(framed(0x0809, bof_payload(0x0600, 0x0010)))
  // A1：NUMBER 42（ixfe 0）
  let a1 = TBuf::new()
  a1.u16(0)
  a1.u16(0)
  a1.u16(0)
  a1.append(b"\x00\x00\x00\x00\x00\x00\x45\x40")
  g.append(framed(0x0203, a1.to_bytes()))
  // B1：RK 整数 42（ixfe 0）
  let b1 = TBuf::new()
  b1.u16(0)
  b1.u16(1)
  b1.u16(0)
  b1.u32(170U)
  g.append(framed(0x027E, b1.to_bytes()))
  // C1：LabelSst isst=0
  let c1 = TBuf::new()
  c1.u16(0)
  c1.u16(2)
  c1.u16(0)
  c1.u32(0U)
  g.append(framed(0x00FD, c1.to_bytes()))
  // A2：公式字符串结果 + STRING "ok"
  g.append(framed(0x0006, formula_special(1, 0, 0)))
  let st = TBuf::new()
  st.u16(2)
  st.u8(0)
  st.u8(0x6F)
  st.u8(0x6B)
  g.append(framed(0x0207, st.to_bytes()))
  // B2：BOOLERR true
  let b2 = TBuf::new()
  b2.u16(1)
  b2.u16(1)
  b2.u16(0)
  b2.u8(1)
  b2.u8(0)
  g.append(framed(0x0205, b2.to_bytes()))
  // C2：NUMBER 43890，ixfe=1（ifmt 14）→ 日期 2020-02-29
  let c2 = TBuf::new()
  c2.u16(1)
  c2.u16(2)
  c2.u16(1)
  c2.append(b"\x00\x00\x00\x00\x40\x6E\xE5\x40")
  g.append(framed(0x0203, c2.to_bytes()))
  // A3：BLANK
  let a3 = TBuf::new()
  a3.u16(2)
  a3.u16(0)
  a3.u16(0)
  g.append(framed(0x0201, a3.to_bytes()))
  g.append(framed(0x000A, Bytes::make(0, b'\x00')))
  // 回填 lbPlyPos
  let pos = if lb_ply < 0 { sheet_off } else { lb_ply }
  g.set32(lb_pos_at, pos.reinterpret_as_uint())
  g.to_bytes()
}

///|
/// F14 BoundSheet8 载荷：lbPlyPos + hsState + dt + 紧凑表名。
fn boundsheet_payload(pos : UInt32, dt : Int32, name : String) -> Bytes {
  let b = TBuf::new()
  b.u32(pos)
  b.u8(0)
  b.u8(dt)
  b.u8(name.length())
  b.u8(0)
  for ch in name.to_array() {
    b.u8(ch.to_int())
  }
  b.to_bytes()
}

///|
/// 一份同时声明工作表、图表、宏表、以及「BoundSheet8 说是工作表但 BOF 是图表」的流。
/// BoundSheet8.dt 用真实编码（0x00 工作表 / 0x01 宏表 / 0x02 图表），BOF.dt 用 0x0010/0x0020/0x0040。
fn mixed_stream() -> Bytes {
  let g = TBuf::new()
  g.append(framed(0x0809, bof_payload(0x0600, 0x0005)))
  let dm = TBuf::new()
  dm.u16(0)
  g.append(framed(0x0022, dm.to_bytes()))
  g.append(framed(0x00E0, xf_payload(0)))
  let at_sheet = g.data.length() + 4
  g.append(framed(0x0085, boundsheet_payload(0U, 0x00, "Sheet1")))
  let at_chart = g.data.length() + 4
  g.append(framed(0x0085, boundsheet_payload(0U, 0x02, "Chart1")))
  let at_macro = g.data.length() + 4
  g.append(framed(0x0085, boundsheet_payload(0U, 0x01, "Macro1")))
  let at_weird = g.data.length() + 4
  g.append(framed(0x0085, boundsheet_payload(0U, 0x00, "Weird1")))
  g.append(framed(0x000A, Bytes::make(0, b'\x00')))
  // 工作表子流：A1 = NUMBER 42
  let ws_off = g.data.length()
  g.append(framed(0x0809, bof_payload(0x0600, 0x0010)))
  let a1 = TBuf::new()
  a1.u16(0)
  a1.u16(0)
  a1.u16(0)
  a1.append(b"\x00\x00\x00\x00\x00\x00\x45\x40")
  g.append(framed(0x0203, a1.to_bytes()))
  g.append(framed(0x000A, Bytes::make(0, b'\x00')))
  // 图表子流：只有 BOF(0x0020)/EOF
  let ch_off = g.data.length()
  g.append(framed(0x0809, bof_payload(0x0600, 0x0020)))
  g.append(framed(0x000A, Bytes::make(0, b'\x00')))
  // 宏表子流：只有 BOF(0x0040)/EOF
  let mac_off = g.data.length()
  g.append(framed(0x0809, bof_payload(0x0600, 0x0040)))
  g.append(framed(0x000A, Bytes::make(0, b'\x00')))
  // Weird1 指向图表子流：BoundSheet8.dt 说是工作表，BOF 才是权威
  g.set32(at_sheet, ws_off.reinterpret_as_uint())
  g.set32(at_chart, ch_off.reinterpret_as_uint())
  g.set32(at_macro, mac_off.reinterpret_as_uint())
  g.set32(at_weird, ch_off.reinterpret_as_uint())
  g.to_bytes()
}

///|
test "F14/F15 dt 决定子流类型：图表与宏表不进 sheets" {
  let wb = parse(build_cfb(mixed_stream(), true))
  // 只有 BOF.dt=0x0010 的工作表被产出；图表/宏表若被当工作表解析会变成同名空表
  assert_eq(wb.sheets.length(), 1)
  assert_eq(wb.sheets[0].name(), "Sheet1")
  assert_eq(cell_str(wb.sheets[0].cell(0, 0)), "number:42")
  assert_true(wb.sheet("Chart1") is None)
  assert_true(wb.sheet("Macro1") is None)
  // BoundSheet8.dt=0x00 但 BOF.dt=0x0020 的也要按图表处理
  assert_true(wb.sheet("Weird1") is None)
}

///|
test "F13 FILEPASS 记录让 parse 直接报加密" {
  let g = TBuf::new()
  g.append(framed(0x0809, bof_payload(0x0600, 0x0005)))
  let fp = TBuf::new()
  fp.u16(1)
  fp.u16(1)
  fp.u8(0)
  fp.u8(0x41)
  g.append(framed(0x002F, fp.to_bytes()))
  g.append(framed(0x000A, Bytes::make(0, b'\x00')))
  let bytes = build_cfb(g.to_bytes(), true)
  assert_true(has_msg(err_of(() => parse(bytes) |> ignore), "FILEPASS"))
}

///|
test "F37 parse 端到端：表名、单元格类型与日期判定" {
  let stream = e2e_stream(-1)
  let bytes = build_cfb(stream, true)
  let wb = parse(bytes)
  assert_eq(wb.datemode, 0)
  assert_eq(wb.sheets.length(), 1)
  let s = wb.sheets[0]
  assert_eq(s.name(), "Sheet1")
  assert_eq(s.rows(), 2)
  assert_eq(s.cols(), 3)
  assert_eq(cell_str(s.cell(0, 0)), "number:42")
  assert_eq(cell_str(s.cell(0, 1)), "number:42")
  assert_eq(cell_str(s.cell(0, 2)), "text:文本")
  assert_eq(cell_str(s.cell(1, 0)), "text:ok")
  assert_eq(cell_str(s.cell(1, 1)), "bool:true")
  assert_eq(cell_str(s.cell(1, 2)), "date:2020-02-29")
  assert_eq(cell_str(s.cell(2, 0)), "empty")
  assert_true(wb.sheet("Sheet1") is Some(_))
}

///|
test "F15 lbPlyPos 指不到任何 BOF 时按损坏处理" {
  let stream = e2e_stream(3)
  let bytes = build_cfb(stream, true)
  assert_true(has_msg(err_of(() => parse(bytes) |> ignore), "F5"))
}

///|
test "F12 非 BIFF8 的 BOF 在公开 API 上就被拒绝" {
  // 把全局区 BOF 的 vers 改成 0x0500（BIFF5）
  let stream = e2e_stream(-1)
  let patched = TBuf::new()
  for i = 0; i < stream.length(); i = i + 1 {
    patched.data.push(stream[i])
  }
  patched.set8(4, 0x00)
  patched.set8(5, 0x05)
  let bytes = build_cfb(patched.to_bytes(), true)
  assert_true(has_msg(err_of(() => parse(bytes) |> ignore), "F12"))
}
