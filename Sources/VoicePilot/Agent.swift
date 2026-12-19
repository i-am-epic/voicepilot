import AppKit
import AVFoundation

/// What the agent needs from whatever is showing it (the menu bar app or the terminal).
protocol AgentUI: AnyObject {
  func status(_ text: String)
  func confirm(_ question: String) async -> Bool
  func showNumbers(_ items: [(Int, CGRect)])
  func hideNumbers()
  func highlight(_ frame: CGRect)
}

/// Turns a request into actions: built-in grammar first, Apple's model only when needed.
final class Agent {
  weak var ui: AgentUI?
  var dryRun = false
  var speakAnswers = true
  var log: (String) -> Void = { print($0) }

  let brain = Brain()
  private let voice = AVSpeechSynthesizer()
  private(set) var snapshot: Snapshot?
  private var numbered: [Int: Element] = [:]
  private var lastRepeatable: Intent?
  private(set) var cancelled = false
  var numbersShown: Bool { !numbered.isEmpty }

  static let messagingApps: Set<String> = [
    "com.apple.MobileSMS", "com.apple.mail", "com.tinyspeck.slackmacgap", "net.whatsapp.WhatsApp",
    "com.hnc.Discord", "ru.keepcoder.Telegram", "com.microsoft.teams2", "com.microsoft.Outlook",
  ]
  static let riskyWords = ["send", "delete", "remove", "erase", "trash", "buy", "purchase", "pay", "checkout",
                           "check out", "place order", "order now", "submit", "post", "publish", "transfer",
                           "unsubscribe", "sign out", "log out", "empty", "uninstall", "format", "reset"]

  func cancel() { cancelled = true }

  /// Called the moment you start talking: read the screen and load the model in parallel.
  func prepare() {
    cancelled = false
    brain.prewarm()
    snapshot = try? AX.snapshot(budget: 0.3)
  }

  /// Names on screen, given to the speech recognizer as hints.
  var speechHints: [String] {
    let names = (snapshot?.actionable ?? []).map(\.name).filter { $0.count > 2 && $0.count < 30 }
    return Array(Set(names)).prefix(80) + Apps.all.prefix(40).map(\.name)
  }

  private func refresh() throws -> Snapshot {
    let s = try AX.snapshot()
    snapshot = s
    return s
  }

  private func freshSnapshot(maxAge: TimeInterval = 1.0) throws -> Snapshot {
    if let s = snapshot, Date().timeIntervalSince(s.taken) < maxAge, s.pid == AX.frontApp()?.processIdentifier { return s }
    return try refresh()
  }

  // MARK: main entry

  func handle(_ request: String) async {
    let t0 = Date()
    let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { ui?.status("Didn't catch that"); return }
    cancelled = false

    let parts = Commands.plan(text, numbersShown: numbersShown)
    var usedModel = false
    for (index, part) in parts.enumerated() {
      if cancelled { break }
      switch part {
      case .intents(let intents):
        log("⚡︎ built-in: \(intents.map(\.description).joined(separator: " → "))")
        for (i, intent) in intents.enumerated() {
          if cancelled { break }
          do { try await run(intent) } catch { report(error); return }
          if i < intents.count - 1 || index < parts.count - 1 { try? await Task.sleep(for: .milliseconds(250)) }
        }
      case .model(let piece):
        guard brain.available else { report(brain.unavailableReason); return }
        do {
          // "Continue with Google": if it's the name of something on screen, just press it.
          if !Brain.isQuestion(piece), piece.split(separator: " ").count <= 6, let snap = try? freshSnapshot() {
            let (hit, _) = Matcher.best(piece, in: snap)
            // The name must account for every word said, so "reply to Sam saying thanks" never just presses Reply.
            let said = Matcher.tokens(piece).filter { !["the", "a", "an", "on", "button", "link"].contains($0) }
            let nameWords = Set(Matcher.tokens(hit?.element.name ?? ""))
            let covered = said.allSatisfy { nameWords.contains($0) } || Matcher.soundsLike(piece, hit?.element.name ?? "")
            if let hit, hit.element.isActionable, hit.score >= 60, covered {
              log(String(format: "⚡︎ \"%@\" is on screen (match %.0f), pressing it", piece, hit.score))
              try await confirmIfRisky("click \"\(hit.element.name)\" in \(snap.appName)", name: hit.element.name)
              if hit.element.isTextInput { _ = AX.focus(hit.element) } else { try await press(hit.element, in: snap) }
              continue
            }
          }
          usedModel = true
          log("🧠 for the model: \"\(piece)\"")
          if Brain.isQuestion(piece) {
            let snap = try freshSnapshot()
            ui?.status("Reading the screen…")
            let (reply, ms) = try await brain.answer(question: piece, snap: snap)
            log(String(format: "🧠 answer %.0f ms", ms))
            say(reply)
          } else {
            try await think(piece)
          }
        } catch { report(error); return }
      }
    }
    log(String(format: "✓ done in %.0f ms%@", Date().timeIntervalSince(t0) * 1000, usedModel ? "" : " (no model)"))
  }

