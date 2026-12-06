///|
/// F10–F13 记录层：4 字节记录头（u16 类型 + u16 长度）+ 载荷；
/// CONTINUE(0x003C) 在读取时合并为同一逻辑记录的多个载荷段。

///|
let rec_bof : Int32 = 0x0809

///|
let rec_eof : Int32 = 0x000A

///|
let rec_continue : Int32 = 0x003C

///|
/// F11 单条记录载荷上限 8224 字节（0x2020）。
let max_record_payload : Int32 = 8224

///|
/// 一条逻辑记录：载荷段 0 是记录本身，其余是紧随的 CONTINUE。
priv struct Record {
  rectype : Int32
  offset : Int32
  segments : Array[Bytes]
}

///|
fn Record::payload(self : Record) -> Bytes {
  if self.segments.length() == 0 {
    return Bytes::make(0, b'\x00')
  }
  self.segments[0]
}

///|
/// F10 顺序扫描整条 BIFF 流；F11 合并 CONTINUE 并校验 8224 上限。
fn parse_records(stream : Bytes) -> Array[Record] raise XlsError {
  let out : Array[Record] = []
  let n = stream.length()
  let mut off = 0
  while off + 4 <= n {
    let rectype = u16_at(stream, off)
    let len = u16_at(stream, off + 2)
    if len > max_record_payload || off + 4 + len > n {
      raise TruncatedRecord
    }
    let segs : Array[Bytes] = []
    segs.push(slice(stream, off + 4, len))
    let start = off
    off = off + 4 + len
    while off + 4 <= n && u16_at(stream, off) == rec_continue {
      let l2 = u16_at(stream, off + 2)
      if l2 > max_record_payload || off + 4 + l2 > n {
        raise TruncatedRecord
      }
      segs.push(slice(stream, off + 4, l2))
      off = off + 4 + l2
    }
    out.push({ rectype, offset: start, segments: segs, })
  }
  out
}

///|
/// F12 BOF 载荷：vers（0x0600 = BIFF8）与 dt（子流类型）。
fn bof_vers_dt(rec : Record) -> (Int32, Int32) raise XlsError {
  let payload = rec.payload()
  (u16_at(payload, 0), u16_at(payload, 2))
}

///|
/// F13 一个子流：BOF 记录下标（含）到 EOF 记录下标（不含）。
priv struct Section {
  dt : Int32
  start : Int32
  stop : Int32
}

///|
/// F13 按 BOF/EOF 切分子流；vers 不是 BIFF8 即报 UnsupportedBiffVersion。
fn sections(records : Array[Record]) -> Array[Section] raise XlsError {
  let out : Array[Section] = []
  let n = records.length()
  let mut i = 0
  let mut seen_bof = false
  while i < n {
    if records[i].rectype == rec_bof {
      let (vers, dt) = bof_vers_dt(records[i])
      if vers != 0x0600 {
        raise UnsupportedBiffVersion
      }
      seen_bof = true
      let mut j = i + 1
      while j < n && records[j].rectype != rec_eof {
        j = j + 1
      }
      out.push({ dt, start: i, stop: j, })
      i = j + 1
    } else {
      i = i + 1
    }
  }
  if !seen_bof {
    raise CorruptChain
  }
  out
}
