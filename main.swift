import AppKit

// Catppuccin Latte
func rgb(_ hex: Int) -> NSColor {
  NSColor(
    srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
    blue: CGFloat(hex & 255) / 255, alpha: 1)
}
let base = rgb(0xeff1f5)
let mantle = rgb(0xe6e9ef)
let ink = rgb(0x4c4f69)
let muted = rgb(0x7c7f93)
let mauve = rgb(0x8839ef)
let blue = rgb(0x1e66f5)
let red = rgb(0xd20f39)
func mono(_ size: CGFloat) -> NSFont {
  NSFont(name: "SFMono-Regular", size: size)
    ?? .monospacedSystemFont(ofSize: size, weight: .regular)
}
// Resolve each click against the live projection, even if AppKit associates a
// double-click with the text view that received the first mouse-down.
final class EditorWindow: NSWindow {
  var foldAt: ((NSPoint, TimeInterval) -> Bool)?
  private var gutterDown = false
  override func sendEvent(_ event: NSEvent) {
    switch event.type {
    case .leftMouseDown:
      gutterDown = false
      if attachedSheet == nil, foldAt?(event.locationInWindow, event.timestamp) == true {
        gutterDown = true
        if !isKeyWindow { makeKeyAndOrderFront(nil) }
        return
      }
    case .leftMouseDragged where gutterDown: return
    case .leftMouseUp where gutterDown:
      gutterDown = false
      return
    default: break
    }
    super.sendEvent(event)
  }
}
// Each visual marker replaces an exact UTF-16 range of the underlying document.
struct Projection {
  let text: NSString
  var gaps: [(marker: NSRange, hidden: NSRange)] = []
  func sourceRange(_ selection: NSRange) -> NSRange? {
    guard selection.location != NSNotFound else { return nil }
    func offset(_ position: Int, end: Bool) -> Int {
      var delta = 0
      for (marker, hidden) in gaps {
        if position <= marker.location { break }
        if position < NSMaxRange(marker) { return end ? NSMaxRange(hidden) : hidden.location }
        delta = NSMaxRange(hidden) - NSMaxRange(marker)
      }
      return position + delta
    }
    let start = offset(selection.location, end: false)
    let finish = offset(NSMaxRange(selection), end: selection.length > 0)
    guard start >= 0, finish >= start, finish <= text.length else { return nil }
    return NSRange(location: start, length: finish - start)
  }
}
class Code: NSTextView {
  weak var documentEditor: Code?
  private func applyIndent(_ key: IndentEdit.Key) {
    guard isEditable, !hasMarkedText() else { return }
    var selection = selectedRange()
    let target: Code
    if let projection, let original = documentEditor, let mapped = projection.sourceRange(selection)
    {
      target = original
      selection = mapped
    } else {
      target = self
    }
    guard let edit = IndentEdit.make(key, in: target.string as NSString, selection: selection)
    else { return }
    if target !== self {
      escape?()
      window?.makeFirstResponder(target)
    }
    target.breakUndoCoalescing()
    target.insertText(edit.text, replacementRange: edit.range)
    target.setSelectedRange(edit.selection)
    target.scrollRangeToVisible(edit.selection)
    target.breakUndoCoalescing()
  }
  override func insertTab(_ sender: Any?) { applyIndent(.tab) }
  override func insertBacktab(_ sender: Any?) { applyIndent(.backtab) }
  override func insertNewline(_ sender: Any?) { applyIndent(.enter) }

  var projection: Projection?
  private func projectedSelection() -> String? {
    guard let p = projection, selectedRange().length > 0, let r = p.sourceRange(selectedRange())
    else { return nil }
    return p.text.substring(with: r)
  }
  override func writeSelection(to pb: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
    if let value = projectedSelection() {
      pb.declareTypes([.string], owner: nil)
      return pb.setString(value, forType: .string)
    }
    return super.writeSelection(to: pb, types: types)
  }
  override func writeSelection(to pb: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
    if let value = projectedSelection() {
      return type == .string && pb.setString(value, forType: .string)
    }
    return super.writeSelection(to: pb, type: type)
  }

