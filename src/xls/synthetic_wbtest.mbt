///|
/// 测试用字节缓冲：顺序拼接 + 定点回填，供合成 CFB / BIFF 流使用。
/// 只服务于 *_wbtest.mbt，不属产品代码。
struct TBuf {
  data : Array[Byte]
}

///|
fn TBuf::new() -> TBuf {
  { data: [], }
}

///|
fn TBuf::u8(self : TBuf, v : Int32) -> Unit {
  self.data.push((v & 0xFF).to_byte())
}

///|
fn TBuf::u16(self : TBuf, v : Int32) -> Unit {
  self.u8(v)
  self.u8(v >> 8)
}

///|
fn TBuf::u32(self : TBuf, v : UInt32) -> Unit {
  let i = v.reinterpret_as_int()
  self.u8(i)
  self.u8(i >> 8)
  self.u8(i >> 16)
  self.u8(i >> 24)
}

///|
fn TBuf::zeros(self : TBuf, n : Int32) -> Unit {
  let mut i = 0
  while i < n {
    self.u8(0)
    i = i + 1
  }
}

///|
/// 在指定偏移写入 UTF-16LE 名字（含结尾 NUL），返回字节长度。
fn TBuf::name_utf16z(self : TBuf, off : Int32, s : String) -> Int32 {
  let chars = s.to_array()
  let mut i = 0
  while i < chars.length() {
    self.set16(off + i * 2, chars[i].to_int())
    i = i + 1
  }
  self.set16(off + chars.length() * 2, 0)
  (chars.length() + 1) * 2
}

///|
fn TBuf::set8(self : TBuf, off : Int32, v : Int32) -> Unit {
  self.data[off] = (v & 0xFF).to_byte()
}

///|
fn TBuf::set16(self : TBuf, off : Int32, v : Int32) -> Unit {
  self.set8(off, v)
  self.set8(off + 1, v >> 8)
}

///|
fn TBuf::set32(self : TBuf, off : Int32, v : UInt32) -> Unit {
  let i = v.reinterpret_as_int()
  self.set8(off, i)
  self.set8(off + 1, i >> 8)
  self.set8(off + 2, i >> 16)
  self.set8(off + 3, i >> 24)
}

///|
fn TBuf::append(self : TBuf, src : Bytes) -> Unit {
  let mut i = 0
  while i < src.length() {
    self.data.push(src[i])
    i = i + 1
  }
}

///|
fn TBuf::copy_at(self : TBuf, off : Int32, src : Bytes) -> Unit {
  let mut i = 0
  while i < src.length() {
    self.set8(off + i, src[i].to_int() & 0xFF)
    i = i + 1
  }
}

///|
fn TBuf::to_bytes(self : TBuf) -> Bytes {
  Bytes::from_array(self.data)
}

///|
/// 取左闭右开的错误：把错误消息作为字符串返回，"<ok>" 表示没有报错。
fn err_of(f : () -> Unit raise XlsError) -> String {
  f() catch {
    e => return e.message()
  }
  "<ok>"
}

///|
fn has_msg(msg : String, key : String) -> Bool {
  msg.contains(key)
}

///|
/// 造一个 CFB 容器（F1–F9）：把 stream 放进 FAT 或 MiniFAT。
/// mini = true 时流走 MiniFAT（数据在 Root 项流里），用于覆盖 F8。
/// 扇区布局：数据扇区 0.. 起，随后是目录扇区、（MiniFAT 扇区、）FAT 扇区。
fn build_cfb(stream : Bytes, mini : Bool) -> Bytes {
  let unit = if mini { 64 } else { 512 }
  let size = stream.length()
  let count = if size == 0 { 1 } else { (size + unit - 1) / unit }
  let root_size = if mini { count * unit } else { 0 }
  let root_sectors = if mini { (root_size + 511) / 512 } else { 0 }
  let data_sectors = if mini { root_sectors } else { count }
  let dir_id = data_sectors
  let minifat_id = if mini { dir_id + 1 } else { -1 }
  let fat_id = dir_id + (if mini { 2 } else { 1 })
  let total = 512 + (fat_id + 1) * 512
  let b = TBuf::new()
  b.zeros(total)
  // ---- F1 签名 ----
  let sig : Array[Int32] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
  let mut i = 0
  while i < 8 {
    b.set8(i, sig[i])
    i = i + 1
  }
  // ---- F2/F3 文件头 ----
  b.set16(0x18, 0x003E)
  b.set16(0x1A, 3)
  b.set16(0x1C, 0xFFFE)
  b.set16(0x1E, 9)
  b.set16(0x20, 6)
  b.set32(0x2C, 1U)
  b.set32(0x30, dir_id.reinterpret_as_uint())
  b.set32(0x38, 4096U)
  b.set32(
    0x3C,
    (if mini { minifat_id } else { 0xFFFFFFFE }).reinterpret_as_uint(),
  )
  b.set32(0x40, (if mini { 1 } else { 0 }).reinterpret_as_uint())
  b.set32(0x44, 0xFFFFFFFEU)
  b.set32(0x48, 0U)
  b.set32(0x4C, fat_id.reinterpret_as_uint())
  // ---- 数据（两种布局都从扇区 0 起） ----
  b.copy_at(512, stream)
  // ---- F7 目录：Root(5) + Workbook(2) ----
  let dir = 512 + dir_id * 512
  let root_len = b.name_utf16z(dir, "Root Entry")
  b.set16(dir + 0x40, root_len)
  b.set8(dir + 0x42, 5)
  b.set32(dir + 0x74, (if mini { 0 } else { 0xFFFFFFFE }).reinterpret_as_uint())
  b.set32(dir + 0x78, root_size.reinterpret_as_uint())
  let wb = dir + 128
  let wb_len = b.name_utf16z(wb, "Workbook")
  b.set16(wb + 0x40, wb_len)
  b.set8(wb + 0x42, 2)
  b.set32(wb + 0x74, 0U)
  b.set32(wb + 0x78, size.reinterpret_as_uint())
  // ---- F5 FAT ----
  let fat = 512 + fat_id * 512
  let mut s = 0
  while s < data_sectors {
    let next = if s + 1 < data_sectors { s + 1 } else { 0xFFFFFFFE }
    b.set32(fat + s * 4, next.reinterpret_as_uint())
    s = s + 1
  }
  b.set32(fat + dir_id * 4, 0xFFFFFFFEU)
  b.set32(fat + fat_id * 4, 0xFFFFFFFDU)
  let mut rest = fat_id + 1
  while rest < 128 {
    b.set32(fat + rest * 4, 0xFFFFFFFFU)
    rest = rest + 1
  }
  // ---- F8 MiniFAT ----
  if mini {
    let mf = 512 + minifat_id * 512
    let mut m = 0
    while m < count {
      let next = if m + 1 < count { m + 1 } else { 0xFFFFFFFE }
      b.set32(mf + m * 4, next.reinterpret_as_uint())
      m = m + 1
    }
  }
  b.to_bytes()
}

///|
/// 单元格 → 可比较的字符串（测试断言用，避免给公开枚举加 Eq/Debug 约束）。
fn cell_str(c : Cell) -> String {
  match c {
    Empty => "empty"
    Number(v) => "number:" + v.to_string()
    Date(d) => "date:" + d.to_text()
    Bool(b) => if b { "bool:true" } else { "bool:false" }
    Text(s) => "text:" + s
    Error(e) => "error:" + e.to_string()
  }
}
