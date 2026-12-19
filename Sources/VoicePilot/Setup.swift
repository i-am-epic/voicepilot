import AppKit
import AVFoundation
import ServiceManagement
import SwiftUI

/// What the first-run window shows. Polls the system once a second, because macOS
/// doesn't announce when a permission is switched on in System Settings.
@MainActor
final class SetupModel: ObservableObject {
  enum State: Equatable { case done, needed, working, optional }

  @Published var inApplications = true
  @Published var mic: State = .needed
  @Published var speechModel: State = .needed
  @Published var accessibility: State = .needed
  @Published var intelligence: State = .needed
  @Published var intelligenceNote = ""
  @Published var heard = ""
  @Published var result = ""
  @Published var tried = false
  @Published var launchAtLogin = SMAppService.mainApp.status == .enabled

  let listener: Listener
  let brain: Brain
  private var timer: Timer?

  init(listener: Listener, brain: Brain, preview: Bool = false) {
    self.listener = listener
    self.brain = brain
    if preview { return }
    refresh()
    Task { await checkSpeechModel() }
    timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.refresh() }
    }
  }

  deinit { timer?.invalidate() }

  var requiredDone: Bool { mic == .done && accessibility == .done && speechModel == .done }

  func refresh() {
    let path = Bundle.main.bundlePath
    inApplications = path.hasPrefix("/Applications/") || path.hasPrefix(NSHomeDirectory() + "/Applications/")
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .authorized: mic = .done
    default: if mic != .working { mic = .needed }
    }
    accessibility = AX.trusted ? .done : .needed
    if brain.available {
      intelligence = .done
      intelligenceNote = ""
    } else {
      intelligence = .optional
      intelligenceNote = brain.unavailableReason
    }
    launchAtLogin = SMAppService.mainApp.status == .enabled
  }

  func checkSpeechModel() async {
    speechModel = await listener.modelInstalled() ? .done : .needed
  }

  func allowMic() {
    if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
      mic = .working
      Task {
        let ok = await Listener.requestMicrophone()
        mic = ok ? .done : .needed
      }
    } else {
      open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
    }
  }

  func downloadSpeech() {
    speechModel = .working
    Task {
      do {
        try await listener.ensureModel()
        speechModel = .done
      } catch {
        speechModel = .needed
        result = "Couldn't download the speech model: \(error.localizedDescription)"
      }
    }
  }

  func allowAccessibility() {
    AX.requestTrust()
    open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
  }

  func openIntelligence() {
    open("x-apple.systempreferences:com.apple.Siri-Settings.extension")
  }

  func setLaunchAtLogin(_ on: Bool) {
    do {
      if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    } catch {
      result = "Couldn't change Launch at login: \(error.localizedDescription)"
    }
    launchAtLogin = SMAppService.mainApp.status == .enabled
  }

  private func open(_ s: String) {
    if let u = URL(string: s) { NSWorkspace.shared.open(u) }
  }
}

