import ApplicationServices
import Carbon.HIToolbox
import Cocoa
import FlutterMacOS

// The translator's shortcut, what is selected in the app in front, and the
// popup's window. Dart decides everything else: the main app configures the
// shortcut over "isthmus/translator", and the popup, a Flutter engine of its
// own, is driven over "isthmus/translator_popup" (docs/translator.md).

/// The global shortcut. Carbon's hot keys need no permission, take the keys
/// before any app sees them, and are the only public interface that does.
final class Translator: NSObject {
  static let shared = Translator()

  private var channel: FlutterMethodChannel?
  private var popup: TranslatorPopup?
  private var hotKey: EventHotKeyRef?
  private var handler: EventHandlerRef?
  /// The chosen key as Carbon takes it, or nil while the translator is off.
  private var chosen: (code: UInt32, modifiers: UInt32)?
  /// Apps that keep the shortcut: bundle identifiers, `*` ending a prefix.
  private var keptBy: [String] = []
  /// What the popup needs to know of the main app: language and proxy.
  private var context: [String: Any] = [:]
  /// Settings is recording a new shortcut and has to see the old one.
  private var paused = false

  /// Wires the method channel to the main Flutter engine.
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "isthmus/translator", binaryMessenger: messenger)
    shared.channel = channel
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "configure":
        result(shared.configure(call.arguments as? [String: Any]))
      case "pause":
        shared.paused = call.arguments as? Bool == true
        result(shared.register())
      case "open":
        shared.open(Selection(), result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    // A shortcut an excepted app keeps must reach it as an ordinary key, so
    // it is let go of while such an app is in front.
    NSWorkspace.shared.notificationCenter.addObserver(
      shared, selector: #selector(frontAppChanged),
      name: NSWorkspace.didActivateApplicationNotification, object: nil)
  }

  /// Takes the choices and answers how the shortcut stands: "on", "taken"
  /// when macOS refused it, or "off".
  private func configure(_ args: [String: Any]?) -> String {
    chosen = nil
    if let args, let code = args["code"] as? Int {
      var modifiers = 0
      for (name, mask) in [
        ("control", controlKey), ("option", optionKey), ("shift", shiftKey), ("command", cmdKey),
      ] where args[name] as? Bool == true {
        modifiers |= mask
      }
      chosen = (UInt32(code), UInt32(modifiers))
    }
    keptBy = args?["keptBy"] as? [String] ?? []
    context = args?["context"] as? [String: Any] ?? [:]
    // Let go first: the key may have changed.
    release()
    return register()
  }

  @objc private func frontAppChanged() { _ = register() }

  /// Registers the shortcut, or lets go of it, as the front app and the
  /// settings ask.
  private func register() -> String {
    guard let chosen else {
      release()
      return "off"
    }
    if paused || isKept(NSWorkspace.shared.frontmostApplication?.bundleIdentifier) {
      release()
      return "on"
    }
    if hotKey != nil { return "on" }
    installHandler()
    let id = EventHotKeyID(signature: 0x4953_5448, id: 1)  // "ISTH"
    let status = RegisterEventHotKey(
      chosen.code, chosen.modifiers, id, GetApplicationEventTarget(), 0, &hotKey)
    if status != noErr { hotKey = nil }
    return status == noErr ? "on" : "taken"
  }

  private func release() {
    if let hotKey { UnregisterEventHotKey(hotKey) }
    hotKey = nil
  }

  private func isKept(_ bundleID: String?) -> Bool {
    guard let id = bundleID?.lowercased() else { return false }
    return keptBy.contains { entry in
      let entry = entry.lowercased()
      return entry.hasSuffix("*") ? id.hasPrefix(entry.dropLast()) : id == entry
    }
  }

  private func installHandler() {
    guard handler == nil else { return }
    var pressed = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, _, _ in
        MainActor.assumeIsolated { Translator.shared.pressed() }
        return noErr
      }, 1, &pressed, nil, &handler)
  }

  private func pressed() {
    if let popup, popup.isOpen, !popup.pinned {
      popup.close(notify: true)
      return
    }
    var selection = Selection.read()
    // Pressed in the pinned popup itself: the copy keys would reach it
    // rather than the app in front.
    if popup?.hasKeyboard == true { selection.knownEmpty = true }
    open(selection, result: nil)
  }

  /// Opens the popup on `selection`. `result` hears whether it came up.
  private func open(_ selection: Selection, result: FlutterResult?) {
    let popup = self.popup ?? TranslatorPopup()
    if self.popup == nil {
      popup.onSettings = { [weak self] in self?.channel?.invokeMethod("openSettings", arguments: nil) }
      self.popup = popup
    }
    popup.open(selection, context: context, result: result)
  }
}

