///|
/// F23–F28、F34：数值与类型层单元测试。用合成记录直接喂 parse_sheet。

///|
/// 造一条逻辑记录（单载荷段）。
fn mkrec(t : Int32, p : Bytes) -> Record {
  { rectype: t, offset: 0, segments: [p], }
}

///|
fn globals_for(
  xfs : Array[Int32],
  sst : Array[String],
  datemode : Int32,
) -> Globals {
  { datemode, xfs, formats: Map([]), sst, sheets: [], }
}

///|
fn run_sheet(recs : Array[Record], g : Globals) -> Sheet raise XlsError {
  let sec = { dt: 0x10, start: 0, stop: recs.length(), }
  parse_sheet(recs, sec, g, "T")
}

///|
test "F24 RK 解压四种组合" {
  // fInt + 无 fX100：42 → (42 << 2) | 0x02
  assert_eq(rk_value(170U), 42.0)
  // fInt + 负数：-7 → ((-7 << 2) | 0x02) 的无符号形式
  assert_eq(rk_value((-26).reinterpret_as_uint()), -7.0)
  // fInt + fX100：25 → 0.25
  assert_eq(rk_value(103U), 0.25)
  // double 高 30 位：1.5 的高位是 0x3FF80000
  assert_eq(rk_value(0x3FF80000U), 1.5)
  // double + fX100：1.5/100
  assert_eq(rk_value(0x3FF80001U), 0.015)
  // 边界：最大正 30 位整数
  assert_eq(rk_value(0x7FFFFFFEU), 536870911.0)
}

///|
test "F23 Number 单元格取 IEEE-754 小端" {
  let b = TBuf::new()
  b.u16(0)
  b.u16(1)
  b.u16(0)
  b.append(b"\x00\x00\x00\x00\x00\x00\x45\x40")
  let recs = [
    mkrec(0x0809, Bytes::make(0, b'\x00')),
    mkrec(0x0203, b.to_bytes()),
  ]
  let sheet = run_sheet(recs, globals_for([0], [], 0))
  assert_eq(cell_str(sheet.cell(0, 1)), "number:42")
  assert_eq(sheet.rows(), 1)
  assert_eq(sheet.cols(), 2)
}

///|
test "F25 MulRk 批量数值按 colFirst 递增落格" {
  let b = TBuf::new()
  b.u16(2)
  b.u16(1)
  b.u16(0)
  b.u32(170U)
  b.u16(0)
  b.u32(103U)
  b.u16(2)
  let recs = [
    mkrec(0x0809, Bytes::make(0, b'\x00')),
    mkrec(0x00BD, b.to_bytes()),
  ]
  let sheet = run_sheet(recs, globals_for([0], [], 0))
  assert_eq(cell_str(sheet.cell(2, 1)), "number:42")
  assert_eq(cell_str(sheet.cell(2, 2)), "number:0.25")
  assert_eq(cell_str(sheet.cell(2, 3)), "empty")
}

///|
test "F26 BoolErr：fError 决定布尔还是错误码" {
  let t = TBuf::new()
  t.u16(0)
  t.u16(0)
  t.u16(0)
  t.u8(1)
  t.u8(0)
  let e = TBuf::new()
  e.u16(0)
  e.u16(1)
  e.u16(0)
  e.u8(0x2A)
  e.u8(1)
  let recs = [
    mkrec(0x0809, Bytes::make(0, b'\x00')),
    mkrec(0x0205, t.to_bytes()),
    mkrec(0x0205, e.to_bytes()),
  ]
  let sheet = run_sheet(recs, globals_for([0], [], 0))
  assert_eq(cell_str(sheet.cell(0, 0)), "bool:true")
  assert_eq(cell_str(sheet.cell(0, 1)), "error:42")
}

///|
test "F27 BLANK / MULBLANK 不产出值，但校验边界" {
  let bl = TBuf::new()
  bl.u16(3)
  bl.u16(3)
  bl.u16(0)
  let mb = TBuf::new()
  mb.u16(4)
  mb.u16(0)
  mb.u16(0)
  mb.u16(0)
  mb.u16(0)
  mb.u16(5)
  let recs = [
    mkrec(0x0809, Bytes::make(0, b'\x00')),
    mkrec(0x0201, bl.to_bytes()),
    mkrec(0x00BE, mb.to_bytes()),
  ]
  let sheet = run_sheet(recs, globals_for([0], [], 0))
  assert_eq(cell_str(sheet.cell(3, 3)), "empty")
  assert_eq(sheet.rows(), 0)
  // 越界的 mulblank 末端列必须报 CorruptChain（F34）
  let bad = TBuf::new()
  bad.u16(0)
  bad.u16(0)
  bad.u16(0)
  bad.u16(0)
  bad.u16(0)
  bad.u16(300)
  let recs2 = [
    mkrec(0x0809, Bytes::make(0, b'\x00')),
    mkrec(0x00BE, bad.to_bytes()),
  ]
  assert_true(
    has_msg(
      err_of(() => run_sheet(recs2, globals_for([0], [], 0)) |> ignore),
      "F5",
    ),
  )
}

///|
/// FORMULA 载荷：row col ixfe 后面是 8 字节结果；特殊值需 bytes[12..14]==0xFFFF，
/// bytes[6] 为类型（0 串 / 1 布尔 / 2 错误 / 3 空），bytes[8] 为值。
fn formula_special(row : Int32, kind : Int32, value : Int32) -> Bytes {
  let b = TBuf::new()
  b.u16(row)
  b.u16(0)
  b.u16(0)
  b.u8(kind)
  b.u8(0)
  b.u8(value)
  b.zeros(3)
  b.u16(0xFFFF)
  b.to_bytes()
}

