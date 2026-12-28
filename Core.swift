import Foundation

struct Problem: LocalizedError {
  let errorDescription: String?
  init(_ s: String) { errorDescription = s }
}
func quote(_ s: String) -> String {
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.withoutEscapingSlashes]
  return String(decoding: try! encoder.encode(s), as: UTF8.self)
}
indirect enum Value {
  case atom(String)
  case array([Value])
  case object([(String, Value)])
  func render(_ mode: Int = 2, _ level: Int = 0) -> String {
    let pad = String(repeating: " ", count: level * mode)
    let nl = mode > 0 ? "\n" : ""
    let sp = mode > 0 ? " " : ""
    let left: String
    let right: String
    let items: [String]
    switch self {
    case .atom(let s): return s
    case .array(let a):
      left = "["
      right = "]"
      items = a.map { $0.render(mode, level + 1) }
    case .object(let o):
      left = "{"
      right = "}"
      items = o.map { quote($0.0) + ":" + sp + $0.1.render(mode, level + 1) }
    }
    if items.isEmpty { return left + right }
    if mode == 1 && level > 0 { return left + " … \(items.count) " + right }
    let sep = nl + pad + String(repeating: sp, count: mode)
    return left + sep + items.joined(separator: "," + sep) + nl + pad + right
  }
  func filter(_ q: String) throws -> Value {
    var p = q[...]
    var v = self
    while !p.isEmpty {
      if p.hasPrefix(".map("), let end = p.firstIndex(of: ")"), case .array(let a) = v {
        let parts = p[p.index(p.startIndex, offsetBy: 5)..<end].replacingOccurrences(
          of: " ", with: ""
        ).components(separatedBy: "=>")
        guard parts.count == 2, !parts[0].isEmpty, parts[1].hasPrefix(parts[0]) else {
          throw Problem("示例：.map(x=>x.val)")
        }
        let path = String(parts[1].dropFirst(parts[0].count))
        v = .array(try a.map { try $0.filter(path) })
        p = p[p.index(after: end)...]
        continue
      }
      if p.first == "[", let end = p.firstIndex(of: "]"),
        let i = Int(p[p.index(after: p.startIndex)..<end]), case .array(let a) = v,
        a.indices.contains(i)
      {
        v = a[i]
        p = p[p.index(after: end)...]
        continue
      }
      if p.first == "." { p.removeFirst() }
      let k = p.prefix { $0 != "." && $0 != "[" }
      guard !k.isEmpty, case .object(let o) = v, let found = o.first(where: { $0.0 == k }) else {
        throw Problem("找不到路径：\(p)")
      }
      v = found.1
      p = p.dropFirst(k.count)
    }
    return v
  }
  var ts: String {
    switch self {
    case .atom(let s):
      return s.first == "\""
        ? "string" : s == "null" ? "null" : ["true", "false"].contains(s) ? "boolean" : "number"
    case .array(let a):
      let types = Set(a.map { $0.ts }).sorted()
      return "Array<" + (types.isEmpty ? "unknown" : types.joined(separator: " | ")) + ">"
    case .object(let o):
      return "{\n"
        + o.map {
          "  " + quote($0.0) + ": " + $0.1.ts.replacingOccurrences(of: "\n", with: "\n  ") + ";"
        }.joined(separator: "\n") + "\n}"
    }
  }
  func xml() -> String { xmlNode("root").xmlString(options: .nodePrettyPrint) }
  func xmlNode(_ key: String) -> XMLElement {
    let tag =
      key.range(of: "^[A-Za-z_][A-Za-z0-9_.-]*$", options: .regularExpression) != nil
      ? key : "field"
    let e = XMLElement(name: tag)
    if tag != key {
      e.addAttribute(XMLNode.attribute(withName: "key", stringValue: key) as! XMLNode)
    }
    switch self {
    case .atom(let s):
      e.stringValue = (try? JSONDecoder().decode(String.self, from: Data(s.utf8))) ?? s
      return e
    case .object(let o): for (k, v) in o { e.addChild(v.xmlNode(k)) }
    case .array(let a): for v in a { e.addChild(v.xmlNode("item")) }
    }
    return e
  }
}
struct Parser {
  let b: [UInt8]
  var i = 0
  init(_ text: String) { b = Array(text.utf8) }
  var c: UInt8 { i < b.count ? b[i] : 0 }
  func error(_ reason: String) -> Problem {
    let before = b.prefix(i)
    return Problem(
      "第 \(1+before.filter{$0==10}.count) 行，第 \(1+String(decoding:before.suffix(from:(before.lastIndex(of:10) ?? -1)+1),as:UTF8.self).count) 列："
        + reason)
  }
  mutating func skip() throws {
    while i < b.count {
      if [9, 10, 13, 32].contains(c) {
        i += 1
        continue
      }
      if c == 47 && i + 1 < b.count {
        if b[i + 1] == 47 {
          while i < b.count && c != 10 && c != 13 { i += 1 }
          continue
        }
        if b[i + 1] == 42 {
          i += 2
          while i + 1 < b.count && !(c == 42 && b[i + 1] == 47) { i += 1 }
          guard i + 1 < b.count else { throw error("注释未结束") }
          i += 2
          continue
        }
      }
      break
    }
  }
  mutating func string() throws -> String {
    guard c == 34 else { throw error("键名需要双引号") }
    let start = i
    i += 1
    while i < b.count {
      if c == 34 {
        i += 1
        let data = Data(b[start..<i])
        guard let s = try? JSONDecoder().decode(String.self, from: data) else {
          throw error("字符串转义无效")
        }
        return s
      }
      if c == 92 && i + 1 < b.count { i += 1 }
      i += 1
    }
    throw error("字符串未结束")
  }
  mutating func value(_ depth: Int = 0) throws -> Value {
    try skip()
    guard depth < 128 else { throw error("嵌套超过 128 层") }
    if c == 123 || c == 91 {
      let obj = c == 123
      let end: UInt8 = obj ? 125 : 93
      i += 1
      try skip()
      var o: [(String, Value)] = []
      var a: [Value] = []
      if c != end {
        while true {
          if obj {
            let k = try string()
            try skip()
            guard c == 58 else { throw error("缺少冒号") }
            i += 1
            o.append((k, try value(depth + 1)))
          } else {
            a.append(try value(depth + 1))
          }
          try skip()
          if c == end { break }
          guard c == 44 else { throw error("需要逗号或结束括号") }
          i += 1
          try skip()
        }
      }
      i += 1
      return obj ? .object(o) : .array(a)
    }
    let start = i
    if c == 34 {
      _ = try string()
    } else {
      while i < b.count && ![9, 10, 13, 32, 44, 93, 125, 47].contains(c) { i += 1 }
      let s = String(decoding: b[start..<i], as: UTF8.self)
      guard
        ["true", "false", "null"].contains(s)
          || s.range(
            of: #"^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$"#, options: .regularExpression)
            != nil
      else {
        i = start
        throw error("无效的 JSON 值")
      }
    }
    return .atom(String(decoding: b[start..<i], as: UTF8.self))
  }
  mutating func parse() throws -> Value {
    let v = try value()
    try skip()
    guard i == b.count else { throw error("末尾有多余内容") }
    return v
  }
}
func convert(_ raw: String, yaml: Bool = true) throws -> Value {
  let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
  guard !s.isEmpty else { throw Problem("请粘贴 JSON 或打开文件") }
  var parser = Parser(s)
  if s.hasPrefix("<") {
    guard !s.uppercased().contains("<!DOCTYPE"), !s.uppercased().contains("<!ENTITY") else {
      throw Problem("不接受 DTD 或实体声明")
    }
    let doc = try XMLDocument(xmlString: s, options: [.nodeLoadExternalEntitiesNever])
    guard let root = doc.rootElement() else { throw Problem("XML 缺少根节点") }
    func node(_ e: XMLElement, _ depth: Int) throws -> Value {
      guard depth < 128 else { throw Problem("XML 嵌套过深") }
      let children = (e.children ?? []).compactMap { $0 as? XMLElement }
      var out: [(String, Value)] = (e.attributes ?? []).map {
        ("@" + ($0.name ?? ""), .atom(quote($0.stringValue ?? "")))
      }
      if children.isEmpty && out.isEmpty { return .atom(quote(e.stringValue ?? "")) }
      let text = (e.children ?? []).filter { $0.kind == .text }.map { $0.stringValue ?? "" }
        .joined().trimmingCharacters(in: .whitespacesAndNewlines)
      if !text.isEmpty { out.append(("#text", .atom(quote(text)))) }
      var seen = Set<String>()
      let groups = Dictionary(grouping: children) { $0.name ?? "item" }
      for x in children {
        let k = x.name ?? "item"
        if seen.insert(k).inserted {
          let a = try groups[k]!.map { try node($0, depth + 1) }
          out.append((k, a.count == 1 ? a[0] : .array(a)))
        }
      }
      return .object(out)
    }
    return .object([(root.name ?? "root", try node(root, 0))])
  }
  if !"[{\"/".contains(s.first!), !s.contains("\n"),
    let query = s.split(separator: "?", maxSplits: 1).last, query.contains("="),
    !query.contains(": "),
    let items = URLComponents(string: "?" + query.replacingOccurrences(of: "+", with: "%20"))?
      .queryItems, !items.isEmpty
  {
    let group = Dictionary(grouping: items, by: { $0.name })
    var seen = Set<String>()
    return .object(
      items.compactMap { item in
        guard seen.insert(item.name).inserted else { return nil }
        let vs = group[item.name]!.map { Value.atom(quote($0.value ?? "")) }
        return (item.name, vs.count == 1 ? vs[0] : .array(vs))
      })
  }
  if yaml && !"[{\"/".contains(s.first!)
    && (s.contains(": ") || s.hasPrefix("- ") || s.contains(":\n"))
  {
    let proc = Process()
    let input = Pipe()
    let output = Pipe()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
    proc.arguments = [
      "--disable-gems", "-ryaml", "-rjson", "-e",
      "v=YAML.safe_load(STDIN.read); abort unless v.is_a?(Hash)||v.is_a?(Array); print JSON.generate(v)",
    ]
    proc.standardInput = input
    proc.standardOutput = output
    proc.standardError = FileHandle.nullDevice
    try proc.run()
    try input.fileHandleForWriting.write(contentsOf: Data(s.utf8))
    try input.fileHandleForWriting.close()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    proc.waitUntilExit()
    guard proc.terminationStatus == 0 else { throw Problem("YAML 无效或含不支持的类型") }
    var y = Parser(String(decoding: data, as: UTF8.self))
    return try y.parse()
  }
  let v = try parser.parse()
  if case .atom(let t) = v, let inner = try? JSONDecoder().decode(String.self, from: Data(t.utf8)),
    let f = inner.first, "[{".contains(f)
  {
    var p = Parser(inner)
    if let u = try? p.parse() { return u }
  }
  return v
}

// NSTextView offsets are UTF-16. Use spaces, not the system's typographic tab stops.
struct IndentEdit {
  enum Key { case tab, backtab, enter }
  let range: NSRange
  let text: String
  let selection: NSRange

