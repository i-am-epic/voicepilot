import ServiceManagement
import AVFoundation
import AppKit

/// Converts accessibility coordinates (top-left origin) to AppKit's (bottom-left).
func toScreen(_ r: CGRect) -> NSRect {
  let h = NSScreen.screens.first?.frame.height ?? 0
  return NSRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height)
}

/// Transparent, click-through layer for number labels and the "about to click" box.
final class OverlayView: NSView {
  var labels: [(Int, NSRect)] = [] { didSet { needsDisplay = true } }
  var box: NSRect? { didSet { needsDisplay = true } }

  override func draw(_ dirty: NSRect) {
    let origin = window?.frame.origin ?? .zero
    if let box {
      let r = box.offsetBy(dx: -origin.x, dy: -origin.y).insetBy(dx: -3, dy: -3)
      NSColor.systemBlue.withAlphaComponent(0.18).setFill()
      let p = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
      p.fill()
      NSColor.systemBlue.setStroke()
      p.lineWidth = 2.5
      p.stroke()
    }
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold), .foregroundColor: NSColor.white]
    for (n, frame) in labels {
      let s = NSAttributedString(string: "\(n)", attributes: attrs)
      let size = s.size()
      let f = frame.offsetBy(dx: -origin.x, dy: -origin.y)
      let tag = NSRect(x: f.minX - 2, y: f.maxY - size.height - 2, width: size.width + 8, height: size.height + 3)
      NSColor.systemBlue.setFill()
      NSBezierPath(roundedRect: tag, xRadius: 4, yRadius: 4).fill()
      s.draw(at: NSPoint(x: tag.minX + 4, y: tag.minY + 1.5))
    }
  }
}

/// The small floating bar. It never takes focus away from the app you're controlling.
final class HUD: NSPanel {
  let statusLabel = NSTextField(labelWithString: "")
  let transcriptLabel = NSTextField(wrappingLabelWithString: "")
  let allow = NSButton(title: "Allow", target: nil, action: nil)
  let deny = NSButton(title: "Cancel", target: nil, action: nil)
  private var hideWork: DispatchWorkItem?

  init() {
    super.init(contentRect: NSRect(x: 0, y: 0, width: 460, height: 74), styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
    isFloatingPanel = true
    level = .statusBar
    backgroundColor = .clear
    isOpaque = false
    hasShadow = true
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    hidesOnDeactivate = false
    isMovableByWindowBackground = true

    let bg = NSVisualEffectView()
    bg.material = .hudWindow
    bg.state = .active
    bg.wantsLayer = true
    bg.layer?.cornerRadius = 16
    bg.layer?.masksToBounds = true

    statusLabel.font = .systemFont(ofSize: 12, weight: .semibold)
    statusLabel.textColor = .secondaryLabelColor
    statusLabel.lineBreakMode = .byTruncatingTail
    transcriptLabel.font = .systemFont(ofSize: 15, weight: .regular)
    transcriptLabel.maximumNumberOfLines = 2
    allow.bezelStyle = .rounded
    allow.keyEquivalent = ""
    deny.bezelStyle = .rounded
    allow.isHidden = true
    deny.isHidden = true

    let buttons = NSStackView(views: [deny, allow])
    buttons.orientation = .horizontal
    let text = NSStackView(views: [statusLabel, transcriptLabel])
    text.orientation = .vertical
    text.alignment = .leading
    text.spacing = 3
    let row = NSStackView(views: [text, buttons])
    row.orientation = .horizontal
    row.alignment = .centerY
    row.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)
    row.translatesAutoresizingMaskIntoConstraints = false
    bg.addSubview(row)
    NSLayoutConstraint.activate([
      row.leadingAnchor.constraint(equalTo: bg.leadingAnchor), row.trailingAnchor.constraint(equalTo: bg.trailingAnchor),
      row.topAnchor.constraint(equalTo: bg.topAnchor), row.bottomAnchor.constraint(equalTo: bg.bottomAnchor),
      text.widthAnchor.constraint(greaterThanOrEqualToConstant: 260),
    ])
    contentView = bg
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }

  func show(status: String, transcript: String? = nil, autoHide: TimeInterval? = nil) {
    statusLabel.stringValue = status
    if let transcript { transcriptLabel.stringValue = transcript }
    if !isVisible, let screen = NSScreen.main {
      let f = screen.visibleFrame
      setFrameOrigin(NSPoint(x: f.midX - frame.width / 2, y: f.minY + 60))
    }
    orderFrontRegardless()
    hideWork?.cancel()
    if let autoHide {
      let w = DispatchWorkItem { [weak self] in self?.orderOut(nil) }
      hideWork = w
      DispatchQueue.main.asyncAfter(deadline: .now() + autoHide, execute: w)
    }
  }
}

