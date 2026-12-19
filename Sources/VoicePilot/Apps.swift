import AppKit

/// Installed apps and Shortcuts, so "open notes" or "run my morning shortcut" need no model.
enum Apps {
  struct App { let name: String; let url: URL }

  static let all: [App] = {
    var out: [String: App] = [:]
    let dirs = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                "/Applications/Utilities", NSHomeDirectory() + "/Applications",
                "/System/Library/CoreServices/Applications"]
    for d in dirs {
      guard let items = try? FileManager.default.contentsOfDirectory(atPath: d) else { continue }
      for i in items where i.hasSuffix(".app") {
        let name = String(i.dropLast(4))
        if out[name.lowercased()] == nil { out[name.lowercased()] = App(name: name, url: URL(fileURLWithPath: d).appendingPathComponent(i)) }
      }
    }
    // Finder lives elsewhere.
    out["finder"] = App(name: "Finder", url: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"))
    return Array(out.values)
  }()

  static let spoken: [String: String] = [
    "chrome": "Google Chrome", "google chrome": "Google Chrome", "vs code": "Visual Studio Code",
    "vscode": "Visual Studio Code", "code": "Visual Studio Code", "settings": "System Settings",
    "system preferences": "System Settings", "messages": "Messages", "imessage": "Messages",
    "word": "Microsoft Word", "excel": "Microsoft Excel", "powerpoint": "Microsoft PowerPoint",
    "outlook": "Microsoft Outlook", "teams": "Microsoft Teams", "terminal": "Terminal",
    "app store": "App Store", "facetime": "FaceTime", "whatsapp": "WhatsApp",
  ]

  static func find(_ spokenName: String) -> App? {
    let q = Matcher.normalize(spokenName)
    guard !q.isEmpty else { return nil }
    let target = spoken[q].map(Matcher.normalize) ?? q
    if let exact = all.first(where: { Matcher.normalize($0.name) == target }) { return exact }
    let scored = all.map { a -> (App, Double) in
      let n = Matcher.normalize(a.name)
      if n.hasPrefix(target + " ") || n.hasSuffix(" " + target) { return (a, 0.9) }
      return (a, Matcher.similarity(n, target))
    }.sorted { $0.1 > $1.1 }
    if let top = scored.first, top.1 >= 0.8 { return top.0 }
    return nil
  }

  static func open(_ app: App) async -> Bool {
    let cfg = NSWorkspace.OpenConfiguration()
    cfg.activates = true
    return (try? await NSWorkspace.shared.openApplication(at: app.url, configuration: cfg)) != nil
  }

  static func running(_ spokenName: String) -> NSRunningApplication? {
    let q = Matcher.normalize(spoken[Matcher.normalize(spokenName)] ?? spokenName)
    return NSWorkspace.shared.runningApplications.first {
      $0.activationPolicy == .regular && Matcher.normalize($0.localizedName ?? "") == q
    } ?? NSWorkspace.shared.runningApplications.first {
      $0.activationPolicy == .regular && Matcher.similarity(Matcher.normalize($0.localizedName ?? ""), q) > 0.8
    }
  }

  // MARK: Shortcuts app

  static var shortcutNames: [String] = []

  static func loadShortcuts() {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
    p.arguments = ["list"]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return }
    p.waitUntilExit()
    let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    shortcutNames = text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
  }

  static func findShortcut(_ spokenName: String) -> String? {
    let q = Matcher.normalize(spokenName).replacingOccurrences(of: " shortcut", with: "")
    return shortcutNames.first { Matcher.normalize($0) == q }
      ?? shortcutNames.max { Matcher.similarity(Matcher.normalize($0), q) < Matcher.similarity(Matcher.normalize($1), q) }
        .flatMap { Matcher.similarity(Matcher.normalize($0), q) > 0.75 ? $0 : nil }
  }

  static func runShortcut(_ name: String) -> Bool {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
    p.arguments = ["run", name]
    return (try? p.run()) != nil
  }
}
