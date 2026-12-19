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
    }
    if s == 0 { return 0 }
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
    let pool = snap.elements.filter { ($0.isActionable && $0.enabled) || $0.role == "AXHeading" }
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
