import Cocoa
import CoreServices
import Darwin
import FlutterMacOS
import ObjectiveC.runtime
import UniformTypeIdentifiers

private typealias NautermRuntimePrepareShutdown = @convention(c) () -> Void

#if DEBUG
private extension FlutterEngine {
  @objc func nautermEngineCallbackOnPreEngineRestart() {
    // Flutter currently detaches each view controller before closing its window.
    // Resign key while the controller is still attached so the delegate remains valid.
    for window in NSApp.windows where window.isVisible {
      window.orderOut(nil)
    }
    nautermEngineCallbackOnPreEngineRestart()
  }
}

private func installFlutterHotRestartWorkaround() {
  let originalSelector = NSSelectorFromString("engineCallbackOnPreEngineRestart")
  let replacementSelector = #selector(
    FlutterEngine.nautermEngineCallbackOnPreEngineRestart
  )
  guard
    let original = class_getInstanceMethod(FlutterEngine.self, originalSelector),
    let replacement = class_getInstanceMethod(FlutterEngine.self, replacementSelector)
  else {
    return
  }
  method_exchangeImplementations(original, replacement)
}
#endif

@main
class AppDelegate: FlutterAppDelegate {
  private var appMenuChannel: FlutterMethodChannel?
  private var connectionUriChannel: FlutterMethodChannel?
  private var pendingConnectionUris: [String] = []
  @IBOutlet weak var newConnectionMenuItem: NSMenuItem?
  @IBOutlet weak var newLocalTerminalMenuItem: NSMenuItem?
  @IBOutlet weak var settingsMenuItem: NSMenuItem?
  @IBOutlet weak var closeTabMenuItem: NSMenuItem?
  private var systemFontsChannel: FlutterMethodChannel?
  private var externalEditorsChannel: FlutterMethodChannel?
  private var sparkleChannel: FlutterMethodChannel?
  private var titleBarRegionsChannel: FlutterMethodChannel?
  private var mouseCursorChannel: FlutterMethodChannel?
  private var sparkleUpdater: NautermUpdater?
  private var positioningWindowControls = false
  private var titleBarInteractiveRegions: [NSRect] = []
  private var titleBarEventMonitor: Any?

  private static let resizeCursors = [
    "resizeUpLeftDownRight": diagonalResizeCursor(descending: true),
    "resizeUpRightDownLeft": diagonalResizeCursor(descending: false),
  ]

  private static func diagonalResizeCursor(descending: Bool) -> NSCursor {
    if #available(macOS 15.0, *) {
      return .frameResize(position: descending ? .topLeft : .topRight, directions: .all)
    }

