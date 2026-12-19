import Foundation

/// What a request turns into before anything happens.
enum Intent: CustomStringConvertible {
  case stop
  case scroll(Int32)  // positive = up
  case key(Input.Combo, String)
  case open(String)
  case url(URL)
  case activate(String)
  case quit(String)
  case click(String)
  case typeText(String)
  case typeInto(field: String, text: String)
  case search(String)
  case find(String)
  case showNumbers, hideNumbers
  case number(Int)
  case shortcut(String)
  case nth(Int, String)   // "the second result": 1-based, -1 = last
  case calculate(String)  // type it into Calculator
  case solve(String)      // just say the answer
  case again
  case volume(by: Int?, to: Int?, mute: Bool?)  // Mac output volume, 0–100

  var description: String {
    switch self {
    case .stop: return "stop"
    case .scroll(let n): return "scroll \(n > 0 ? "up" : "down") \(abs(n))"
    case .key(let c, let label): return "key \(c) (\(label))"
    case .open(let s): return "open \(s)"
    case .url(let u): return "url \(u.absoluteString)"
    case .activate(let s): return "switch to \(s)"
    case .quit(let s): return "quit \(s)"
    case .click(let s): return "click \"\(s)\""
    case .typeText(let s): return "type \"\(s)\""
    case .typeInto(let f, let t): return "type \"\(t)\" into \"\(f)\""
    case .search(let s): return "search \"\(s)\""
    case .find(let s): return "find \"\(s)\""
    case .showNumbers: return "show numbers"
    case .hideNumbers: return "hide numbers"
    case .number(let n): return "number \(n)"
    case .shortcut(let s): return "run shortcut \(s)"
    case .nth(let k, let noun): return "\(k == -1 ? "last" : "#\(k)") \(noun.isEmpty ? "item" : noun)"
    case .calculate(let s): return "calculate \(s) in Calculator"
    case .solve(let s): return "work out \(s)"
    case .again: return "again"
    case .volume(let by, let to, let mute):
      if let mute { return mute ? "mute" : "unmute" }
      if let to { return "volume to \(to)%" }
      return "volume \((by ?? 0) >= 0 ? "up" : "down") \(abs(by ?? 0))"
    }
  }
}

/// The built-in grammar. Anything it recognizes runs with no model and no network.
enum Commands {
  static let fillersStart = ["hey pilot", "hey", "ok", "okay", "first of all", "please", "can you", "could you", "would you", "will you",
                             "i want you to", "i want to", "i'd like to", "go ahead and", "now", "and", "then", "just"]
  static let fillersEnd = ["please", "for me", "now"]

