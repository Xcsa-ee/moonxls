///|
/// F16–F22 字符串层：SST 与 XLUnicodeRichExtendedString。
/// 核心难点是 F19：字符串跨 CONTINUE 时，续接段首字节是**新的标志字节**。

///|
/// 跨载荷段的游标：段 0 是记录载荷，段 1.. 是 CONTINUE。
priv struct SegCursor {
  segments : Array[Bytes]
  mut seg : Int32
  mut pos : Int32
}

///|
fn SegCursor::new(segments : Array[Bytes]) -> SegCursor {
  { segments, seg: 0, pos: 0, }
}

///|
fn SegCursor::exhausted(self : SegCursor) -> Bool {
  self.seg >= self.segments.length()
}

///|
/// 把游标推到下一个非空段；已无段可进时返回 false。
fn SegCursor::next_segment(self : SegCursor) -> Bool {
  self.seg = self.seg + 1
  self.pos = 0
  while !self.exhausted() && self.segments[self.seg].length() == 0 {
    self.seg = self.seg + 1
    self.pos = 0
  }
  !self.exhausted()
}

///|
/// 保证当前段还有字节可读；读完则顺延到下一段。
fn SegCursor::ensure(self : SegCursor) -> Unit raise XlsError {
  while !self.exhausted() && self.pos >= self.segments[self.seg].length() {
    if !self.next_segment() {
      raise TruncatedRecord
    }
  }
  if self.exhausted() {
    raise TruncatedRecord
  }
}

///|
/// 读 1 字节（裸读，不处理字符串标志字节）。
fn SegCursor::u8(self : SegCursor) -> Int32 raise XlsError {
  self.ensure()
  let b = self.segments[self.seg][self.pos].to_int() & 0xFF
  self.pos = self.pos + 1
  b
}

///|
fn SegCursor::u16(self : SegCursor) -> Int32 raise XlsError {
  let lo = self.u8()
  let hi = self.u8()
  lo | (hi << 8)
}

///|
fn SegCursor::u32(self : SegCursor) -> UInt32 raise XlsError {
  let b0 = self.u8().reinterpret_as_uint()
  let b1 = self.u8().reinterpret_as_uint()
  let b2 = self.u8().reinterpret_as_uint()
  let b3 = self.u8().reinterpret_as_uint()
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

///|
/// 跳过 n 字节（富文本 run、音注块等，见 F20）。
fn SegCursor::skip(self : SegCursor, n : Int32) -> Unit raise XlsError {
  let mut left = n
  while left > 0 {
    self.ensure()
    let avail = self.segments[self.seg].length() - self.pos
    if avail <= left {
      self.pos = self.pos + avail
      left = left - avail
    } else {
      self.pos = self.pos + left
      left = 0
    }
  }
}

///|
/// F17/F18/F19 解析一个 XLUnicodeRichExtendedString。
fn read_xl_unicode_rich_string(cur : SegCursor) -> String raise XlsError {
  let cch = cur.u16()
  let flags = cur.u8()
  let c_run = if (flags & 0x08) != 0 { cur.u16() } else { 0 }
  let cb_ext = if (flags & 0x04) != 0 {
    cur.u32().reinterpret_as_int()
  } else {
    0
  }
  let buf : Array[Byte] = []
  let mut compressed = (flags & 0x01) == 0
  let mut left = cch
  while left > 0 {
    cur.ensure()
    if cur.pos == 0 {
      // F19：续接段第一个字节是剩余字符的新宽度标志。
      compressed = (cur.u8() & 0x01) == 0
      cur.ensure()
    }
    let width = if compressed { 1 } else { 2 }
    let avail = (cur.segments[cur.seg].length() - cur.pos) / width
    if avail <= 0 {
      raise TruncatedRecord
    }
    let take = if avail < left { avail } else { left }
    let seg = cur.segments[cur.seg]
    let mut k = 0
    while k < take {
      if compressed {
        buf.push((seg[cur.pos + k].to_int() & 0xFF).to_byte())
        buf.push(0)
      } else {
        buf.push(seg[cur.pos + k * 2])
        buf.push(seg[cur.pos + k * 2 + 1])
      }
      k = k + 1
    }
    cur.pos = cur.pos + take * width
    left = left - take
  }
  cur.skip(c_run * 4)
  cur.skip(cb_ext)
  @utf16.decode_lossy(
    Bytes::from_array(buf).clamped_view(start=0, end=buf.length()),
    ignore_bom=true,
    endianness=@utf16.Endian::Little,
  )
}

///|
/// F16 SST：前 8 字节 cstTotal / cstUnique，随后 cstUnique 个字符串。
fn parse_sst(rec : Record) -> Array[String] raise XlsError {
  let cur = SegCursor::new(rec.segments)
  let _total = cur.u32()
  let unique = cur.u32().reinterpret_as_int()
  let budget = rec.payload().length() / 3 + 1
  let count = if unique < 0 || unique > budget * 8 {
    raise TruncatedRecord
  } else {
    unique
  }
  let out : Array[String] = []
  let mut i = 0
  while i < count {
    out.push(read_xl_unicode_rich_string(cur))
    i = i + 1
  }
  out
}

///|
/// F14 表名字段是 ShortXLUnicodeString：cch(u8) + grbit(u8) + 字符。
fn read_short_xl_unicode(cur : SegCursor) -> String raise XlsError {
  let cch = cur.u8()
  let flags = cur.u8()
  let compressed = (flags & 0x01) == 0
  let width = if compressed { 1 } else { 2 }
  let buf : Array[Byte] = []
  let mut i = 0
  while i < cch {
    if compressed {
      buf.push((cur.u8() & 0xFF).to_byte())
      buf.push(0)
    } else {
      let lo = cur.u8()
      let hi = cur.u8()
      buf.push(lo.to_byte())
      buf.push(hi.to_byte())
    }
    i = i + 1
  }
  let _ = width
  @utf16.decode_lossy(
    Bytes::from_array(buf).clamped_view(start=0, end=buf.length()),
    ignore_bom=true,
    endianness=@utf16.Endian::Little,
  )
}
