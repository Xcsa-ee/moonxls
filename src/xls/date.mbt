///|
/// F29–F33 日期判定层：DATEMODE → XF.ifmt → FORMAT 串 → 序列号转日历日期。

///|
/// 向下取整的整数除法（MoonBit 的 / 向零截断）。
fn floor_div(a : Int32, b : Int32) -> Int32 {
  let q = a / b
  if a % b != 0 && (a < 0) != (b < 0) {
    q - 1
  } else {
    q
  }
}

///|
/// Howard Hinnant 的 days_from_civil：公历年月日 → 距 1970-01-01 的天数。
fn days_from_civil(y : Int32, m : Int32, d : Int32) -> Int32 {
  let yy = if m <= 2 { y - 1 } else { y }
  let era = floor_div(yy, 400)
  let yoe = yy - era * 400
  let mp = if m > 2 { m - 3 } else { m + 9 }
  let doy = (153 * mp + 2) / 5 + d - 1
  let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
  era * 146097 + doe - 719468
}

///|
/// civil_from_days：(年, 月, 日) ← 距 1970-01-01 的天数。
fn civil_from_days(z0 : Int32) -> (Int32, Int32, Int32) {
  let z = z0 + 719468
  let era = floor_div(z, 146097)
  let doe = z - era * 146097
  let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
  let y = yoe + era * 400
  let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
  let mp = (5 * doy + 2) / 153
  let d = doy - (153 * mp + 2) / 5 + 1
  let m = if mp < 10 { mp + 3 } else { mp - 9 }
  (if m <= 2 { y + 1 } else { y }, m, d)
}

///|
/// F32 内置日期/时间格式号：14–22、27–36、45–47、50–58（MS-XLS numFmtId 表）。
fn is_builtin_date_fmt(ifmt : Int32) -> Bool {
  (ifmt >= 14 && ifmt <= 22) ||
  (ifmt >= 27 && ifmt <= 36) ||
  (ifmt >= 45 && ifmt <= 47) ||
  (ifmt >= 50 && ifmt <= 58)
}

///|
/// F32 自定义格式串是否含未转义的日期/时间记号（y m d h s）。
/// 引号内字面量、反斜杠转义、下划线/星号填充符都跳过；[h]/[m]/[s] 属时间格式，计为日期。
fn format_has_date_token(fmt : String) -> Bool {
  let chars = fmt.to_array()
  let n = chars.length()
  let mut i = 0
  let mut in_quote = false
  while i < n {
    let c = chars[i]
    if c == '"' {
      in_quote = !in_quote
      i = i + 1
      continue
    }
    if in_quote {
      i = i + 1
      continue
    }
    if c == '\\' || c == '_' || c == '*' {
      i = i + 2
      continue
    }
    if c == '[' {
      let mut j = i + 1
      while j < n && chars[j] != ']' {
        j = j + 1
      }
      let mut k = i + 1
      while k < j {
        let lc = chars[k].to_ascii_lowercase()
        if lc == 'h' || lc == 'm' || lc == 's' {
          return true
        }
        k = k + 1
      }
      i = j + 1
      continue
    }
    let lc = c.to_ascii_lowercase()
    if lc == 'y' || lc == 'm' || lc == 'd' || lc == 'h' || lc == 's' {
      return true
    }
    i = i + 1
  }
  false
}

///|
/// F33 序列号 → 日历日期。
/// 1900 系统：serial 60 是虚构的 1900-02-29，故 serial >= 61 以 1899-12-30 为原点，
/// serial <= 59 以 1899-12-31 为原点；1904 系统原点为 1904-01-01。
/// 负数（Excel 无法显示）返回 None，调用方保留为数值。
fn serial_to_date(serial : Double, datemode : Int32) -> CellDate? {
  if serial.is_nan() || serial < 0.0 || serial > 2958465.0 {
    return None
  }
  let days = serial.floor()
  let frac = serial - days
  let mut ms = (frac * 86400000.0 + 0.5).to_int()
  let mut day_index = days.to_int()
  if ms >= 86400000 {
    ms = ms - 86400000
    day_index = day_index + 1
  }
  let (y, mo, d) = if datemode == 1 {
    civil_from_days(days_from_civil(1904, 1, 1) + day_index)
  } else if day_index == 60 {
    (1900, 2, 29)
  } else if day_index >= 61 {
    civil_from_days(days_from_civil(1899, 12, 30) + day_index)
  } else {
    civil_from_days(days_from_civil(1899, 12, 31) + day_index)
  }
  Some({
    year: y,
    month: mo,
    day: d,
    hour: ms / 3600000,
    minute: ms / 60000 % 60,
    second: ms / 1000 % 60,
    millis: ms % 1000,
  })
}
