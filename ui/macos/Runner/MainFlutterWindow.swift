import Cocoa
import FlutterMacOS
import window_manager

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    let window = FlutterMethodChannel(
      name: "isthmus/window", binaryMessenger: flutterViewController.engine.binaryMessenger)
    window.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "show":
        self?.present()
      case "hide":
        self?.orderOut(nil)
        NSApp.setActivationPolicy(.accessory)
      default:
        result(FlutterMethodNotImplemented)
        return
      }
      result(nil)
    }
    // The drag-to-authorize card shown with System Settings' Accessibility
    // pane (PermissionHelper.swift).
    PermissionHelper.register(with: flutterViewController.engine.binaryMessenger)
    // Notifications for clipboard copies while the window is hidden
    // (Notifier.swift).
    Notifier.register(with: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }

  /// The menu, a second launch, Dock reopen and notification clicks all
  /// bring back this window in one turn of the main run loop.
  func present() {
    NSApp.setActivationPolicy(.regular)
    if NSApp.isHidden { NSApp.unhide(nil) }
    if isMiniaturized { deminiaturize(nil) }
    makeKeyAndOrderFront(nil)
    if #available(macOS 14.0, *) {
      NSApp.activate()
    } else {
      NSApp.activate(ignoringOtherApps: true)
    }
  }

  /// Isthmus lives in the menu bar: the window starts hidden, and Dart shows
  /// it on first run, when a permission is missing, or from the menu.
  override public func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
    super.order(place, relativeTo: otherWin)
    hiddenWindowAtLaunch()
  }
}
