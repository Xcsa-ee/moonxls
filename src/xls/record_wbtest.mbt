///|
/// F10–F13 记录层单元测试。

///|
fn framed(t : Int32, payload : Bytes) -> Bytes {
  let b = TBuf::new()
  b.u16(t)
  b.u16(payload.length())
  b.append(payload)
  b.to_bytes()
}

///|
fn bof_payload(vers : Int32, dt : Int32) -> Bytes {
  let b = TBuf::new()
  b.u16(vers)
  b.u16(dt)
  b.zeros(12)
  b.to_bytes()
}

///|
fn bstream(parts : Array[Bytes]) -> Bytes {
  let b = TBuf::new()
  for p in parts {
    b.append(p)
  }
  b.to_bytes()
}

///|
test "F10 记录帧：4 字节头 + 载荷，顺序扫描" {
  let stream = bstream([
    framed(0x0809, bof_payload(0x0600, 0x0005)),
    framed(0x000A, Bytes::make(0, b'\x00')),
  ])
  let recs = parse_records(stream)
  assert_eq(recs.length(), 2)
  assert_eq(recs[0].rectype, 0x0809)
  assert_eq(recs[0].offset, 0)
  assert_eq(recs[0].payload().length(), 16)
  assert_eq(recs[1].rectype, 0x000A)
  assert_eq(recs[1].offset, 20)
  // 载荷长度声明超过流尾 → TruncatedRecord
  let bad = TBuf::new()
  bad.u16(0x000A)
  bad.u16(9)
  bad.u8(0)
  assert_true(
    has_msg(err_of(() => parse_records(bad.to_bytes()) |> ignore), "F10"),
  )
}

///|
test "F11 单条记录上限 8224 字节" {
  let ok = TBuf::new()
  ok.u16(0x1000)
  ok.u16(8224)
  ok.zeros(8224)
  assert_eq(parse_records(ok.to_bytes()).length(), 1)
  let over = TBuf::new()
  over.u16(0x1000)
  over.u16(8225)
  over.zeros(9000)
  assert_true(
    has_msg(err_of(() => parse_records(over.to_bytes()) |> ignore), "F10"),
  )
}

///|
test "F11 CONTINUE 合并为同一逻辑记录的多个载荷段" {
  let stream = bstream([
    framed(0x00FC, b"\x01\x02\x03\x04"),
    framed(0x003C, b"\x05\x06\x07"),
    framed(0x003C, b"\x08"),
    framed(0x000A, Bytes::make(0, b'\x00')),
  ])
  let recs = parse_records(stream)
  assert_eq(recs.length(), 2)
  assert_eq(recs[0].rectype, 0x00FC)
  assert_eq(recs[0].segments.length(), 3)
  assert_eq(recs[0].payload().length(), 4)
  assert_eq(recs[0].segments[2][0].to_int() & 0xFF, 8)
}

///|
test "F12 BOF 的 vers 与 dt" {
  let stream = bstream([
    framed(0x0809, bof_payload(0x0600, 0x0010)),
    framed(0x000A, Bytes::make(0, b'\x00')),
  ])
  let recs = parse_records(stream)
  let (vers, dt) = bof_vers_dt(recs[0])
  assert_eq(vers, 0x0600)
  assert_eq(dt, 0x0010)
  // vers 不是 0x0600（如 BIFF5 的 0x0500）必须报 UnsupportedBiffVersion
  let old = bstream([
    framed(0x0809, bof_payload(0x0500, 0x0005)),
    framed(0x000A, Bytes::make(0, b'\x00')),
  ])
  assert_true(
    has_msg(err_of(() => sections(parse_records(old)) |> ignore), "F12"),
  )
}

///|
test "F13 按 BOF/EOF 切分子流" {
  let stream = bstream([
    framed(0x0809, bof_payload(0x0600, 0x0005)),
    framed(0x0085, b"\x00\x00\x00\x00\x00\x00\x00\x00"),
    framed(0x000A, Bytes::make(0, b'\x00')),
    framed(0x0809, bof_payload(0x0600, 0x0010)),
    framed(0x0201, b"\x00\x00\x00\x00\x00\x00"),
    framed(0x000A, Bytes::make(0, b'\x00')),
  ])
  let secs = sections(parse_records(stream))
  assert_eq(secs.length(), 2)
  assert_eq(secs[0].dt, 0x0005)
  assert_eq(secs[0].start, 0)
  assert_eq(secs[0].stop, 2)
  assert_eq(secs[1].dt, 0x0010)
  assert_eq(secs[1].start, 3)
  assert_eq(secs[1].stop, 5)
  // 没有任何 BOF 的流同样按损坏处理
  assert_true(has_msg(err_of(() => sections([]) |> ignore), "F5"))
}
