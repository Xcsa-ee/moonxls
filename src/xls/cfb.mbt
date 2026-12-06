///|
/// F1–F9 容器层：CFB（Compound File Binary / OLE2）只读实现。
/// 只做取流所需的最小集合：头 → FAT/DIFAT → 目录 → Workbook 流。

///|
/// 扇区链终止与保留值（MS-CFB §2.2）。
let end_of_chain : UInt32 = 0xFFFFFFFE

///|
let free_sect : UInt32 = 0xFFFFFFFF

///|
let dif_sect : UInt32 = 0xFFFFFFFC

///|
let fat_sect : UInt32 = 0xFFFFFFFD

///|
/// F7 目录项。
priv struct DirEntry {
  name : String
  kind : Int32
  start : UInt32
  size : Int32
}

///|
/// F2–F8 解析后的容器视图。
priv struct Cfb {
  bytes : Bytes
  sector_size : Int32
  mini_sector_size : Int32
  mini_cutoff : Int32
  fat : Array[UInt32]
  mini_fat : Array[UInt32]
  entries : Array[DirEntry]
  mini_stream : Bytes
}

///|
/// F1 识别 CFB 文件：前 8 字节 D0 CF 11 E0 A1 B1 1A E1。
fn check_signature(bytes : Bytes) -> Unit raise XlsError {
  if bytes.length() < 512 {
    raise NotCompoundFile
  }
  let sig : Array[Int32] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
  let mut i = 0
  while i < 8 {
    if u8_at(bytes, i) != sig[i] {
      raise NotCompoundFile
    }
    i = i + 1
  }
}

///|
/// F4 扇区号 → 字节偏移：(n + 1) × 扇区大小，用 Int64 计算防溢出。
fn sector_offset(id : UInt32, sector_size : Int32) -> Int64 {
  (id.to_uint64().reinterpret_as_int64() + 1L) * sector_size.to_int64()
}

///|
/// 取一个完整扇区的字节；越界即报错（F4）。
fn read_sector_at(
  bytes : Bytes,
  sector_size : Int32,
  id : UInt32,
) -> Bytes raise XlsError {
  let start = sector_offset(id, sector_size)
  let end = start + sector_size.to_int64()
  if start < 0L || end > bytes.length().to_int64() {
    raise CorruptChain
  }
  let s = start.to_int()
  bytes.exact_view(start=s, end=s + sector_size).to_owned()
}

///|
/// F6 收集 FAT 扇区号：头内 109 项 + DIFAT 链。
fn collect_fat_sectors(
  bytes : Bytes,
  sector_size : Int32,
) -> Array[UInt32] raise XlsError {
  let ids : Array[UInt32] = []
  let num_fat = u32_at(bytes, 0x2C).reinterpret_as_int()
  let mut i = 0
  while i < 109 && ids.length() < num_fat {
    let id = u32_at(bytes, 0x4C + i * 4)
    if id != free_sect {
      ids.push(id)
    }
    i = i + 1
  }
  let mut difat_sector = u32_at(bytes, 0x44)
  let mut hops = 0
  let per_sector = sector_size / 4
  while difat_sector != end_of_chain &&
        difat_sector != free_sect &&
        ids.length() < num_fat {
    hops = hops + 1
    if hops > bytes.length() / sector_size + 1 {
      raise CorruptChain
    }
    let start64 = sector_offset(difat_sector, sector_size)
    let end64 = start64 + sector_size.to_int64()
    if start64 < 0L || end64 > bytes.length().to_int64() {
      raise CorruptChain
    }
    let start = start64.to_int()
    let mut k = 0
    while k < per_sector - 1 && ids.length() < num_fat {
      let id = u32_at(bytes, start + k * 4)
      if id != free_sect {
        ids.push(id)
      }
      k = k + 1
    }
    difat_sector = u32_at(bytes, start + (per_sector - 1) * 4)
  }
  ids
}