/// What is selected in the app in front, as the accessibility interface
/// tells it. Reading it changes nothing, not even the clipboard.
struct Selection {
  var text: String?
  /// The app said that nothing is selected, so copying is pointless.
  var knownEmpty = true
  /// A password field: nothing is read or copied there.
  var secure = false
  var editable = false
  /// Where the selection is, in screen coordinates.
  var frame: NSRect?
  var app: NSRunningApplication?
  /// macOS lets Isthmus read selections and press keys.
  var trusted = true

  /// An app that does not answer must not hold up the main thread for long.
  private static let patience: Float = 0.25
  /// The most text taken: past any provider's limit already.
  private static let limit = 1_000_000

  static func read() -> Selection {
    var selection = Selection()
    guard let app = NSWorkspace.shared.frontmostApplication else { return selection }
    selection.app = app
    // Asking this process would wait for the main thread it is asked on.
    guard app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
      return selection
    }
    selection.trusted = AXIsProcessTrusted()
    guard selection.trusted else { return selection }
    selection.knownEmpty = false

    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, patience)
    guard let value = copy(root, kAXFocusedUIElementAttribute),
      CFGetTypeID(value) == AXUIElementGetTypeID()
    else { return selection }
    let focused = unsafeDowncast(value, to: AXUIElement.self)
    AXUIElementSetMessagingTimeout(focused, patience)

    let role = copy(focused, kAXRoleAttribute) as? String
    if copy(focused, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole {
      selection.secure = true
      selection.knownEmpty = true
      return selection
    }
    let isField = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role ?? "")
    var settable = DarwinBoolean(false)
    if isField {
      AXUIElementIsAttributeSettable(focused, kAXValueAttribute as CFString, &settable)
    }
    selection.editable = settable.boolValue

    let range = copy(focused, kAXSelectedTextRangeAttribute)
    if let text = copy(focused, kAXSelectedTextAttribute) as? String, !text.isEmpty {
      selection.text = String(text.prefix(limit))
      // Only the start of it was taken, which must not replace all of it.
      if text.count > limit { selection.editable = false }
      if let range { selection.frame = bounds(of: range, in: focused) }
    } else if isField, let range, CFGetTypeID(range) == AXValueGetTypeID() {
      // Only a text field's empty range is believed. Browsers answer with
      // one for a page they have not described yet.
      var span = CFRange()
      if AXValueGetValue(unsafeDowncast(range, to: AXValue.self), .cfRange, &span) {
        selection.knownEmpty = span.length == 0
      }
    }
    return selection
  }

  private static func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
    var value: CFTypeRef?
    let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
    return error == .success ? value : nil
  }

  /// The range's rectangle, turned from accessibility's top-left origin to
  /// AppKit's bottom-left one. Nil for one that is empty or off screen.
  private static func bounds(of range: CFTypeRef, in element: AXUIElement) -> NSRect? {
    var value: CFTypeRef?
    let error = AXUIElementCopyParameterizedAttributeValue(
      element, kAXBoundsForRangeParameterizedAttribute as CFString, range, &value)
    guard error == .success, let value, CFGetTypeID(value) == AXValueGetTypeID() else {
      return nil
    }
    var rect = CGRect.zero
    guard AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgRect, &rect),
      rect.height > 0, let primary = NSScreen.screens.first
    else { return nil }
    rect.origin.y = primary.frame.maxY - rect.maxY
    return NSScreen.screens.contains { $0.frame.intersects(rect) } ? rect : nil
  }
}