    // Older AppKit versions only expose horizontal and vertical resize cursors.
    let arrow = NSCursor.resizeLeftRight.image
    let side = ceil(hypot(arrow.size.width, arrow.size.height))
    let center = NSPoint(x: side / 2, y: side / 2)
    let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
      let transform = NSAffineTransform()
      transform.translateX(by: center.x, yBy: center.y)
      transform.rotate(byDegrees: descending ? -45 : 45)
      transform.concat()
      arrow.draw(at: NSPoint(x: -arrow.size.width / 2, y: -arrow.size.height / 2),
                 from: .zero, operation: .sourceOver, fraction: 1)
      return true
    }
    return NSCursor(image: image, hotSpot: center)
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  var engine: FlutterEngine?

  override func applicationDidFinishLaunching(_ notification: Notification) {
#if DEBUG
    installFlutterHotRestartWorkaround()
#endif
    engine = FlutterEngine(name: "project", project: nil)
    engine?.run(withEntrypoint: nil)
    if let engine {
      RegisterGeneratedPlugins(registry: engine)
      connectionUriChannel = FlutterMethodChannel(
        name: "com.korvect.nauterm/connection_uri",
        binaryMessenger: engine.binaryMessenger
      )
      connectionUriChannel?.setMethodCallHandler { [weak self] call, result in
        if call.method == "getDefaultHandlers" {
          result(Dictionary(uniqueKeysWithValues: ["ssh", "sftp", "telnet"].map {
            ($0, Self.isDefaultConnectionHandler($0))
          }))
          return
        }
        if call.method == "setDefaultHandler" {
          guard let scheme = call.arguments as? String,
                ["ssh", "sftp", "telnet"].contains(scheme) else {
            result(FlutterError(code: "invalid_scheme", message: "Unsupported URI scheme.", details: nil))
            return
          }
          if Self.isDefaultConnectionHandler(scheme) {
            result(nil)
            return
          }
          NSWorkspace.shared.setDefaultApplication(
            at: Bundle.main.bundleURL,
            toOpenURLsWithScheme: scheme
          ) { error in
            DispatchQueue.main.async {
              if let error {
                result(FlutterError(code: "set_default_failed", message: error.localizedDescription, details: nil))
              } else if !Self.isDefaultConnectionHandler(scheme) {
                result(FlutterError(code: "set_default_failed", message: "The default application did not change.", details: nil))
              } else {
                result(nil)
              }
            }
          }
          return
        }
        guard call.method == "takePendingUris" else {
          result(FlutterMethodNotImplemented)
          return
        }
        let uris = self?.pendingConnectionUris ?? []
        self?.pendingConnectionUris.removeAll()
        result(uris)
      }
      appMenuChannel = FlutterMethodChannel(
        name: "com.korvect.nauterm/app_menu",
        binaryMessenger: engine.binaryMessenger
      )
      appMenuChannel?.setMethodCallHandler { [weak self] call, result in
        if call.method == "terminateApplication" {
          result(nil)
          DispatchQueue.main.async { NSApp.terminate(nil) }
          return
        }
        guard call.method == "setMenuShortcuts",
              let shortcuts = call.arguments as? [String: String] else {
          result(FlutterMethodNotImplemented)
          return
        }
        self?.setMenuShortcuts(shortcuts)
        result(nil)
      }
      systemFontsChannel = FlutterMethodChannel(
        name: "com.korvect.nauterm/system_fonts",
        binaryMessenger: engine.binaryMessenger
      )
      externalEditorsChannel = FlutterMethodChannel(
        name: "com.korvect.nauterm/external_editors",
        binaryMessenger: engine.binaryMessenger
      )
      titleBarRegionsChannel = FlutterMethodChannel(
        name: "com.korvect.nauterm/title_bar_regions",
        binaryMessenger: engine.binaryMessenger
      )
      mouseCursorChannel = FlutterMethodChannel(
        name: "com.korvect.nauterm/mouse_cursor",
        binaryMessenger: engine.binaryMessenger
      )
      mouseCursorChannel?.setMethodCallHandler { call, result in
        guard call.method == "activateResizeCursor",
              let kind = call.arguments as? String,
              let cursor = Self.resizeCursors[kind] else {
          result(FlutterMethodNotImplemented)
          return
        }
        cursor.set()
        result(nil)
      }
      MainActor.assumeIsolated { configureSparkle(binaryMessenger: engine.binaryMessenger) }
      externalEditorsChannel?.setMethodCallHandler { call, result in
        switch call.method {
        case "listFileApplications":
          let arguments = call.arguments as? [String: Any]
          let fileExtensions = arguments?["extensions"] as? [String] ?? []
          result(Self.fileApplications(fileExtensions: fileExtensions))
        case "fileApplication":
          let arguments = call.arguments as? [String: Any]
          let bundleIdentifier = arguments?["bundleIdentifier"] as? String ?? ""
          result(Self.fileApplication(bundleIdentifier: bundleIdentifier))
        case "chooseFileApplication":
          Self.chooseFileApplication { application in
            result(application)
          }
        case "openFile":
          let arguments = call.arguments as? [String: Any]
          let path = arguments?["path"] as? String ?? ""
          let bundleIdentifier = arguments?["bundleIdentifier"] as? String
          Self.openFile(
            path: path,
            bundleIdentifier: bundleIdentifier,
            result: result
          )
        default:
          result(FlutterMethodNotImplemented)
        }
      }
      systemFontsChannel?.setMethodCallHandler { call, result in
        switch call.method {
        case "listMonospaceFamilies":
          result(Self.monospaceFontFamilies())
        case "listFontFamilies":
          result(Self.fontFamilies())
        default:
          result(FlutterMethodNotImplemented)
        }
      }
      titleBarRegionsChannel?.setMethodCallHandler { [weak self] call, result in
        if call.method == "positionWindowControls" {
          self?.positionMainWindowControls()
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.positionMainWindowControls()
          }
          result(nil)
          return
        }
        guard call.method == "setInteractiveRegions" else {
          result(FlutterMethodNotImplemented)
          return
        }
        self?.setTitleBarInteractiveRegions(call.arguments)
        result(nil)
      }
      installTitleBarEventMonitor()
      for name in [NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification,
                   NSWindow.didBecomeMainNotification, NSWindow.didResignKeyNotification,
                   NSWindow.didResignMainNotification, NSWindow.didMiniaturizeNotification,
                   NSWindow.didDeminiaturizeNotification, NSWindow.didExposeNotification,
                   NSWindow.willExitFullScreenNotification,
                   NSWindow.didExitFullScreenNotification] {
        NotificationCenter.default.addObserver(
          self, selector: #selector(handleWindowChromeChanged(_:)), name: name, object: nil
        )
      }
    }
  }

  @MainActor private func configureSparkle(binaryMessenger: FlutterBinaryMessenger) {
    sparkleChannel = FlutterMethodChannel(
      name: "com.korvect.nauterm/sparkle",
      binaryMessenger: binaryMessenger
    )

    let feedURL = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String
    let publicKey = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String
    if feedURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
      && publicKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    {
      let updater = NautermUpdater()
      if updater.start() { sparkleUpdater = updater }
    }

    sparkleChannel?.setMethodCallHandler { [weak self] call, result in
      if call.method == "isConfigured" {
        result(self?.sparkleUpdater != nil)
        return
      }
      guard let updater = self?.sparkleUpdater else {
        result(FlutterError(
          code: "sparkle_not_configured",
          message: "Sparkle requires SUFeedURL and SUPublicEDKey in this build.",
          details: nil
        ))
        return
      }
      switch call.method {
      case "checkForUpdates":
        updater.checkForUpdates()
        result(nil)
      case "prepareUpdate":
        guard let args = call.arguments as? [String: String],
              let identifier = args["identifier"], let archive = args["archive"] else {
          result(FlutterError(code: "invalid_update", message: "Missing update archive.", details: nil))
          return
        }
        updater.prepareUpdate(identifier, archive: archive) { error in
          result(error.map { FlutterError(code: "sparkle_failed", message: $0, details: nil) })
        }
      case "cancelPreparedUpdate":
        updater.cancelPreparedUpdate()
        result(nil)
      case "restartToUpdate":
        result(updater.restartToUpdate())
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  deinit {
    if let titleBarEventMonitor {
      NSEvent.removeMonitor(titleBarEventMonitor)
    }
    NotificationCenter.default.removeObserver(self)
  }

  private func setTitleBarInteractiveRegions(_ arguments: Any?) {
    let values = arguments as? [[String: Any]] ?? []
    titleBarInteractiveRegions = values.compactMap { value in
      guard
        let x = (value["x"] as? NSNumber)?.doubleValue,
        let y = (value["y"] as? NSNumber)?.doubleValue,
        let width = (value["width"] as? NSNumber)?.doubleValue,
        let height = (value["height"] as? NSNumber)?.doubleValue
      else {
        return nil
      }
      return NSRect(
        x: CGFloat(x),
        y: CGFloat(y),
        width: CGFloat(width),
        height: CGFloat(height)
      )
    }
  }

  private func installTitleBarEventMonitor() {
    titleBarEventMonitor = NSEvent.addLocalMonitorForEvents(
      matching: [.mouseMoved, .leftMouseDown, .leftMouseUp]
    ) { [weak self] event in
      self?.updateTitleBarDraggability(for: event)
      return event
    }
  }

  private func updateTitleBarDraggability(for event: NSEvent) {
    guard
      let window = event.window,
      window.titlebarAppearsTransparent,
      window.styleMask.contains(.fullSizeContentView),
      let contentView = window.contentView
    else {
      return
    }

    // The traffic lights remain native, so the green control keeps macOS's
    // Move & Resize / Fill & Arrange menu.
    for buttonType in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
      guard
        let button = window.standardWindowButton(buttonType),
        let buttonSuperview = button.superview
      else {
        continue
      }
      let buttonRect = buttonSuperview.convert(button.frame, to: nil)
      if buttonRect.contains(event.locationInWindow) {
        window.isMovable = true
        return
      }
    }

    let contentPoint = contentView.convert(event.locationInWindow, from: nil)
    let flutterPoint = NSPoint(
      x: contentPoint.x,
      y: contentView.isFlipped ? contentPoint.y : contentView.bounds.height - contentPoint.y
    )
    window.isMovable = !titleBarInteractiveRegions.contains { $0.contains(flutterPoint) }
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    appMenuChannel?.invokeMethod("showMainWindow", arguments: nil)
    NSApp.activate(ignoringOtherApps: true)
    return true
  }

  override func application(_ application: NSApplication, open urls: [URL]) {
    pendingConnectionUris.append(contentsOf: urls.map(\.absoluteString))
    connectionUriChannel?.invokeMethod("urisAvailable", arguments: nil)
  }

  private static func isDefaultConnectionHandler(_ scheme: String) -> Bool {
    guard let url = URL(string: "\(scheme)://example.com"),
          let application = NSWorkspace.shared.urlForApplication(toOpen: url) else {
      return false
    }
    return application.resolvingSymlinksInPath().standardizedFileURL
      == Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL
  }

  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard let appMenuChannel else {
      prepareNativeShutdown()
      return .terminateNow
    }

    appMenuChannel.invokeMethod("requestQuit", arguments: nil) { [weak self] result in
      let shouldQuit = (result as? Bool) ?? true
      if shouldQuit {
        self?.prepareNativeShutdown()
      }
      sender.reply(toApplicationShouldTerminate: shouldQuit)
    }

    return .terminateLater
  }

  override func applicationWillTerminate(_ notification: Notification) {
    prepareNativeShutdown()
  }

  @IBAction func showPreferences(_ sender: Any?) {
    appMenuChannel?.invokeMethod("showSettings", arguments: nil)
  }

  @IBAction func showAbout(_ sender: Any?) {
    appMenuChannel?.invokeMethod("showAbout", arguments: nil)
  }

  @IBAction func openDocumentation(_ sender: Any?) {
    if let url = URL(string: "https://github.com/korvect/nauterm#readme") {
      NSWorkspace.shared.open(url)
    }
  }

  @IBAction func reportIssue(_ sender: Any?) {
    if let url = URL(string: "https://github.com/korvect/nauterm/issues") {
      NSWorkspace.shared.open(url)
    }
  }

  @IBAction func newConnection(_ sender: Any?) {
    appMenuChannel?.invokeMethod("newConnection", arguments: nil)
  }

  @IBAction func newLocalTerminal(_ sender: Any?) {
    appMenuChannel?.invokeMethod("newLocalTerminal", arguments: nil)
  }

  private func setMenuShortcuts(_ shortcuts: [String: String]) {
    setMenuShortcut(newConnectionMenuItem, shortcuts["quickConnect"] ?? "")
    setMenuShortcut(newLocalTerminalMenuItem, shortcuts["newLocalTerminal"] ?? "")
    setMenuShortcut(settingsMenuItem, shortcuts["openSettings"] ?? "")
    setMenuShortcut(closeTabMenuItem, shortcuts["closeTab"] ?? "")
  }

  private func setMenuShortcut(_ menuItem: NSMenuItem?, _ shortcut: String) {
    let parts = shortcut.lowercased().split(separator: "+").map(String.init)
    let modifiers = Set(parts.dropLast())
    guard let keyName = parts.last,
          let keyEquivalent = Self.menuKeyEquivalent(for: keyName) else {
      menuItem?.keyEquivalent = ""
      menuItem?.keyEquivalentModifierMask = []
      return
    }

    var modifierMask: NSEvent.ModifierFlags = [.command]
    if modifiers.contains("alt") { modifierMask.insert(.option) }
    if modifiers.contains("shift") { modifierMask.insert(.shift) }
    menuItem?.keyEquivalent = keyEquivalent
    menuItem?.keyEquivalentModifierMask = modifierMask
  }

  private static func menuKeyEquivalent(for key: String) -> String? {
    switch key {
    case "up": return "\u{F700}"
    case "down": return "\u{F701}"
    case "left": return "\u{F702}"
    case "right": return "\u{F703}"
    case "f1"..."f12":
      guard let number = Int(key.dropFirst()) else { return nil }
      return String(UnicodeScalar(0xF703 + UInt32(number))!)
    case "home": return "\u{F729}"
    case "end": return "\u{F72B}"
    case "pageup": return "\u{F72C}"
    case "pagedown": return "\u{F72D}"
    case "space": return " "
    case "enter": return "\r"
    case "tab": return "\t"
    case "backspace": return "\u{0008}"
    case "delete": return "\u{007F}"
    default:
      guard key.count == 1 else { return nil }
      return key
    }
  }

  @IBAction func checkForUpdates(_ sender: Any?) {
    guard let sparkleUpdater else {
      showAbout(sender)
      return
    }
    sparkleUpdater.checkForUpdates()
  }

  @IBAction func closeSelectedTerminalTab(_ sender: Any?) {
    if NSApp.keyWindow?.title == "Nauterm Settings" {
      NSApp.keyWindow?.performClose(sender)
      return
    }

    appMenuChannel?.invokeMethod("closeSelectedTerminalTab", arguments: nil)
  }

  // nativeapi owns the window style. Only Nauterm's 44-point traffic-light
  // layout remains here; nativeapi does not expose control-button positioning.
  private func positionMainWindowControls() {
    guard !positioningWindowControls,
          let window = NSApp.windows.first(where: { $0.title == "Nauterm" }),
          !window.styleMask.contains(.fullScreen),
          let close = window.standardWindowButton(.closeButton),
          let mini = window.standardWindowButton(.miniaturizeButton),
          let zoom = window.standardWindowButton(.zoomButton),
          let container = close.superview?.superview else { return }
    positioningWindowControls = true
    defer { positioningWindowControls = false }
    let height = close.frame.height + 32
    var frame = container.frame
    frame.size.height = height
    frame.origin.y = window.frame.height - height
    container.setFrameSize(frame.size)
    container.setFrameOrigin(frame.origin)
    let spacing = mini.frame.minX - close.frame.minX
    let y = (height - close.frame.height) / 2
    close.setFrameOrigin(NSPoint(x: 8, y: y))
    mini.setFrameOrigin(NSPoint(x: 8 + spacing, y: y))
    zoom.setFrameOrigin(NSPoint(x: 8 + spacing * 2, y: y))
  }

  @objc private func handleWindowChromeChanged(_ notification: Notification) {
    guard let window = notification.object as? NSWindow,
          window.title == "Nauterm" else { return }
    let container = window.standardWindowButton(.closeButton)?.superview?.superview
    if notification.name == NSWindow.willExitFullScreenNotification {
      container?.isHidden = true
      return
    }
    positionMainWindowControls()
    if notification.name == NSWindow.didExitFullScreenNotification {
      container?.isHidden = false
    }
  }

  private func prepareNativeShutdown() {
    guard let frameworksPath = Bundle.main.privateFrameworksPath else {
      return
    }
    let libraryPath = "\(frameworksPath)/libnauterm_core.dylib"
    guard let handle = dlopen(libraryPath, RTLD_NOW | RTLD_LOCAL) else {
      return
    }
    guard let symbol = dlsym(handle, "nauterm_runtime_prepare_shutdown") else {
      return
    }
    let shutdown = unsafeBitCast(symbol, to: NautermRuntimePrepareShutdown.self)
    shutdown()
  }

  private static func monospaceFontFamilies() -> [String] {
    let manager = NSFontManager.shared
    return manager.availableFontFamilies
      .filter { family in
        guard let font = representativeFont(in: family, manager: manager) else {
          return false
        }
        return font.isFixedPitch ||
          font.fontDescriptor.symbolicTraits.contains(.monoSpace)
      }
      .sorted { left, right in
        left.localizedCaseInsensitiveCompare(right) == .orderedAscending
      }
  }

  private static func fontFamilies() -> [String] {
    return NSFontManager.shared.availableFontFamilies
      .sorted { left, right in
        left.localizedCaseInsensitiveCompare(right) == .orderedAscending
      }
  }

  private static func representativeFont(
    in family: String,
    manager: NSFontManager
  ) -> NSFont? {
    if let font = manager.font(
      withFamily: family,
      traits: [],
      weight: 5,
      size: 12
    ) {
      return font
    }
    guard let members = manager.availableMembers(ofFontFamily: family) else {
      return nil
    }
    for member in members {
      guard let postScriptName = member.first as? String else {
        continue
      }
      if let font = NSFont(name: postScriptName, size: 12) {
        return font
      }
    }
    return nil
  }

  private static func fileApplications(
    fileExtensions: [String]
  ) -> [[String: Any]] {
    var bundleIdentifiers = Set<String>()
    var defaultBundleIdentifiers = Set<String>()

    for pathExtension in fileExtensions {
      guard let fileType = UTType(
        tag: pathExtension,
        tagClass: .filenameExtension,
        conformingTo: nil
      ) else {
        continue
      }
      let contentType = fileType.identifier as CFString
      appendHandlers(for: contentType, to: &bundleIdentifiers)
      if let defaultHandler = LSCopyDefaultRoleHandlerForContentType(
        contentType,
        .all
      ) {
        defaultBundleIdentifiers.insert(
          defaultHandler.takeRetainedValue() as String
        )
      }
    }

    let ownBundleIdentifier = Bundle.main.bundleIdentifier
    return bundleIdentifiers.compactMap { bundleIdentifier in
      guard bundleIdentifier != ownBundleIdentifier,
            let applicationURL = NSWorkspace.shared.urlForApplication(
              withBundleIdentifier: bundleIdentifier
            )
      else {
        return nil
      }
      return fileApplication(
        at: applicationURL,
        bundleIdentifier: bundleIdentifier,
        isDefault: defaultBundleIdentifiers.contains(bundleIdentifier)
      )
    }.sorted { left, right in
      let leftDefault = left["isDefault"] as? Bool ?? false
      let rightDefault = right["isDefault"] as? Bool ?? false
      if leftDefault != rightDefault {
        return leftDefault
      }
      let leftName = left["name"] as? String ?? ""
      let rightName = right["name"] as? String ?? ""
      return leftName.localizedCaseInsensitiveCompare(rightName) == .orderedAscending
    }
  }

  private static func fileApplication(
    bundleIdentifier: String
  ) -> [String: Any]? {
    guard !bundleIdentifier.isEmpty,
          bundleIdentifier != Bundle.main.bundleIdentifier,
          let applicationURL = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: bundleIdentifier
          )
    else {
      return nil
    }
    return fileApplication(
      at: applicationURL,
      bundleIdentifier: bundleIdentifier,
      isDefault: false
    )
  }

  private static func chooseFileApplication(
    completion: @escaping ([String: Any]?) -> Void
  ) {
    let panel = NSOpenPanel()
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.allowedContentTypes = [.applicationBundle]

    let handleResponse: (NSApplication.ModalResponse) -> Void = { response in
      guard response == .OK,
            let applicationURL = panel.url,
            let bundleIdentifier = Bundle(url: applicationURL)?.bundleIdentifier
      else {
        completion(nil)
        return
      }
      completion(
        fileApplication(
          at: applicationURL,
          bundleIdentifier: bundleIdentifier,
          isDefault: false
        )
      )
    }
    if let window = NSApp.keyWindow {
      panel.beginSheetModal(for: window, completionHandler: handleResponse)
    } else {
      panel.begin(completionHandler: handleResponse)
    }
  }

  private static func openFile(
    path: String,
    bundleIdentifier: String?,
    result: @escaping FlutterResult
  ) {
    guard !path.isEmpty else {
      result(
        FlutterError(
          code: "invalid_path",
          message: "The file path is empty.",
          details: nil
        )
      )
      return
    }

    let fileURL = URL(fileURLWithPath: path)
    guard let bundleIdentifier else {
      if NSWorkspace.shared.open(fileURL) {
        result(nil)
      } else {
        result(
          FlutterError(
            code: "open_failed",
            message: "The system default application could not open the file.",
            details: path
          )
        )
      }
      return
    }

    guard let applicationURL = NSWorkspace.shared.urlForApplication(
      withBundleIdentifier: bundleIdentifier
    ) else {
      result(
        FlutterError(
          code: "application_not_found",
          message: "The selected application is no longer installed.",
          details: bundleIdentifier
        )
      )
      return
    }

    NSWorkspace.shared.open(
      [fileURL],
      withApplicationAt: applicationURL,
      configuration: NSWorkspace.OpenConfiguration()
    ) { _, error in
      if let error {
        result(
          FlutterError(
            code: "open_failed",
            message: error.localizedDescription,
            details: path
          )
        )
      } else {
        result(nil)
      }
    }
  }

  private static func fileApplication(
    at applicationURL: URL,
    bundleIdentifier: String,
    isDefault: Bool
  ) -> [String: Any] {
    let bundle = Bundle(url: applicationURL)
    let localizedFileName = FileManager.default.displayName(
      atPath: applicationURL.path
    )
    let localizedApplicationName = (localizedFileName as NSString)
      .deletingPathExtension
    let preferredDisplayName = localizedApplicationName.isEmpty
      ? nil
      : localizedApplicationName
    let displayName =
      preferredDisplayName
      ?? bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
      ?? bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String
      ?? applicationURL.deletingPathExtension().lastPathComponent
    var application: [String: Any] = [
      "name": displayName,
      "bundleIdentifier": bundleIdentifier,
      "path": applicationURL.path,
      "isDefault": isDefault,
    ]
    if let iconData = pngData(
      for: NSWorkspace.shared.icon(forFile: applicationURL.path),
      size: NSSize(width: 32, height: 32)
    ) {
      application["icon"] = FlutterStandardTypedData(bytes: iconData)
    }
    return application
  }

  private static func appendHandlers(
    for contentType: CFString,
    to bundleIdentifiers: inout Set<String>
  ) {
    guard let handlers = LSCopyAllRoleHandlersForContentType(
      contentType,
      .all
    )?.takeRetainedValue() as? [String] else {
      return
    }
    bundleIdentifiers.formUnion(handlers)
  }

  private static func pngData(for image: NSImage, size: NSSize) -> Data? {
    let rendered = NSImage(size: size)
    rendered.lockFocus()
    NSGraphicsContext.current?.imageInterpolation = .high
    image.draw(
      in: NSRect(origin: .zero, size: size),
      from: NSRect(origin: .zero, size: image.size),
      operation: .copy,
      fraction: 1
    )
    rendered.unlockFocus()
    guard let tiffData = rendered.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: tiffData)
    else {
      return nil
    }
    return bitmap.representation(using: .png, properties: [:])
  }
}