  static let keyPhrases: [String: String] = [
    "new tab": "cmd+t", "open a new tab": "cmd+t", "close tab": "cmd+w", "close this tab": "cmd+w",
    "close the tab": "cmd+w", "close window": "cmd+w", "close this window": "cmd+w",
    "close the window": "cmd+w", "new window": "cmd+n", "reopen tab": "cmd+shift+t",
    "reopen closed tab": "cmd+shift+t", "reopen the last tab": "cmd+shift+t", "go back": "cmd+[",
    "back": "cmd+[", "go forward": "cmd+]", "forward": "cmd+]", "reload": "cmd+r", "refresh": "cmd+r",
    "reload page": "cmd+r", "refresh page": "cmd+r", "reload the page": "cmd+r", "refresh the page": "cmd+r",
    "copy": "cmd+c", "copy that": "cmd+c", "copy this": "cmd+c", "paste": "cmd+v", "paste it": "cmd+v",
    "paste that": "cmd+v", "cut": "cmd+x", "cut that": "cmd+x", "undo": "cmd+z", "undo that": "cmd+z",
    "redo": "cmd+shift+z", "select all": "cmd+a", "save": "cmd+s", "save it": "cmd+s",
    "save this": "cmd+s", "save the file": "cmd+s", "next tab": "ctrl+tab", "previous tab": "ctrl+shift+tab",
    "zoom in": "cmd+=", "zoom out": "cmd+-", "actual size": "cmd+0", "full screen": "ctrl+cmd+f",
    "enter full screen": "ctrl+cmd+f", "exit full screen": "ctrl+cmd+f", "minimize": "cmd+m",
    "minimize window": "cmd+m", "minimize this window": "cmd+m", "hide": "cmd+h", "hide this app": "cmd+h",
    "spotlight": "cmd+space", "open spotlight": "cmd+space", "address bar": "cmd+l",
    "go to address bar": "cmd+l", "print": "cmd+p", "go to top": "cmd+up", "scroll to top": "cmd+up",
    "go to the top": "cmd+up", "scroll to the top": "cmd+up", "go to bottom": "cmd+down",
    "scroll to bottom": "cmd+down", "go to the bottom": "cmd+down", "scroll to the bottom": "cmd+down",
    "page down": "pagedown", "page up": "pageup", "next field": "tab", "previous field": "shift+tab",
    "bold": "cmd+b", "italic": "cmd+i", "underline": "cmd+u", "show desktop": "f11", "mission control": "ctrl+up",
    "app switcher": "cmd+tab", "switch apps": "cmd+tab", "new folder": "cmd+shift+n", "new note": "cmd+n",
    "new document": "cmd+n", "new message": "cmd+n", "new email": "cmd+n", "settings": "cmd+,",
    "preferences": "cmd+,", "open settings": "cmd+,", "escape": "escape", "cancel that": "escape",
  ]

  static let numberWords: [String: Int] = [
    "one": 1, "two": 2, "to": 2, "too": 2, "three": 3, "four": 4, "for": 4, "five": 5, "six": 6,
    "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13,
    "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20,
  ]

  static func number(_ s: String) -> Int? {
    let t = s.trimmingCharacters(in: .whitespaces)
    if let n = Int(t) { return n }
    if let n = numberWords[t] { return n }
    // "twenty one"
    let parts = t.split(separator: " ").map(String.init)
    if parts.count == 2, let a = numberWords[parts[0]], let b = numberWords[parts[1]], a >= 20, b < 10 { return a + b }
    return nil
  }