  private func report(_ error: Any) {
    let msg = "\(error)"
    log("✗ \(msg)")
    ui?.status(msg)
  }

  private func say(_ text: String) {
    ui?.status(text)
    log("💬 \(text)")
    guard speakAnswers, !dryRun else { return }
    voice.stopSpeaking(at: .immediate)
    voice.speak(AVSpeechUtterance(string: text))
  }

  // MARK: model path

  private func think(_ request: String) async throws {
    var history: [String] = []
    for round in 1...3 {
      if cancelled { return }
      let snap = try (round == 1 ? freshSnapshot() : refresh())
      ui?.status(round == 1 ? "Thinking…" : "Next step…")
      let plan = try await brain.plan(request: request, snap: snap, history: history)
      log(String(format: "🧠 model %.0f ms: %@", plan.ms, plan.raw.replacingOccurrences(of: "\n", with: " ")))
      if plan.steps.isEmpty { say("I'm not sure how to do that here."); return }
      // A short request names a thing ("Continue with Google"). If the model's pick shares
      // no word or sound with it, the thing isn't on screen: say so instead of clicking a guess.
      let said = Matcher.tokens(request).filter { !Matcher.generic.contains($0) }
      if round == 1, said.count <= 4, let first = plan.steps.first, first.action == "click", let t = first.target {
        let name = Set(Matcher.tokens(t.name))
        if !said.contains(where: { w in name.contains { $0.hasPrefix(w) || w.hasPrefix($0) } }) && !Matcher.soundsLike(request, t.name) {
          log("  model picked \"\(t.name)\", unrelated to the request; not clicking")
          throw Failure("I can't see \"\(request)\" in \(snap.appName).")
        }
      }
      for step in plan.steps {
        if cancelled { return }
        guard let intent = intent(for: step) else { continue }
        if case .stop = intent { continue }
        if case .typeInto = intent { try await run(intent, element: step.target) }
        else if case .click = intent { try await run(intent, element: step.target) }
        else { try await run(intent) }
        history.append(intent.description)
        try? await Task.sleep(for: .milliseconds(200))
      }
      if !plan.more || plan.steps.contains(where: { $0.action == "say" }) { return }
      try? await Task.sleep(for: .milliseconds(400))  // let the new screen draw
    }
  }

  private func intent(for step: Brain.Step) -> Intent? {
    switch step.action {
    case "click": return step.target.flatMap { $0.isActionable ? .click($0.name) : nil }
    case "type":
      if let t = step.target, t.isTextInput { return .typeInto(field: t.name, text: step.text) }
      // Not a field (the model named a row or heading): type where the cursor is.
      return step.text.isEmpty ? nil : .typeText(step.text)
    case "key": return Input.parseCombo(step.text).map { .key($0, step.text) }
    case "scroll": return .scroll(step.text.lowercased().contains("up") ? 6 : -6)
    case "open":
      if let u = Commands.looksLikeWebAddress(step.text) { return .url(u) }
      return Apps.find(step.text).map { .open($0.name) }
    case "say":
      say(step.text)
      return nil
    default: return nil
    }
  }

  // MARK: doing things

