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

  init(title: String, caption: String, onDrop: @escaping ([String]) -> Void) {
    target = CornerTarget(title: title, caption: caption, onDrop: onDrop)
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
      hide()
    } else {
      press = nil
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
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
        if let self, self.tracking == nil { self.hide() }
      }
      return
    }
    let point = NSEvent.mouseLocation
    if let press {
      guard abs(press.x - point.x) >= 3 || abs(press.y - point.y) >= 3 else { return }
      self.press = nil
    }
    // In AppKit's unflipped coordinates the top row is exactly maxY.
    guard let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }) else {
      hide()
      return
    }
    let frame = Self.frame(on: screen.frame, menuHeight: NSStatusBar.system.thickness)
    // Arm slightly before the pointer reaches the corner. The card stays
    // invisible until AppKit confirms a compatible file drag.
    guard frame.insetBy(dx: -140, dy: -100).contains(point) else {
      hide()
      return
    }
    if panel.frame != frame { panel.setFrame(frame, display: true) }
    if !panel.isVisible { panel.orderFrontRegardless() }
  }

  static func frame(on screen: NSRect, menuHeight: CGFloat) -> NSRect {
    let size = NSSize(width: 280, height: 96 + menuHeight)
    return NSRect(x: screen.maxX - size.width, y: screen.maxY - size.height,
                  width: size.width, height: size.height)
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
  private let title: String
  private let caption: String
  private let onDrop: ([String]) -> Void
  private(set) var hovering = false

  init(title: String, caption: String, onDrop: @escaping ([String]) -> Void) {
    self.title = title
    self.caption = caption
    self.onDrop = onDrop
    super.init(frame: .zero)
    registerForDraggedTypes([.fileURL])
  }

  required init?(coder: NSCoder) { nil }

  func highlight(_ on: Bool) {
    if hovering == on { return }
    hovering = on
    needsDisplay = true
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    let allowed = sender.draggingSourceOperationMask.contains(.copy)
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
    let urls = sender.draggingPasteboard.readObjects(
      forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    let paths = urls.filter { $0.isFileURL && $0.path.hasPrefix("/") }.map(\.path)
    guard !paths.isEmpty else { return false }
    onDrop(paths)
    return true
  }

  override func draw(_ dirtyRect: NSRect) {
    guard hovering else { return }
    let card = NSRect(x: 12, y: 12, width: bounds.width - 24, height: 72)
    let shape = NSBezierPath(roundedRect: card, xRadius: 18, yRadius: 18)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = 8
    shadow.shadowOffset = NSSize(width: 0, height: -2)
    shadow.set()
    NSColor(calibratedRed: 0.08, green: 0.13, blue: 0.21, alpha: 0.98).setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSColor.systemBlue.withAlphaComponent(0.8).setStroke()
    shape.stroke()
    NSApp.applicationIconImage.draw(in: NSRect(x: 24, y: 24, width: 48, height: 48))
    (caption as NSString).draw(at: NSPoint(x: 80, y: 51), withAttributes: [
      .font: NSFont.systemFont(ofSize: 12, weight: .medium),
      .foregroundColor: NSColor(calibratedRed: 0.65, green: 0.82, blue: 1, alpha: 1),
    ])
    (title as NSString).draw(at: NSPoint(x: 80, y: 30), withAttributes: [
      .font: NSFont.systemFont(ofSize: 14, weight: .semibold),
      .foregroundColor: NSColor.white,
    ])
  }
}