///|
/// F5 走 FAT 链：返回扇区号序列，终止于 ENDOFCHAIN；步数超过表长即判环。
fn follow_chain(
  fat : Array[UInt32],
  first : UInt32,
) -> Array[UInt32] raise XlsError {
  let out : Array[UInt32] = []
  let mut cur = first
  let mut steps = 0
  let limit = fat.length() + 1
  while cur != end_of_chain {
    if cur == free_sect || cur == fat_sect || cur == dif_sect {
      raise CorruptChain
    }
    let idx = cur.reinterpret_as_int()
    if idx < 0 || idx >= fat.length() {
      raise CorruptChain
    }
    out.push(cur)
    steps = steps + 1
    if steps > limit {
      raise CorruptChain
    }
    cur = fat[idx]
  }
  out
}

///|
/// F7 名字为 UTF-16LE + 2 字节字节长度（含结尾 NUL）。
fn entry_name(bytes : Bytes, off : Int32) -> String raise XlsError {
  let name_len = u16_at(bytes, off + 0x40)
  let mut units = name_len / 2
  if units > 0 {
    units = units - 1
  }
  if name_len > 64 {
    units = 0
  }
  let buf : Array[Byte] = []
  let mut i = 0
  while i < units {
    buf.push(bytes[off + i * 2])
    buf.push(bytes[off + i * 2 + 1])
    i = i + 1
  }
  @utf16.decode_lossy(
    Bytes::from_array(buf).clamped_view(start=0, end=buf.length()),
    ignore_bom=true,
    endianness=@utf16.Endian::Little,
  )
}

///|
/// 目录流按 128 字节目录项切分（F7）；v3 流大小只取低 32 位。
fn parse_entries(
  dir_stream : Bytes,
  major : Int32,
) -> Array[DirEntry] raise XlsError {
  let n = dir_stream.length() / 128
  let out : Array[DirEntry] = []
  let mut i = 0
  while i < n {
    let off = i * 128
    let kind = u8_at(dir_stream, off + 0x42)
    if kind != 0 {
      let lo = u32_at(dir_stream, off + 0x78)
      let hi = u32_at(dir_stream, off + 0x7C)
      let size = if major > 3 && hi != 0U {
        raise CorruptChain
      } else {
        lo.reinterpret_as_int()
      }
      out.push({
        name: entry_name(dir_stream, off),
        kind,
        start: u32_at(dir_stream, off + 0x74),
        size,
      })
    }
    i = i + 1
  }
  out
}

///|
/// 把扇区号序列拼成连续字节流。
fn read_chain_bytes(
  bytes : Bytes,
  sector_size : Int32,
  fat : Array[UInt32],
  first : UInt32,
  size : Int32,
) -> Bytes raise XlsError {
  let out : Array[Byte] = []
  let chain = follow_chain(fat, first)
  let mut i = 0
  while i < chain.length() && out.length() < size {
    let sector = read_sector_at(bytes, sector_size, chain[i])
    let mut k = 0
    while k < sector.length() && out.length() < size {
      out.push(sector[k])
      k = k + 1
    }
    i = i + 1
  }
  if out.length() < size {
    raise CorruptChain
  }
  Bytes::from_array(out)
}

///|
/// F8 Mini 流：64 字节小扇区，数据落在 Root 项的流里，经 MiniFAT 寻址。
fn read_mini_chain_bytes(
  mini_stream : Bytes,
  mini_sector_size : Int32,
  mini_fat : Array[UInt32],
  first : UInt32,
  size : Int32,
) -> Bytes raise XlsError {
  let out : Array[Byte] = []
  let chain = follow_chain(mini_fat, first)
  let mut i = 0
  while i < chain.length() && out.length() < size {
    let start = chain[i].reinterpret_as_int() * mini_sector_size
    if start < 0 || start + mini_sector_size > mini_stream.length() {
      raise CorruptChain
    }
    let mut k = 0
    while k < mini_sector_size && out.length() < size {
      out.push(mini_stream[start + k])
      k = k + 1
    }
    i = i + 1
  }
  if out.length() < size {
    raise CorruptChain
  }
  Bytes::from_array(out)
}