/// The popup: a panel that takes the keyboard without taking the app in
/// front out of front, holding a Flutter view of its own.
final class TranslatorPopup: NSObject, NSWindowDelegate {
  /// Its size until the content says how tall it is.
  private static let firstSize = NSSize(width: 460, height: 240)
  /// The space kept to the selection and to the screen's edges.
  private static let gap: CGFloat = 8
  /// Enough room to grow in on the side it opens.
  private static let comfortable: CGFloat = 420
  /// The room it always gets: over the selection when neither side of it
  /// has that much.
  private static let least: CGFloat = 260

  var onSettings: (() -> Void)?
  private(set) var pinned = false
  var isOpen: Bool { panel.isVisible }
  var hasKeyboard: Bool { panel.isKeyWindow }

  private let engine: FlutterEngine
  private let panel: TranslatorPanel
  private let channel: FlutterMethodChannel
  /// The popup's Dart side is listening.
  private var ready = false
  private var pending: [String: Any]?
  private var opened: FlutterResult?
  private var selection = Selection()
  private var pointer = NSPoint.zero
  /// The bottom edge stays put, since the popup sits above the selection.
  private var growsUp = false
  private var closing = false
  /// The user went on to another app before the popup came up, so the text
  /// may be from there and is not pasted anywhere.
  private var movedOn = false

  override init() {
    // The engine takes over the app delegate's question whether to quit,
    // which is the main app's to answer.
    let delegate = NSApp.delegate as? FlutterAppDelegate
    let key = "terminationHandler"
    let answers = delegate?.responds(to: NSSelectorFromString("setTerminationHandler:")) == true
    let owner = answers ? delegate?.value(forKey: key) : nil

    let project = FlutterDartProject()
    project.dartEntrypointArguments = ["--translator-popup"]
    engine = FlutterEngine(name: "translator", project: project, allowHeadlessExecution: true)
    engine.run(withEntrypoint: nil)
    if answers { delegate?.setValue(owner, forKey: key) }

    channel = FlutterMethodChannel(
      name: "isthmus/translator_popup", binaryMessenger: engine.binaryMessenger)
    let view = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
    view.backgroundColor = .clear
    panel = TranslatorPanel(
      contentRect: NSRect(origin: .zero, size: Self.firstSize),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    super.init()
    panel.contentViewController = view
    panel.setContentSize(Self.firstSize)
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.level = .popUpMenu
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    panel.animationBehavior = .none
    panel.delegate = self
    panel.onCloseKey = { [weak self] in self?.close(notify: true) }
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      self.handle(call, result)
    }
  }

  /// Hands `selection` to the popup's Dart side, which asks to be shown
  /// once it has the text. Nothing takes the keyboard before that, so the
  /// app in front can still be asked to copy.
  func open(_ selection: Selection, context: [String: Any], result: FlutterResult?) {
    opened?(false)
    opened = result
    self.selection = selection
    pointer = NSEvent.mouseLocation
    if !panel.isVisible { pinned = false }
    movedOn = false
    var arguments: [String: Any] = [
      "knownEmpty": selection.knownEmpty,
      "secure": selection.secure,
      "editable": selection.editable,
      "trusted": selection.trusted,
      "appId": selection.app?.bundleIdentifier ?? "",
      "appName": selection.app?.localizedName ?? "",
      "context": context,
    ]
    if let text = selection.text { arguments["text"] = text }
    if ready {
      channel.invokeMethod("open", arguments: arguments)
    } else {
      pending = arguments
    }
  }