  private func confirmIfRisky(_ what: String, name: String = "", combo: Input.Combo? = nil) async throws {
    let lower = Matcher.normalize(name)
    var risky = Agent.riskyWords.contains { (" " + lower + " ").contains(" " + $0 + " ") }
    let bundle = AX.frontApp()?.bundleIdentifier ?? ""
    if let combo {
      let sends = ["return"].contains(combo.keyName) && Agent.messagingApps.contains(bundle)
      let deletes = ["delete", "forwarddelete"].contains(combo.keyName) && (snapshot?.focusedElement == nil || combo.flags.contains(.maskCommand))
      risky = risky || sends || deletes
    }
    guard risky else { return }
    let ok = await ui?.confirm("Allow: \(what)?") ?? false
    if !ok { cancelled = true; throw Failure("Cancelled. Nothing was done.") }
  }

  static func volume() -> (level: Int, muted: Bool) { (Int((Volume.get() * 100).rounded()), Volume.muted()) }
  static func setVolume(_ level: Int) { Volume.set(Float(level) / 100); if level > 0 { Volume.setMuted(false) } }
  static func setVolume(muted: Bool) { Volume.setMuted(muted) }

  struct Failure: Error, CustomStringConvertible { let description: String; init(_ s: String) { description = s } }

  private func perform(_ label: String, _ action: () -> Void) {
    log("→ \(label)")
    ui?.status(label)
    if !dryRun { action() }
  }