///|
/// F1–F9 打开容器，解析出目录项与两套 FAT。
fn Cfb::open(bytes : Bytes) -> Cfb raise XlsError {
  check_signature(bytes)
  let major = u16_at(bytes, 0x1A)
  let sector_size = match u16_at(bytes, 0x1E) {
    9 => 512
    12 => 4096
    _ => raise NotCompoundFile
  }
  let mini_shift = u16_at(bytes, 0x20)
  let mini_sector_size = if mini_shift >= 6 && mini_shift <= 12 {
    1 << mini_shift
  } else {
    64
  }
  let fat_ids = collect_fat_sectors(bytes, sector_size)
  let fat : Array[UInt32] = []
  for id in fat_ids {
    let sector = read_sector_at(bytes, sector_size, id)
    let mut i = 0
    while i + 4 <= sector.length() {
      fat.push(u32_at(sector, i))
      i = i + 4
    }
  }
  let dir_first = u32_at(bytes, 0x30)
  let dir_chain = follow_chain(fat, dir_first)
  let dir_stream = read_chain_bytes(
    bytes,
    sector_size,
    fat,
    dir_first,
    dir_chain.length() * sector_size,
  )
  let entries = parse_entries(dir_stream, major)
  let mini_fat : Array[UInt32] = []
  let first_mini = u32_at(bytes, 0x3C)
  let num_mini = u32_at(bytes, 0x40).reinterpret_as_int()
  if num_mini > 0 && first_mini != end_of_chain && first_mini != free_sect {
    let mini_sectors = read_chain_bytes(
      bytes,
      sector_size,
      fat,
      first_mini,
      num_mini * sector_size,
    )
    let mut i = 0
    while i + 4 <= mini_sectors.length() {
      mini_fat.push(u32_at(mini_sectors, i))
      i = i + 4
    }
  }
  let mut root_start = 0U
  let mut root_size = 0
  for e in entries {
    if e.kind == 5 {
      root_start = e.start
      root_size = e.size
    }
  }
  let mini_stream = if root_size > 0 {
    read_chain_bytes(bytes, sector_size, fat, root_start, root_size)
  } else {
    Bytes::make(0, b'\x00')
  }
  {
    bytes,
    sector_size,
    mini_sector_size,
    mini_cutoff: u32_at(bytes, 0x38).reinterpret_as_int(),
    fat,
    mini_fat,
    entries,
    mini_stream,
  }
}

///|
/// F8 取一条流：小流走 MiniFAT，大流走 FAT。
fn read_entry_stream(cfb : Cfb, entry : DirEntry) -> Bytes raise XlsError {
  if entry.kind == 5 {
    return cfb.mini_stream
  }
  if entry.size < cfb.mini_cutoff {
    read_mini_chain_bytes(
      cfb.mini_stream,
      cfb.mini_sector_size,
      cfb.mini_fat,
      entry.start,
      entry.size,
    )
  } else {
    read_chain_bytes(
      cfb.bytes,
      cfb.sector_size,
      cfb.fat,
      entry.start,
      entry.size,
    )
  }
}

///|
/// F9 定位 Workbook（BIFF8）或 Book（BIFF5/7）流。
fn Cfb::workbook_stream(self : Cfb) -> Bytes raise XlsError {
  let mut found : DirEntry? = None
  for e in self.entries {
    if e.kind == 2 && e.name == "Workbook" {
      found = Some(e)
    }
  }
  if found is None {
    for e in self.entries {
      if e.kind == 2 && e.name == "Book" {
        found = Some(e)
      }
    }
  }
  match found {
    Some(e) => read_entry_stream(self, e)
    None => raise NoWorkbookStream
  }
}
