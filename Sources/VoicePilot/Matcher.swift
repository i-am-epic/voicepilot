import Foundation

/// Finds elements by spoken name, with no model involved.
enum Matcher {
  static let stop: Set<String> = ["the", "a", "an", "on", "to", "of", "my", "this", "that", "please", "in", "at", "for"]
  static let kindWords: [String: [String]] = [
    "button": ["button"], "link": ["link"], "tab": ["tab"], "field": ["field", "search field", "text area"],
    "box": ["field", "search field", "text area", "checkbox"], "checkbox": ["checkbox", "switch"],
    "menu": ["menu", "menu item", "popup"], "switch": ["switch", "checkbox"], "row": ["row"],
    "toggle": ["switch", "checkbox"], "icon": ["button", "image"], "item": ["menu item", "row"],
  ]

  static func normalize(_ s: String) -> String {
    let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
    let cleaned = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
    return String(cleaned).split(separator: " ").joined(separator: " ")
  }

  static func tokens(_ s: String) -> [String] {
    normalize(s).split(separator: " ").map(String.init).filter { !stop.contains($0) }
  }

  struct Hit { let element: Element; let score: Double }

  /// Words that say what kind of thing, not which one.
  static let generic: Set<String> = ["account", "accounts", "button", "link", "option", "item", "result", "results", "email",
                                     "message", "one", "tab", "page", "entry", "row", "thing", "choice"]

  /// Classic Soundex: "Shawn" and "Sean" → S500, "Katherine" and "Kathryn" → K365. Catches speech-to-text
  /// mishearing a name as a similar-sounding word.
  static func soundex(_ word: String) -> String {
    let w = Array(word.uppercased().filter { $0.isLetter && $0.isASCII })
    guard let first = w.first else { return "" }
    func code(_ c: Character) -> Character? {
      switch c {
      case "B", "F", "P", "V": return "1"
      case "C", "G", "J", "K", "Q", "S", "X", "Z": return "2"
      case "D", "T": return "3"
      case "L": return "4"
      case "M", "N": return "5"
      case "R": return "6"
      default: return nil
      }
    }
    var out = [first]
    var last = code(first)
    for c in w.dropFirst() {
      let k = code(c)
      if let k, k != last { out.append(k) }
      if c != "H" && c != "W" { last = k }
      if out.count == 4 { break }
    }
    while out.count < 4 { out.append("0") }
    return String(out)
  }

  static func soundsLike(_ query: String, _ name: String) -> Bool {
    let q = tokens(query).filter { $0.count >= 4 && !generic.contains($0) }
    let n = tokens(name).filter { $0.count >= 3 }
    guard !q.isEmpty, q.count <= 3 else { return false }
    return q.allSatisfy { qt in
      let a = soundex(qt)
      return n.contains { nt in let b = soundex(nt); return a == b || (a.prefix(3) == b.prefix(3) && a.first == b.first) }
    }
  }

  /// Scores 0–100. Exact name 100, whole-word containment ~70, partial overlap lower.
  static func score(_ query: String, _ e: Element, kindHint: [String]? = nil) -> Double {
    let q = tokens(query).joined(separator: " ")
    let n = normalize(e.name)
    guard !q.isEmpty, !n.isEmpty else { return 0 }
    var s: Double
    if n == q { s = 100 }
    else if n.hasPrefix(q + " ") || n.hasSuffix(" " + q) { s = 82 }
    else if (" " + n + " ").contains(" " + q + " ") { s = 72 }
    else if (" " + q + " ").contains(" " + n + " "), n.count >= 3 { s = 64 }
    else {
      let qt = Set(q.split(separator: " ")), nt = Set(n.split(separator: " "))
      let inter = Double(qt.intersection(nt).count)
      let jac = inter / Double(qt.union(nt).count)
      s = jac * 60
      if s < 30, q.count >= 4, n.count >= 4 {
        let r = similarity(q, n)
        if r > 0.8 { s = max(s, r * 70) }  // forgive speech-to-text slips: "inbocks" -> "Inbox"
      }
      if s < 40, e.isActionable, soundsLike(query, e.name) { s = 61 }  // "Shawn" for "Sean"
    }
    if s == 0 { return 0 }
    if e.role == "AXHeading" { s -= 25 }  // headings are labels, not things to press
    // Browser tabs carry page titles, which often repeat what's on the page. Prefer the page.
    if e.kind == "tab", !(kindHint ?? []).contains("tab") { s -= 10 }
    if e.isActionable { s += 4 }
    if !e.enabled { s -= 20 }
    if let kindHint, kindHint.contains(e.kind) { s += 8 }
    if e.role == "AXStaticText" || e.role == "AXImage" { s -= 10 }
    return min(s, 110)
  }

  /// Removes a trailing "button"/"link"... and returns it as a hint.
  static func splitKind(_ query: String) -> (String, [String]?) {
    let t = normalize(query).split(separator: " ").map(String.init)
    if let last = t.last, let kinds = kindWords[last], t.count > 1 {
      return (t.dropLast().joined(separator: " "), kinds)
    }
    return (query, nil)
  }

