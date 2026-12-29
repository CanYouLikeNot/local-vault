import AppKit
import Foundation

@MainActor func checkProduct(in temporary: URL) throws {
  let board = NSPasteboard.withUniqueName()
  defer { board.releaseGlobally() }
  try UpdateChecks.require(PasswordPasteboard.write("", to: board) == nil, "reject empty copy")
  let first = PasswordPasteboard.write("fictional item", to: board)!
  try UpdateChecks.require(
    board.pasteboardItems?.count == 1
      && board.types?.contains(.init("org.nspasteboard.ConcealedType")) == true, "private marker")
  board.clearContents()
  board.setString("newer copy", forType: .string)
  PasswordPasteboard.clear(board, ifUnchanged: first)
  try UpdateChecks.require(board.string(forType: .string) == "newer copy", "intervening copy")
  let last = PasswordPasteboard.write("second fictional item", to: board)!
  PasswordPasteboard.clear(board, ifUnchanged: last)
  try UpdateChecks.require(board.string(forType: .string) == nil, "clear own item")
  print("Password clipboard checks passed on a private test pasteboard")
}
