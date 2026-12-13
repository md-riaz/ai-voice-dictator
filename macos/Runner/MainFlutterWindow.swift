import Cocoa
import ApplicationServices
import AVFoundation
import FlutterMacOS

private func writeNativeDiagnostic(_ event: String) {
  let directory = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Logs/AI Voice Dictator", isDirectory: true)
  let file = directory.appendingPathComponent("diagnostic.log")
  do {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let data = Data("\(ISO8601DateFormatter().string(from: Date())) \(event)\n".utf8)
    if FileManager.default.fileExists(atPath: file.path), let handle = try? FileHandle(forWritingTo: file) {
      handle.seekToEndOfFile()
      handle.write(data)
      handle.closeFile()
    } else {
      try data.write(to: file)
    }
  } catch {
    return
  }
}

private let shortcutModifierFlags: CGEventFlags = [
  .maskControl, .maskCommand, .maskAlternate, .maskShift,
]

class MainFlutterWindow: NSWindow {
  private var desktopBridge: MacDesktopBridge?

  override func awakeFromNib() {
    writeNativeDiagnostic("Native window initialization started")
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    desktopBridge = MacDesktopBridge(controller: flutterViewController)
    writeNativeDiagnostic("Flutter engine and desktop bridge initialized")

    super.awakeFromNib()
  }
}

private struct ShortcutChord {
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

private final class HudView: NSView {
  var state = "preparing" { didSet { needsDisplay = true } }
  var text = "" { didSet { needsDisplay = true } }
  var level = 0.0 { didSet { needsDisplay = true } }
  var animationAngle = 30.0 { didSet { needsDisplay = true } }

  override func draw(_ dirtyRect: NSRect) {
    let background = NSColor(srgbRed: 248 / 255, green: 250 / 255, blue: 252 / 255, alpha: 1)
    let border = NSColor(srgbRed: 199 / 255, green: 210 / 255, blue: 254 / 255, alpha: 1)
    let foreground = NSColor(srgbRed: 15 / 255, green: 23 / 255, blue: 42 / 255, alpha: 1)
    let accent: NSColor
    switch state {
    case "success": accent = NSColor(srgbRed: 16 / 255, green: 185 / 255, blue: 129 / 255, alpha: 1)
    case "error": accent = NSColor(srgbRed: 245 / 255, green: 158 / 255, blue: 11 / 255, alpha: 1)
    default: accent = NSColor(srgbRed: 79 / 255, green: 70 / 255, blue: 229 / 255, alpha: 1)
    }
    let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 16, yRadius: 16)
    background.setFill(); shape.fill()
    border.setStroke(); shape.lineWidth = 1; shape.stroke()
    accent.setStroke()
    let icon = NSBezierPath()
    icon.lineWidth = 3
    icon.lineCapStyle = .round
    let mid = bounds.midY
    switch state {
    case "listening":
      for (index, height) in [3.0, 6, 10, 6, 3].enumerated() {
        let h = 1 + floor(height * level)
        let x = 20 + CGFloat(index * 5)
        icon.move(to: NSPoint(x: x, y: mid - h)); icon.line(to: NSPoint(x: x, y: mid + h))
      }
    case "success":
      icon.move(to: NSPoint(x: 20, y: mid)); icon.line(to: NSPoint(x: 26, y: mid - 6)); icon.line(to: NSPoint(x: 40, y: mid + 8))
    case "preparing", "writing":
      icon.appendArc(withCenter: NSPoint(x: 30, y: mid), radius: 10, startAngle: animationAngle, endAngle: animationAngle + 270, clockwise: false)
    default:
      icon.move(to: NSPoint(x: 30, y: mid + 8)); icon.line(to: NSPoint(x: 30, y: mid - 3))
      icon.move(to: NSPoint(x: 30, y: mid - 9)); icon.line(to: NSPoint(x: 30, y: mid - 10))
    }
    icon.stroke()
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = state == "listening" ? .byTruncatingHead : .byTruncatingTail
    let font = NSFont.systemFont(ofSize: 14, weight: .semibold)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: foreground, .paragraphStyle: paragraph]
    let textHeight = font.ascender - font.descender + font.leading
    (text as NSString).draw(in: NSRect(x: 55, y: (bounds.height - textHeight) / 2, width: bounds.width - 71, height: textHeight + 3), withAttributes: attrs)
  }
}

