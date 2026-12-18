import Cocoa

// A private drag session. Never use the user's clipboard or post mouse input.
private final class Drag: NSObject, NSDraggingInfo {
  let draggingPasteboard = NSPasteboard.withUniqueName()
  var draggingSourceOperationMask: NSDragOperation = .copy
  let draggingDestinationWindow: NSWindow? = nil
  let draggingLocation = NSPoint.zero
  let draggedImageLocation = NSPoint.zero
  let draggedImage: NSImage? = nil
  let draggingSource: Any? = nil
  let draggingSequenceNumber = 1
  var draggingFormation: NSDraggingFormation = .none
  var animatesToDestination = false
  var numberOfValidItemsForDrop = 0
  var springLoadingHighlight: NSSpringLoadingHighlight { .none }
  func resetSpringLoading() {}
  func slideDraggedImage(to screenPoint: NSPoint) {}
  override func namesOfPromisedFilesDropped(atDestination destination: URL) -> [String]? { nil }
  func enumerateDraggingItems(
    options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
    searchOptions: [NSPasteboard.ReadingOptionKey: Any],
    using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
  ) {}
}

/// Only a completed file copy may deliver paths to the hidden app.
@main
struct DropCornerTest {
  @MainActor static func main() {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)
    let screen = NSRect(x: -1920, y: 1080, width: 1920, height: 1080)
    let edge = NSPoint(x: -1, y: 2160)
    let frame = DropCorner.frame(
      near: edge, on: screen, topInset: 32, hasFiles: false, expanded: false)
    precondition(frame == NSRect(x: -320, y: 2048, width: 320, height: 112))
    for outside in [NSPoint(x: 0, y: 2160), NSPoint(x: -1, y: 2161), NSPoint(x: -960, y: 1800)] {
      precondition(
        DropCorner.frame(near: outside, on: screen, topInset: 32, hasFiles: false, expanded: false)
          == nil)
    }
    // Files can advertise the compact hint across the display. The whole
    // expanded panel, including the actual topmost row, accepts the drop.
    let center = NSPoint(x: -960, y: 1800)
    precondition(
      DropCorner.frame(
        near: center, on: screen, topInset: 32,
        hasFiles: true, expanded: false) == frame)
    let expanded = DropCorner.frame(
      near: edge, on: screen, topInset: 32,
      hasFiles: true, expanded: true)
    precondition(expanded == NSRect(x: -352, y: 1792, width: 352, height: 368))
    let drag = Drag()
    let paste = drag.draggingPasteboard
    defer { paste.releaseGlobally() }
    var deliveries = [[String]]()
    let target = CornerTarget(
      hint: NSImage(size: CornerTarget.hintSize),
      expanded: NSImage(size: CornerTarget.panelSize)
    ) { deliveries.append($0) }
    paste.clearContents()
    paste.setString("https://example.org", forType: .URL)
    precondition(target.draggingEntered(drag).isEmpty)
    precondition(!target.performDragOperation(drag))
    paste.clearContents()
    paste.setString("file://remote.invalid/tmp/another.txt", forType: .fileURL)
    precondition(!target.performDragOperation(drag) && deliveries.isEmpty)
    let paths = ["/tmp/照片", "/tmp/two words.txt", "/Volumes/Team/Notes #1?.txt"]
    paste.clearContents()
    precondition(
      paste.writeObjects(
        paths.map { path in
          let item = NSPasteboardItem()
          item.setString(URL(fileURLWithPath: path).absoluteString, forType: .fileURL)
          return item
        }))
    drag.draggingSourceOperationMask = .move
    precondition(target.draggingEntered(drag).isEmpty)
    precondition(!target.performDragOperation(drag))
    drag.draggingSourceOperationMask = [.move, .copy]
    precondition(target.draggingEntered(drag) == .copy && target.hovering)
    target.draggingExited(drag)
    precondition(!target.hovering && deliveries.isEmpty)
    precondition(target.draggingEntered(drag) == .copy)
    precondition(target.performDragOperation(drag))
    precondition(!target.hovering && deliveries == [paths])
  }
}