final class AppController: NSObject, NSApplicationDelegate, AgentUI {
  let agent = Agent()
  let listener = Listener()
  let hud = HUD()
  var statusItem: NSStatusItem!
  var overlay: NSWindow!
  let overlayView = OverlayView()
  var monitors: [Any] = []
  var holding = false
  var holdStarted = Date()
  var busy: Task<Void, Never>?
  var pendingConfirm: CheckedContinuation<Bool, Never>?
  let pttKeyCode: UInt16 = 61  // Right Option
  var setup: SetupWindow!
  static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"

  func applicationDidFinishLaunching(_ n: Notification) {
    NSApp.setActivationPolicy(.accessory)
    agent.ui = self
    setup = SetupWindow(listener: listener, brain: agent.brain)
    agent.log = { [weak self] line in
      print(line); fflush(stdout); Log.write(line)
      // Feed the setup window's "Try it" step.
      DispatchQueue.main.async {
        guard let self, self.setup.isVisible else { return }
        if line.hasPrefix("✓ done") { self.setup.model.tried = true; self.setup.model.result = "It worked. You're all set." }
        else if line.hasPrefix("✗ ") { self.setup.model.result = String(line.dropFirst(2)) }
      }
    }
    Log.write("— VoicePilot started. Accessibility \(AX.trusted ? "on" : "off"), Apple Intelligence \(agent.brain.available ? "on" : "off")")
    if CommandLine.arguments.contains("--dev") {
      // Test mode: `VoicePilot send "…"` runs a typed request as if spoken. Off unless started with --dev.
      DistributedNotificationCenter.default().addObserver(forName: .init("local.voicepilot.command"), object: nil, queue: .main) { [weak self] n in
        guard let self, let text = n.object as? String else { return }
        Log.write("⌨︎ test command: \"\(text)\"")
        DispatchQueue.global(qos: .userInitiated).async { self.agent.prepare() }
        self.dispatch(text)
      }
      Log.write("— test mode on")
    }
    setupMenu()
    setupOverlay()
    setupHotkey()
    watchForAccessibility()
    hud.allow.target = self; hud.allow.action = #selector(allowTapped)
    hud.deny.target = self; hud.deny.action = #selector(denyTapped)
    listener.onText = { [weak self] t in DispatchQueue.main.async { self?.hud.show(status: "Listening… release Right ⌥ when done", transcript: t) } }

    Apps.loadShortcuts()
    let micOK = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    if !UserDefaults.standard.bool(forKey: "setupShown") || !AX.trusted || !micOK {
      setup.show()  // walks the user through permissions instead of firing system prompts at them
    } else {
      Task {
        try? await listener.ensureModel()
        await MainActor.run {
          var msg = "Ready. Hold Right ⌥ and talk."
          if !agent.brain.available { msg = "Ready (built-in commands only). " + agent.brain.unavailableReason }
          hud.show(status: "VoicePilot \(Self.version)", transcript: msg, autoHide: 5)
        }
      }
    }
    setup.onClose = { [weak self] in self?.refreshMenu() }
  }

