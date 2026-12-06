///|
/// F4/F10 基础字节读取：全部带越界检查，越界抛 TruncatedRecord 而不是 panic。
/// 偏移统一用 Int（.xls 上限远小于 2^31，扇区偏移在 cfb 层用 Int64 计算后再回落到 Int）。

///|
pub fn u8_at(bytes : Bytes, off : Int32) -> Int32 raise XlsError {
  if off < 0 || off >= bytes.length() {
    raise TruncatedRecord
  }
  // Byte::to_int() 会做符号扩展，这里统一按无符号取值
  bytes[off].to_int() & 0xFF
}

///|
pub fn u16_at(bytes : Bytes, off : Int32) -> Int32 raise XlsError {
  if off < 0 || off + 2 > bytes.length() {
    raise TruncatedRecord
  }
  (bytes[off].to_int() & 0xFF) | ((bytes[off + 1].to_int() & 0xFF) << 8)
}

///|
pub fn u32_at(bytes : Bytes, off : Int32) -> UInt32 raise XlsError {
  if off < 0 || off + 4 > bytes.length() {
    raise TruncatedRecord
  }
  bytes[off].to_uint() |
  (bytes[off + 1].to_uint() << 8) |
  (bytes[off + 2].to_uint() << 16) |
  (bytes[off + 3].to_uint() << 24)
}

///|
/// F7 目录项流大小在 v4 是 64 位字段。
pub fn u64_at(bytes : Bytes, off : Int32) -> UInt64 raise XlsError {
  if off < 0 || off + 8 > bytes.length() {
    raise TruncatedRecord
  }
  let lo = u32_at(bytes, off).to_uint64()
  let hi = u32_at(bytes, off + 4).to_uint64()
  lo | (hi << 32)
}

///|
/// F23/F28 IEEE-754 双精度小端。
pub fn f64_at(bytes : Bytes, off : Int32) -> Double raise XlsError {
  if off < 0 || off + 8 > bytes.length() {
    raise TruncatedRecord
  }
  u64_at(bytes, off).reinterpret_as_double()
}

///|
/// F12 BOF 载荷的 vers / dt 等两字节字段同样走这里。
pub fn slice(bytes : Bytes, start : Int32, len : Int32) -> Bytes raise XlsError {
  if start < 0 || len < 0 || start + len > bytes.length() {
    raise TruncatedRecord
  }
  if len == 0 {
    return Bytes::make(0, b'\x00')
  }
  bytes.exact_view(start~, end=start + len).to_owned()
}

///|
/// 稀疏单元格键：(row, col) → 单个 Int 键，保持 (row, col) 有序输出（F35）。
pub fn cell_key(row : Int32, col : Int32) -> Int32 {
  (row << 8) | col
}