  func run(_ intent: Intent, element: Element? = nil) async throws {
    switch intent {
    case .stop:
      cancelled = true
      ui?.status("Stopped")

    case .volume(let by, let to, let mute):
      let now = Agent.volume()
      if let mute {
        perform(mute ? "Mute" : "Unmute, volume \(now.level)%") { Agent.setVolume(muted: mute) }
      } else {
        let target = max(0, min(100, to ?? (now.level + (by ?? 0))))
        perform("Volume \(now.level)% → \(target)%") { Agent.setVolume(target) }
        if by != nil { lastRepeatable = intent }  // "again" / "more" keeps going
      }

    case .again:
      guard let last = lastRepeatable else { throw Failure("Nothing to repeat.") }
      try await run(last)

    case .scroll(let lines):
      let snap = try? freshSnapshot(maxAge: 3)
      let at = snap.map { CGPoint(x: $0.windowFrame.midX, y: $0.windowFrame.midY) }
      perform(intent.description) { Input.scroll(lines: lines, at: at) }
      lastRepeatable = intent

    case .key(let combo, _):
      try await confirmIfRisky("press \(combo) in \(AX.frontApp()?.localizedName ?? "this app")", combo: combo)
      perform("Press \(combo)") { Input.press(combo) }
      if ["tab", "down", "up", "pagedown", "pageup", "right", "left"].contains(combo.keyName) { lastRepeatable = intent }

    case .open(let name):
      guard let app = Apps.find(name) else { throw Failure("I couldn't find an app called \(name).") }
      log("→ Open \(app.name)"); ui?.status("Opening \(app.name)")
      if !dryRun {
        if !(await Apps.open(app)) { throw Failure("\(app.name) didn't open.") }
        try await waitUntilFront(app.url)
      }
      snapshot = nil

    case .url(let url):
      perform("Open \(url.host ?? url.absoluteString)") { NSWorkspace.shared.open(url) }
      snapshot = nil

    case .activate(let name):
      guard let app = Apps.running(name) else { throw Failure("\(name) isn't running.") }
      perform("Switch to \(app.localizedName ?? name)") { app.activate() }
      snapshot = nil

    case .quit(let name):
      guard let app = Apps.running(name) else { throw Failure("\(name) isn't running.") }
      perform("Quit \(app.localizedName ?? name)") { app.terminate() }

    case .click(let name):
      let snap = try freshSnapshot()
      let target: Element
      if let element { target = element }
      else {
        let (hit, hits) = Matcher.best(name, in: snap)
        if let hit { target = hit.element }
        else if hits.count > 1, brain.available {
          // Several close matches: let the model choose with the full request.
          log("… \(hits.count) possible matches for \"\(name)\", asking the model")
          try await think("click \(name)")
          return
        } else {
          throw Failure(hits.isEmpty ? "I can't see \"\(name)\" in \(snap.appName)." : "More than one \"\(name)\". Say \"show numbers\" and pick one.")
        }
      }
      try await confirmIfRisky("click \"\(target.name)\" in \(snap.appName)", name: target.name)
      try await press(target, in: snap)

    case .typeText(let text):
      // If no text box has the cursor, pick the obvious one so the words land somewhere.
      if let snap = try? refresh(), snap.focusedElement == nil {
        let inputs = snap.elements.filter { $0.isTextInput && $0.enabled }
        let pick = inputs.filter { $0.role == "AXTextArea" }.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
          ?? (inputs.count == 1 ? inputs.first : nil)
        if let pick {
          log("  no text box had the cursor, using \(pick.line)")
          ui?.highlight(pick.frame)
          if !dryRun, !AX.focus(pick) { Input.click(at: pick.center) }
          try? await Task.sleep(for: .milliseconds(90))
        } else if inputs.count > 1 {
          throw Failure("Where should I type? Say \"type … into\" and the box's name.")
        }
      }
      perform("Type \"\(text.prefix(40))\"") { Input.type(text) }

    case .nth(let k, let noun):
      let snap = try freshSnapshot()
      let items = Matcher.listItems(in: snap, noun: noun)
      let what = noun.isEmpty ? "items" : noun
      guard !items.isEmpty else { throw Failure("I can't see a list of \(what) here.") }
      let i = k == -1 ? items.count - 1 : k - 1
      guard i < items.count else { throw Failure("I only see \(items.count) \(what).") }
      let target = items[i]
      log("  list of \(items.count): " + items.prefix(5).map { "\"\($0.name.prefix(30))\"" }.joined(separator: ", "))
      try await confirmIfRisky("click \"\(target.name)\" in \(snap.appName)", name: target.name)
      try await press(target, in: snap)

    case .calculate(let expr):
      if AX.frontApp()?.bundleIdentifier != "com.apple.calculator" {
        guard let calc = Apps.find("Calculator") else { throw Failure("Calculator isn't installed.") }
        log("→ Open Calculator")
        if !dryRun { _ = await Apps.open(calc); try await waitUntilFront(calc.url) }
      }
      perform("Clear") { Input.press(Input.parseCombo("escape")!) }
      try? await Task.sleep(for: .milliseconds(60))
      perform("Type \(expr)=") { Input.type(expr + "=") }
      if let v = Agent.evaluate(expr) { ui?.status("\(expr) = \(v)") }

    case .solve(let expr):
      guard let v = Agent.evaluate(expr) else { throw Failure("I couldn't work out \(expr).") }
      say("\(expr.replacingOccurrences(of: "*", with: " times ").replacingOccurrences(of: "/", with: " divided by ")) is \(v)")

    case .typeInto(let field, let text):
      let snap = try freshSnapshot()
      let target = element ?? Matcher.best(field, in: snap, textInputOnly: true).0?.element
        ?? Matcher.best(field, in: snap).0?.element
      guard let target else { throw Failure("I can't find a \"\(field)\" field.") }
      try await focusAndType(target, text: text, replace: !target.value.isEmpty && target.role != "AXTextArea")

    case .search(let query):
      let snap = try freshSnapshot()
      let field = snap.elements.first { $0.subrole == "AXSearchField" && $0.enabled }
        ?? snap.elements.first { $0.isTextInput && Matcher.normalize($0.name).contains("search") }
        ?? snap.elements.first { $0.isTextInput && Matcher.normalize($0.name + " " + $0.value).contains("address") }
      if let field {
        try await focusAndType(field, text: query, replace: true)
      } else if ["com.apple.Safari", "com.google.Chrome", "company.thebrowser.Browser", "org.mozilla.firefox", "com.brave.Browser", "com.microsoft.edgemac"].contains(snap.bundleID) {
        perform("Address bar") { Input.press(Input.parseCombo("cmd+l")!) }
        try? await Task.sleep(for: .milliseconds(120))
        perform("Type \"\(query)\"") { Input.type(query) }
      } else {
        throw Failure("I can't see a search box in \(snap.appName).")
      }
      try? await Task.sleep(for: .milliseconds(80))
      perform("Press return") { Input.press(Input.parseCombo("return")!) }

    case .find(let text):
      perform("Find") { Input.press(Input.parseCombo("cmd+f")!) }
      try? await Task.sleep(for: .milliseconds(200))
      perform("Type \"\(text)\"") { Input.type(text) }

    case .showNumbers:
      let snap = try refresh()
      let items = snap.actionable.filter { $0.role != "AXMenuBarItem" }.prefix(150)
      numbered = Dictionary(uniqueKeysWithValues: items.enumerated().map { ($0.offset + 1, $0.element) })
      ui?.showNumbers(numbered.map { ($0.key, $0.value.frame) })
      log("→ numbered \(numbered.count) controls")
      ui?.status("Say a number, like \"click 3\"")

    case .hideNumbers:
      numbered = [:]
      ui?.hideNumbers()

    case .number(let k):
      guard let target = numbered[k] else { throw Failure(numbersShown ? "There's no number \(k)." : "Say \"show numbers\" first.") }
      numbered = [:]
      ui?.hideNumbers()
      try await confirmIfRisky("click \"\(target.name)\" (number \(k))", name: target.name + " number")
      try await press(target, in: snapshot)

    case .shortcut(let name):
      perform("Run shortcut \(name)") { _ = Apps.runShortcut(name) }
    }
  }