///|
test "F28 FORMULA 四种特殊缓存值 + 字符串后续 STRING" {
  let num = TBuf::new()
  num.u16(0)
  num.u16(0)
  num.u16(0)
  num.append(b"\x00\x00\x00\x00\x00\x00\x45\x40")
  // STRING(0x0207)：cch=2 flags=0 "ok"
  let st = TBuf::new()
  st.u16(2)
  st.u8(0)
  st.u8(0x6F)
  st.u8(0x6B)
  let recs = [
    mkrec(0x0809, Bytes::make(0, b'\x00')),
    mkrec(0x0006, num.to_bytes()),
    mkrec(0x0006, formula_special(1, 1, 1)),
    mkrec(0x0006, formula_special(2, 2, 0x07)),
    mkrec(0x0006, formula_special(3, 3, 0)),
    mkrec(0x0006, formula_special(4, 0, 0)),
    mkrec(0x0207, st.to_bytes()),
  ]
  let sheet = run_sheet(recs, globals_for([0], [], 0))
  assert_eq(cell_str(sheet.cell(0, 0)), "number:42")
  assert_eq(cell_str(sheet.cell(1, 0)), "bool:true")
  assert_eq(cell_str(sheet.cell(2, 0)), "error:7")
  assert_eq(cell_str(sheet.cell(3, 0)), "empty")
  assert_eq(cell_str(sheet.cell(4, 0)), "text:ok")
}

///|
test "F21 LabelSst 取串与 isst 越界" {
  let b = TBuf::new()
  b.u16(0)
  b.u16(7)
  b.u16(0)
  b.u32(0U)
  let recs = [
    mkrec(0x0809, Bytes::make(0, b'\x00')),
    mkrec(0x00FD, b.to_bytes()),
  ]
  let sheet = run_sheet(recs, globals_for([0], ["共享串"], 0))
  assert_eq(cell_str(sheet.cell(0, 7)), "text:共享串")
  let bad = TBuf::new()
  bad.u16(0)
  bad.u16(0)
  bad.u16(0)
  bad.u32(9U)
  let recs2 = [
    mkrec(0x0809, Bytes::make(0, b'\x00')),
    mkrec(0x00FD, bad.to_bytes()),
  ]
  assert_true(
    has_msg(
      err_of(() => run_sheet(recs2, globals_for([0], ["x"], 0)) |> ignore),
      "F21",
    ),
  )
}

///|
test "F34 行列边界：65535 行合法、256 列判损坏" {
  // 行字段是 u16，65535 是上限内最后一个合法行
  let row_max = TBuf::new()
  row_max.u16(65535)
  row_max.u16(0)
  row_max.u16(0)
  row_max.append(b"\x00\x00\x00\x00\x00\x00\x45\x40")
  let recs = [
    mkrec(0x0809, Bytes::make(0, b'\x00')),
    mkrec(0x0203, row_max.to_bytes()),
  ]
  let sheet = run_sheet(recs, globals_for([0], [], 0))
  assert_eq(cell_str(sheet.cell(65535, 0)), "number:42")
  assert_eq(sheet.rows(), 65536)
  // 列字段同样是 u16，但上限是 255（A..IV）
  let col_bad = TBuf::new()
  col_bad.u16(0)
  col_bad.u16(256)
  col_bad.u16(0)
  col_bad.append(b"\x00\x00\x00\x00\x00\x00\x45\x40")
  let recs2 = [
    mkrec(0x0809, Bytes::make(0, b'\x00')),
    mkrec(0x0203, col_bad.to_bytes()),
  ]
  assert_true(
    has_msg(
      err_of(() => run_sheet(recs2, globals_for([0], [], 0)) |> ignore),
      "F5",
    ),
  )
  // check_bounds 自身的三类越界
  assert_true(has_msg(err_of(() => check_bounds(65536, 0)), "F5"))
  assert_true(has_msg(err_of(() => check_bounds(-1, 0)), "F5"))
  assert_true(has_msg(err_of(() => check_bounds(0, 256)), "F5"))
  assert_eq(err_of(() => check_bounds(65535, 255)), "<ok>")
}

///|
test "F30 ixfe 越界报 BadXfIndex" {
  let b = TBuf::new()
  b.u16(0)
  b.u16(0)
  b.u16(9)
  b.append(b"\x00\x00\x00\x00\x00\x00\x45\x40")
  let recs = [
    mkrec(0x0809, Bytes::make(0, b'\x00')),
    mkrec(0x0203, b.to_bytes()),
  ]
  assert_true(
    has_msg(
      err_of(() => run_sheet(recs, globals_for([0], [], 0)) |> ignore),
      "F30",
    ),
  )
}

///|
test "F25 MulRk 载荷不足 6 字节时报损坏而不是静默跳过" {
  // 只有 row + colFirst 的畸形记录：旧实现算出 count = 0，整条记录被吞掉。
  let b = TBuf::new()
  b.u16(0)
  b.u16(0)
  let recs = [
    mkrec(0x0809, Bytes::make(0, b'\x00')),
    mkrec(0x00BD, b.to_bytes()),
  ]
  assert_true(
    has_msg(
      err_of(() => run_sheet(recs, globals_for([0], [], 0)) |> ignore),
      "F10",
    ),
  )
  // 空载荷同样按损坏处理
  let recs2 = [
    mkrec(0x0809, Bytes::make(0, b'\x00')),
    mkrec(0x00BD, Bytes::make(0, b'\x00')),
  ]
  assert_true(
    has_msg(
      err_of(() => run_sheet(recs2, globals_for([0], [], 0)) |> ignore),
      "F10",
    ),
  )
}