  static func best(_ query: String, in snap: Snapshot, textInputOnly: Bool = false) -> (Hit?, [Hit]) {
    let (q, kinds) = splitKind(query)
    var hits = snap.elements
      .filter { !textInputOnly || $0.isTextInput }
      .map { Hit(element: $0, score: score(q, $0, kindHint: kinds)) }
      .filter { $0.score >= 40 }
      .sorted { $0.score > $1.score }
    // Prefer the control over the label inside it (same name, child of the control).
    hits = hits.filter { h in
      !(h.element.role == "AXStaticText" && hits.contains { $0.element.id - 1 == h.element.parent && $0.score >= h.score - 15 })
    }
    guard let top = hits.first, top.score >= 60 else { return (nil, hits) }
    let rivals = hits.dropFirst().filter { $0.score >= top.score - 6 && normalize($0.element.name) != normalize(top.element.name) }
    return (rivals.isEmpty ? top : nil, hits)
  }

  /// The elements most worth showing the model for this request, within the 4,096-token budget.
  static func candidates(for request: String, in snap: Snapshot, limit: Int = 50) -> [Element] {
    let words = tokens(request)
    // Only things that can be pressed or typed into: the model kept choosing headings.
    let pool = snap.elements.filter { $0.isActionable && $0.enabled }
    func relevance(_ e: Element) -> Double {
      var r = 0.0
      let n = Set(tokens(e.name))
      for w in words where n.contains(w) { r += 10 }
      for w in words where w.count >= 4 && n.contains(where: { $0.hasPrefix(String(w.prefix(4))) }) { r += 3 }
      if e.isTextInput { r += 4 }
      if e.focused { r += 5 }
      if e.role == "AXMenuBarItem" { r -= 1 }
      return r
    }
    var seen = Set<String>()
    var ranked: [Element] = []
    // Ties keep screen order, so the model reads the window top to bottom.
    for e in pool.enumerated().sorted(by: { (a, b) in
      let ra = relevance(a.element), rb = relevance(b.element)
      return ra != rb ? ra > rb : a.offset < b.offset
    }).map(\.element) {
      let key = normalize(e.name) + "|" + e.kind
      guard !e.name.isEmpty, !seen.contains(key) else { continue }
      seen.insert(key)
      ranked.append(e)
      if ranked.count >= limit { break }
    }
    return ranked
  }

  /// The items of the main list on screen, top to bottom, for "the second result".
  /// Uses rows if there are any; otherwise the biggest stack of same-sized controls,
  /// which is how web pages draw lists (search results, accounts, emails).
  static func listItems(in snap: Snapshot, noun: String) -> [Element] {
    var word = normalize(noun).split(separator: " ").last.map(String.init) ?? ""
    if word.hasSuffix("s"), word.count > 3 { word.removeLast() }
    var pool = snap.elements.filter {
      $0.isActionable && $0.enabled && !$0.isTextInput && !["AXMenuBarItem", "AXMenuItem"].contains($0.role) && $0.frame.width > 1
    }
    let byPosition: (Element, Element) -> Bool = { abs($0.frame.minY - $1.frame.minY) > 4 ? $0.frame.minY < $1.frame.minY : $0.frame.minX < $1.frame.minX }
    if let kinds = kindWords[word] { return pool.filter { kinds.contains($0.kind) }.sorted(by: byPosition) }
    // Named items first: "the first Sam email" → items mentioning Sam.
    let specific = tokens(noun).filter { !generic.contains($0) && $0.count > 2 }
    if !specific.isEmpty {
      let named = pool.filter { e in specific.contains { normalize(e.name).contains($0) } }
      if !named.isEmpty { pool = named }
    }
    let rows = pool.filter { $0.role == "AXRow" || $0.role == "AXCell" }
    if rows.count >= 2 { return rows.sorted(by: byPosition) }
    var groups: [String: [Element]] = [:]
    for e in pool {
      groups["\(e.role)|\(Int(e.frame.minX / 6))|\(Int(e.frame.width / 6))", default: []].append(e)
    }
    let best = groups.values.filter { $0.count >= 2 }.max { a, b in
      a.count != b.count ? a.count < b.count : a[0].frame.width < b[0].frame.width
    }
    return (best ?? pool).sorted(by: byPosition)
  }

  static func similarity(_ a: String, _ b: String) -> Double {
    let x = Array(a), y = Array(b)
    if x.isEmpty || y.isEmpty { return 0 }
    var prev = Array(0...y.count)
    for i in 1...x.count {
      var cur = [i] + Array(repeating: 0, count: y.count)
      for j in 1...y.count {
        cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
      }
      prev = cur
    }
    return 1 - Double(prev[y.count]) / Double(max(x.count, y.count))
  }
}
