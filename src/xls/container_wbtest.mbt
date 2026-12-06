///|
/// F1–F9 容器层单元测试：全部用合成字节，不依赖任何 .xls 文件。

///|
fn sig_header() -> TBuf {
  let b = TBuf::new()
  b.zeros(512)
  let sig : Array[Int32] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
  let mut i = 0
  while i < 8 {
    b.set8(i, sig[i])
    i = i + 1
  }
  b.set16(0x1A, 3)
  b.set16(0x1E, 9)
  b.set16(0x20, 6)
  b.set32(0x38, 4096U)
  b
}

///|
test "F1 签名不符报 NotCompoundFile" {
  let zero = TBuf::new()
  zero.zeros(512)
  assert_true(has_msg(err_of(() => check_signature(zero.to_bytes())), "F1"))
  let tiny : Bytes = b"\xD0\xCF\x11\xE0"
  assert_true(has_msg(err_of(() => check_signature(tiny)), "F1"))
  assert_eq(err_of(() => check_signature(sig_header().to_bytes())), "<ok>")
}

///|
test "F2 Sector Shift 只接受 0x0009 / 0x000C" {
  let bad = sig_header()
  bad.set16(0x1E, 0x0B)
  assert_true(has_msg(err_of(() => Cfb::open(bad.to_bytes()) |> ignore), "F1"))
  let big = sig_header()
  big.set16(0x1E, 0x000C)
  big.zeros(4096)
  assert_eq(err_of(() => check_signature(big.to_bytes())), "<ok>")
}

///|
test "F3/F4 头部字段与扇区寻址" {
  assert_eq(sector_offset(0U, 512), 512L)
  assert_eq(sector_offset(3U, 512), 2048L)
  assert_eq(sector_offset(0U, 4096), 4096L)
  let bytes = build_cfb(b"abcdef", false)
  let sec = read_sector_at(bytes, 512, 0U)
  assert_eq(sec.length(), 512)
  assert_eq(u8_at(sec, 0), 0x61)
  assert_true(
    has_msg(err_of(() => read_sector_at(bytes, 512, 99U) |> ignore), "F5"),
  )
}

///|
test "F5 FAT 链：正常终止、环、保留值" {
  let fat : Array[UInt32] = [1U, 2U, end_of_chain]
  assert_eq(follow_chain(fat, 0U).length(), 3)
  let looped : Array[UInt32] = [0U, end_of_chain]
  assert_true(has_msg(err_of(() => follow_chain(looped, 0U) |> ignore), "F5"))
  let bad_start : Array[UInt32] = [5U]
  assert_true(
    has_msg(err_of(() => follow_chain(bad_start, 0U) |> ignore), "F5"),
  )
  assert_true(
    has_msg(err_of(() => follow_chain(bad_start, free_sect) |> ignore), "F5"),
  )
  assert_true(
    has_msg(err_of(() => follow_chain(bad_start, fat_sect) |> ignore), "F5"),
  )
  assert_true(
    has_msg(err_of(() => follow_chain(bad_start, dif_sect) |> ignore), "F5"),
  )
}

///|
test "F6 DIFAT：109 项之外继续沿链收集" {
  let b = sig_header()
  b.set32(0x2C, 112U)
  b.set32(0x44, 0U)
  let mut i = 0
  while i < 109 {
    b.set32(0x4C + i * 4, (1000 + i).reinterpret_as_uint())
    i = i + 1
  }
  b.zeros(512)
  let sec = 512
  b.set32(sec + 0, 1109U)
  b.set32(sec + 4, 1110U)
  b.set32(sec + 8, 1111U)
  b.set32(sec + 12, end_of_chain)
  let ids = collect_fat_sectors(b.to_bytes(), 512)
  assert_eq(ids.length(), 112)
  assert_eq(ids[0].reinterpret_as_int(), 1000)
  assert_eq(ids[108].reinterpret_as_int(), 1108)
  assert_eq(ids[109].reinterpret_as_int(), 1109)
  assert_eq(ids[111].reinterpret_as_int(), 1111)
}

///|
test "F7 目录项：名字按 UTF-16LE 解析" {
  let b = TBuf::new()
  b.zeros(256)
  let n1 = b.name_utf16z(0, "SST")
  b.set16(0x40, n1)
  b.set8(0x42, 1)
  b.set32(0x74, 7U)
  b.set32(0x78, 99U)
  let off = 128
  let name_chars = "数据表".to_array()
  let mut k = 0
  while k < name_chars.length() {
    b.set8(off + k * 2, name_chars[k].to_int() & 0xFF)
    b.set8(off + k * 2 + 1, (name_chars[k].to_int() >> 8) & 0xFF)
    k = k + 1
  }
  b.set16(off + 0x40, (name_chars.length() + 1) * 2)
  b.set8(off + 0x42, 5)
  b.set32(off + 0x78, 4096U)
  let entries = parse_entries(b.to_bytes(), 3)
  assert_eq(entries.length(), 2)
  assert_eq(entries[0].name, "SST")
  assert_eq(entries[0].kind, 1)
  assert_eq(entries[1].name, "数据表")
  assert_eq(entries[1].kind, 5)
  assert_eq(entries[1].size, 4096)
}

///|
test "F8 大流走 FAT、小流走 MiniFAT，两者内容一致" {
  // 大流：>= 4096 字节（Mini 流截断阈值）走 FAT
  let big_buf = TBuf::new()
  big_buf.u16(0x0809)
  big_buf.zeros(4998)
  let wb_big = big_buf.to_bytes()
  let big = Cfb::open(build_cfb(wb_big, false))
  let s1 = big.workbook_stream()
  assert_eq(s1.length(), 5000)
  assert_eq(u16_at(s1, 0), 0x0809)
  // 小流：8 字节走 MiniFAT，数据在 Root 项流里
  let wb_small : Bytes = b"\x09\x08\x10\x00\x00\x06\x05\x00"
  let small = Cfb::open(build_cfb(wb_small, true))
  let s2 = small.workbook_stream()
  assert_eq(s2.length(), 8)
  assert_eq(u16_at(s2, 0), 0x0809)
  assert_eq(small.mini_stream.length(), 64)
  assert_eq(small.mini_sector_size, 64)
}

///|
test "F9 目录里没有 Workbook/Book 报 NoWorkbookStream" {
  let buf = TBuf::new()
  buf.u16(0x0809)
  buf.zeros(4998)
  let wb = buf.to_bytes()
  let bytes = build_cfb(wb, false)
  // 目录项在数据扇区之后：把 Workbook 项名字首字母 W 改成 X
  let dir_at = 512 + (wb.length() + 511) / 512 * 512
  let patched = TBuf::new()
  for i = 0; i < bytes.length(); i = i + 1 {
    patched.data.push(bytes[i])
  }
  patched.set8(dir_at + 128, 0x58)
  assert_true(
    has_msg(
      err_of(() => Cfb::open(patched.to_bytes()).workbook_stream() |> ignore),
      "F9",
    ),
  )
}
