///|
/// F35–F37 单元格模型、工作表/工作簿容器与公开 API 的单元测试。

///|
test "F35 稀疏存储与 (row, col) 有序输出" {
  let s = Sheet::new("T")
  s.put(2, 1, Text("c"))
  s.put(0, 3, Number(1.0))
  s.put(0, 0, Bool(true))
  s.put(2, 1, Text("c2"))
  assert_eq(s.name(), "T")
  assert_eq(s.rows(), 3)
  assert_eq(s.cols(), 4)
  assert_eq(cell_str(s.cell(0, 0)), "bool:true")
  assert_eq(cell_str(s.cell(0, 3)), "number:1")
  assert_eq(cell_str(s.cell(2, 1)), "text:c2")
  // 表外一律 Empty
  assert_eq(cell_str(s.cell(9, 9)), "empty")
  let es = s.entries()
  assert_eq(es.length(), 3)
  assert_eq(es[0].0, 0)
  assert_eq(es[0].1, 0)
  assert_eq(es[1].1, 3)
  assert_eq(es[2].0, 2)
  assert_eq(es[2].1, 1)
}

///|
test "F33/F35 日期文本格式" {
  let d = {
    year: 2020,
    month: 2,
    day: 29,
    hour: 0,
    minute: 0,
    second: 0,
    millis: 0,
  }
  assert_eq(d.to_text(), "2020-02-29")
  let t = {
    year: 2024,
    month: 6,
    day: 1,
    hour: 9,
    minute: 5,
    second: 7,
    millis: 0,
  }
  assert_eq(t.to_text(), "2024-06-01 09:05:07")
  let fake = {
    year: 1900,
    month: 2,
    day: 29,
    hour: 0,
    minute: 0,
    second: 0,
    millis: 0,
  }
  assert_eq(fake.to_text(), "1900-02-29")
}

///|
test "F26/F28 错误码文本" {
  assert_eq(Cell::error_text(0x00), "#NULL!")
  assert_eq(Cell::error_text(0x07), "#DIV/0!")
  assert_eq(Cell::error_text(0x0F), "#VALUE!")
  assert_eq(Cell::error_text(0x17), "#REF!")
  assert_eq(Cell::error_text(0x1D), "#NAME?")
  assert_eq(Cell::error_text(0x24), "#NUM!")
  assert_eq(Cell::error_text(0x2A), "#N/A")
  assert_eq(Cell::error_text(0x2B), "#GETTING_DATA")
  assert_eq(Cell::error_text(0x99), "#ERR")
}

///|
test "F37 Workbook::sheet 按名字取表、区分大小写" {
  let a = Sheet::new("第一页")
  let b = Sheet::new("Sheet2")
  let wb : Workbook = { sheets: [a, b], datemode: 0, }
  assert_true(wb.sheet("第一页") is Some(_))
  assert_true(wb.sheet("Sheet2") is Some(_))
  assert_true(wb.sheet("sheet2") is None)
  assert_true(wb.sheet("不存在") is None)
  match wb.sheet("Sheet2") {
    Some(s) => assert_eq(s.name(), "Sheet2")
    None => fail("should find Sheet2")
  }
}

///|
test "F4/F35 稀疏键编码不串行" {
  assert_eq(cell_key(0, 1), 1)
  assert_eq(cell_key(0, 255), 255)
  assert_eq(cell_key(1, 0), 256)
  assert_eq(cell_key(65535, 255), 16777215)
  assert_true(cell_key(1, 0) > cell_key(0, 255))
}
