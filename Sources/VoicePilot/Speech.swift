import AVFoundation
import Speech

/// Push-to-talk speech recognition with Apple's on-device SpeechAnalyzer.
/// Audio never leaves the Mac. Because you release the key when you're done,
/// there's no silence timer to wait for.
final class Listener {
  private let engine = AVAudioEngine()
  private var analyzer: SpeechAnalyzer?
  private var input: AsyncStream<AnalyzerInput>.Continuation?
  private var resultsTask: Task<Void, Never>?
  private var converter: AVAudioConverter?
  private var analyzerFormat: AVAudioFormat?
  private let lock = NSLock()
  private var finalized = ""
  private var volatile = ""
  var locale = Locale(identifier: "en_US")
  var onText: ((String) -> Void)?
  private(set) var running = false

  var text: String {
    lock.withLock { (finalized + " " + volatile) }.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private func makeTranscriber() -> SpeechTranscriber {
    SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
  }

  /// Whether the speech model for the locale is already on this Mac.
  func modelInstalled() async -> Bool {
    await AssetInventory.status(forModules: [makeTranscriber()]) == .installed
  }

  /// Downloads the speech model for the locale if it isn't on the Mac yet.
  func ensureModel() async throws {
    let t = makeTranscriber()
    if let req = try await AssetInventory.assetInstallationRequest(supporting: [t]) {
      try await req.downloadAndInstall()
    }
    analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t])
  }

  static func requestMicrophone() async -> Bool {
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .authorized: return true
    case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
    default: return false
    }
  }

  /// `hints` are words on screen (button names, app names). They help the
  /// recognizer hear "Reply All" instead of "really all".
  func start(hints: [String]) async throws {
    guard !running else { return }
    running = true
    lock.withLock { finalized = ""; volatile = "" }

    let transcriber = makeTranscriber()
    if analyzerFormat == nil { try await ensureModel() }
    let (stream, cont) = AsyncStream<AnalyzerInput>.makeStream()
    input = cont
    let analyzer = SpeechAnalyzer(modules: [transcriber])
    self.analyzer = analyzer
    if !hints.isEmpty {
      let ctx = AnalysisContext()
      ctx.contextualStrings[.general] = Array(hints.prefix(100))
      try? await analyzer.setContext(ctx)
    }

    resultsTask = Task { [weak self] in
      do {
        for try await r in transcriber.results {
          guard let self else { return }
          let piece = String(r.text.characters)
          self.lock.withLock {
            if r.isFinal { self.finalized += piece; self.volatile = "" } else { self.volatile = piece }
          }
          self.onText?(self.text)
        }
      } catch {}
    }

    let node = engine.inputNode
    let micFormat = node.outputFormat(forBus: 0)
    let target = analyzerFormat ?? micFormat
    converter = AVAudioConverter(from: micFormat, to: target)
    node.installTap(onBus: 0, bufferSize: 1024, format: micFormat) { [weak self] buf, _ in
      guard let self, let out = self.convert(buf, to: target) else { return }
      self.input?.yield(AnalyzerInput(buffer: out))
    }
    engine.prepare()
    try engine.start()
    try await analyzer.start(inputSequence: stream)
  }

  private func convert(_ buf: AVAudioPCMBuffer, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
    guard let converter else { return buf }
    if buf.format == format { return buf }
    let ratio = format.sampleRate / buf.format.sampleRate
    let cap = AVAudioFrameCount(Double(buf.frameLength) * ratio) + 32
    guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: cap) else { return nil }
    var fed = false
    var err: NSError?
    converter.convert(to: out, error: &err) { _, status in
      if fed { status.pointee = .noDataNow; return nil }
      fed = true
      status.pointee = .haveData
      return buf
    }
    return err == nil ? out : nil
  }

  /// Stops listening and returns the final text.
  func stop() async -> String {
    guard running else { return text }
    running = false
    // Keep ~120 ms of tail so the last syllable isn't cut.
    try? await Task.sleep(for: .milliseconds(120))
    engine.inputNode.removeTap(onBus: 0)
    engine.stop()
    input?.finish()
    try? await analyzer?.finalizeAndFinishThroughEndOfInput()
    await resultsTask?.value
    analyzer = nil
    return text
  }

  func cancel() async {
    guard running else { return }
    running = false
    engine.inputNode.removeTap(onBus: 0)
    engine.stop()
    input?.finish()
    await analyzer?.cancelAndFinishNow()
    resultsTask?.cancel()
  }

  /// Transcribes an audio file with the same settings. Used for testing without a microphone.
  static func transcribe(file: URL, locale: Locale = Locale(identifier: "en_US")) async throws -> String {
    let t = SpeechTranscriber(locale: locale, preset: .transcription)
    if let req = try await AssetInventory.assetInstallationRequest(supporting: [t]) { try await req.downloadAndInstall() }
    let audio = try AVAudioFile(forReading: file)
    let collect = Task { () -> String in
      var s = ""
      for try await r in t.results where r.isFinal { s += String(r.text.characters) }
      return s
    }
    let analyzer = SpeechAnalyzer(modules: [t])
    try await analyzer.start(inputAudioFile: audio, finishAfterFile: true)
    return try await collect.value.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
