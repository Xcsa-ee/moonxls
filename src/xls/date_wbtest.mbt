///|
/// F29–F33 日期判定层单元测试：DATEMODE / XF / FORMAT / 格式串记号 / 序列号换算。

///|
fn dtext(serial : Double, datemode : Int32) -> String {
  match serial_to_date(serial, datemode) {
    Some(d) => d.to_text()
    None => "<none>"
  }
}

///|
test "F33 1900 系统：serial 60 是虚构的 1900-02-29" {
  assert_eq(dtext(1.0, 0), "1900-01-01")
  assert_eq(dtext(59.0, 0), "1900-02-28")
  assert_eq(dtext(60.0, 0), "1900-02-29")
  assert_eq(dtext(61.0, 0), "1900-03-01")
  assert_eq(dtext(43890.0, 0), "2020-02-29")
  assert_eq(dtext(45444.5242592593, 0), "2024-06-01 12:34:56")
  // serial < 1 时 Excel 显示 1900-01-00，无法表达，统一落到 1899-12-31
  assert_eq(dtext(0.0, 0), "1899-12-31")
  assert_eq(dtext(0.5, 0), "1899-12-31 12:00:00")
  // Excel 允许的最大日期 9999-12-31
  assert_eq(dtext(2958465.0, 0), "9999-12-31")
  // 负数与超上限保留为数值
  assert_eq(dtext(-1.0, 0), "<none>")
  assert_eq(dtext(2958466.0, 0), "<none>")
}

///|
test "F33 1904 系统：原点 1904-01-01" {
  assert_eq(dtext(0.0, 1), "1904-01-01")
  assert_eq(dtext(1.0, 1), "1904-01-02")
  assert_eq(dtext(42428.0, 1), "2020-02-29")
  assert_eq(dtext(43982.5242592593, 1), "2024-06-01 12:34:56")
}

///|
test "F33 毫秒进位与日历往返" {
  // 0.999999999 会进位到下一天
  assert_eq(dtext(1.9999999999, 0), "1900-01-02")
  let (y, m, d) = civil_from_days(days_from_civil(2024, 2, 29))
  assert_eq(y, 2024)
  assert_eq(m, 2)
  assert_eq(d, 29)
  let (y2, m2, d2) = civil_from_days(days_from_civil(1900, 3, 1))
  assert_eq(y2, 1900)
  assert_eq(m2, 3)
  assert_eq(d2, 1)
  assert_eq(floor_div(-1, 2), -1)
  assert_eq(floor_div(7, 2), 3)
}

///|
test "F32 内置日期格式号集合" {
  assert_true(is_builtin_date_fmt(14))
  assert_true(is_builtin_date_fmt(22))
  assert_false(is_builtin_date_fmt(23))
  assert_true(is_builtin_date_fmt(27))
  assert_true(is_builtin_date_fmt(36))
  assert_false(is_builtin_date_fmt(37))
  assert_true(is_builtin_date_fmt(45))
  assert_true(is_builtin_date_fmt(47))
  assert_false(is_builtin_date_fmt(48))
  assert_true(is_builtin_date_fmt(50))
  assert_true(is_builtin_date_fmt(58))
  assert_false(is_builtin_date_fmt(59))
  assert_false(is_builtin_date_fmt(0))
  assert_false(is_builtin_date_fmt(49))
}

///|
test "F32 自定义格式串的日期记号判定" {
  assert_true(format_has_date_token("yyyy-mm-dd"))
  assert_true(format_has_date_token("h:mm:ss"))
  assert_true(format_has_date_token("yyyy\"年\"m\"月\"d\"日\""))
  // 引号内字面量不算
  assert_false(format_has_date_token("0.00\"y\""))
  // 反斜杠转义、下划线/星号填充符不算
  assert_false(format_has_date_token("0.00\\d"))
  assert_false(format_has_date_token("_(* #,##0.00_)"))
  // [h]/[m]/[s] 是经过时间格式，算日期；其它 [..] 是颜色/条件，不算
  assert_true(format_has_date_token("[h]:mm"))
  assert_true(format_has_date_token("[mm]:ss"))
  assert_false(format_has_date_token("[Red]0.00"))
  assert_false(format_has_date_token("General"))
  assert_false(format_has_date_token("#,##0.00"))
}

///|
/// 20 字节 XF 载荷，ifmt 在偏移 2。
fn xf_payload(ifmt : Int32) -> Bytes {
  let b = TBuf::new()
  b.u16(0)
  b.u16(ifmt)
  b.zeros(16)
  b.to_bytes()
}

///|
test "F29/F30/F31 全局区：DATEMODE、XF、FORMAT 串接到日期判定" {
  let fmt = TBuf::new()
  fmt.u16(164)
  fmt.u16(10)
  fmt.u8(0)
  for ch in "yyyy-mm-dd".to_array() {
    fmt.u8(ch.to_int())
  }
  let datemode = TBuf::new()
  datemode.u16(1)
  let recs = [
    mkrec(0x0809, Bytes::make(0, b'\x00')),
    mkrec(0x0022, datemode.to_bytes()),
    mkrec(0x00E0, xf_payload(0)),
    mkrec(0x00E0, xf_payload(14)),
    mkrec(0x00E0, xf_payload(164)),
    mkrec(0x00E0, xf_payload(165)),
    mkrec(0x041E, fmt.to_bytes()),
    mkrec(0x000A, Bytes::make(0, b'\x00')),
  ]
  let sec = { dt: 0x0005, start: 0, stop: recs.length(), }
  let g = parse_globals(recs, sec)
  assert_eq(g.datemode, 1)
  assert_eq(g.xfs.length(), 4)
  assert_eq(g.ifmt_of(0), 0)
  assert_eq(g.ifmt_of(1), 14)
  assert_eq(g.ifmt_of(2), 164)
  assert_false(g.is_date_cell(0))
  assert_true(g.is_date_cell(1))
  // 自定义格式：164 有 FORMAT 串 → 日期；165 没有串 → 不算日期
  assert_true(g.is_date_cell(2))
  assert_false(g.is_date_cell(3))
  // XF 下标越界报 BadXfIndex（F30）
  assert_true(has_msg(err_of(() => g.ifmt_of(99) |> ignore), "F30"))
}