struct SetupView: View {
  @ObservedObject var model: SetupModel
  var onDone: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          if !model.inApplications {
            Row(icon: "folder", title: "Move VoicePilot to Applications",
                detail: "Quit VoicePilot, drag it into your Applications folder, and open it from there. Permissions stick to the copy you grant them to.",
                state: .needed) { EmptyView() }
          }
          Row(icon: "mic", title: "Microphone",
              detail: "Listens only while you hold Right ⌥. Speech becomes text on this Mac; no audio leaves it.",
              state: model.mic) {
            Button(model.mic == .working ? "Asking…" : "Allow") { model.allowMic() }.disabled(model.mic == .working)
          }
          Row(icon: "waveform", title: "Speech model",
              detail: "Apple's on-device English speech recognizer. A one-time download.",
              state: model.speechModel) {
            Button(model.speechModel == .working ? "Downloading…" : "Download") { model.downloadSpeech() }
              .disabled(model.speechModel == .working)
          }
          Row(icon: "hand.point.up.left", title: "Accessibility",
              detail: "Lets VoicePilot read buttons on screen and press them for you. In the list that opens, switch VoicePilot on.",
              state: model.accessibility) {
            Button("Open Settings") { model.allowAccessibility() }
          }
          Row(icon: "sparkles", title: "Apple Intelligence (optional)",
              detail: model.intelligence == .done
                ? "On. VoicePilot uses Apple's on-device model for requests its built-in commands don't cover."
                : "Off. Built-in commands still work; turn it on for looser requests like “reply to Sam saying thanks”.",
              state: model.intelligence) {
            Button("Open Settings") { model.openIntelligence() }
          }
          tryIt
          examples
        }
        .padding(20)
      }
      Divider()
      footer
    }
    .frame(width: 560, height: 680)
  }

  var header: some View {
    HStack(spacing: 14) {
      Image(nsImage: NSApp.applicationIconImage ?? NSImage())
        .resizable().frame(width: 56, height: 56)
      VStack(alignment: .leading, spacing: 4) {
        Text("Welcome to VoicePilot").font(.title2.bold())
        Text("Control your Mac with your voice. Speech, screen reading and AI all run on this Mac.")
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(20)
  }

  var tryIt: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 12) {
        StepIcon(name: "keyboard", state: model.tried ? .done : (model.requiredDone ? .needed : .optional))
        VStack(alignment: .leading, spacing: 3) {
          Text("Try it").font(.headline)
          Text("Hold the **Right Option (⌥)** key, say **“open Calculator”**, then let go.")
            .foregroundStyle(.secondary)
        }
      }
      if !model.requiredDone {
        Text("Finish the steps above first.").font(.callout).foregroundStyle(.secondary).padding(.leading, 44)
      } else if model.heard.isEmpty {
        Text("Waiting for you to try…").font(.callout).foregroundStyle(.secondary).padding(.leading, 44)
      } else {
        VStack(alignment: .leading, spacing: 4) {
          Text("Heard: “\(model.heard)”").font(.callout)
          if !model.result.isEmpty {
            Text(model.result).font(.callout).foregroundStyle(model.tried ? .green : .orange)
          }
        }
        .padding(.leading, 44)
      }
    }
  }

  var examples: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text("Things to say").font(.headline)
      let rows: [(String, String)] = [
        ("open Safari, new tab, type apple.com and press enter", "chains steps"),
        ("click Reply · first result · the last one", "presses what's on screen"),
        ("scroll down · go back · close tab", "keys and gestures"),
        ("reduce the volume · mute", "Mac volume"),
        ("open the calculator, type 13 plus 14", "types into apps"),
        ("what's 15 percent of 80?", "answers out loud"),
        ("show numbers, then click 7", "when a control has no name"),
        ("stop  (or press Esc)", "stops anything"),
      ]
      ForEach(rows, id: \.0) { r in
        HStack(alignment: .firstTextBaseline) {
          Text("“\(r.0)”").font(.callout)
          Spacer(minLength: 8)
          Text(r.1).font(.caption).foregroundStyle(.secondary)
        }
      }
    }
    .padding(14)
    .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
  }

  var footer: some View {
    HStack {
      Toggle("Open VoicePilot when I log in", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
      Spacer()
      Button(model.requiredDone ? "Done" : "Finish later") { onDone() }
        .keyboardShortcut(.defaultAction)
    }
    .padding(.horizontal, 20)
    .padding(.vertical, 14)
  }
}

struct StepIcon: View {
  let name: String
  let state: SetupModel.State
  var body: some View {
    ZStack {
      Circle().fill(state == .done ? Color.green.opacity(0.18) : Color.accentColor.opacity(0.14)).frame(width: 32, height: 32)
      Image(systemName: state == .done ? "checkmark" : name)
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(state == .done ? Color.green : Color.accentColor)
    }
  }
}

struct Row<Action: View>: View {
  let icon: String
  let title: String
  let detail: String
  let state: SetupModel.State
  @ViewBuilder var action: () -> Action

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      StepIcon(name: icon, state: state)
      VStack(alignment: .leading, spacing: 3) {
        Text(title).font(.headline)
        Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 12)
      Group {
        switch state {
        case .done: Label("Done", systemImage: "checkmark.circle.fill").foregroundStyle(.green).labelStyle(.titleAndIcon)
        case .working: ProgressView().controlSize(.small)
        default: action()
        }
      }
      .frame(minWidth: 110, alignment: .trailing)
    }
  }
}

/// Owns the setup window. While it's open VoicePilot shows in the Dock and ⌘-Tab,
/// so new users can find it; afterwards it lives only in the menu bar.
@MainActor
final class SetupWindow: NSObject, NSWindowDelegate {
  let model: SetupModel
  private var window: NSWindow?
  var onClose: () -> Void = {}

  init(listener: Listener, brain: Brain) {
    model = SetupModel(listener: listener, brain: brain)
  }

  func show() {
    if window == nil {
      let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 680), styleMask: [.titled, .closable, .miniaturizable],
                       backing: .buffered, defer: false)
      w.title = "VoicePilot Setup"
      w.isReleasedWhenClosed = false
      w.contentView = NSHostingView(rootView: SetupView(model: model) { [weak self] in self?.window?.close() })
      w.center()
      w.delegate = self
      window = w
    }
    model.refresh()
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
  }

  var isVisible: Bool { window?.isVisible ?? false }

  func windowWillClose(_ notification: Notification) {
    UserDefaults.standard.set(true, forKey: "setupShown")
    NSApp.setActivationPolicy(.accessory)
    onClose()
  }

  /// Draws the window's content into a PNG without showing it on screen, for checking the layout.
  static func render(to url: URL, model: SetupModel, dark: Bool) {
    let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
    let view = NSHostingView(rootView: SetupView(model: model) {}.background(Color(nsColor: .windowBackgroundColor)))
    view.frame = NSRect(x: 0, y: 0, width: 560, height: 680)
    view.appearance = appearance
    let w = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
    w.appearance = appearance
    w.contentView = view
    view.layoutSubtreeIfNeeded()
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
    appearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: rep) }
    try? rep.representation(using: .png, properties: [:])?.write(to: url)
  }
}