  static func make(_ key: Key, in s: NSString, selection r: NSRange) -> IndentEdit? {
    guard r.location != NSNotFound, NSMaxRange(r) <= s.length else { return nil }
    let line = s.lineRange(for: NSRange(location: r.location, length: 0))
    let prefix = s.substring(
      with: NSRange(location: line.location, length: r.location - line.location))
    func width(_ text: String) -> Int {
      text.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 2 - $0 % 2 : 1) }
    }
    func spaces(_ n: Int) -> String { String(repeating: " ", count: n) }
    func childIndent(_ text: String) -> Int {
      let last = text.trimmingCharacters(in: .whitespacesAndNewlines).last
      return width(text) + (last == "{" || last == "[" ? 2 : 0)
    }
    func edit(_ range: NSRange, _ value: String, _ cursor: Int? = nil) -> IndentEdit {
      IndentEdit(
        range: range, text: value,
        selection: NSRange(location: range.location + (cursor ?? value.utf16.count), length: 0))
    }
    if key == .enter {
      let before = prefix.trimmingCharacters(in: .whitespaces)
      let base = width(prefix)
      let depth = childIndent(prefix)
      var end = NSMaxRange(r)
      while end < s.length && (s.character(at: end) == 32 || s.character(at: end) == 9) { end += 1 }
      let following = end < s.length ? s.character(at: end) : 0
      let pair = (before.last == "{" && following == 125) || (before.last == "[" && following == 93)
      let nl =
        line.length >= 2 && s.character(at: NSMaxRange(line) - 2) == 13
          && s.character(at: NSMaxRange(line) - 1) == 10 ? "\r\n" : "\n"
      let target = NSRange(location: r.location, length: end - r.location)
      if pair {
        let inner = nl + spaces(depth)
        return edit(target, inner + nl + spaces(base), inner.utf16.count)
      }
      if before.isEmpty && end > NSMaxRange(r) { return edit(r, nl + spaces(base)) }
      let outdent = (following == 125 || following == 93) && !before.isEmpty
      return edit(target, nl + spaces(outdent ? max(0, depth - 2) : depth))
    }
    if r.length > 0 {
      let block = s.lineRange(for: r)
      var pos = block.location
      var result = ""
      while pos < NSMaxRange(block) {
        let row = s.lineRange(for: NSRange(location: pos, length: 0))
        let text = s.substring(with: row)
        let drop = text.hasPrefix("  ") ? 2 : (text.hasPrefix(" ") || text.hasPrefix("\t") ? 1 : 0)
        result += key == .tab ? "  " + text : String(text.dropFirst(drop))
        pos = NSMaxRange(row)
      }
      return IndentEdit(
        range: block, text: result,
        selection: NSRange(location: block.location, length: result.utf16.count))
    }
    let n = width(prefix)
    if key == .backtab {
      let remove = min(n, n % 2 == 0 ? 2 : 1)
      guard remove > 0 else { return nil }
      let old = prefix.prefix { $0 == " " || $0 == "\t" }.utf16.count
      return edit(
        NSRange(location: line.location, length: old), spaces(n - remove),
        prefix.utf16.count - old + n - remove)
    }
    if prefix.trimmingCharacters(in: .whitespaces).isEmpty {
      var goal = n + 2 - n % 2
      var start = line.location
      while start > 0 {
        let prev = s.lineRange(for: NSRange(location: start - 1, length: 0))
        start = prev.location
        let text = s.substring(with: prev)
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          goal = max(goal, childIndent(text))
          break
        }
      }
      var end = r.location
      while end < s.length && (s.character(at: end) == 32 || s.character(at: end) == 9) { end += 1 }
      if end > r.location && end < s.length && ![10, 13].contains(s.character(at: end)) {
        let existing = width(
          s.substring(with: NSRange(location: line.location, length: end - line.location)))
        goal = max(goal, existing)
      }
      return edit(NSRange(location: line.location, length: end - line.location), spaces(goal))
    }
    return edit(r, spaces(2 - prefix.count % 2))
  }
}