  override func copy(_ sender: Any?) {
    guard projection != nil else {
      super.copy(sender)
      return
    }
    if selectedRange().length > 0 { _ = writeSelection(to: .general, types: [.string]) }
  }
  override func cut(_ sender: Any?) {
    guard projection != nil else {
      super.cut(sender)
      return
    }
    if isEditable && selectedRange().length > 0 && writeSelection(to: .general, types: [.string]) {
      deleteBackward(sender)
    }
  }
  var escape: (() -> Void)?
  override func cancelOperation(_ sender: Any?) { escape?() }
  var pasted: (() -> Void)?
  override func paste(_ sender: Any?) {
    super.pasteAsPlainText(sender)
    pasted?()
  }
  var logical = [Int](), arrows = [Int: Bool](), onFold: ((Int, TimeInterval) -> Void)?
  func clickArrow(at location: NSPoint, time: TimeInterval) -> Bool {
    let p = convert(location, from: nil)
    guard visibleRect.contains(p) else { return false }
    if p.x >= 41 && p.x < 62, let lm = layoutManager, let tc = textContainer {
      let point = NSPoint(x: 1, y: p.y - textContainerOrigin.y)
      let g = lm.glyphIndex(for: point, in: tc)
      if g < lm.numberOfGlyphs {
        var r = NSRange()
        let rect = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: &r)
        let c = lm.characterIndexForGlyph(at: r.location)
        let idx = lines.partitionIndex(c)
        if rect.minY <= point.y && point.y < rect.maxY && idx < logical.count && lines[idx] == c
          && arrows[logical[idx]] != nil
        {
          onFold?(logical[idx], time)
          return true
        }
      }
    }
    return false
  }
  func indent(_ s: NSString) {
    guard let storage = textStorage else { return }
    let unit = (" " as NSString).size(withAttributes: [.font: mono(15)]).width
    var styles = [Int: NSParagraphStyle]()
    storage.beginEditing()
    defer { storage.endEditing() }
    for (i, start) in lines.enumerated() where start < s.length {
      let end = i + 1 < lines.count ? lines[i + 1] : s.length
      var j = start
      while j < end && s.character(at: j) == 32 { j += 1 }
      let n = min(j - start, 32)
      if styles[n] == nil {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 5
        p.headIndent = CGFloat(n) * unit
        styles[n] = p
      }
      storage.addAttribute(
        .paragraphStyle, value: styles[n]!, range: NSRange(location: start, length: end - start))
    }
  }
  var lines = [0]
  func paint() {
    let s = string as NSString
    let all = NSRange(location: 0, length: s.length)
    lines = [0]
    var i = 0
    while i < s.length {
      i = NSMaxRange(s.lineRange(for: NSRange(location: i, length: 0)))
      if i < s.length || [10, 13].contains(s.character(at: i - 1)) { lines.append(i) }
    }
    indent(s)
    needsDisplay = true
    guard let lm = layoutManager else { return }
    lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: all)
    coloredRange = nil
    if s.length < 300_000 { highlight(all) } else { highlightViewport() }
  }
  private var coloredRange: NSRange?
  private var painting = false
  private var scheduled = false
  @objc func viewportChanged(_ notification: Notification) {
    guard !scheduled, (textStorage?.length ?? 0) >= 300_000 else { return }
    scheduled = true
    DispatchQueue.main.async { [weak self] in
      self?.scheduled = false
      self?.highlightViewport()
    }
  }
  // Color complete logical lines plus a scroll buffer. Folded and full views cache independently.
  func highlightViewport() {
    guard !painting, let lm = layoutManager, let tc = textContainer,
      let length = textStorage?.length, length >= 300_000, !isHiddenOrHasHiddenAncestor
    else { return }
    painting = true
    defer { painting = false }
    let rect = visibleRect.offsetBy(dx: -textContainerOrigin.x, dy: -textContainerOrigin.y)
    let glyphs = lm.glyphRange(forBoundingRect: rect, in: tc)
    let visible = lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
    if let old = coloredRange, visible.length > 0, NSIntersectionRange(old, visible) == visible {
      return
    }
    let start = max(0, visible.location - 8192)
    let end = min(length, NSMaxRange(visible) + 8192)
    guard end > start else { return }
    let next = (string as NSString).lineRange(for: NSRange(location: start, length: end - start))
    if let old = coloredRange, NSMaxRange(old) <= length {
      lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: old)
    }
    coloredRange = next
    highlight(next)
  }
  private static let tokens = try! NSRegularExpression(
    pattern:
      #"("(?:\\.|[^"\\])*+")(?=\s*:)|("(?:\\.|[^"\\])*+")|(//[^\n]*|/\*[\s\S]*?\*/)|(\b(?:true|false|null)\b)|(-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)|[\[\]{}]"#
  )
  private func highlight(_ range: NSRange) {
    guard let lm = layoutManager, range.length > 0 else { return }
    let part = (string as NSString).substring(with: range)
    let colors = [blue, rgb(0x40a02b), muted, mauve, rgb(0xfe640b), rgb(0x7287fd)]
    for m in Self.tokens.matches(in: part, range: NSRange(location: 0, length: range.length)) {
      let k = (1...5).first { m.range(at: $0).location != NSNotFound } ?? 6
      let span = NSRange(location: range.location + m.range.location, length: m.range.length)
      lm.addTemporaryAttribute(.foregroundColor, value: colors[k - 1], forCharacterRange: span)
    }
  }
  override func drawBackground(in rect: NSRect) {
    super.drawBackground(in: rect)
    guard let lm = layoutManager, let tc = textContainer else { return }
    let origin = textContainerOrigin
    let range = lm.glyphRange(forBoundingRect: rect.offsetBy(dx: -origin.x, dy: -origin.y), in: tc)
    let current = selectedRange().location
    func draw(_ idx: Int, _ y: CGFloat) {
      let active = current >= lines[idx] && (idx + 1 == lines.count || current < lines[idx + 1])
      let number = logical.indices.contains(idx) ? logical[idx] : idx
      let t = "\(number+1)" as NSString
      if let closed = arrows[number] {
        let p = NSBezierPath()
        p.lineWidth = 1.4
        p.lineCapStyle = .round
        p.lineJoinStyle = .round
        muted.setStroke()
        let center = NSPoint(x: 51, y: y + origin.y + 9)
        let points: [(CGFloat, CGFloat)] =
          closed ? [(-2, -4), (2, 0), (-2, 4)] : [(-4, -2), (0, 2), (4, -2)]
        for (i, d) in points.enumerated() {
          let pt = NSPoint(x: center.x + d.0, y: center.y + d.1)
          if i == 0 { p.move(to: pt) } else { p.line(to: pt) }
        }
        p.stroke()
      }
      let a: [NSAttributedString.Key: Any] = [
        .font: mono(12), .foregroundColor: active ? mauve : rgb(0x9ca0b0),
      ]
      t.draw(
        at: NSPoint(x: 37 - t.size(withAttributes: a).width, y: y + origin.y + 2), withAttributes: a
      )
    }
    if range.length > 0 {
      let start = lm.characterIndexForGlyph(at: range.location)
      var j = lines.partitionIndex(start)
      lm.enumerateLineFragments(forGlyphRange: range) { _, _, _, r, _ in
        let c = lm.characterIndexForGlyph(at: r.location)
        while j < self.lines.count && self.lines[j] < c { j += 1 }
        if j < self.lines.count && self.lines[j] == c {
          draw(j, lm.lineFragmentRect(forGlyphAt: r.location, effectiveRange: nil).minY)
        }
      }
    }
    if lines.last == string.utf16.count { draw(lines.count - 1, lm.extraLineFragmentRect.minY) }
  }
}
extension Array where Element == Int {
  func partitionIndex(_ n: Int) -> Int {
    var l = 0
    var h = count
    while l < h {
      let m = (l + h) / 2
      if self[m] < n { l = m + 1 } else { h = m }
    }
    return l
  }
}
class Bubble: NSTextField {
  override func draw(_ dirtyRect: NSRect) {
    cell?.draw(withFrame: bounds.insetBy(dx: 6, dy: 5), in: self)
  }
}
// Keep the class hierarchy loadable on macOS versions without Liquid Glass.
final class MaterialView: NSView {
  private let passive: Bool
  init(radius: CGFloat, passive: Bool = false, backdrop: Bool = false, content: NSView? = nil) {
    self.passive = passive
    super.init(frame: .zero)
    let surface: NSView
    if #available(macOS 26.0, *) {
      let glass = NSGlassEffectView()
      glass.style = .regular
      glass.cornerRadius = radius
      if backdrop { glass.tintColor = NSColor.white.withAlphaComponent(0.65) }
      glass.contentView = content
      surface = glass
    } else {
      let blur = NSVisualEffectView()
      blur.material = backdrop ? .sidebar : .popover
      blur.blendingMode = backdrop ? .behindWindow : .withinWindow
      blur.wantsLayer = true
      blur.layer?.cornerRadius = radius
      blur.layer?.masksToBounds = true
      if let content {
        blur.addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
          content.leadingAnchor.constraint(equalTo: blur.leadingAnchor),
          content.trailingAnchor.constraint(equalTo: blur.trailingAnchor),
          content.topAnchor.constraint(equalTo: blur.topAnchor),
          content.bottomAnchor.constraint(equalTo: blur.bottomAnchor),
        ])
      }
      surface = blur
    }
    surface.frame = bounds
    surface.autoresizingMask = [.width, .height]
    addSubview(surface)
  }
  required init?(coder: NSCoder) { fatalError() }
  override func hitTest(_ point: NSPoint) -> NSView? { passive ? nil : super.hitTest(point) }
}
class Tool: NSButton {
  var tracker: NSTrackingArea?, hover: ((Bool) -> Void)?
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let a = tracker { removeTrackingArea(a) }
    let a = NSTrackingArea(
      rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
      owner: self, userInfo: nil)
    addTrackingArea(a)
    tracker = a
  }
  override func mouseEntered(with event: NSEvent) { highlighted(true) }
  override func mouseExited(with event: NSEvent) { highlighted(false) }
  func highlighted(_ on: Bool) {
    contentTintColor = on ? mauve : ink
    hover?(on)
  }
}
class Editor: NSWindowController, NSTextViewDelegate, NSTextFieldDelegate {
  let backdrop = MaterialView(radius: 16, passive: true, backdrop: true)
  let hoverGlass = MaterialView(radius: 16, passive: true)
  lazy var tipGlass = MaterialView(radius: 14, passive: true, content: tip)
  weak var currentTool: Tool?
  func clearHover() {
    currentTool?.contentTintColor = ink
    currentTool = nil
    hoverGlass.isHidden = true
    tipGlass.isHidden = true
  }

