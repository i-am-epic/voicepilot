import AppKit
import ApplicationServices

/// One control or piece of text in the front window, read from the macOS
/// accessibility tree. No pixels are involved.
struct Element {
  let id: Int
  let ref: AXUIElement
  let role: String
  let subrole: String
  var name: String
  let value: String
  let frame: CGRect
  let enabled: Bool
  let focused: Bool
  let parent: Int

  static let actionableRoles: Set<String> = [
    "AXButton", "AXLink", "AXCheckBox", "AXRadioButton", "AXMenuItem", "AXMenuBarItem",
    "AXPopUpButton", "AXMenuButton", "AXTextField", "AXTextArea", "AXComboBox",
    "AXSearchField", "AXSlider", "AXRow", "AXCell", "AXDisclosureTriangle", "AXTab",
    "AXSwitch", "AXIncrementor", "AXDockItem",
  ]

  var isActionable: Bool { Element.actionableRoles.contains(role) }
  var isTextInput: Bool {
    ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(role)
      || subrole == "AXSearchField"
  }
  var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }

  var kind: String {
    if subrole == "AXSearchField" { return "search field" }
    switch role {
    case "AXButton", "AXMenuButton", "AXIncrementor":
      return subrole == "AXTabButton" ? "tab" : "button"
    case "AXLink": return "link"
    case "AXCheckBox", "AXSwitch": return subrole == "AXSwitch" ? "switch" : "checkbox"
    case "AXRadioButton", "AXTab": return "tab"
    case "AXMenuItem": return "menu item"
    case "AXMenuBarItem": return "menu"
    case "AXPopUpButton": return "popup"
    case "AXTextField", "AXComboBox", "AXSearchField": return "field"
    case "AXTextArea": return "text area"
    case "AXSlider": return "slider"
    case "AXRow", "AXCell": return "row"
    case "AXDisclosureTriangle": return "disclosure"
    case "AXHeading": return "heading"
    case "AXStaticText": return "text"
    case "AXImage": return "image"
    default: return role.replacingOccurrences(of: "AX", with: "").lowercased()
    }
  }

  /// One short line for the model or a log.
  var line: String {
    var s = "[\(id)] \(kind) \"\(name.prefix(60))\""
    if isTextInput, !value.isEmpty { s += " value=\"\(value.prefix(40))\"" }
    if role == "AXCheckBox" || subrole == "AXSwitch" { s += value == "1" ? " on" : " off" }
    if !enabled { s += " disabled" }
    if focused { s += " focused" }
    return s
  }
}

struct Snapshot {
  let pid: pid_t
  let appName: String
  let bundleID: String
  let windowTitle: String
  let windowFrame: CGRect
  let elements: [Element]
  let visited: Int
  let ms: Double
  let taken = Date()

  var actionable: [Element] { elements.filter { $0.isActionable && $0.enabled } }
  var focusedElement: Element? { elements.first { $0.focused && $0.isTextInput } }
  func element(_ id: Int) -> Element? { elements.first { $0.id == id } }
}

enum AXError2: Error, CustomStringConvertible {
  case notTrusted, noApp, noWindow
  var description: String {
    switch self {
    case .notTrusted:
      return "Accessibility access is off. Turn it on in System Settings → Privacy & Security → Accessibility."
    case .noApp: return "No app is in front."
    case .noWindow: return "The front app has no window I can read."
    }
  }
}

enum AX {
  static var trusted: Bool { AXIsProcessTrusted() }

  static func requestTrust() {
    let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
    _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
  }

  // Order matters: indexes below read from this list.
  private static let attrs: [String] = [
    kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
    kAXValueAttribute, kAXHelpAttribute, "AXPlaceholderValue", kAXPositionAttribute,
    kAXSizeAttribute, kAXEnabledAttribute, kAXFocusedAttribute, kAXChildrenAttribute,
    "AXIdentifier",
  ]

  private static var enhanced = Set<pid_t>()
  private static let chromium: Set<String> = [
    "com.google.Chrome", "com.google.Chrome.canary", "com.brave.Browser",
    "com.microsoft.edgemac", "company.thebrowser.Browser", "com.vivaldi.Vivaldi",
    "com.operasoftware.Opera", "org.chromium.Chromium",
  ]

  static func copy(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
  }

