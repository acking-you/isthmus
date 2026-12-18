import Cocoa

/// A Finder drag can start while the Flutter window has no visible surface.
/// Follow it on AppKit's main run loop, without activating the app or looking
/// at the general pasteboard. Only the destination gets to read file URLs.
final class DropCorner {
  private let target: CornerTarget
  private let panel: NSPanel
  private var monitor: Any?
  private var tracking: Timer?
  private var press: NSPoint?
  private let drag = NSPasteboard(name: .drag)
  private var pressGeneration = 0
  private var hasFiles = false

  init(hint: NSImage, expanded: NSImage, onDrop: @escaping ([String]) -> Void) {
    target = CornerTarget(hint: hint, expanded: expanded, onDrop: onDrop)
    panel = NSPanel(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: true)
    panel.contentView = target
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    panel.hasShadow = false
    panel.isOpaque = false
    // Include the actual screen edge in hit testing, above the visible card.
    panel.backgroundColor = NSColor(white: 0, alpha: 0.01)
    panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged]) {
      [weak self] event in self?.beginTracking(event)
    }
  }

  deinit {
    if let monitor { NSEvent.removeMonitor(monitor) }
    tracking?.invalidate()
    panel.orderOut(nil)
  }

  // The drag manager can take over the mouse stream after the initial press.
  // Sample only until release. There is no timer while the mouse is idle.
  private func beginTracking(_ event: NSEvent) {
    if event.type == .leftMouseDown {
      press = NSEvent.mouseLocation
      // Read only the generation here. Stale types from a previous Finder
      // drag must not show the hint while moving a window or selecting text.
      pressGeneration = drag.changeCount
      hasFiles = false
      hide()
    } else if tracking == nil {
      press = nil
      pressGeneration = drag.changeCount
      hasFiles = false
    }
    guard tracking == nil else { return }
    let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.follow() }
    tracking = timer
    RunLoop.main.add(timer, forMode: .common)
  }

  private func follow() {
    guard NSEvent.pressedMouseButtons & 1 != 0 else {
      tracking?.invalidate()
      tracking = nil
      guard target.hovering else { return hide() }
      // Let AppKit deliver performDragOperation for this mouse-up first.
      let cleanup = Timer(timeInterval: 0.2, repeats: false) { [weak self] _ in
        if let self, self.tracking == nil { self.hide() }
      }
      RunLoop.main.add(cleanup, forMode: .common)
      return
    }
    let point = NSEvent.mouseLocation
    if let press {
      guard abs(press.x - point.x) >= 3 || abs(press.y - point.y) >= 3 else { return }
      self.press = nil
    }
    // Finder advertises types before the pointer reaches a destination.
    // Some sources wait until entry. Keep a small invisible target near
    // the corner for those sources, just as when the window is hidden.
    if !hasFiles && drag.changeCount != pressGeneration {
      hasFiles = drag.availableType(from: [.fileURL]) != nil
    }
    for screen in NSScreen.screens {
      let topInset = max(screen.safeAreaInsets.top, NSStatusBar.system.thickness)
      guard
        let frame = Self.frame(
          near: point, on: screen.frame, topInset: topInset,
          hasFiles: hasFiles, expanded: target.hovering)
      else { continue }
      target.showHint = hasFiles
      if panel.frame != frame { panel.setFrame(frame, display: true) }
      if !panel.isVisible { panel.orderFrontRegardless() }
      return
    }
    hide()
  }

  // Arm before the pointer reaches the corner. AppKit's unflipped mouse
  // coordinates include maxY, which is the topmost row of this display.
  static func frame(
    near point: NSPoint, on screen: NSRect, topInset: CGFloat, hasFiles: Bool, expanded: Bool
  ) -> NSRect? {
    guard NSMouseInRect(point, screen, false) else { return nil }
    let size = expanded ? CornerTarget.panelSize : CornerTarget.hintSize
    let height = size.height + topInset
    let frame = NSRect(
      x: screen.maxX - size.width, y: screen.maxY - height,
      width: size.width, height: height)
    return hasFiles || NSMouseInRect(point, frame.insetBy(dx: -140, dy: -100), false)
      ? frame : nil
  }

  private func hide() {
    guard panel.isVisible else { return }
    target.highlight(false)
    panel.orderOut(nil)
  }
}

/// Accept only file URLs and only as a copy. No move, promised files, text
/// or web links. Paths are handed to the same staging flow as window drops.
final class CornerTarget: NSView {
  static let hintSize = NSSize(width: 320, height: 80)
  static let panelSize = NSSize(width: 352, height: 336)
  private let hint: NSImage
  private let expanded: NSImage
  var showHint = false {
    didSet { if oldValue != showHint { needsDisplay = true } }
  }
  private let onDrop: ([String]) -> Void
  private(set) var hovering = false

  init(hint: NSImage, expanded: NSImage, onDrop: @escaping ([String]) -> Void) {
    self.hint = hint
    self.expanded = expanded
    self.onDrop = onDrop
    super.init(frame: .zero)
    registerForDraggedTypes([.fileURL])
  }

  required init?(coder: NSCoder) { nil }

  func highlight(_ on: Bool) {
    if hovering == on { return }
    hovering = on
    // Keep the top-right corner anchored while giving the entire expanded
    // card to the same drag session. Shrink again on exit.
    if let window, window.isVisible {
      let old = on ? Self.hintSize : Self.panelSize
      let new = on ? Self.panelSize : Self.hintSize
      var frame = window.frame
      frame.origin.x = frame.maxX - new.width
      frame.size.width = new.width
      frame.origin.y += old.height - new.height
      frame.size.height += new.height - old.height
      window.setFrame(frame, display: false)
    }
    needsDisplay = true
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    let allowed =
      sender.draggingSourceOperationMask.contains(.copy)
      && sender.draggingPasteboard.availableType(from: [.fileURL]) != nil
    highlight(allowed)
    return allowed ? .copy : []
  }

  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    draggingEntered(sender)
  }

  override func draggingExited(_ sender: NSDraggingInfo?) { highlight(false) }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    defer { highlight(false) }
    guard draggingEntered(sender) == .copy else { return false }
    let urls =
      sender.draggingPasteboard.readObjects(
        forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    // URL.path drops the authority. A remote file URL must never select
    // an unrelated file with the same path on this Mac. Mounted shares
    // arrive as ordinary local URLs under /Volumes.
    let paths = urls.compactMap { url -> String? in
      let host = url.host?.lowercased() ?? ""
      guard url.isFileURL, host.isEmpty || host == "localhost",
        url.user == nil, url.password == nil, url.port == nil,
        url.query == nil, url.fragment == nil
      else { return nil }
      let path = url.path
      return path.hasPrefix("/") && !path.utf8.contains(0) ? path : nil
    }
    guard !paths.isEmpty else { return false }
    onDrop(paths)
    return true
  }

  override func draw(_ dirtyRect: NSRect) {
    guard hovering || showHint else { return }
    let size = hovering ? Self.panelSize : Self.hintSize
    (hovering ? expanded : hint).draw(in: NSRect(origin: .zero, size: size))
  }
}