  /// Waits until a just-opened app is in front and ready for keys (cold launches take a moment).
  private func waitUntilFront(_ url: URL) async throws {
    let id = Bundle(url: url)?.bundleIdentifier
    for _ in 0..<40 {
      if let id, AX.frontApp()?.bundleIdentifier == id { break }
      try? await Task.sleep(for: .milliseconds(100))
    }
    try? await Task.sleep(for: .milliseconds(350))
  }

  /// Does the sum itself, so "what's 13 plus 14" needs no model.
  static func evaluate(_ expr: String) -> String? {
    let cleaned = expr.replacingOccurrences(of: "%", with: "*0.01").replacingOccurrences(of: "=", with: "")
    let num = #"\(*\d+(?:\.\d+)?\)*"#
    guard cleaned.replacingOccurrences(of: " ", with: "").range(of: "^\(num)(?:[+\\-*/]\(num))*$", options: .regularExpression) != nil,
      cleaned.filter({ $0 == "(" }).count == cleaned.filter({ $0 == ")" }).count else { return nil }
    // Use doubles so 7/2 is 3.5, not 3.
    let floaty = cleaned.replacingOccurrences(of: #"(\d+(?:\.\d+)?)"#, with: "$1", options: .regularExpression)
      .replacingOccurrences(of: #"(?<![\d.])(\d+)(?![\d.])"#, with: "$1.0", options: .regularExpression)
    guard let n = NSExpression(format: floaty).expressionValue(with: nil, context: nil) as? NSNumber else { return nil }
    let d = n.doubleValue
    guard d.isFinite else { return nil }
    return d == d.rounded() && abs(d) < 1e15 ? String(Int64(d)) : String(format: "%.6g", d)
  }

  private func press(_ e: Element, in snap: Snapshot?) async throws {
    ui?.highlight(e.frame)
    log("→ Click \(e.line)")
    ui?.status("Click \(e.name)")
    guard !dryRun else { return }
    try? await Task.sleep(for: .milliseconds(90))  // so you can see what's about to be pressed
    if !AX.press(e) {
      log("  (AXPress refused, clicking at \(Int(e.center.x)),\(Int(e.center.y)))")
      Input.click(at: e.center)
    }
    snapshot = nil
  }

  private func focusAndType(_ e: Element, text: String, replace: Bool) async throws {
    ui?.highlight(e.frame)
    log("→ Type \"\(text.prefix(40))\" into \(e.line)")
    ui?.status("Typing into \(e.name.isEmpty ? e.kind : e.name)")
    guard !dryRun else { return }
    if !AX.focus(e) { Input.click(at: e.center) }
    try? await Task.sleep(for: .milliseconds(90))
    if replace { Input.press(Input.parseCombo("cmd+a")!) }
    Input.type(text)
    snapshot = nil
  }
}
