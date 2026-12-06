///|
/// F36 错误模型：全部显式错误类型，越界/损坏一律返回错误而非 panic。
/// 前 7 个与规格 F36 的错误表一一对应；EncryptedWorkbook 是为 FILEPASS(0x002F) 补的第 8 个——
/// 加密工作簿不是「损坏」，必须能和其他错误区分开，不能靠 CorruptChain 顶替。
pub suberror XlsError {
  NotCompoundFile
  NoWorkbookStream
  TruncatedRecord
  UnsupportedBiffVersion
  BadSstIndex
  BadXfIndex
  CorruptChain
  EncryptedWorkbook
}

///|
/// 面向 CLI 的单行说明，便于报错时给人看。
pub fn XlsError::message(self : XlsError) -> String {
  match self {
    NotCompoundFile => "not a CFB/OLE2 compound file (bad signature, F1)"
    NoWorkbookStream => "no Workbook/Book stream in the directory (F9)"
    TruncatedRecord => "record or byte range runs past the end of stream (F10)"
    UnsupportedBiffVersion => "BOF vers is not 0x0600 (BIFF8 required, F12)"
    BadSstIndex => "LabelSst isst points outside the SST (F21)"
    BadXfIndex => "cell ixfe points outside the XF table (F30)"
    CorruptChain => "sector chain loops or leaves the file (F5/F8)"
    EncryptedWorkbook =>
      "workbook is encrypted: FILEPASS(0x002F) found, decryption is out of scope"
  }
}
