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
    let frame = DropCorner.frame(on: screen, menuHeight: 24)
    precondition(NSMouseInRect(NSPoint(x: -1, y: 2160), frame, false))
    let drag = Drag()
    let paste = drag.draggingPasteboard
    defer { paste.releaseGlobally() }
    var deliveries = [[String]]()
    let target = CornerTarget(title: "Drop", caption: "Isthmus") { deliveries.append($0) }
    paste.clearContents()
    paste.setString("https://example.org", forType: .URL)
    precondition(target.draggingEntered(drag).isEmpty)
    precondition(!target.performDragOperation(drag))
    let paths = ["/tmp/照片", "/tmp/two words.txt"]
    paste.clearContents()
    precondition(paste.writeObjects(paths.map { path in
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
