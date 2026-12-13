import ApplicationServices
import XCTest

class RunnerTests: XCTestCase {
  func testModifierShortcutRequiresExactFlags() {
    guard let chord = ShortcutChord("Ctrl+Win") else {
      XCTFail("Expected a valid modifier shortcut")
      return
    }

    XCTAssertTrue(
      chord.matches(flags: [.maskControl, .maskCommand], keyCode: nil)
    )
    XCTAssertFalse(
      chord.matches(
        flags: [.maskControl, .maskCommand, .maskShift],
        keyCode: nil
      )
    )
  }

  func testHandsFreeShortcutMapsSpace() {
    guard let chord = ShortcutChord("Ctrl+Win+Space") else {
      XCTFail("Expected a valid hands-free shortcut")
      return
    }

    XCTAssertTrue(
      chord.matches(flags: [.maskControl, .maskCommand], keyCode: 49)
    )
    XCTAssertFalse(
      chord.matches(flags: [.maskControl, .maskCommand], keyCode: 48)
    )
  }

  func testUnicodeChunksKeepSurrogatePairsTogether() {
    let text = String(repeating: "ক", count: 19) + "😀খ"
    let chunks = unicodeEventChunks(text)

    XCTAssertEqual(chunks.map(\.count), [19, 3])
    XCTAssertEqual(String(decoding: chunks.flatMap { $0 }, as: UTF16.self), text)
  }
}