  /// Lowercased, punctuation-free, without polite filler. Keeps a copy of the
  /// original so typed text keeps its capitals and punctuation.
  static func clean(_ raw: String) -> (norm: String, original: String) {
    var original = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    while let last = original.last, ".,".contains(last), !original.hasSuffix("...") { original.removeLast() }
    var n = original.lowercased()
      .replacingOccurrences(of: "[,!?;:\"“”]", with: "", options: .regularExpression)
      .replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)
    var changed = true
    while changed {
      changed = false
      for f in fillersStart where n.hasPrefix(f + " ") {
        n = String(n.dropFirst(f.count + 1)); changed = true
        if let r = original.range(of: f + " ", options: [.caseInsensitive, .anchored]) { original.removeSubrange(r) }
        else if let r = original.range(of: f, options: [.caseInsensitive, .anchored]) {
          original.removeSubrange(r); original = original.trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
        }
      }
      for f in fillersEnd where n.hasSuffix(" " + f) {
        n = String(n.dropLast(f.count + 1)); changed = true
        if let r = original.range(of: " " + f, options: [.caseInsensitive, .backwards]) { original.removeSubrange(r.lowerBound..<original.endIndex) }
        original = original.trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
      }
    }
    return (n.trimmingCharacters(in: .whitespaces), original)
  }

  static func looksLikeWebAddress(_ s: String) -> URL? {
    var t = s.lowercased().replacingOccurrences(of: " dot ", with: ".").replacingOccurrences(of: " ", with: "")
    if t.hasPrefix("http://") || t.hasPrefix("https://") { return URL(string: t) }
    guard t.range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)*\.(com|org|net|io|ai|dev|app|co|uk|in|edu|gov|me|tv|news|au|ca|de)(/\S*)?$"#, options: .regularExpression) != nil else { return nil }
    t = "https://" + t
    return URL(string: t)
  }

  /// Text after the first word(s) of the original, for typing with capitals intact.
  static func tail(_ original: String, droppingWords n: Int) -> String {
    var words = original.split(separator: " ", omittingEmptySubsequences: true)
    guard words.count > n else { return "" }
    words.removeFirst(n)
    return words.joined(separator: " ")
  }

  static func match(_ s: String, _ pattern: String, caseInsensitive: Bool = false) -> [String]? {
    guard let re = try? NSRegularExpression(pattern: "^" + pattern + "$", options: caseInsensitive ? [.caseInsensitive] : []) else { return nil }
    guard let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
    return (0..<m.numberOfRanges).map { i in
      guard let r = Range(m.range(at: i), in: s) else { return "" }
      return String(s[r])
    }
  }

  /// A request can mix built-in commands and parts that need the model:
  /// "open calculator, then work out 15% of 80" → open (built in), rest (model).
  enum Part { case intents([Intent]); case model(String) }

  static let verbs: Set<String> = ["open", "launch", "start", "quit", "close", "type", "write", "enter", "click", "tap",
                                   "press", "hit", "search", "find", "scroll", "go", "switch", "show", "select", "run",
                                   "calculate", "compute", "copy", "paste", "save", "undo", "reply", "send", "new"]
  /// After these, everything belongs to the text being typed or searched.
  static let greedy: Set<String> = ["type", "write", "enter", "search", "find", "dictate", "calculate", "compute"]

  /// Splits "Open the calculator, type 13 plus 14" into its commands.
  static func split(_ original: String) -> [String] {
    var text = original
    for sep in [" and then ", ", and then ", ", then ", ". Then ", " then ", " after that ", "; "] {
      text = text.replacingOccurrences(of: sep, with: " ⏎ ", options: .caseInsensitive)
    }
    // ", " "." and " and " only split when a new command starts after them.
    let words = text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
    var parts: [[String]] = [[]]
    for (i, w) in words.enumerated() {
      if w == "⏎" { if !(parts.last!.isEmpty) { parts.append([]) }; continue }
      let bare = w.lowercased().trimmingCharacters(in: .punctuationCharacters)
      let current = parts.last!
      let currentVerb = current.first?.lowercased().trimmingCharacters(in: .punctuationCharacters) ?? ""
      let prevEndsSentence = i > 0 && [",", ".", "!", "?", ";"].contains(words[i - 1].last.map(String.init) ?? "")
      let prevIsAnd = current.last?.lowercased() == "and"
      // Inside typed text, only "and click…", "then press…" and the like start a new command.
      let strong: Set<String> = ["click", "tap", "press", "hit", "open", "scroll", "go", "switch", "select", "send", "quit", "close", "search"]
      if !current.isEmpty, verbs.contains(bare),
        !greedy.contains(currentVerb) || prevEndsSentence || (prevIsAnd && strong.contains(bare) && current.count > 2) {
        // Without punctuation, only split if the words before it stand alone ("open the calculator").
        let standalone = parseOne(current.joined(separator: " "), numbersShown: false) != nil
        if prevEndsSentence || prevIsAnd || standalone {
          var head = current
          if prevIsAnd { head.removeLast() }
          parts[parts.count - 1] = head
          parts.append([w])
          continue
        }
      }
      parts[parts.count - 1].append(w)
    }
    return parts.map { $0.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,;")) }.filter { !$0.isEmpty }
  }

  static func plan(_ raw: String, numbersShown: Bool = false) -> [Part] {
    let (n, original) = clean(raw)
    if n.isEmpty { return [] }
    var out: [Part] = []
    for piece in split(original) {
      // "First, open Notes" / "and then": sequencing words on their own do nothing.
      let bare = Matcher.normalize(piece)
      if ["first", "firstly", "first of all", "then", "next", "after that", "and", "ok", "okay", "so", "huh", "hmm", "um", "uh", "no", "nope", "wait", "oops"].contains(bare) { continue }
      if let i = parseOne(piece, numbersShown: numbersShown) {
        if case .intents(let prev) = out.last { out[out.count - 1] = .intents(prev + [i]) } else { out.append(.intents([i])) }
      } else {
        if case .model(let prev) = out.last { out[out.count - 1] = .model(prev + ", " + piece) } else { out.append(.model(piece)) }
      }
    }
    return out
  }

  /// Returns nil when any part needs the model.
  static func parse(_ raw: String, numbersShown: Bool = false) -> [Intent]? {
    let parts = plan(raw, numbersShown: numbersShown)
    var intents: [Intent] = []
    for p in parts { guard case .intents(let i) = p else { return nil }; intents += i }
    return intents.isEmpty ? nil : intents
  }

  /// "13 plus 14" → "13+14", only when the whole thing is arithmetic.
  static func spokenMath(_ text: String) -> String? {
    var t = " " + text.lowercased().replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/") + " "
    let words: [(String, String)] = [
      (" multiplied by ", "*"), (" times ", "*"), (" x ", "*"), (" divided by ", "/"), (" over ", "/"),
      (" plus ", "+"), (" minus ", "-"), (" equals ", "="), (" equal to ", "="), (" equal ", "="), (" is ", "="),
      (" point ", "."), (" percent of ", "%*"), (" percent", "%"), (" open bracket ", "("), (" close bracket ", ")"),
    ]
    for (w, sym) in words { t = t.replacingOccurrences(of: w, with: " \(sym) ") }
    for (w, n) in numberWords.sorted(by: { $0.key.count > $1.key.count }) where !["to", "too", "for"].contains(w) {
      t = t.replacingOccurrences(of: " \(w) ", with: " \(n) ")
    }
    let compact = t.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ",", with: "")
    guard compact.range(of: #"^[0-9.()]+([+\-*/%=][0-9.()]*)+$"#, options: .regularExpression) != nil,
      compact.contains(where: { "+-*/%".contains($0) }) else { return nil }
    return compact
  }

  /// "reduce the volume", "turn it up a lot", "louder", "mute", "set volume to 40 percent".
  static func volume(_ raw: String) -> Intent? {
    var s = " " + raw.replacingOccurrences(of: "%", with: " percent") + " "
    // "volume zero", "set the volume to fifty", "volume to half"
    for (w, n) in [("zero", "0"), ("ten", "10"), ("twenty", "20"), ("thirty", "30"), ("forty", "40"), ("fifty", "50"),
                   ("sixty", "60"), ("seventy", "70"), ("eighty", "80"), ("ninety", "90"), ("a hundred", "100"),
                   ("one hundred", "100"), ("hundred", "100"), ("half", "50"), ("none", "0"), ("nothing", "0")] {
      s = s.replacingOccurrences(of: " \(w) ", with: " \(n) ")
    }
    for tail in [" on my mac", " on the mac", " on my macbook", " in macbook", " in my macbook", " on macbook", " of the mac",
                 " of my mac", " please", " for me"] { s = s.replacingOccurrences(of: tail, with: " ") }
    s = s.split(separator: " ").joined(separator: " ")
    let words = Set(s.split(separator: " ").map(String.init))
    if let first = s.split(separator: " ").first, ["type", "write", "search", "find", "enter", "google", "look"].contains(String(first)) { return nil }
    let aboutSound = !words.isDisjoint(with: ["volume", "sound", "audio", "speakers", "louder", "quieter", "softer"])
    if ["mute", "mute it", "unmute", "unmute it", "silence", "mute sound", "mute the sound", "mute volume", "mute the volume",
        "mute audio", "mute the mac", "mute my mac", "unmute sound", "unmute the sound", "unmute the mac"].contains(s) {
      return .volume(by: nil, to: nil, mute: !s.hasPrefix("unmute"))
    }
    guard aboutSound || ["turn it up", "turn it down", "turn it up a bit", "turn it down a bit", "turn it up a lot", "turn it down a lot"].contains(s) else { return nil }
    if let m = match(s, #"(?:set |change |put )?(?:the )?(?:volume|sound)(?: level)?(?: to| at)? (\d{1,3})(?: percent)?"#),
       let n = Int(m[1]) { return .volume(by: nil, to: min(n, 100), mute: nil) }
    if s.contains("max") || s.contains("full") { return .volume(by: nil, to: 100, mute: nil) }
    let down = !words.isDisjoint(with: ["down", "reduce", "lower", "decrease", "drop", "quieter", "softer", "less", "lessen"])
    let up = !words.isDisjoint(with: ["up", "increase", "raise", "boost", "louder", "more", "higher"])
    guard up != down else { return nil }
    let step = !words.isDisjoint(with: ["lot", "much", "way"]) ? 25 : (!words.isDisjoint(with: ["bit", "little", "slightly", "touch"]) ? 5 : 10)
    return .volume(by: down ? -step : step, to: nil, mute: nil)
  }

  static func parseOne(_ raw: String, numbersShown: Bool) -> Intent? {
    let (s, original) = clean(raw)
    if s.isEmpty { return nil }

    if ["stop", "cancel", "never mind", "nevermind", "abort"].contains(s) { return .stop }
    if ["again", "more", "keep going", "a little more", "a bit more", "do it again", "once more"].contains(s) { return .again }

    if let v = volume(s) { return v }

    // Corrections: "I meant Nikhil, not Nico", "no, I said Priya" → press the one they meant.
    if let m = match(s, #"(?:(?:huh|hmm|no|nope|wrong|not that)[, ]+)*(?:then )?(?:you should know )?(?:i meant|i mean|i said)(?: the)? (.+?)(?:,? not (?:the )?.+)?"#) {
      if let inner = parseOne(m[1], numbersShown: numbersShown), case .nth = inner { return inner }
      return .click(m[1])
    }
    // "first account", "click the second result", "open the last email", "the top one"
    if let m = match(s, #"((?:click|tap|open|select|choose|pick|press|use|go to)(?: on)? )?(?:the )?(first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|last|top|bottom|1st|2nd|3rd|4th|5th)( one)?(?: (.+))?"#),
       !(m[1].isEmpty && m[3].isEmpty && m[4].isEmpty) {  // a bare "first" means "to begin with"
      let m = [m[0], m[2], m[4]]
      let order = ["first": 1, "top": 1, "1st": 1, "second": 2, "2nd": 2, "third": 3, "3rd": 3, "fourth": 4, "4th": 4,
                   "fifth": 5, "5th": 5, "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9, "tenth": 10, "last": -1, "bottom": -1]
      return .nth(order[m[1]] ?? 1, m[2])
    }
    if let m = match(s, #"scroll(?: (up|down))?(?: (a lot|a little|a bit|a little bit|slightly|more|way))?"#) {
      let dir: Int32 = m[1] == "up" ? 1 : -1
      let amount: Int32 = ["a lot", "way", "more"].contains(m[2]) ? 15 : (m[2].isEmpty ? 6 : 3)
      return .scroll(dir * amount)
    }
    if let combo = keyPhrases[s], let c = Input.parseCombo(combo) { return .key(c, s) }

    if ["show numbers", "show labels", "number the buttons", "label the buttons", "show me numbers"].contains(s) { return .showNumbers }
    if ["hide numbers", "hide labels", "clear numbers", "remove numbers"].contains(s) { return .hideNumbers }
    if let m = match(s, #"(?:click |tap |press |choose |select )?(?:number |no )?(.+)"#), let k = number(m[1]),
      numbersShown || s.hasPrefix("click") || s.hasPrefix("tap") || s.contains("number") {
      return .number(k)
    }

    if let m = match(s, #"(?:open|launch|start|run) (?:the )?(.+?)(?: app| application)?"#) {
      if let url = looksLikeWebAddress(m[1]) { return .url(url) }
      if let sc = m[1].hasSuffix("shortcut") ? Apps.findShortcut(m[1]) : nil { return .shortcut(sc) }
      if let app = Apps.find(m[1]) { return .open(app.name) }
      if let sc = Apps.findShortcut(m[1]) { return .shortcut(sc) }
      if !m[1].contains(" "), m[1].count >= 3, let url = URL(string: "https://www.\(m[1]).com") { return .url(url) }
      return nil
    }
    if let m = match(s, #"(?:go to|visit|navigate to|browse to) (?:the )?(.+)"#) {
      if let url = looksLikeWebAddress(m[1]) { return .url(url) }
      if Apps.running(m[1]) != nil { return .activate(m[1]) }
      return .click(m[1])
    }
    if let m = match(s, #"(?:switch to|bring up|show me|show) (?:the )?(.+?)(?: app)?"#), Apps.running(m[1]) != nil || Apps.find(m[1]) != nil {
      return Apps.running(m[1]) != nil ? .activate(m[1]) : .open(m[1])
    }
    if let m = match(s, #"(?:quit|close|exit) (?:the )?(.+?)(?: app| application)?"#), Apps.running(m[1]) != nil || Apps.find(m[1]) != nil {
      return .quit(m[1])
    }

    if let m = match(s, #"(?:press|hit|push) (?:the )?(.+?)(?: key| keys)?"#) {
      if let c = Input.parseCombo(m[1]) { return .key(c, m[1]) }
      return .click(m[1])
    }
    if let c = Input.parseCombo(s), s.split(separator: " ").count <= 4,
      s.split(separator: " ").contains(where: { Input.modifierWords[String($0)] != nil || ["enter", "return", "escape", "tab", "space", "delete"].contains(String($0)) }) {
      return .key(c, s)
    }

    if let m = match(original, #"(?:type|write|enter|put|fill in) (.+) (?:into|in|on) (?:the )?(.+?)(?: field| box| bar)?"#, caseInsensitive: true),
      m[2].split(separator: " ").count <= 4 {
      if m[2].lowercased().contains("calculator"), let expr = spokenMath(m[1]) { return .calculate(expr) }
      return .typeInto(field: m[2].lowercased(), text: spokenMath(m[1]) ?? m[1])
    }
    if let m = match(original, #"(?:type|write|dictate|enter|key in|punch in) (.+)"#, caseInsensitive: true) {
      return .typeText(spokenMath(m[1]) ?? m[1])
    }
    if let m = match(s, #"(calculate|compute|work out|what is|what's|whats|how much is) (.+)"#), let expr = spokenMath(m[2]) {
      let e = expr.hasSuffix("=") ? String(expr.dropLast()) : expr
      return ["calculate", "compute"].contains(m[1]) ? .calculate(e) : .solve(e)
    }
    if let m = match(original, #"(?:search|look up|google)(?: for)? (.+)"#, caseInsensitive: true) { return .search(m[1]) }
    if let m = match(s, #"find (?:the word |the text )?(.+?)(?: on (?:this|the) page)?"#) { return .find(m[1]) }

    if let m = match(s, #"(?:run|do) (?:the |my )?(.+?) shortcut"#), let sc = Apps.findShortcut(m[1]) { return .shortcut(sc) }

    if let m = match(s, #"(?:click|tap|hit|select|choose|toggle|check|uncheck|open up)(?: on)? (?:the )?(.+)"#) {
      return .click(m[1])
    }
    return nil
  }
}
