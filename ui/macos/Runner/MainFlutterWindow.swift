import Cocoa
import FlutterMacOS
import window_manager

class MainFlutterWindow: NSWindow {
  private var windowChannel: FlutterMethodChannel?
  private var dropChannel: FlutterMethodChannel?
  private var filesChannel: FlutterMethodChannel?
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
      if let images = call.arguments as? [String: FlutterStandardTypedData],
        let small = images["hint"], let large = images["panel"],
        let hint = NSImage(data: small.data), let expanded = NSImage(data: large.data)
      {
        self?.dropCorner = DropCorner(hint: hint, expanded: expanded) { [weak self] paths in
          self?.dropChannel?.invokeMethod("drop", arguments: paths)
        }
      } else {
        self?.dropCorner = nil
      }
      result(nil)
    }
    let files = FlutterMethodChannel(
      name: "isthmus/files", binaryMessenger: flutterViewController.engine.binaryMessenger)
    filesChannel = files
    files.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "pick":
        guard let self, let folders = call.arguments as? Bool else { return result(nil) }
        let picker = NSOpenPanel()
        picker.canChooseDirectories = folders
        picker.canChooseFiles = !folders
        picker.allowsMultipleSelection = true
        picker.resolvesAliases = false
        picker.beginSheetModal(for: self) { response in
          result(response == .OK ? picker.urls.filter(\.isFileURL).map(\.path) : [])
        }
      case "pickFolder":
        guard let self else { return result(nil) }
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.canCreateDirectories = true
        picker.beginSheetModal(for: self) { response in
          result(response == .OK ? picker.url.flatMap { $0.isFileURL ? $0.path : nil } : nil)
        }
      case "preview":
        guard let path = call.arguments as? String else { return result(nil) }
        Task { @MainActor in
          // FilePreview.read is nonisolated. Only the reply touches Flutter.
          guard let info = await FilePreview.read(path) else { return result(nil) }
          var data: [String: Any] = ["folder": info.folder]
          if let bytes = info.bytes { data["bytes"] = bytes }
          if let png = info.thumbnail { data["thumbnail"] = FlutterStandardTypedData(bytes: png) }
          result(data)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    // The drag-to-authorize card shown with System Settings' Accessibility
    // pane (PermissionHelper.swift).
    PermissionHelper.register(with: flutterViewController.engine.binaryMessenger)
    // Notifications for clipboard copies while the window is hidden
    // (Notifier.swift).
    Notifier.register(with: flutterViewController.engine.binaryMessenger)
    // The translator's shortcut and popup (Translator.swift).
    Translator.register(with: flutterViewController.engine.binaryMessenger)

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
