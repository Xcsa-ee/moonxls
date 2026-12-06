///|
/// F14、F16–F22 字符串层单元测试：压缩/非压缩、跨 CONTINUE 切换宽度、富文本跳过。

///|
/// 造一个压缩串（1 字节/字符）：cch(u16) + grbit + ASCII 字节。
fn comp_str(s : String) -> Bytes {
  let b = TBuf::new()
  let chars = s.to_array()
  b.u16(chars.length())
  b.u8(0)
  for c in chars {
    b.u8(c.to_int())
  }
  b.to_bytes()
}

///|
/// 造一个非压缩串（UTF-16LE）：cch(u16) + grbit=0x01 + 字符。
fn wide_str(s : String) -> Bytes {
  let b = TBuf::new()
  let chars = s.to_array()
  b.u16(chars.length())
  b.u8(0x01)
  for c in chars {
    b.u16(c.to_int())
  }
  b.to_bytes()
}

///|
test "F16/F17/F18 SST：每个串独立判定压缩位" {
  let body = TBuf::new()
  body.u32(2U)
  body.u32(2U)
  body.append(comp_str("abc"))
  body.append(wide_str("中文"))
  let rec = { rectype: 0x00FC, offset: 0, segments: [body.to_bytes()], }
  let sst = parse_sst(rec)
  assert_eq(sst.length(), 2)
  assert_eq(sst[0], "abc")
  assert_eq(sst[1], "中文")
}

///|
test "F19 字符串跨 CONTINUE：续接段首字节重定宽度" {
  // 段 0：cstTotal/cstUnique + cch=4 + 压缩标志 + "ab"
  let seg0 = TBuf::new()
  seg0.u32(1U)
  seg0.u32(1U)
  seg0.u16(4)
  seg0.u8(0)
  seg0.u8(0x61)
  seg0.u8(0x62)
  // 段 1：新的标志字节 0x01（宽字符）+ "中文"
  let seg1 = TBuf::new()
  seg1.u8(0x01)
  seg1.u16(0x4E2D)
  seg1.u16(0x6587)
  let rec = {
    rectype: 0x00FC,
    offset: 0,
    segments: [seg0.to_bytes(), seg1.to_bytes()],
  }
  let sst = parse_sst(rec)
  assert_eq(sst.length(), 1)
  assert_eq(sst[0], "ab中文")
  // 反向：宽 → 压缩，续接标志字节 0x00
  let a = TBuf::new()
  a.u16(2)
  a.u8(0x01)
  a.u16(0x4E2D)
  let b2 = TBuf::new()
  b2.u8(0x00)
  b2.u8(0x63)
  let cur = SegCursor::new([a.to_bytes(), b2.to_bytes()])
  assert_eq(read_xl_unicode_rich_string(cur), "中c")
}

///|
test "F20 富文本 run 与音注块只推进游标" {
  let b = TBuf::new()
  b.u16(2)
  b.u8(0x0C)
  b.u16(1)
  b.u32(4U)
  b.u8(0x61)
  b.u8(0x62)
  b.u32(0U)
  b.u32(0U)
  let cur = SegCursor::new([b.to_bytes()])
  assert_eq(read_xl_unicode_rich_string(cur), "ab")
  assert_eq(cur.pos, cur.segments[0].length())
}

///|
test "F14 表名 ShortXLUnicodeString 与 BoundSheet8" {
  // 压缩名字 "Sheet2"
  let c = TBuf::new()
  c.u8(6)
  c.u8(0)
  for ch in "Sheet2".to_array() {
    c.u8(ch.to_int())
  }
  assert_eq(read_short_xl_unicode(SegCursor::new([c.to_bytes()])), "Sheet2")
  // 非压缩名字 "第一页"
  let w = TBuf::new()
  w.u8(3)
  w.u8(1)
  for ch in "第一页".to_array() {
    w.u16(ch.to_int())
  }
  assert_eq(read_short_xl_unicode(SegCursor::new([w.to_bytes()])), "第一页")
  // BoundSheet8 载荷：lbPlyPos + hsState + dt + 名字；dt 的真实编码是 0x02 = 图表（不是 0x0020）
  let p = TBuf::new()
  p.u32(1234U)
  p.u8(0)
  p.u8(0x02)
  p.u8(3)
  p.u8(1)
  for ch in "第一页".to_array() {
    p.u16(ch.to_int())
  }
  let rec = { rectype: 0x0085, offset: 0, segments: [p.to_bytes()], }
  let bs = parse_boundsheet(rec)
  assert_eq(bs.pos, 1234)
  assert_eq(bs.dt, 0x0002)
  assert_eq(bs.name, "第一页")
}

///|
test "F22 公式字符串结果走 STRING 记录的 XLUnicodeString" {
  let p = TBuf::new()
  p.u16(2)
  p.u8(0x01)
  p.u16(0x4E2D)
  p.u16(0x6587)
  let rec = { rectype: 0x0207, offset: 0, segments: [p.to_bytes()], }
  assert_eq(read_xl_unicode_rich_string(SegCursor::new(rec.segments)), "中文")
}
