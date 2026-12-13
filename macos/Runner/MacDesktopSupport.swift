import ApplicationServices

let shortcutModifierFlags: CGEventFlags = [
  .maskControl, .maskCommand, .maskAlternate, .maskShift,
]

struct ShortcutChord {
  let flags: CGEventFlags
  let keyCode: CGKeyCode?

  init?(_ value: String) {
    var flags: CGEventFlags = []
    var keyCode: CGKeyCode?
    for part in value.split(separator: "+").map(String.init) {
      switch part {
      case "Ctrl": flags.insert(.maskControl)
      case "Win": flags.insert(.maskCommand)
      case "Alt": flags.insert(.maskAlternate)
      case "Shift": flags.insert(.maskShift)
      default:
        guard keyCode == nil, let mapped = ShortcutChord.keyCodes[part] else { return nil }
        keyCode = mapped
      }
    }
    guard !flags.isEmpty else { return nil }
    self.flags = flags
    self.keyCode = keyCode
  }

  func matches(flags currentFlags: CGEventFlags, keyCode currentKeyCode: CGKeyCode?) -> Bool {
    currentFlags.intersection(shortcutModifierFlags) == flags && keyCode == currentKeyCode
  }

  private static let keyCodes: [String: CGKeyCode] = [
    "Space": 49,
    "A": 0, "B": 11, "C": 8, "D": 2, "E": 14, "F": 3, "G": 5,
    "H": 4, "I": 34, "J": 38, "K": 40, "L": 37, "M": 46, "N": 45,
    "O": 31, "P": 35, "Q": 12, "R": 15, "S": 1, "T": 17, "U": 32,
    "V": 9, "W": 13, "X": 7, "Y": 16, "Z": 6,
    "0": 29, "1": 18, "2": 19, "3": 20, "4": 21,
    "5": 23, "6": 22, "7": 26, "8": 28, "9": 25,
    "F1": 122, "F2": 120, "F3": 99, "F4": 118, "F5": 96, "F6": 97,
    "F7": 98, "F8": 100, "F9": 101, "F10": 109, "F11": 103, "F12": 111,
  ]
}

func unicodeEventChunks(_ text: String, limit: Int = 20) -> [[UInt16]] {
  precondition(limit >= 2)
  let units = Array(text.utf16)
  var chunks: [[UInt16]] = []
  var offset = 0
  while offset < units.count {
    var end = min(offset + limit, units.count)
    if end < units.count, (0xD800...0xDBFF).contains(units[end - 1]) {
      end -= 1
    }
    chunks.append(Array(units[offset..<end]))
    offset = end
  }
  return chunks
}
