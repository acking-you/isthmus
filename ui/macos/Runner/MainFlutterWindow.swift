import Cocoa
import FlutterMacOS
import window_manager

class MainFlutterWindow: NSWindow {
  private var windowChannel: FlutterMethodChannel?
  private var dropChannel: FlutterMethodChannel?
  private var dropCorner: DropCorner?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    let window = FlutterMethodChannel(
      name: "isthmus/window", binaryMessenger: flutterViewController.engine.binaryMessenger)
    windowChannel = window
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
    let drops = FlutterMethodChannel(
      name: "isthmus/drop_corner", binaryMessenger: flutterViewController.engine.binaryMessenger)
    dropChannel = drops
    drops.setMethodCallHandler { [weak self] call, result in
      guard call.method == "configure" else {
        result(FlutterMethodNotImplemented)
        return
      }
      if let labels = call.arguments as? [String: String],
        let title = labels["title"], let caption = labels["caption"]
      {
        self?.dropCorner = DropCorner(title: title, caption: caption) { [weak self] paths in
          self?.dropChannel?.invokeMethod("drop", arguments: paths)
        }
      } else {
        self?.dropCorner = nil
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

  // A fast reopen can interrupt the minimize animation before its delegate
  // callback. A second launch can also show the window without a focus event.
  private func reportVisibility() {
    windowChannel?.invokeMethod("visibility", arguments: isVisible && !isMiniaturized)
  }

  /// The menu, a second launch, Dock reopen and notification clicks all
  /// bring back this window in one turn of the main run loop.
  func present() {
    NSApp.setActivationPolicy(.regular)
    if NSApp.isHidden { NSApp.unhide(nil) }
    if isMiniaturized {
      reportVisibility()
      deminiaturize(nil)
    }
    makeKeyAndOrderFront(nil)
    if #available(macOS 14.0, *) {
      NSApp.activate()
    } else {
      NSApp.activate(ignoringOtherApps: true)
    }
    reportVisibility()
  }

  /// Isthmus lives in the menu bar: the window starts hidden, and Dart shows
  /// it on first run, when a permission is missing, or from the menu.
  override public func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
    super.order(place, relativeTo: otherWin)
    hiddenWindowAtLaunch()
  }
}
