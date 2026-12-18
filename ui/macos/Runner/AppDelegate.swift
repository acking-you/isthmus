import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private static let showWindowNotification = Notification.Name("dev.acking.isthmus.show-window")
  private var reopenPort: CFMessagePort?
  private var sigterm: DispatchSourceSignal?

  /// Target this copy in this login session. Keep the local and installed
  /// builds separate even while one of them is starting or quitting.
  private static func portName(_ bundleID: String, _ pid: pid_t) -> CFString {
    "\(bundleID).show-window.\(pid)" as CFString
  }

  private static func requestReopen(_ other: NSRunningApplication, bundleID: String) {
    let name = portName(bundleID, other.processIdentifier)
    if let port = CFMessagePortCreateRemote(nil, name) {
      // Wait only for the owner's reply. A private mode keeps this copy
      // from running Flutter or starting the input service while it waits.
      var reply: Unmanaged<CFData>?
      let status = CFMessagePortSendRequest(
        port, 1, nil, 0.25, 1.5, "dev.acking.isthmus.reopen-reply" as CFString, &reply)
      let result = reply?.takeRetainedValue() as Data?
      if status == kCFMessagePortSuccess && result == Data([1]) { return }
      // A busy owner already has the request. A duplicate could reopen
      // the window after the user has closed it again.
      if status == kCFMessagePortReceiveTimeout { return }
    }
    DistributedNotificationCenter.default().postNotificationName(
      showWindowNotification, object: bundleID, userInfo: nil, deliverImmediately: true)
  }

  private func listenForReopens(bundleID: String, pid: pid_t) {
    // Keep the notification path in both directions for older copies.
    DistributedNotificationCenter.default().addObserver(
      self, selector: #selector(showWindowRequested(_:)),
      name: Self.showWindowNotification, object: bundleID)

    // While hidden, AppKit can defer the main dispatch queue and distributed
    // notifications even as the main run loop keeps handling events. Let the
    // run loop deliver this request directly, without waiting for a frame.
    let port = CFMessagePortCreateLocal(
      nil, Self.portName(bundleID, pid),
      { _, message, _, _ in
        guard message == 1 else { return nil }
        let shown = MainActor.assumeIsolated {
          (NSApp.delegate as? AppDelegate)?.showMainWindow() == true
        }
        // Core Foundation releases the callback's reply after sending it.
        return Unmanaged.passRetained(Data([shown ? 1 : 0]) as CFData)
      }, nil, nil)
    guard let port, let source = CFMessagePortCreateRunLoopSource(nil, port, 0) else { return }
    reopenPort = port
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
  }

  override func applicationWillFinishLaunching(_ notification: Notification) {
    // Isthmus changes machine-wide HID state, so only one copy may run. A
    // second one hands over to the first and leaves at once, with exit(0)
    // rather than terminate: terminating would run the shutdown below and
    // undo the first copy's changes.
    let mine = ProcessInfo.processInfo.processIdentifier
    if let bundleID = Bundle.main.bundleIdentifier {
      let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
      if let other = others.first(where: { $0.processIdentifier != mine && !$0.isTerminated }) {
        Self.requestReopen(other, bundleID: bundleID)
        other.activate()
        exit(0)
      }
      listenForReopens(bundleID: bundleID, pid: mine)
    }

    // The default SIGTERM ends the process without applicationWillTerminate,
    // which would leave the keyboard remapped. Route it through AppKit.
    signal(SIGTERM, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    source.setEventHandler { NSApp.terminate(nil) }
    source.resume()
    sigterm = source

    super.applicationWillFinishLaunching(notification)
  }

  /// A quit that logout, restart or shutdown sends goes ahead at once.
  ///
  /// FlutterAppDelegate first answers every quit with `.terminateCancel` and
  /// asks Dart, then terminates again once Dart agrees. loginwindow takes
  /// that cancel as Isthmus refusing, aborts the whole logout or restart and
  /// names Isthmus; Dart's later yes does not resume it. Such a quit event
  /// carries a reason (`kAEQuitReason`), and only it skips Dart: Dart's exit
  /// handler only lets go of the tray and its library handle and always
  /// agrees, and Rust's restore runs in `applicationWillTerminate` either
  /// way. Every other quit (Cmd-Q, the menu bar's Quit, a routed SIGTERM)
  /// still asks Dart first.
  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply
  {
    if Self.systemIsEndingSession() {
      return .terminateNow
    }
    return super.applicationShouldTerminate(sender)
  }

  /// Every quit that AppKit sees ends here: Cmd-Q, the menu bar's Quit,
  /// logout and a routed SIGTERM. Rust puts back every HID property it
  /// changed and removes its event tap before the process goes.
  ///
  /// No call to super: FlutterAppDelegate does not implement this method,
  /// so `super` would raise "unrecognized selector". AppKit swallows that
  /// exception but stops delivering the notification, and the observers
  /// registered after this delegate, the Flutter engine's own shutdown among
  /// them, would never run.
  override func applicationWillTerminate(_ notification: Notification) {
    if let reopenPort { CFMessagePortInvalidate(reopenPort) }
    Self.shutdownRust()
  }

  /// Closing hides to the menu bar, so the app has to outlive its window.
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  /// Bring the window back when the app is opened again while hidden.
  override func applicationShouldHandleReopen(
    _ sender: NSApplication,
    hasVisibleWindows flag: Bool
  ) -> Bool {
    // A visible helper panel says nothing about the main window.
    showMainWindow()
    return false
  }

  @objc private func showWindowRequested(_ notification: Notification) {
    showMainWindow()
  }

  /// Only the outlet in MainMenu.xib is an app window. Permission panels
  /// and menus retained by AppKit must stay in their current state.
  @discardableResult
  func showMainWindow() -> Bool {
    guard let window = mainFlutterWindow as? MainFlutterWindow else { return false }
    window.present()
    return window.isVisible && !window.isMiniaturized
  }

  /// Whether the quit being handled is loginwindow's for a logout, restart
  /// or shutdown: a `quit` Apple event with a reason. AERegistry.h calls the
  /// reason a parameter while it is commonly read as an attribute, so both
  /// are checked; a quit without one (the Dock, a script) asks Dart.
  private static func systemIsEndingSession() -> Bool {
    guard let event = NSAppleEventManager.shared().currentAppleEvent,
      event.eventClass == AEEventClass(kCoreEventClass),
      event.eventID == AEEventID(kAEQuitApplication)
    else {
      return false
    }
    let keyword = AEKeyword(kAEQuitReason)
    guard
      let reason = event.attributeDescriptor(forKeyword: keyword)
        ?? event.paramDescriptor(forKeyword: keyword)
    else {
      return false
    }
    return reason.typeCodeValue != 0
  }

  /// Calls the library's shutdown through the copy already loaded, found by
  /// name so a build without the library still launches.
  private static func shutdownRust() {
    typealias Shutdown = @convention(c) () -> Void
    guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "isthmus_shutdown") else {
      return
    }
    unsafeBitCast(symbol, to: Shutdown.self)()
  }
}
