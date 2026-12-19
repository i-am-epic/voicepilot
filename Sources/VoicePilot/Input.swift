import AppKit
import CoreGraphics

/// Keyboard, scroll and (only as a fallback) mouse events.
enum Input {
  static let keyCodes: [String: CGKeyCode] = [
    "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11,
    "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21,
    "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31,
    "u": 32, "[": 33, "i": 34, "p": 35, "return": 36, "l": 37, "j": 38, "'": 39, "k": 40,
    ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "tab": 48, "space": 49,
    "`": 50, "delete": 51, "escape": 53, "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96,
    "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111, "home": 115,
    "pageup": 116, "forwarddelete": 117, "end": 119, "pagedown": 121, "left": 123,
    "right": 124, "down": 125, "up": 126,
  ]

  static let aliases: [String: String] = [
    "enter": "return", "esc": "escape", "backspace": "delete", "del": "delete",
    "spacebar": "space", "comma": ",", "period": ".", "dot": ".", "full stop": ".",
    "slash": "/", "semicolon": ";", "minus": "-", "dash": "-", "hyphen": "-", "equals": "=",
    "equal": "=", "plus": "=", "quote": "'", "apostrophe": "'", "backtick": "`",
    "left bracket": "[", "right bracket": "]", "backslash": "\\", "page up": "pageup",
    "page down": "pagedown", "forward delete": "forwarddelete", "up arrow": "up",
    "down arrow": "down", "left arrow": "left", "right arrow": "right", "arrow up": "up",
    "arrow down": "down", "arrow left": "left", "arrow right": "right", "one": "1", "two": "2",
    "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7", "eight": "8",
    "nine": "9", "zero": "0",
  ]

  static let modifierWords: [String: CGEventFlags] = [
    "cmd": .maskCommand, "command": .maskCommand, "shift": .maskShift, "opt": .maskAlternate,
    "option": .maskAlternate, "alt": .maskAlternate, "ctrl": .maskControl,
    "control": .maskControl, "fn": .maskSecondaryFn,
  ]

  struct Combo: CustomStringConvertible {
    let flags: CGEventFlags
    let key: CGKeyCode
    let keyName: String
    var description: String {
      var parts: [String] = []
      if flags.contains(.maskControl) { parts.append("ctrl") }
      if flags.contains(.maskAlternate) { parts.append("opt") }
      if flags.contains(.maskShift) { parts.append("shift") }
      if flags.contains(.maskCommand) { parts.append("cmd") }
      parts.append(keyName)
      return parts.joined(separator: "+")
    }
  }

  /// "command shift t", "cmd+t", "enter", "page down". Nil unless every word is understood.
  static func parseCombo(_ text: String) -> Combo? {
    var s = text.lowercased().replacingOccurrences(of: "+", with: " ")
      .replacingOccurrences(of: "-", with: " ").trimmingCharacters(in: .whitespaces)
    s = s.replacingOccurrences(of: "  ", with: " ")
    for (k, v) in aliases where k.contains(" ") { s = s.replacingOccurrences(of: k, with: v) }
    var flags: CGEventFlags = []
    var key: String?
    for w in s.split(separator: " ").map(String.init) {
      if w == "the" || w == "key" || w == "and" { continue }
      if let m = modifierWords[w] { flags.insert(m); continue }
      let name = aliases[w] ?? w
      guard keyCodes[name] != nil, key == nil else { return nil }
      key = name
    }
    guard let key, let code = keyCodes[key] else { return nil }
    return Combo(flags: flags, key: code, keyName: key)
  }

  static func press(_ c: Combo) {
    let src = CGEventSource(stateID: .hidSystemState)
    let down = CGEvent(keyboardEventSource: src, virtualKey: c.key, keyDown: true)
    let up = CGEvent(keyboardEventSource: src, virtualKey: c.key, keyDown: false)
    down?.flags = c.flags
    up?.flags = c.flags
    down?.post(tap: .cghidEventTap)
    usleep(8000)
    up?.post(tap: .cghidEventTap)
  }

  /// Characters on a US keyboard, typed as real key presses. Apps like
  /// Calculator, Terminal and games only react to real keys.
  static let shifted: [Character: Character] = [
    "~": "`", "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9",
    ")": "0", "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "<": ",", ">": ".", "?": "/",
  ]

  static func keyFor(_ ch: Character) -> (CGKeyCode, Bool)? {
    if ch == " " { return (49, false) }
    if ch == "\n" { return (36, false) }
    if ch == "\t" { return (48, false) }
    if let base = shifted[ch], let code = keyCodes[String(base)] { return (code, true) }
    let lower = Character(ch.lowercased())
    guard ch.isASCII, let code = keyCodes[String(lower)] else { return nil }
    return (code, ch.isUppercase)
  }

  /// Types text: real keys where possible, Unicode for everything else (é, emoji…).
  /// Never touches the clipboard.
  static func type(_ text: String) {
    let src = CGEventSource(stateID: .hidSystemState)
    for ch in text {
      if let (code, shift) = keyFor(ch) {
        let down = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false)
        down?.flags = shift ? .maskShift : []
        up?.flags = shift ? .maskShift : []
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
      } else {
        let units = Array(String(ch).utf16)
        for isDown in [true, false] {
          let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: isDown)
          units.withUnsafeBufferPointer { e?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: $0.baseAddress) }
          e?.post(tap: .cghidEventTap)
        }
      }
      usleep(3500)
    }
  }

  /// Scrolls the window at a point. The pointer isn't moved.
  static func scroll(lines: Int32, at point: CGPoint?) {
    let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0)
    if let point { e?.location = point }
    e?.post(tap: .cghidEventTap)
  }

  /// Last resort when an element can't be pressed: a real click, then the pointer goes back.
  static func click(at p: CGPoint, double: Bool = false, right: Bool = false) {
    let saved = CGEvent(source: nil)?.location
    let (downT, upT, btn): (CGEventType, CGEventType, CGMouseButton) =
      right ? (.rightMouseDown, .rightMouseUp, .right) : (.leftMouseDown, .leftMouseUp, .left)
    for n in 1...(double ? 2 : 1) {
      let d = CGEvent(mouseEventSource: nil, mouseType: downT, mouseCursorPosition: p, mouseButton: btn)
      let u = CGEvent(mouseEventSource: nil, mouseType: upT, mouseCursorPosition: p, mouseButton: btn)
      d?.setIntegerValueField(.mouseEventClickState, value: Int64(n))
      u?.setIntegerValueField(.mouseEventClickState, value: Int64(n))
      d?.post(tap: .cghidEventTap)
      usleep(12000)
      u?.post(tap: .cghidEventTap)
      usleep(30000)
    }
    if let saved { CGWarpMouseCursorPosition(saved) }
  }
}