  /// Opening VoicePilot again while it runs (Dock, Finder, Spotlight) shows the setup window.
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    setup.show()
    return false
  }

  /// macOS doesn't announce the Accessibility switch, so check every 2 s until it's on.
  func watchForAccessibility() {
    guard !AX.trusted else { return }
    var waited = 0
    Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
      guard let self else { t.invalidate(); return }
      waited += 2
      if AX.trusted {
        t.invalidate()
        Log.write("— Accessibility switched on")
        // Key monitors made before the permission may stay deaf; make them again.
        self.monitors.forEach { NSEvent.removeMonitor($0) }
        self.monitors = []
        self.setupHotkey()
        self.refreshMenu()
        self.hud.show(status: "VoicePilot", transcript: "Accessibility is on. Hold Right ⌥ and talk.", autoHide: 4)
      } else if waited == 60 {
        self.hud.show(status: "Still no Accessibility access", transcript: "If you've switched it on, quit and reopen VoicePilot.", autoHide: 8)
      }
    }
  }

  // MARK: hotkey: hold Right Option to talk, Esc to stop

  func setupHotkey() {
    let handler: (NSEvent) -> Void = { [weak self] e in self?.handleKey(e) }
    if let g = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: handler) { monitors.append(g) }
    if let l = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: { handler($0); return $0 }) { monitors.append(l) }
  }

  func handleKey(_ e: NSEvent) {
    if e.type == .keyDown {
      if e.keyCode == 53, busy != nil || pendingConfirm != nil {  // Esc
        stopEverything()
      } else if holding {
        // You were typing an Option character, not talking.
        holding = false
        Task { await listener.cancel() }
        hud.orderOut(nil)
      }
      return
    }
    guard e.keyCode == pttKeyCode else { return }
    let down = e.modifierFlags.contains(.option)
    if down && !holding { beginListening() } else if !down && holding { endListening() }
  }

  var startTask: Task<Void, Never>?
  var lastRequest = ""
  var lastRequestAt = Date.distantPast

  func beginListening() {
    holding = true
    holdStarted = Date()
    hud.show(status: "Listening… release Right ⌥ when done", transcript: "")
    // Start the microphone at once so the first word isn't lost; read the
    // screen and wake the model at the same time.
    let hints = agent.speechHints
    startTask = Task { [listener] in try? await listener.start(hints: hints) }
    if pendingConfirm == nil {
      DispatchQueue.global(qos: .userInitiated).async { [agent] in agent.prepare() }
    }
  }

  func endListening() {
    holding = false
    let held = Date().timeIntervalSince(holdStarted)
    Task {
      await startTask?.value
      let t = Date()
      let text = await listener.stop()
      let sttMs = Date().timeIntervalSince(t) * 1000
      let heard = String(format: "🎙 heard \"%@\" (held %.1fs, text ready %.0f ms after release)", text, held, sttMs)
      print(heard)
      Log.write(heard)
      fflush(stdout)
      await MainActor.run {
        if self.setup.isVisible { self.setup.model.heard = text; self.setup.model.result = "Working…"; self.setup.model.tried = false }
      }
      await MainActor.run { self.dispatch(text) }
    }
  }

  func dispatch(_ text: String) {
    let clean = Matcher.normalize(text)
    if let c = pendingConfirm {
      pendingConfirm = nil
      let yes = ["yes", "allow", "ok", "okay", "do it", "confirm", "go ahead", "yes please", "sure"].contains(clean)
      hideButtons()
      c.resume(returning: yes)
      return
    }
    guard !clean.isEmpty else { hud.show(status: "Didn't catch that", transcript: "", autoHide: 1.5); return }
    if clean == "stop" || clean == "cancel" { stopEverything(); return }
    // Saying the same thing again within 3 s (or a double press) shouldn't do it twice.
    if clean == lastRequest, Date().timeIntervalSince(lastRequestAt) < 3 {
      Log.write("… ignored repeat of \"\(text)\"")
      return
    }
    lastRequest = clean
    lastRequestAt = Date()
    hud.show(status: "Working…", transcript: text)
    let previous = busy
    if previous != nil { agent.cancel() }
    busy = Task.detached(priority: .userInitiated) { [weak self] in
      guard let self else { return }
      await previous?.value  // never two requests driving the Mac at once
      await self.agent.handle(text)
      await MainActor.run {
        self.busy = nil
        if self.pendingConfirm == nil { self.hud.show(status: self.hud.statusLabel.stringValue, autoHide: 2.5) }
      }
    }
  }

  func stopEverything() {
    agent.cancel()
    busy?.cancel()
    busy = nil
    if let c = pendingConfirm { pendingConfirm = nil; c.resume(returning: false) }
    hideButtons()
    hud.show(status: "Stopped", transcript: "", autoHide: 1.2)
  }

  // MARK: AgentUI

  func status(_ text: String) {
    DispatchQueue.main.async { self.hud.show(status: text) }
  }

  func confirm(_ question: String) async -> Bool {
    await withCheckedContinuation { c in
      DispatchQueue.main.async {
        self.pendingConfirm = c
        self.hud.allow.isHidden = false
        self.hud.deny.isHidden = false
        self.hud.show(status: "Hold Right ⌥ and say yes, or click", transcript: question)
        NSSound(named: "Tink")?.play()
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
          if let p = self.pendingConfirm { self.pendingConfirm = nil; self.hideButtons(); p.resume(returning: false) }
        }
      }
    }
  }

  @objc func allowTapped() { resolve(true) }
  @objc func denyTapped() { resolve(false) }
  func resolve(_ v: Bool) { if let c = pendingConfirm { pendingConfirm = nil; hideButtons(); c.resume(returning: v) } }
  func hideButtons() { hud.allow.isHidden = true; hud.deny.isHidden = true }

  func showNumbers(_ items: [(Int, CGRect)]) {
    DispatchQueue.main.async {
      self.overlayView.labels = items.map { ($0.0, toScreen($0.1)) }
      self.overlay.orderFrontRegardless()
    }
  }

  func hideNumbers() {
    DispatchQueue.main.async { self.overlayView.labels = []; if self.overlayView.box == nil { self.overlay.orderOut(nil) } }
  }

  func highlight(_ frame: CGRect) {
    DispatchQueue.main.async {
      self.overlayView.box = toScreen(frame)
      self.overlay.orderFrontRegardless()
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
        self.overlayView.box = nil
        if self.overlayView.labels.isEmpty { self.overlay.orderOut(nil) }
      }
    }
  }

  // MARK: windows and menu

  func setupOverlay() {
    let frame = NSScreen.screens.reduce(NSRect.zero) { $0.union($1.frame) }
    overlay = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    overlay.isOpaque = false
    overlay.backgroundColor = .clear
    overlay.level = .screenSaver
    overlay.ignoresMouseEvents = true
    overlay.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    overlay.contentView = overlayView
  }

  func setupMenu() {
    statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    statusItem.button?.image = NSImage(systemSymbolName: "waveform.circle", accessibilityDescription: "VoicePilot")
    refreshMenu()
  }

  func refreshMenu() {
    let m = NSMenu()
    m.addItem(withTitle: "Hold Right ⌥ and talk · Esc stops", action: nil, keyEquivalent: "")
    m.addItem(.separator())
    let ax = NSMenuItem(title: AX.trusted ? "Accessibility: on" : "Turn on Accessibility…", action: #selector(openAccessibility), keyEquivalent: "")
    ax.target = self
    m.addItem(ax)
    let ai = NSMenuItem(title: agent.brain.available ? "Apple Intelligence: on" : "Apple Intelligence: off", action: nil, keyEquivalent: "")
    m.addItem(ai)
    let speak = NSMenuItem(title: "Speak answers", action: #selector(toggleSpeak), keyEquivalent: "")
    speak.target = self
    speak.state = agent.speakAnswers ? .on : .off
    m.addItem(speak)
    let typeIt = NSMenuItem(title: "Type a command…", action: #selector(typeCommand), keyEquivalent: "")
    typeIt.target = self
    m.addItem(typeIt)
    m.addItem(.separator())
    let setupItem = NSMenuItem(title: "Setup & things to say…", action: #selector(showSetup), keyEquivalent: ",")
    setupItem.target = self
    m.addItem(setupItem)
    let login = NSMenuItem(title: "Open at login", action: #selector(toggleLogin), keyEquivalent: "")
    login.target = self
    login.state = SMAppService.mainApp.status == .enabled ? .on : .off
    m.addItem(login)
    let log = NSMenuItem(title: "Show activity log", action: #selector(openLog), keyEquivalent: "")
    log.target = self
    m.addItem(log)
    m.addItem(withTitle: "VoicePilot \(Self.version)", action: nil, keyEquivalent: "")
    m.addItem(.separator())
    let quit = NSMenuItem(title: "Quit VoicePilot", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    m.addItem(quit)
    statusItem.menu = m
  }

  @objc func openAccessibility() {
    AX.requestTrust()
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
  }

  @objc func showSetup() { MainActor.assumeIsolated { setup.show() } }

  @objc func toggleLogin() {
    MainActor.assumeIsolated { setup.model.setLaunchAtLogin(SMAppService.mainApp.status != .enabled) }
    refreshMenu()
  }

  @objc func openLog() {
    if !FileManager.default.fileExists(atPath: Log.url.path) { Log.write("— log opened") }
    NSWorkspace.shared.open(Log.url)
  }

  @objc func toggleSpeak() { agent.speakAnswers.toggle(); refreshMenu() }

  @objc func typeCommand() {
    let previous = NSWorkspace.shared.frontmostApplication
    NSApp.activate(ignoringOtherApps: true)
    let a = NSAlert()
    a.messageText = "What should VoicePilot do?"
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
    a.accessoryView = field
    a.addButton(withTitle: "Do it")
    a.addButton(withTitle: "Cancel")
    a.window.initialFirstResponder = field
    let ok = a.runModal() == .alertFirstButtonReturn
    let text = field.stringValue
    previous?.activate()
    guard ok, !text.isEmpty else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
      Task.detached { self.agent.prepare(); await MainActor.run { self.dispatch(text) } }
    }
  }
}