  func close(notify: Bool) {
    guard panel.isVisible else { return }
    opened?(false)
    opened = nil
    closing = true
    panel.orderOut(nil)
    closing = false
    pinned = false
    if notify { channel.invokeMethod("closed", arguments: nil) }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "ready":
      ready = true
      if let pending { channel.invokeMethod("open", arguments: pending) }
      pending = nil
      result(nil)
    case "show":
      result(show(anchor: call.arguments as? String ?? "screen"))
    case "resize":
      if let height = call.arguments as? Double { resize(to: height) }
      result(nil)
    case "close":
      close(notify: false)
      result(nil)
    case "pin":
      pinned = call.arguments as? Bool == true
      result(nil)
    case "drag":
      if let event = NSApp.currentEvent { panel.performDrag(with: event) }
      result(nil)
    case "giveBack":
      // The app in front never left it: only the keyboard goes back.
      close(notify: false)
      result(
        !movedOn
          && selection.app?.processIdentifier
            == NSWorkspace.shared.frontmostApplication?.processIdentifier)
    case "openSettings":
      close(notify: true)
      onSettings?()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Puts the panel up beside the selection, the pointer or in the middle
  /// of the screen, and answers how tall it may grow there.
  private func show(anchor: String) -> Double {
    if selection.app?.processIdentifier
      != NSWorkspace.shared.frontmostApplication?.processIdentifier
    {
      movedOn = true
    }
    if panel.isVisible {
      // Pinned: it stays where the user put it.
      panel.makeKeyAndOrderFront(nil)
      return Double(room(for: panel.frame))
    }
    let beside: NSRect? =
      switch anchor {
      case "selection": selection.frame ?? NSRect(origin: pointer, size: .zero)
      case "pointer": NSRect(origin: pointer, size: .zero)
      default: nil
      }
    let spot = beside.map { NSPoint(x: $0.midX, y: $0.midY) } ?? pointer
    let screen = NSScreen.screens.first { NSMouseInRect(spot, $0.frame, false) } ?? NSScreen.main
    guard let area = screen?.visibleFrame.insetBy(dx: Self.gap, dy: Self.gap) else { return 0 }

    // Not at the last text's height, which may reach another screen.
    var frame = NSRect(origin: .zero, size: Self.firstSize)
    if let beside {
      let below = beside.minY - Self.gap - area.minY
      let above = area.maxY - beside.maxY - Self.gap
      growsUp = below < Self.comfortable && above > below
      frame.origin.x = beside.minX
      frame.origin.y =
        growsUp
        ? max(min(beside.maxY + Self.gap, area.maxY - Self.least), area.minY)
        : min(max(beside.minY - Self.gap, area.minY + Self.least), area.maxY) - frame.height
    } else {
      growsUp = false
      frame.origin.x = area.midX - frame.width / 2
      frame.origin.y = area.maxY - area.height * 0.2 - frame.height
    }
    frame.origin.x = min(max(frame.minX, area.minX), area.maxX - frame.width)
    panel.setFrame(frame, display: true)
    // Out of sight until the content has a size, which `resize` reports.
    panel.alphaValue = 0
    panel.makeKeyAndOrderFront(nil)
    return Double(room(for: frame))
  }

  /// From the edge that stays put to the screen's.
  private func room(for frame: NSRect) -> CGFloat {
    let screen = panel.screen ?? NSScreen.main
    guard let area = screen?.visibleFrame.insetBy(dx: Self.gap, dy: Self.gap) else {
      return Self.comfortable
    }
    let room = growsUp ? area.maxY - frame.minY : frame.maxY - area.minY
    // The user may have moved it to the very edge.
    return max(room, Self.least)
  }

  /// Follows the content's height, keeping the edge at the selection.
  private func resize(to height: Double) {
    var frame = panel.frame
    let height = CGFloat(height.rounded(.up))
    if frame.height != height {
      if !growsUp { frame.origin.y += frame.height - height }
      frame.size.height = height
      panel.setFrame(frame, display: true)
    }
    panel.alphaValue = 1
    // The shadow follows what is drawn, which is there only now.
    panel.invalidateShadow()
    opened?(true)
    opened = nil
  }

  func windowDidResignKey(_ notification: Notification) {
    if !pinned && !closing { close(notify: true) }
  }
}

/// A borderless panel does not take the keyboard unless it says so. It
/// never becomes main, which belongs to the app in front.
final class TranslatorPanel: NSPanel {
  var onCloseKey: (() -> Void)?

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  /// The keyboard is here while another app is in front, so ⌘Q and ⌘W mean
  /// this popup. The menu would quit Isthmus.
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    if modifiers.subtracting(.capsLock) == .command,
      ["q", "w"].contains(event.charactersIgnoringModifiers ?? "")
    {
      onCloseKey?()
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
}