  @objc func updateMaterial() {
    let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    backdrop.isHidden = reduced
    window?.backgroundColor = reduced ? .windowBackgroundColor : .clear
    window?.isOpaque = reduced
    window?.invalidateShadow()
  }
  let input = Code(), output = Code(), search = NSTextField(),
    status = Bubble(labelWithString: ""), hint = NSTextField(labelWithString: ""),
    tip = Bubble(labelWithString: ""), editPane = NSScrollView(), preview = NSScrollView()
  var pending: DispatchWorkItem?, result: Value?, source: Value?, generation = 0,
    hide: DispatchWorkItem?
  let queue = DispatchQueue(label: "local.spotjson.convert", qos: .userInitiated)
  init(text: String) {
    let w = EditorWindow(
      contentRect: NSRect(x: 0, y: 0, width: 960, height: 610),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false
    )
    super.init(window: w)
    w.title = "SpotJSON"
    w.titlebarAppearsTransparent = true
    w.titleVisibility = .hidden
    w.appearance = NSAppearance(named: .aqua)
    w.isOpaque = false
    w.backgroundColor = .clear
    w.minSize = NSSize(width: 640, height: 350)
    w.center()
    w.isReleasedWhenClosed = false
    let host = w.contentView!
    host.wantsLayer = true
    backdrop.frame = host.bounds
    backdrop.autoresizingMask = [.width, .height]
    host.addSubview(backdrop)
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(updateMaterial),
      name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    updateMaterial()
    let bar = NSStackView()
    bar.spacing = 3
    bar.edgeInsets = NSEdgeInsets(top: 0, left: 17, bottom: 0, right: 12)
    bar.wantsLayer = true
    let glass = MaterialView(radius: 23, content: bar)
    func add(_ view: NSView) {
      host.addSubview(view)
      view.translatesAutoresizingMaskIntoConstraints = false
    }
    add(glass)
    NSLayoutConstraint.activate([
      glass.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 12),
      glass.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -12),
      glass.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -12),
      glass.heightAnchor.constraint(equalToConstant: 46),
    ])
    for (tv, scroll) in [(input, editPane), (output, preview)] {
      add(scroll)
      let top = scroll.topAnchor.constraint(
        equalTo: (w.contentLayoutGuide as! NSLayoutGuide).topAnchor)
      topSpace.append(top)
      NSLayoutConstraint.activate([
        scroll.leadingAnchor.constraint(equalTo: host.leadingAnchor),
        scroll.trailingAnchor.constraint(equalTo: host.trailingAnchor),
        top,
        scroll.bottomAnchor.constraint(equalTo: glass.topAnchor, constant: -6),
      ])
      scroll.hasVerticalScroller = true
      scroll.autohidesScrollers = true
      scroll.drawsBackground = false
      scroll.contentView.drawsBackground = false
      scroll.automaticallyAdjustsContentInsets = false
      tv.drawsBackground = false
      tv.backgroundColor = .clear
      tv.isRichText = false
      tv.isAutomaticQuoteSubstitutionEnabled = false
      tv.isAutomaticDashSubstitutionEnabled = false
      tv.isAutomaticTextReplacementEnabled = false
      tv.isAutomaticSpellingCorrectionEnabled = false
      tv.isContinuousSpellCheckingEnabled = false
      tv.isEditable = tv === input
      tv.allowsUndo = true
      tv.font = mono(15)
      tv.textColor = ink
      tv.insertionPointColor = mauve
      tv.selectedTextAttributes = [.backgroundColor: blue.withAlphaComponent(0.16)]
      let style = NSMutableParagraphStyle()
      style.lineSpacing = 5
      tv.defaultParagraphStyle = style
      tv.typingAttributes = [.paragraphStyle: style, .foregroundColor: ink, .font: mono(15)]
      tv.textContainerInset = NSSize(width: 57, height: 15)
      tv.isVerticallyResizable = true
      tv.autoresizingMask = [.width]
      tv.textContainer?.widthTracksTextView = true
      tv.usesFindBar = true
      scroll.documentView = tv
      scroll.contentView.postsBoundsChangedNotifications = true
      scroll.contentView.postsFrameChangedNotifications = true
      for event in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
        NotificationCenter.default.addObserver(
          tv, selector: #selector(Code.viewportChanged(_:)), name: event, object: scroll.contentView
        )
      }
      tv.delegate = self
    }
    preview.isHidden = true
    hint.stringValue = "粘贴 JSON、URL 参数、XML 或 YAML"
    hint.font = .systemFont(ofSize: 14)
    hint.textColor = muted
    add(hint)
    hint.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 62).isActive = true
    hint.topAnchor.constraint(equalTo: editPane.topAnchor, constant: 44).isActive = true
    let prefix = NSTextField(labelWithString: "this")
    prefix.font = .monospacedSystemFont(ofSize: 14, weight: .semibold)
    prefix.textColor = mauve
    bar.addArrangedSubview(prefix)
    bar.setCustomSpacing(10, after: prefix)
    search.isBordered = false
    search.isBezeled = false
    search.drawsBackground = false
    search.focusRingType = .none
    search.font = mono(13)
    search.textColor = ink
    search.placeholderAttributedString = NSAttributedString(
      string: "过滤   .data[0]   ·   .items.map(x=>x.id)",
      attributes: [.foregroundColor: muted, .font: mono(13)])
    search.delegate = self
    search.cell?.usesSingleLineMode = true
    search.target = self
    search.action = #selector(refresh)
    search.setContentHuggingPriority(.init(1), for: .horizontal)
    search.setContentCompressionResistancePriority(.init(1), for: .horizontal)
    bar.addArrangedSubview(search)
    tipGlass.isHidden = true
    tip.textColor = ink
    tip.font = .systemFont(ofSize: 13, weight: .medium)
    tip.alignment = .center
    tip.drawsBackground = false
    tip.isBezeled = false
    host.addSubview(tipGlass)
    hoverGlass.isHidden = true
    do {
      let l = status
      host.addSubview(l)
      l.font = .systemFont(ofSize: 13, weight: .medium)
      l.alignment = .center
      l.isBezeled = false
      l.drawsBackground = false
      l.wantsLayer = true
      l.layer?.cornerRadius = 7
      l.layer?.masksToBounds = true
      l.textColor = base
      l.layer?.backgroundColor = ink.cgColor
      l.isHidden = true
      l.lineBreakMode = .byTruncatingTail
    }
    func divider() {
      let d = NSView()
      d.wantsLayer = true
      d.layer?.backgroundColor = rgb(0xbcc0cc).cgColor
      d.widthAnchor.constraint(equalToConstant: 1).isActive = true
      d.heightAnchor.constraint(equalToConstant: 17).isActive = true
      bar.addArrangedSubview(d)
      bar.setCustomSpacing(6, after: d)
    }
    func tool(
      _ name: String, _ symbol: String, _ action: Selector, _ key: String = "", tag: Int = 0
    ) {
      let b = Tool()
      b.title = ""
      b.isBordered = false
      b.imagePosition = .imageOnly
      b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)?
        .withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
      b.setAccessibilityLabel(name)
      b.target = self
      b.action = action
      b.tag = tag
      b.wantsLayer = true
      b.layer?.cornerRadius = 8
      b.contentTintColor = ink
      b.widthAnchor.constraint(equalToConstant: 31).isActive = true
      b.heightAnchor.constraint(equalToConstant: 31).isActive = true
      b.keyEquivalent = key
      b.keyEquivalentModifierMask = key == "\r" ? .command : .option
      bar.addArrangedSubview(b)
      b.hover = { [weak self, weak b, weak host] on in
        guard let self, let b, let host else { return }
        if on {
          self.currentTool = b
          let center = b.convert(b.bounds, to: host).midX
          let frame = b.convert(b.bounds, to: b.superview)
          self.hoverGlass.frame = NSRect(
            x: frame.midX - 16, y: frame.midY - 16, width: 32, height: 32)
          self.hoverGlass.isHidden = false
          self.tip.stringValue = name
          let width = self.tip.intrinsicContentSize.width + 26
          self.tipGlass.frame = NSRect(
            x: min(host.bounds.width - width - 12, max(12, center - width / 2)), y: 68,
            width: width, height: 28)
          self.tipGlass.isHidden = false
        } else if self.currentTool === b {
          self.clearHover()
        }
      }
    }
    divider()
    tool("重新格式化   ⌥F", "curlybraces", #selector(formatText), "f")
    tool("折叠全部", "arrow.down.right.and.arrow.up.left", #selector(fold))
    tool("展开全部", "arrow.up.left.and.arrow.down.right", #selector(expand))
    tool("去除注释并格式化", "text.badge.minus", #selector(formatText))
    divider()
    tool("压缩并复制   ⌥C", "arrow.down.and.line.horizontal.and.arrow.up", #selector(copyMin), "c")
    tool("压缩转义并复制   ⌥\\", "quote.closing", #selector(copyEsc), "\\")
    tool("转为 XML 并复制", "chevron.left.forwardslash.chevron.right", #selector(extra(_:)), tag: 2)
    tool("转为 TypeScript 并复制", "doc.text", #selector(extra(_:)), tag: 3)
    tool("复制结果   ⌘↩", "doc.on.doc", #selector(copyPretty), "\r")
    tool("更多操作", "ellipsis.circle", #selector(more(_:)))
    bar.addSubview(hoverGlass, positioned: .below, relativeTo: nil)
    setupFind(host)
    w.foldAt = { [weak self] p, time in self?.visibleCode.clickArrow(at: p, time: time) ?? false }
    for tv in [input, output] {
      tv.onFold = { [weak self] row, time in self?.toggle(row, at: time) }
      tv.escape = { [weak self] in
        guard let self else { return }
        if !self.findGlass.isHidden {
          self.closeFind()
        } else if !self.preview.isHidden {
          self.search.stringValue = ""
          self.refresh()
        }
      }
    }
    input.pasted = { [weak self] in self?.parseText(auto: true) }
    output.documentEditor = input
    output.pasted = input.pasted
    input.string = text
    parseText(auto: true)
    w.makeFirstResponder(input)
  }
  required init?(coder: NSCoder) { fatalError() }
  func bubble(_ l: NSTextField, _ s: String, _ x: CGFloat) {
    guard let host = window?.contentView else { return }
    l.stringValue = s
    l.cell?.wraps = false
    let width = min(host.bounds.width - 24, l.intrinsicContentSize.width + 22)
    l.frame = NSRect(
      x: min(host.bounds.width - width - 12, max(12, x - width / 2)), y: 68, width: width,
      height: 27)
    l.isHidden = false
  }
  func message(_ s: String, _ bad: Bool = false) {
    hide?.cancel()
    status.layer?.backgroundColor = (bad ? red : ink).cgColor
    bubble(status, s, 12)
    if !bad {
      let task = DispatchWorkItem { [weak self] in self?.status.isHidden = true }
      hide = task
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: task)
    }
  }
  @objc func more(_ b: Tool) {
    let menu = NSMenu()
    for (i, n) in ["打开文件…", "粘贴并替换", "保存结果…", "载入示例"].enumerated() {
      let item = menu.addItem(withTitle: n, action: #selector(menuAction(_:)), keyEquivalent: "")
      item.target = self
      item.tag = [0, 1, 4, 5][i]
    }
    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -5), in: b)
    b.highlighted(false)
  }
  @objc func menuAction(_ item: NSMenuItem) {
    switch item.tag {
    case 0: loadFile()
    case 1: pasteText()
    default: extra(item)
    }
  }
  // Folded text is a projection. Never write ellipses to the document or its undo stack.
  var closed = Set<Int>(), pairs = [Int: Int](), filtered: String?
  func showDocument(_ text: String, filtered isFilter: Bool) {
    lastFold = nil
    filtered = isFilter ? text : nil
    closed.removeAll()
    pairs.removeAll()
    let rows = text.components(separatedBy: "\n")
    var stack = [(Int, UInt16)]()
    var inString = false
    var escaped = false
    var block = false
    for (i, line) in rows.enumerated() {
      var prev: UInt16 = 0
      for c in line.utf16 {
        defer { prev = c }
        if block {
          if prev == 42 && c == 47 { block = false }
          continue
        }
        if inString {
          if escaped {
            escaped = false
          } else if c == 92 {
            escaped = true
          } else if c == 34 {
            inString = false
          }
          continue
        }
        if prev == 47 && c == 47 { break }
        if prev == 47 && c == 42 {
          block = true
          continue
        }
        if c == 34 { inString = true }
        if c == 123 || c == 91 {
          stack.append((i, c))
        } else if c == 125 || c == 93, let (start, open) = stack.popLast(), start < i, open + 2 == c
        {
          pairs[start] = i
        }
      }
    }
    presentRows()
  }
  var visibleCode: Code { preview.isHidden ? input : output }
  func presentRows(anchor: Int? = nil) {
    let old = visibleCode
    let offset = old.visibleRect.minY
    let previewing = filtered != nil || !closed.isEmpty
    let tv = previewing ? output : input
    var numbers = [Int]()
    if previewing {
      let full = filtered ?? input.string
      let rows = full.components(separatedBy: "\n")
      var projection = Projection(text: NSString(string: full))
      var starts = [0]
      var shownOffset = 0
      for row in rows { starts.append(starts.last! + row.utf16.count + 1) }
      var shown = [String]()
      var i = 0
      while i < rows.count {
        numbers.append(i)
        if closed.contains(i), let end = pairs[i], end < rows.count {
          let first = rows[i]
          let last = rows[end]
          if let open = first.lastIndex(where: { $0 == "{" || $0 == "[" }),
            let close = last.firstIndex(where: { $0 == "}" || $0 == "]" })
          {
            let prefix = String(first[...open])
            let suffix = String(last[close...])
            let start = starts[i] + prefix.utf16.count
            let finish = starts[end] + last[..<close].utf16.count
            let marker = " … "
            projection.gaps.append(
              (
                NSRange(location: shownOffset + prefix.utf16.count, length: marker.utf16.count),
                NSRange(location: start, length: finish - start)
              ))
            let line = prefix + marker + suffix
            shown.append(line)
            shownOffset += line.utf16.count + 1
            i = end + 1
            continue
          }
        }
        shown.append(rows[i])
        shownOffset += rows[i].utf16.count + 1
        i += 1
      }
      output.isEditable = filtered == nil
      output.projection = projection
      output.string = shown.joined(separator: "\n")
      output.paint()
    } else {
      output.projection = nil
      numbers = Array(input.lines.indices)
    }
    tv.logical = numbers
    tv.arrows = pairs.mapValues { _ in false }
    for key in closed { tv.arrows[key] = true }
    let transferFocus = window?.firstResponder === old && old !== tv
    editPane.isHidden = previewing
    preview.isHidden = !previewing
    tv.needsDisplay = true
    if transferFocus { window?.makeFirstResponder(tv) }
    if anchor != nil || old !== tv {
      tv.layoutManager?.ensureLayout(for: tv.textContainer!)
      tv.scroll(NSPoint(x: 0, y: anchor == nil ? 0 : offset))
    }
    tv.highlightViewport()
  }
  // Use event time rather than render completion: queued clicks stay in the same burst.
  private var lastFold: (row: Int, seen: TimeInterval, accepted: TimeInterval)?
  func toggle(_ line: Int, at time: TimeInterval) {
    if let last = lastFold, last.row == line, time >= last.seen, time - last.seen < 0.120,
      time - last.accepted < 0.400
    {
      lastFold?.seen = time
      return
    }
    lastFold = (line, time, time)
    if !findGlass.isHidden { closeFind() }
    if !closed.insert(line).inserted { closed.remove(line) }
    presentRows(anchor: line)
  }
  @objc func fold() {
    lastFold = nil
    if !findGlass.isHidden { closeFind() }
    closed = Set(pairs.keys.filter { $0 != 0 })
    if closed.isEmpty && pairs[0] != nil { closed.insert(0) }
    presentRows()
  }
  @objc func expand() {
    lastFold = nil
    closed.removeAll()
    presentRows()
  }
  let box = NSStackView()
  lazy var findGlass = MaterialView(radius: 17, content: box)
  let needle = NSTextField(), replacement = NSTextField(),
    counter = NSTextField(labelWithString: ""), replaceRow = NSStackView(), caseButton = NSButton(),
    wordButton = NSButton(), regexButton = NSButton(), disclose = NSButton()
  var hits = [NSTextCheckingResult](), cursor = 0, pattern: NSRegularExpression?,
    findHeight: NSLayoutConstraint!, topSpace = [NSLayoutConstraint]()
  func setupFind(_ host: NSView) {
    findGlass.isHidden = true
    host.addSubview(findGlass)
    findGlass.translatesAutoresizingMaskIntoConstraints = false
    findHeight = findGlass.heightAnchor.constraint(equalToConstant: 44)
    NSLayoutConstraint.activate([
      findGlass.topAnchor.constraint(
        equalTo: (window!.contentLayoutGuide as! NSLayoutGuide).topAnchor, constant: 3),
      findGlass.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -14),
      findGlass.widthAnchor.constraint(equalToConstant: 540), findHeight,
    ])
    box.orientation = .vertical
    box.spacing = 5
    box.edgeInsets = NSEdgeInsets(top: 7, left: 9, bottom: 7, right: 9)
    let row = NSStackView()
    row.spacing = 4
    replaceRow.spacing = 6
    func button(
      _ b: NSButton, _ title: String, _ help: String, _ sel: Selector, _ toggle: Bool = false
    ) -> NSButton {
      b.title = title
      b.toolTip = help
      b.setAccessibilityLabel(help)
      b.target = self
      b.action = sel
      b.font = .systemFont(ofSize: 13, weight: .medium)
      b.bezelStyle = .accessoryBarAction
      b.isBordered = true
      if toggle {
        b.setButtonType(.toggle)
        b.contentTintColor = mauve
      }
      return b
    }
    for (f, name) in [(needle, "查找"), (replacement, "替换为")] {
      f.placeholderString = name
      f.font = mono(13)
      f.bezelStyle = .roundedBezel
      f.focusRingType = .none
      f.delegate = self
      f.setContentHuggingPriority(.init(1), for: .horizontal)
      f.setContentCompressionResistancePriority(.init(1), for: .horizontal)
      f.target = self
      f.action = f === needle ? #selector(nextHit) : #selector(replaceOne)
    }
    counter.font = mono(11)
    counter.textColor = ink
    counter.alignment = .center
    counter.widthAnchor.constraint(equalToConstant: 82).isActive = true
    for item: NSView in [
      button(disclose, "›", "显示或隐藏替换", #selector(toggleReplace)), needle,
      button(caseButton, "Aa", "区分大小写", #selector(scan), true),
      button(wordButton, "ab", "全字匹配", #selector(scan), true),
      button(regexButton, ".*", "正则表达式", #selector(scan), true), counter,
      button(NSButton(), "↑", "上一处 ⇧↩", #selector(prevHit)),
      button(NSButton(), "↓", "下一处 ↩", #selector(nextHit)),
      button(NSButton(), "×", "关闭 Esc", #selector(closeFind)),
    ] { row.addArrangedSubview(item) }
    replaceRow.addArrangedSubview(replacement)
    replaceRow.addArrangedSubview(button(NSButton(), "替换", "替换当前匹配", #selector(replaceOne)))
    replaceRow.addArrangedSubview(button(NSButton(), "全部替换", "替换整个文档中的匹配", #selector(replaceAll)))
    for r in [row, replaceRow] {
      box.addArrangedSubview(r)
      r.widthAnchor.constraint(equalToConstant: 522).isActive = true
    }
  }
  func showFind(_ replacing: Bool) {
    let selection = input.selectedRange()
    if findGlass.isHidden && selection.length > 0 && selection.length < 200 && preview.isHidden {
      needle.stringValue = (input.string as NSString).substring(with: selection)
    }
    if !search.stringValue.isEmpty || !closed.isEmpty {
      search.stringValue = ""
      refresh()
    }
    findGlass.isHidden = false
    setReplace(replacing)
    window?.makeFirstResponder(needle)
    needle.selectText(nil)
    scan()
  }
  func setReplace(_ on: Bool) {
    replaceRow.isHidden = !on
    disclose.title = on ? "⌄" : "›"
    findHeight.constant = on ? 78 : 44
    for c in topSpace { c.constant = findHeight.constant + 6 }
    window?.contentView?.layoutSubtreeIfNeeded()
  }
  @objc func toggleReplace() { setReplace(replaceRow.isHidden) }
  func clearMatches() {
    input.layoutManager?.removeTemporaryAttribute(
      .backgroundColor, forCharacterRange: NSRange(location: 0, length: input.string.utf16.count))
    hits = []
    cursor = 0
    counter.stringValue = ""
  }
  @objc func closeFind() {
    clearMatches()
    findGlass.isHidden = true
    for c in topSpace { c.constant = 0 }
    window?.makeFirstResponder(input)
  }
  @objc func scan() { searchFrom(0) }
  func searchFrom(_ pos: Int) {
    clearMatches()
    let term = needle.stringValue
    guard !term.isEmpty else { return }
    var p = regexButton.state == .on ? term : NSRegularExpression.escapedPattern(for: term)
    if wordButton.state == .on { p = "\\b(?:" + p + ")\\b" }
    let text = input.string
    do {
      let re = try NSRegularExpression(
        pattern: p, options: caseButton.state == .on ? [] : [.caseInsensitive])
      pattern = re
      let deadline = Date().addingTimeInterval(0.4)
      var overflow = false
      re.enumerateMatches(
        in: text, options: .reportProgress, range: NSRange(location: 0, length: text.utf16.count)
      ) { m, _, stop in
        if Date() > deadline || self.hits.count >= 100000 {
          stop.pointee = true
          overflow = true
          return
        }
        if let m { self.hits.append(m) }
      }
      if overflow {
        hits = []
        counter.stringValue = "请缩小范围"
        return
      }
    } catch {
      counter.stringValue = "正则无效"
      return
    }
    guard !hits.isEmpty else {
      counter.stringValue = "无结果"
      return
    }
    cursor = hits.firstIndex { $0.range.location >= pos } ?? 0
    for m in hits.prefix(3000) { mark(m.range, false) }
    focusHit()
  }
  func mark(_ r: NSRange, _ active: Bool) {
    input.layoutManager?.addTemporaryAttribute(
      .backgroundColor,
      value: (active ? rgb(0xfe9c44) : rgb(0xf9e2af)).withAlphaComponent(active ? 0.85 : 0.65),
      forCharacterRange: r)
  }
  func focusHit() {
    guard hits.indices.contains(cursor) else { return }
    counter.stringValue = "\(cursor+1)/\(hits.count)"
    let r = hits[cursor].range
    mark(r, true)
    input.scrollRangeToVisible(r)
  }
  func step(_ delta: Int) {
    guard !hits.isEmpty else { return }
    mark(hits[cursor].range, false)
    cursor = (cursor + delta + hits.count) % hits.count
    focusHit()
  }
  @objc func nextHit() { step(1) }
  @objc func prevHit() { step(-1) }
  @objc func replaceOne() { substitute(false) }
  @objc func replaceAll() { substitute(true) }
  func substitute(_ all: Bool) {
    guard !findGlass.isHidden, !replaceRow.isHidden, let re = pattern, !hits.isEmpty else { return }
    let text = input.string
    let template =
      regexButton.state == .on
      ? replacement.stringValue : NSRegularExpression.escapedTemplate(for: replacement.stringValue)
    let r = all ? NSRange(location: 0, length: text.utf16.count) : hits[cursor].range
    let value =
      all
      ? re.stringByReplacingMatches(in: text, range: r, withTemplate: template)
      : re.replacementString(for: hits[cursor], in: text, offset: 0, template: template)
    let total = hits.count
    input.breakUndoCoalescing()
    if input.shouldChangeText(in: r, replacementString: value) {
      input.replaceCharacters(in: r, with: value)
      input.didChangeText()
      input.breakUndoCoalescing()
      window?.makeFirstResponder(input)
      searchFrom(all ? 0 : r.location + value.utf16.count)
      if all { message("已替换 \(total) 处") }
    }
  }
  func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
    if sel == #selector(NSResponder.cancelOperation(_:)) {
      if control === search {
        search.stringValue = ""
        refresh()
        window?.makeFirstResponder(input)
      } else {
        closeFind()
      }
      return true
    }
    if control === needle
      && (sel == #selector(NSResponder.insertNewline(_:))
        || sel == #selector(NSResponder.insertLineBreak(_:)))
    {
      step(NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? -1 : 1)
      return true
    }
    return false
  }
  func textViewDidChangeSelection(_ notification: Notification) {
    (notification.object as? Code)?.needsDisplay = true
  }
  // Forward edits to the source editor, so an undo never restores a literal ellipsis.
  func textView(
    _ tv: NSTextView, shouldChangeTextIn range: NSRange, replacementString replacement: String?
  ) -> Bool {
    guard tv === output else { return true }
    guard filtered == nil, let value = replacement, let p = output.projection,
      let r = p.sourceRange(range), !preview.isHidden
    else { return false }
    let touchesOnlyMarker =
      range.length > 0
      && p.gaps.contains {
        NSLocationInRange(range.location, $0.marker) && NSMaxRange(range) <= NSMaxRange($0.marker)
      }
    expand()
    window?.makeFirstResponder(input)
    if touchesOnlyMarker {
      input.setSelectedRange(NSRange(location: r.location, length: 0))
      input.scrollRangeToVisible(input.selectedRange())
      return false
    }
    input.setSelectedRange(r)
    input.breakUndoCoalescing()
    input.insertText(value, replacementRange: r)
    input.breakUndoCoalescing()
    input.scrollRangeToVisible(input.selectedRange())
    return false
  }
  func textDidChange(_ n: Notification) {
    refresh()
    if !findGlass.isHidden { scan() }
  }
  func controlTextDidChange(_ n: Notification) {
    if n.object as? NSTextField === needle {
      scan()
    } else if n.object as? NSTextField === search {
      if !findGlass.isHidden {
        clearMatches()
        findGlass.isHidden = true
        for c in topSpace { c.constant = 0 }
      }
      refresh()
    }
  }
  @objc func refresh() { parseText(auto: false) }
  func parseText(auto: Bool) {
    generation += 1
    let g = generation
    pending?.cancel()
    result = nil
    source = nil
    status.isHidden = true
    let raw = input.string
    let q = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    let mode = 2
    if input.hasMarkedText() { return }
    input.paint()
    hint.isHidden = !raw.isEmpty
    let showing = !q.isEmpty
    showDocument(raw, filtered: false)
    if !showing && window?.firstResponder === output { window?.makeFirstResponder(input) }

    if raw.isEmpty { return }
    let job = DispatchWorkItem { [weak self] in
      do {
        guard raw.utf8.count <= 5_000_000 else { throw Problem("当前支持 5 MB 以内的文本") }
        let src = try convert(raw)
        let v = try src.filter(q)
        let s = showing || auto ? v.render(mode) : ""
        DispatchQueue.main.async { [weak self] in
          guard let self, self.generation == g else { return }
          self.source = src
          self.result = v
          if showing {
            self.showDocument(s, filtered: true)
          } else if auto && s != raw {
            self.replace(s)
            self.input.setSelectedRange(NSRange(location: 0, length: 0))
            self.input.scrollToBeginningOfDocument(nil)
          }
        }
      } catch {
        let err = error.localizedDescription
        DispatchQueue.main.async {
          guard let self, self.generation == g else { return }
          self.preview.isHidden = true
          self.editPane.isHidden = false
          self.message(err, true)
        }
      }
    }
    pending = job
    queue.asyncAfter(deadline: .now() + 0.09, execute: job)
  }
  func replace(_ text: String) {
    let range = NSRange(location: 0, length: input.string.utf16.count)
    if input.shouldChangeText(in: range, replacementString: text) {
      input.replaceCharacters(in: range, with: text)
      input.didChangeText()
    }
  }
  @objc func pasteText() {
    if let t = NSPasteboard.general.string(forType: .string) {
      replace(t)
      parseText(auto: true)
    }
  }
  func loadDocument(_ text: String) {
    if !findGlass.isHidden { closeFind() }
    search.stringValue = ""
    closed.removeAll()
    filtered = nil
    replace(text)
    parseText(auto: true)
    window?.makeFirstResponder(input)
    input.setSelectedRange(NSRange(location: 0, length: 0))
    input.scrollToBeginningOfDocument(nil)
  }
  @objc func loadFile() {
    let panel = NSOpenPanel()
    panel.beginSheetModal(for: window!) { r in
      if r == .OK, let u = panel.url {
        do {
          try self.loadDocument(String(contentsOf: u, encoding: .utf8))
        } catch {
          self.message(error.localizedDescription, true)
        }
      }
    }
  }
  @objc func formatText() {
    if let v = source {
      closed.removeAll()
      search.stringValue = ""
      replace(v.render())
    }
  }
  func copy(_ text: String, _ name: String) {
    let p = NSPasteboard.general
    p.clearContents()
    p.setString(text, forType: .string)
    message("已复制" + name)
  }
  @objc func copyPretty() { if let v = result { copy(v.render(), "格式化结果") } }
  @objc func copyMin() { if let v = result { copy(v.render(0), "压缩 JSON") } }
  @objc func copyEsc() { if let v = result { copy(quote(v.render(0)), "带外层引号的转义 JSON") } }
  @objc func extra(_ sender: AnyObject) {
    let index = (sender as? NSMenuItem)?.tag ?? (sender as? NSButton)?.tag ?? 0
    if index == 5 {
      search.stringValue = ""
      replace(#"{"items":[{"id":9007199254740993,"name":"上海"},{"id":2,"name":"北京"}],"ok":true}"#)
      parseText(auto: true)
      return
    }
    guard let v = result else { return }
    switch index {
    case 1: formatText()
    case 2: copy(v.xml(), " XML")
    case 3: copy("export type Root = " + v.ts + ";", " TypeScript")
    case 4:
      let panel = NSSavePanel()
      panel.nameFieldStringValue = "result.json"
      panel.beginSheetModal(for: window!) { r in
        if r == .OK, let u = panel.url {
          do { try v.render().write(to: u, atomically: true, encoding: .utf8) } catch {
            self.message(error.localizedDescription, true)
          }
        }
      }
    default: break
    }
  }
}
class App: NSObject, NSApplicationDelegate {
  var editors = [Editor]()
  func applicationWillFinishLaunching(_ n: Notification) {
    let m = NSMenu()
    NSApp.mainMenu = m
    func menu(_ name: String, _ items: [(String, String, String)]) {
      let sub = NSMenu(title: name)
      m.addItem(withTitle: name, action: nil, keyEquivalent: "").submenu = sub
      for (title, selector, key) in items {
        sub.addItem(withTitle: title, action: NSSelectorFromString(selector), keyEquivalent: key)
      }
    }
    menu(
      "SpotJSON",
      [
        ("关于 SpotJSON", "orderFrontStandardAboutPanel:", ""), ("隐藏", "hide:", "h"),
        ("退出 SpotJSON", "terminate:", "q"),
      ])
    menu(
      "文件", [("新窗口", "newEditor:", "n"), ("打开文件…", "openDoc:", "o"), ("关闭", "performClose:", "w")])
    menu(
      "查找",
      [
        ("查找…", "openFind:", "f"), ("替换…", "openReplace:", "r"), ("下一处", "goNext:", "g"),
        ("上一处", "goPrev:", "G"),
      ])
    menu(
      "编辑",
      [
        ("撤销", "undo:", "z"), ("重做", "redo:", "Z"), ("剪切", "cut:", "x"), ("复制", "copy:", "c"),
        ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a"),
      ])
  }
  var active: Editor? { editors.first { $0.window?.isKeyWindow == true } }
  @objc func openFind(_ sender: Any?) { active?.showFind(false) }
  @objc func openReplace(_ sender: Any?) { active?.showFind(true) }
  @objc func goNext(_ sender: Any?) { active?.nextHit() }
  @objc func goPrev(_ sender: Any?) { active?.prevHit() }
  @objc func newEditor(_ sender: Any?) { show("") }
  @objc func openDoc(_ sender: Any?) {
    editors.first { $0.window?.isKeyWindow == true }?.loadFile()
  }
  // A window may be hidden, minimized or on another Space without being closed.
  @objc private func editorActivated(_ note: Notification) {
    guard let w = note.object as? EditorWindow,
      let i = editors.firstIndex(where: { $0.window === w })
    else { return }
    let e = editors.remove(at: i)
    editors.append(e)
  }
  @objc private func editorClosed(_ note: Notification) {
    guard let w = note.object as? EditorWindow else { return }
    NotificationCenter.default.removeObserver(self, name: nil, object: w)
    editors.removeAll { $0.window === w }
  }
  func show(_ s: String) {
    let e = Editor(text: s)
    editors.append(e)
    if let w = e.window {
      let used = Set(editors.compactMap { $0.window?.frameAutosaveName })
      var slot = 1
      while used.contains("SpotJSON-\(slot)") { slot += 1 }
      w.setFrameAutosaveName("SpotJSON-\(slot)")
      NotificationCenter.default.addObserver(
        self, selector: #selector(editorActivated(_:)), name: NSWindow.didBecomeKeyNotification,
        object: w)
      NotificationCenter.default.addObserver(
        self, selector: #selector(editorClosed(_:)), name: NSWindow.willCloseNotification, object: w
      )
    }
    e.showWindow(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
  func start() {
    let t =
      NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines)
      ?? ""
    let likely =
      t.hasPrefix("{") || t.hasPrefix("[") || t.hasPrefix("\"{") || t.hasPrefix("\"[")
      || t.hasPrefix("<") || t.hasPrefix("/*") || t.hasPrefix("//")
      || (t.contains("=") && t.contains("&")) || (t.contains(": ") && t.contains("\n"))
    show(likely ? t : "")
  }
  func applicationDidFinishLaunching(_ n: Notification) { if editors.isEmpty { start() } }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    // The system visibility flag is not a reliable count across Spaces.
    guard let w = editors.last?.window else {
      start()
      return false
    }
    if sender.isHidden { sender.unhide(nil) }
    if w.isMiniaturized { w.deminiaturize(nil) }
    w.makeKeyAndOrderFront(nil)
    return false
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
  func application(_ sender: NSApplication, open urls: [URL]) {
    for u in urls where u.isFileURL {
      do { show(try String(contentsOf: u, encoding: .utf8)) } catch { NSApp.presentError(error) }
    }
  }
}
let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
