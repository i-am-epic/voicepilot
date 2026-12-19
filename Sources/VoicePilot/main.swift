import AppKit
import ApplicationServices

/// Prints instead of drawing; used by the command-line modes.
final class TerminalUI: AgentUI {
  var autoYes = false
  func status(_ text: String) {}
  func confirm(_ question: String) async -> Bool {
    if autoYes { print("⚠︎ \(question) → allowed (--yes)"); return true }
    guard isatty(STDIN_FILENO) != 0 else { print("⚠︎ \(question) → not allowed (no terminal to ask)"); return false }
    print("⚠︎ \(question) [y/N] ", terminator: "")
    fflush(stdout)
    return (readLine() ?? "").lowercased().hasPrefix("y")
  }
  func showNumbers(_ items: [(Int, CGRect)]) { print("   (\(items.count) numbers shown)") }
  func hideNumbers() {}
  func highlight(_ frame: CGRect) {}
}

/// A pretend window from a JSON file, so the model can be tested without Accessibility access.
func loadFixture(_ path: String) throws -> Snapshot {
  struct F: Decodable { let app: String; let window: String; let elements: [E] }
  struct E: Decodable { let kind: String; let name: String; let value: String? }
  let f = try JSONDecoder().decode(F.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
  let roles = ["button": "AXButton", "link": "AXLink", "field": "AXTextField", "search": "AXTextField",
               "text area": "AXTextArea", "tab": "AXRadioButton", "checkbox": "AXCheckBox", "menu": "AXMenuBarItem",
               "menu item": "AXMenuItem", "row": "AXRow", "text": "AXStaticText", "heading": "AXHeading", "popup": "AXPopUpButton"]
  let dummy = AXUIElementCreateSystemWide()
  let els = f.elements.enumerated().map { i, e in
    Element(id: i + 1, ref: dummy, role: roles[e.kind] ?? "AXButton", subrole: e.kind == "search" ? "AXSearchField" : "",
            name: e.name, value: e.value ?? "", frame: CGRect(x: 10, y: 10 + i * 30, width: 100, height: 24),
            enabled: true, focused: false, parent: -1)
  }
  return Snapshot(pid: 0, appName: f.app, bundleID: "fixture", windowTitle: f.window,
                  windowFrame: CGRect(x: 0, y: 0, width: 1200, height: 900), elements: els, visited: els.count, ms: 0)
}

func option(_ name: String) -> String? {
  let a = CommandLine.arguments
  guard let i = a.firstIndex(of: name), i + 1 < a.count else { return nil }
  return a[i + 1]
}
func flag(_ name: String) -> Bool { CommandLine.arguments.contains(name) }
func positional() -> String {
  var out: [String] = []
  var skip = false
  for a in CommandLine.arguments.dropFirst(2) {
    if skip { skip = false; continue }
    if ["--app", "--fixture"].contains(a) { skip = true; continue }
    if a.hasPrefix("--") { continue }
    out.append(a)
  }
  return out.joined(separator: " ")
}

func bringToFront(_ name: String?) async {
  guard let name else { return }
  if let running = Apps.running(name) { running.activate() }
  else if let app = Apps.find(name) { _ = await Apps.open(app) }
  try? await Task.sleep(for: .milliseconds(700))
}

let usage = """
  VoicePilot: control your Mac by voice, with Apple's on-device speech and AI.

  voicepilot                      start the menu bar app (hold Right ⌥ to talk)
  voicepilot do "<request>"       run one request on the front app   [--app Safari] [--dry] [--yes]
  voicepilot dump                 list what's on screen, no screenshot [--app Mail]
  voicepilot parse "<request>"    show how the built-in grammar reads it
  voicepilot plan "<request>"     ask the model without doing anything [--fixture file.json | --app Mail]
  voicepilot hear <audio file>    transcribe a recording on-device
  voicepilot check                show what's switched on
  """

var cmd = CommandLine.arguments.dropFirst().first ?? "app"
if cmd.hasPrefix("-") { cmd = "app" }  // e.g. --dev, or flags macOS adds when opening an app

switch cmd {
case "app":
  let app = NSApplication.shared
  let controller = AppController()
  app.delegate = controller
  app.run()

case "check":
  let brain = Brain()
  print("Accessibility:      \(AX.trusted ? "on" : "off (System Settings → Privacy & Security → Accessibility)")")
  print("Apple Intelligence: \(brain.available ? "on" : brain.unavailableReason)")
  print("Apps found:         \(Apps.all.count)")
  Apps.loadShortcuts()
  print("Shortcuts found:    \(Apps.shortcutNames.count)")

case "parse":
  Apps.loadShortcuts()
  let text = positional()
  let parts = Commands.plan(text)
  print(parts.map { p -> String in
    switch p {
    case .intents(let i): return "built-in: " + i.map(\.description).joined(separator: " → ")
    case .model(let m): return "model: \"\(m)\""
    }
  }.joined(separator: "  |  "))

case "dump":
  await bringToFront(option("--app"))
  do {
    let s = try AX.snapshot()
    print("\(s.appName) — \"\(s.windowTitle)\": \(s.elements.count) kept of \(s.visited) read in \(String(format: "%.0f", s.ms)) ms")
    for e in s.elements where flag("--all") || e.isActionable || e.role == "AXHeading" { print("  " + e.line) }
  } catch { print(error); exit(1) }

case "plan":
  let brain = Brain()
  guard brain.available else { print(brain.unavailableReason); exit(1) }
  do {
    let snap: Snapshot
    if let f = option("--fixture") { snap = try loadFixture(f) } else { await bringToFront(option("--app")); snap = try AX.snapshot() }
    if !Brain.isQuestion(positional()) { brain.prewarm() }
    if Brain.isQuestion(positional()) {
      let (a, ms) = try await brain.answer(question: positional(), snap: snap)
      print(String(format: "%.0f ms  answer: %@", ms, a))
      exit(0)
    }
    let p = try await brain.plan(request: positional(), snap: snap, history: [])
    print(String(format: "%.0f ms  %@", p.ms, p.raw))
    for s in p.steps { print("  \(s.action) → \(s.target?.line ?? s.targetName) \(s.text.isEmpty ? "" : "\"\(s.text)\"")") }
  } catch { print(error); exit(1) }

case "do":
  Apps.loadShortcuts()
  let ui = TerminalUI()
  ui.autoYes = flag("--yes")
  let agent = Agent()
  agent.ui = ui
  agent.dryRun = flag("--dry")
  agent.speakAnswers = !flag("--quiet")
  await bringToFront(option("--app"))
  agent.prepare()
  await agent.handle(positional())
  try? await Task.sleep(for: .milliseconds(300))

case "render-setup":
  // Draws the setup window to a PNG, for checking its layout. `--done` shows the finished state.
  let out = URL(fileURLWithPath: positional())
  let done = flag("--done")
  await MainActor.run {
    _ = NSApplication.shared
    let m = SetupModel(listener: Listener(), brain: Brain(), preview: true)
    m.inApplications = done
    m.mic = .done
    m.speechModel = done ? .done : .working
    m.accessibility = done ? .done : .needed
    m.intelligence = done ? .done : .optional
    if done { m.heard = "Open Calculator."; m.result = "It worked. You're all set."; m.tried = true }
    SetupWindow.render(to: out, model: m, dark: flag("--dark"))
  }
  print("wrote \(out.path)")

case "send":
  // Only reaches an app started with --dev.
  DistributedNotificationCenter.default().postNotificationName(.init("local.voicepilot.command"), object: positional(), userInfo: nil, deliverImmediately: true)
  print("sent")

case "log":
  print((try? String(contentsOf: Log.url, encoding: .utf8))?.split(separator: "\n").suffix(40).joined(separator: "\n") ?? "no log yet")

case "hear":
  do {
    let t = Date()
    let text = try await Listener.transcribe(file: URL(fileURLWithPath: positional()))
    print(String(format: "\"%@\"  (%.0f ms)", text, Date().timeIntervalSince(t) * 1000))
  } catch { print(error); exit(1) }

default:
  print(usage)
}