  @discardableResult
  static func set(_ e: AXUIElement, _ name: String, _ value: CFTypeRef) -> Bool {
    AXUIElementSetAttributeValue(e, name as CFString, value) == .success
  }

  private static func string(_ v: AnyObject?) -> String {
    guard let v else { return "" }
    if CFGetTypeID(v) == AXValueGetTypeID() { return "" }
    if let s = v as? String { return s }
    if let n = v as? NSNumber { return n.stringValue }
    if let a = v as? NSAttributedString { return a.string }
    return ""
  }

  private static func point(_ v: AnyObject?) -> CGPoint? {
    guard let v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
    var p = CGPoint.zero
    return AXValueGetValue(v as! AXValue, .cgPoint, &p) ? p : nil
  }

  private static func size(_ v: AnyObject?) -> CGSize? {
    guard let v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
    var s = CGSize.zero
    return AXValueGetValue(v as! AXValue, .cgSize, &s) ? s : nil
  }

  private static func isError(_ v: AnyObject) -> Bool {
    CFGetTypeID(v) == AXValueGetTypeID() && AXValueGetType(v as! AXValue) == .axError
  }

  /// Chrome and Electron build their accessibility tree only when asked.
  static func enableWebAccessibility(pid: pid_t, bundleID: String) {
    guard !enhanced.contains(pid) else { return }
    enhanced.insert(pid)
    let app = AXUIElementCreateApplication(pid)
    if chromium.contains(bundleID) { set(app, "AXEnhancedUserInterface", kCFBooleanTrue) }
    if !bundleID.hasPrefix("com.apple.") { set(app, "AXManualAccessibility", kCFBooleanTrue) }
  }

  /// The app in front right now. Asks the accessibility system first, because
  /// NSWorkspace's value can lag behind while an app is still activating.
  static func frontApp() -> NSRunningApplication? {
    if trusted, let v = copy(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute) {
      var pid: pid_t = 0
      if AXUIElementGetPid(v as! AXUIElement, &pid) == .success, let app = NSRunningApplication(processIdentifier: pid) { return app }
    }
    return NSWorkspace.shared.frontmostApplication
  }

  /// Reads the front window of an app, breadth first, keeping what's visible.
  static func snapshot(
    app: NSRunningApplication? = nil, maxNodes: Int = 3000, includeMenuBar: Bool = true, budget: TimeInterval = 0.6
  ) throws -> Snapshot {
    guard trusted else { throw AXError2.notTrusted }
    guard let app = app ?? frontApp() else { throw AXError2.noApp }
    let start = Date()
    let pid = app.processIdentifier
    let bundleID = app.bundleIdentifier ?? ""
    enableWebAccessibility(pid: pid, bundleID: bundleID)

    let appEl = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(appEl, 0.4)

    var window: AXUIElement?
    for attr in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
      if let w = copy(appEl, attr) { window = (w as! AXUIElement); break }
    }
    if window == nil, let ws = copy(appEl, kAXWindowsAttribute) as? [AXUIElement] {
      window = ws.first
    }
    // A sheet or dialog may be focused inside the window; it's a child, so the walk finds it.
    var roots: [AXUIElement] = []
    var windowTitle = ""
    var windowFrame = NSScreen.screens.first.map { CGRect(origin: .zero, size: $0.frame.size) } ?? .zero
    if let window {
      roots.append(window)
      windowTitle = string(copy(window, kAXTitleAttribute))
      if let p = point(copy(window, kAXPositionAttribute)), let s = size(copy(window, kAXSizeAttribute)) {
        windowFrame = CGRect(origin: p, size: s)
      }
    }
    if includeMenuBar, let bar = copy(appEl, kAXMenuBarAttribute) { roots.append(bar as! AXUIElement) }
    if roots.isEmpty { throw AXError2.noWindow }

    var out: [Element] = []
    var queue: [(AXUIElement, Int, Bool)] = roots.enumerated().map { ($0.element, -1, $0.offset == roots.count - 1 && includeMenuBar) }
    var head = 0
    var visited = 0
    let names = attrs as CFArray