private final class MacDesktopBridge {
  private let channel: FlutterMethodChannel
  private var hudPanel: NSPanel?
  private var hudView: HudView?
  private var hudTimer: Timer?
  private var hudState = "preparing"
  private var hudMessage = ""
  private var hudSeconds = 0
  private var hudLevel = 0.0
  private var eventTap: CFMachPort?
  private var runLoopSource: CFRunLoopSource?
  private var holdChord: ShortcutChord?
  private var translationChord: ShortcutChord?
  private var handsFreeChord: ShortcutChord?
  private var activeHold = false
  private var translating = false
  private var swallowedKey: CGKeyCode?
  private var recording = false
  private var clipboardSnapshot: [[NSPasteboard.PasteboardType: Data]]?

  init(controller: FlutterViewController) {
    channel = FlutterMethodChannel(
      name: "ai_voice_dictator/keys",
      binaryMessenger: controller.engine.binaryMessenger
    )
    channel.setMethodCallHandler { [weak self, weak controller] call, result in
      guard let self else { return result(FlutterError(code: "unavailable", message: nil, details: nil)) }
      switch call.method {
      case "available": result(self.startEventTap(prompt: true))
      case "configureShortcuts": result(self.configureShortcuts(call.arguments))
      case "setRecording":
        self.recording = call.arguments as? Bool ?? false
        result(nil)
      case "requestMicrophonePermission":
        AVCaptureDevice.requestAccess(for: .audio) { allowed in
          DispatchQueue.main.async { result(allowed) }
        }
      case "targetApplication":
        guard let target = call.arguments as? Int else { return result(nil) }
        let app = NSRunningApplication(processIdentifier: pid_t(target))
        result(app?.bundleIdentifier ?? app?.localizedName)
      case "focusedFieldStatus":
        DispatchQueue.global(qos: .userInitiated).async {
          let status = self.focusedFieldStatus()
          DispatchQueue.main.async { result(status) }
        }
      case "typeText": result(self.typeText(call.arguments))
      case "pasteText": self.pasteText(call.arguments, result: result)
      case "ensureWindowVisible":
        controller?.view.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        result(nil)
      case "updateHud":
        if let values = call.arguments as? [String: Any] {
          self.hudState = values["state"] as? String ?? "error"
          if self.hudState != "listening" { self.hudLevel = 0 }
          self.hudMessage = values["message"] as? String ?? ""
          self.hudSeconds = max(0, values["seconds"] as? Int ?? 0)
          self.refreshHud()
          if self.hudPanel?.isVisible == true { self.showHud() }
        }
        result(nil)
      case "updateHudLevel":
        if let values = call.arguments as? [String: Any],
           let level = values["level"] as? Double, level.isFinite {
          self.hudLevel = min(1, max(0, level))
          if self.hudState == "listening" { self.refreshHud() }
        }
        result(nil)
      case "showHud": self.showHud(); result(nil)
      case "hideHud":
        self.hudPanel?.orderOut(nil)
        self.updateHudAnimation()
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  deinit {
    hudTimer?.invalidate()
    if let source = runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: false) }
  }

  private func showHud() {
    if hudPanel == nil {
      let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 480, height: 64),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
      panel.isOpaque = false
      panel.alphaValue = 240.0 / 255.0
      panel.backgroundColor = .clear
      panel.hasShadow = true
      panel.level = .floating
      panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
      panel.ignoresMouseEvents = true
      panel.hidesOnDeactivate = false
      let view = HudView(frame: panel.contentRect(forFrameRect: panel.frame))
      panel.contentView = view
      hudPanel = panel
      hudView = view
    }
    refreshHud()
    if let panel = hudPanel, let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
      let frame = screen.visibleFrame
      let font = NSFont.systemFont(ofSize: 14, weight: .semibold)
      let textWidth = (hudView?.text as NSString? ?? "").size(withAttributes: [.font: font]).width
      let width = min(frame.width, min(560, max(340, textWidth + 71)))
      panel.setContentSize(NSSize(width: width, height: 64))
      panel.setFrameOrigin(NSPoint(x: frame.midX - width / 2, y: frame.minY + 32))
      panel.orderFrontRegardless()
      updateHudAnimation()
    }
  }

  private func updateHudAnimation() {
    let animate = hudPanel?.isVisible == true && (hudState == "preparing" || hudState == "writing")
    if animate && hudTimer == nil {
      hudTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
        self?.hudView?.animationAngle = Date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.96) * 375
      }
    } else if !animate {
      hudTimer?.invalidate()
      hudTimer = nil
    }
  }

  private func refreshHud() {
    let fallback: String
    switch hudState {
    case "preparing": fallback = "Please wait before speaking…"
    case "listening": fallback = "Speak now"
    case "writing": fallback = "Turning speech into text…"
    case "success": fallback = "Done"
    default: fallback = "Error occurred"
    }
    let fallbackText = hudState == "listening"
      ? String(format: "Speak now  %d:%02d", hudSeconds / 60, hudSeconds % 60) : fallback
    hudView?.state = hudState
    hudView?.text = hudMessage.isEmpty ? fallbackText : hudMessage
    hudView?.level = hudLevel
    updateHudAnimation()
  }

  private func focusedFieldStatus() -> String {
    guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication else { return "unknown" }
    let pid = app.processIdentifier
    let application = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(application, 2)
    var focused: CFTypeRef?
    guard AXUIElementCopyAttributeValue(application, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
          let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
    else { return "unknown" }
    let element = focused as! AXUIElement
    AXUIElementSetMessagingTimeout(element, 2)
    var role: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success,
          let role = role as? String
    else { return "unknown" }
    var subrole: CFTypeRef?
    let subroleResult = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
    guard subroleResult == .success || subroleResult == .attributeUnsupported || subroleResult == .noValue,
          NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    else { return "unknown" }
    if role == "AXSecureTextField" || (subrole as? String) == "AXSecureTextField" {
      return "password"
    }
    guard role == "AXTextField" || role == "AXTextArea" || role == "AXSearchField" || role == "AXComboBox" else {
      return "unknown"
    }
    return "other"
  }

  private func startEventTap(prompt: Bool) -> Bool {
    let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
    guard AXIsProcessTrustedWithOptions(options) else { return false }
    if eventTap != nil { return true }
    let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue)
      | (CGEventMask(1) << CGEventType.keyUp.rawValue)
      | (CGEventMask(1) << CGEventType.flagsChanged.rawValue)
    let callback: CGEventTapCallBack = { _, type, event, refcon in
      guard let refcon else { return Unmanaged.passUnretained(event) }
      return Unmanaged<MacDesktopBridge>.fromOpaque(refcon)
        .takeUnretainedValue().handleEvent(type: type, event: event)
    }
    guard let tap = CGEvent.tapCreate(
      tap: .cgSessionEventTap,
      place: .headInsertEventTap,
      options: .defaultTap,
      eventsOfInterest: CGEventMask(mask),
      callback: callback,
      userInfo: Unmanaged.passUnretained(self).toOpaque()
    ) else { return false }
    eventTap = tap
    let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
    runLoopSource = source
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    return true
  }

  private func configureShortcuts(_ arguments: Any?) -> Bool {
    guard startEventTap(prompt: true),
          let values = arguments as? [String: Any],
          let hold = ShortcutChord(values["hold"] as? String ?? ""),
          let translation = ShortcutChord(values["translation"] as? String ?? ""),
          let handsFree = ShortcutChord(values["handsFree"] as? String ?? "")
    else { return false }
    holdChord = hold
    translationChord = translation
    handsFreeChord = handsFree
    return true
  }

  private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
      return Unmanaged.passUnretained(event)
    }
    let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
    if recording && type == .keyDown && keyCode == 53 {
      emit("cancel")
      return nil
    }
    let currentFlags = event.flags.intersection(shortcutModifierFlags)
    if type == .keyUp, swallowedKey == keyCode {
      swallowedKey = nil
      return nil
    }
    if type == .keyDown, handsFreeChord?.matches(flags: currentFlags, keyCode: keyCode) == true {
      swallowedKey = keyCode
      activeHold = false
      translating = false
      emit("handsFree")
      return nil
    }
    if activeHold {
      let required = translating ? translationChord?.flags : holdChord?.flags
      if required?.isSubset(of: currentFlags) != true {
        activeHold = false
        translating = false
        emit("holdStop")
      } else if !translating, translationChord?.matches(flags: currentFlags, keyCode: nil) == true {
        translating = true
        emit("switchTranslation")
      }
      return Unmanaged.passUnretained(event)
    }
    if translationChord?.matches(flags: currentFlags, keyCode: nil) == true {
      activeHold = true
      translating = true
      emit("translationStart")
    } else if holdChord?.matches(flags: currentFlags, keyCode: nil) == true {
      activeHold = true
      translating = false
      emit("holdStart")
    }
    return Unmanaged.passUnretained(event)
  }

  private func emit(_ method: String) {
    let target = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
    DispatchQueue.main.async { [weak self] in
      self?.channel.invokeMethod(method, arguments: ["target": Int(target)])
    }
  }

  private func typeText(_ arguments: Any?) -> Bool {
    guard let values = arguments as? [String: Any],
          let text = values["text"] as? String,
          !text.isEmpty,
          targetMatches(values["target"])
    else { return false }
    let units = Array(text.utf16)
    var offset = 0
    while offset < units.count {
      var end = min(offset + 20, units.count)
      if end < units.count, end > offset, (0xD800...0xDBFF).contains(units[end - 1]) { end -= 1 }
      guard postUnicode(Array(units[offset..<end])) else { return false }
      offset = end
    }
    return true
  }

  private func postUnicode(_ units: [UInt16]) -> Bool {
    guard let source = CGEventSource(stateID: .hidSystemState),
          let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
          let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
    else { return false }
    units.withUnsafeBufferPointer { buffer in
      down.keyboardSetUnicodeString(stringLength: units.count, unicodeString: buffer.baseAddress!)
      up.keyboardSetUnicodeString(stringLength: units.count, unicodeString: buffer.baseAddress!)
    }
    down.flags = []
    up.flags = []
    down.post(tap: .cghidEventTap)
    up.post(tap: .cghidEventTap)
    return true
  }

  private func pasteText(_ arguments: Any?, result: @escaping FlutterResult) {
    guard let values = arguments as? [String: Any],
          let text = values["text"] as? String,
          !text.isEmpty,
          targetMatches(values["target"])
    else { return result(false) }
    let restore = values["restoreClipboard"] as? Bool ?? false
    if restore { clipboardSnapshot = snapshotPasteboard() }
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(text, forType: .string)
    guard let source = CGEventSource(stateID: .hidSystemState),
          let down = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true),
          let up = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false)
    else { return result(false) }
    down.flags = .maskCommand
    up.flags = .maskCommand
    down.post(tap: .cghidEventTap)
    up.post(tap: .cghidEventTap)
    result(true)
    if restore {
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(400)) { [weak self] in
        self?.restorePasteboard()
      }
    }
  }

  private func targetMatches(_ value: Any?) -> Bool {
    guard let target = (value as? NSNumber)?.intValue, target != 0 else { return false }
    return NSWorkspace.shared.frontmostApplication?.processIdentifier == pid_t(target)
  }

  private func snapshotPasteboard() -> [[NSPasteboard.PasteboardType: Data]] {
    NSPasteboard.general.pasteboardItems?.map { item in
      Dictionary(uniqueKeysWithValues: item.types.compactMap { type in
        item.data(forType: type).map { (type, $0) }
      })
    } ?? []
  }

  private func restorePasteboard() {
    guard let snapshot = clipboardSnapshot else { return }
    clipboardSnapshot = nil
    let items = snapshot.map { values -> NSPasteboardItem in
      let item = NSPasteboardItem()
      for (type, data) in values { item.setData(data, forType: type) }
      return item
    }
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.writeObjects(items)
  }
}
