import Foundation

/// Appends to ~/Library/Logs/VoicePilot.log: what was heard, what ran, how long it took.
/// It holds what you said and what it did, including names of buttons it pressed. It stays on this Mac.
enum Log {
  static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/VoicePilot.log")
  private static let queue = DispatchQueue(label: "voicepilot.log")
  private static let stamp: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"; return f }()

  static func write(_ line: String) {
    let text = "\(stamp.string(from: Date()))  \(line)\n"
    queue.async {
      if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
      guard let h = try? FileHandle(forWritingTo: url) else { return }
      h.seekToEndOfFile()
      h.write(text.data(using: .utf8)!)
      try? h.close()
    }
  }
}