    // Big web and Electron windows can have tens of thousands of nodes. Breadth
    // first means what we have when time runs out is the outer, visible layout.
    let deadline = start.addingTimeInterval(budget)
    while head < queue.count, visited < maxNodes, visited % 50 != 0 || Date() < deadline {
      let (el, parent, inMenuBar) = queue[head]
      head += 1
      visited += 1
      var raw: CFArray?
      guard AXUIElementCopyMultipleAttributeValues(el, names, AXCopyMultipleAttributeOptions(rawValue: 0), &raw) == .success,
        let vals = raw as? [AnyObject], vals.count == attrs.count
      else { continue }
      let v: [AnyObject?] = vals.map { isError($0) ? nil : $0 }

      let role = string(v[0])
      let subrole = string(v[1])
      let title = string(v[2])
      let desc = string(v[3])
      let value = string(v[4])
      let help = string(v[5])
      let placeholder = string(v[6])
      let pos = point(v[7]) ?? .zero
      let sz = size(v[8]) ?? .zero
      let enabled = (v[9] as? NSNumber)?.boolValue ?? true
      let focused = (v[10] as? NSNumber)?.boolValue ?? false
      let kids = (v[11] as? [AXUIElement]) ?? []
      let ident = string(v[12])
      let frame = CGRect(origin: pos, size: sz)

      // Open menus are walked; closed menu bar menus only show their title.
      let isMenuBarItem = role == "AXMenuBarItem"
      let isOpenMenu = role == "AXMenu" && sz.width > 1
      let visible = inMenuBar || (sz.width > 1 && sz.height > 1 && frame.intersects(windowFrame.insetBy(dx: -2, dy: -2))) || focused

      var name = title
      if name.isEmpty { name = desc }
      if name.isEmpty, ["AXStaticText", "AXHeading"].contains(role) { name = value }
      if name.isEmpty { name = placeholder }
      if name.isEmpty { name = help }
      if name.isEmpty, ["AXCloseButton": "Close", "AXMinimizeButton": "Minimize", "AXZoomButton": "Zoom", "AXFullScreenButton": "Full screen"][subrole] != nil {
        name = ["AXCloseButton": "Close", "AXMinimizeButton": "Minimize", "AXZoomButton": "Zoom", "AXFullScreenButton": "Full screen"][subrole]!
      }
      if name.isEmpty, !ident.isEmpty, !ident.hasPrefix("_NS"), ident.count < 40 { name = ident }
      name = name.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)

      var myIndex = parent
      let keep = visible && (Element.actionableRoles.contains(role) || ((role == "AXStaticText" || role == "AXHeading" || role == "AXImage") && !name.isEmpty))
      if keep {
        myIndex = out.count
        out.append(Element(id: out.count + 1, ref: el, role: role, subrole: subrole, name: name, value: (role == "AXStaticText" && name == value) ? "" : value, frame: frame, enabled: enabled, focused: focused, parent: parent))
      }

      if inMenuBar && isMenuBarItem && !isOpenMenu {
        // Only descend into a menu bar item if its menu is open (has a visible frame).
        if let menu = kids.first, let s = size(copy(menu, kAXSizeAttribute)), s.width > 1 {
          queue.append((menu, myIndex, true))
        }
        continue
      }
      if !visible && !inMenuBar && sz.width > 1 { continue }  // off-screen subtree
      for k in kids { queue.append((k, myIndex, inMenuBar)) }
    }

    // Name unnamed controls from text inside them, like a screen reader does.
    for i in out.indices where out[i].isActionable && out[i].name.isEmpty {
      if let child = out.first(where: { $0.parent == i && !$0.name.isEmpty }) {
        out[i].name = child.name
      }
    }

    return Snapshot(
      pid: pid, appName: app.localizedName ?? bundleID, bundleID: bundleID,
      windowTitle: windowTitle, windowFrame: windowFrame, elements: out, visited: visited,
      ms: Date().timeIntervalSince(start) * 1000)
  }

  // MARK: actions that don't move your mouse

  static func press(_ e: Element) -> Bool {
    if e.isTextInput { return focus(e) }
    if AXUIElementPerformAction(e.ref, kAXPressAction as CFString) == .success { return true }
    if ["AXRow", "AXCell"].contains(e.role), set(e.ref, kAXSelectedAttribute, kCFBooleanTrue) { return true }
    if AXUIElementPerformAction(e.ref, "AXPick" as CFString) == .success { return true }
    return false
  }

  static func focus(_ e: Element) -> Bool {
    set(e.ref, kAXFocusedAttribute, kCFBooleanTrue)
  }

  static func showMenu(_ e: Element) -> Bool {
    AXUIElementPerformAction(e.ref, kAXShowMenuAction as CFString) == .success
  }
}
