import Cocoa
import FlutterMacOS
import juce_audio_engine

private struct DisplayTopology: Equatable {
  var displayIDs: [CGDirectDisplayID]
  var frames: [NSRect]
  var backingScale: CGFloat
  var windowOnScreen: Bool
}

/// Transparent overlay that receives Finder file drags while letting normal
/// mouse/trackpad events pass through to Flutter (`hitTest` returns nil).
private final class FinderDropSurfaceView: NSView {
  weak var owner: MainFlutterWindow?

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layer?.backgroundColor = NSColor.clear.cgColor
    registerForDraggedTypes([.fileURL])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    // Pointer events pass through to Flutter. AppKit still queries this view
    // for drag destinations because it registered dragged types.
    return nil
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    owner?.handleDraggingEntered(sender) ?? []
  }

  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    owner?.handleDraggingUpdated(sender) ?? []
  }

  override func draggingExited(_ sender: NSDraggingInfo?) {
    owner?.handleDraggingExited(sender)
  }

  override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
    owner?.handlePrepareForDragOperation(sender) ?? false
  }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    owner?.handlePerformDragOperation(sender) ?? false
  }
}

/// Receives indirect trackpad touches without participating in mouse hit-testing.
private final class TrackpadTouchProbeView: NSView {
  var onTouchCountChanged: ((Int) -> Void)?

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    allowedTouchTypes = [.indirect]
    wantsRestingTouches = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    nil
  }

  override func touchesBegan(with event: NSEvent) {
    publishTouchCount(from: event)
  }

  override func touchesMoved(with event: NSEvent) {
    publishTouchCount(from: event)
  }

  override func touchesEnded(with event: NSEvent) {
    publishTouchCount(from: event)
  }

  override func touchesCancelled(with event: NSEvent) {
    onTouchCountChanged?(0)
  }

  private func publishTouchCount(from event: NSEvent) {
    onTouchCountChanged?(event.touches(matching: .touching, in: self).count)
  }
}

class MainFlutterWindow: NSWindow {
  private let finderDropChannelName = "mixroom/finder_drop"
  private let trackpadTouchesChannelName = "mixroom/trackpad_touches"
  private let titleBarDragRegionHeight: CGFloat = 34
  private weak var flutterViewController: FlutterViewController?
  private var finderDropChannel: FlutterMethodChannel?
  private var trackpadTouchesChannel: FlutterMethodChannel?
  private var trackpadTouchProbeView: TrackpadTouchProbeView?
  private var lastTrackpadTouchCount = 0
  private var pendingFinderDropPayloads: [[String: Any]] = []
  private var dropSurfaceView: FinderDropSurfaceView?
  private var cachedDragItems: [[String: Any]] = []
  private var lastDragUpdateUptime: TimeInterval = 0
  private let displayRecoveryChannelName = "mixroom/display_recovery"
  private var displayRecoveryChannel: FlutterMethodChannel?
  private var displayRecoveryGeneration = 0
  private var displayRecoveryAttempts = 0
  private var isApplyingDisplayRecovery = false
  private var displayLinkNeedsRebind = false
  private var didExitFullScreenForDisplayRecovery = false
  private var lastDisplayTopology: DisplayTopology?
  private let supportedAudioExtensions: Set<String> = [
    "wav",
    "wave",
    "aif",
    "aiff",
    "flac",
    "mp3",
    "m4a",
    "aac",
    "ogg",
    "opus"
  ]

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.flutterViewController = flutterViewController
    self.contentViewController = flutterViewController
    let minimumSize = NSSize(width: 1180, height: 720)
    self.minSize = minimumSize

    var frame = self.frame
    frame.size.width = max(frame.size.width, 1360)
    frame.size.height = max(frame.size.height, 820)
    self.setFrame(frame, display: true)
    self.center()
    self.title = ""
    self.titleVisibility = .hidden
    self.titlebarAppearsTransparent = true
    self.isMovableByWindowBackground = true
    self.styleMask.insert(.fullSizeContentView)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
    bindFinderDropChannelIfNeeded(flutterViewController: flutterViewController)
    bindTrackpadTouchesChannelIfNeeded(flutterViewController: flutterViewController)
    installFinderDropSurface(on: flutterViewController.view)
    installTrackpadTouchProbe(on: flutterViewController.view)
    bindDisplayRecoveryChannel(flutterViewController: flutterViewController)
    lastDisplayTopology = currentDisplayTopology()
    startDisplayRecoveryObservers()
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
  }

  override func sendEvent(_ event: NSEvent) {
    switch event.type {
    case .leftMouseDown:
      if event.clickCount == 2 && isInTitleBarDragRegion(event.locationInWindow) {
        self.performZoom(nil)
        return
      }

      sendMouseDownWithTitleBarDragRegion(event)
    case .rightMouseDown, .otherMouseDown:
      sendMouseDownWithTitleBarDragRegion(event)
    default:
      super.sendEvent(event)
    }
  }

  private func sendMouseDownWithTitleBarDragRegion(_ event: NSEvent) {
    let previousMovableByBackground = self.isMovableByWindowBackground
    self.isMovableByWindowBackground = isInTitleBarDragRegion(event.locationInWindow)
    super.sendEvent(event)
    self.isMovableByWindowBackground = previousMovableByBackground
  }

  private func isInTitleBarDragRegion(_ location: NSPoint) -> Bool {
    location.y >= max(0, self.frame.height - titleBarDragRegionHeight)
  }

  private func installFinderDropSurface(on flutterView: NSView) {
    dropSurfaceView?.removeFromSuperview()
    let surface = FinderDropSurfaceView(frame: flutterView.bounds)
    surface.autoresizingMask = [.width, .height]
    surface.owner = self
    flutterView.addSubview(surface, positioned: .above, relativeTo: nil)
    dropSurfaceView = surface
  }

  func handleDraggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    guard let items = buildFinderDropItems(from: sender.draggingPasteboard), !items.isEmpty else {
      cachedDragItems = []
      return []
    }
    cachedDragItems = items
    if let payload = buildFinderDragPayload(items: items, sender: sender) {
      invokeFinderMethod("finderDragEntered", arguments: payload)
    }
    return .copy
  }

  func handleDraggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    let items: [[String: Any]]
    if !cachedDragItems.isEmpty {
      items = cachedDragItems
    } else if let built = buildFinderDropItems(from: sender.draggingPasteboard), !built.isEmpty {
      cachedDragItems = built
      items = built
    } else {
      return []
    }

    // Throttle Flutter updates so we don't flood the platform channel.
    let now = ProcessInfo.processInfo.systemUptime
    if now - lastDragUpdateUptime >= 0.016 {
      lastDragUpdateUptime = now
      if let payload = buildFinderDragPayload(items: items, sender: sender) {
        invokeFinderMethod("finderDragUpdated", arguments: payload)
      }
    }
    return .copy
  }

  func handleDraggingExited(_ sender: NSDraggingInfo?) {
    cachedDragItems = []
    lastDragUpdateUptime = 0
    invokeFinderMethod(
      "finderDragExited",
      arguments: [
        "source": "finder"
      ]
    )
  }

  func handlePrepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
    if !cachedDragItems.isEmpty {
      return true
    }
    return !(buildFinderDropItems(from: sender.draggingPasteboard)?.isEmpty ?? true)
  }

  func handlePerformDragOperation(_ sender: NSDraggingInfo) -> Bool {
    let items: [[String: Any]]
    if !cachedDragItems.isEmpty {
      items = cachedDragItems
    } else if let built = buildFinderDropItems(from: sender.draggingPasteboard), !built.isEmpty {
      items = built
    } else {
      return false
    }
    guard let payload = buildFinderDragPayload(items: items, sender: sender) else {
      return false
    }
    cachedDragItems = []
    lastDragUpdateUptime = 0
    deliverFinderDropPayload(payload)
    return true
  }

  private func bindTrackpadTouchesChannelIfNeeded(
    flutterViewController: FlutterViewController
  ) {
    if trackpadTouchesChannel != nil {
      return
    }
    let channel = FlutterMethodChannel(
      name: trackpadTouchesChannelName,
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterMethodNotImplemented)
        return
      }
      if call.method == "getTouchCount" {
        result(self.lastTrackpadTouchCount)
        return
      }
      result(FlutterMethodNotImplemented)
    }
    trackpadTouchesChannel = channel
  }

  /// Trackpad finger count for 3-finger marquee, without intercepting mouse events.
  private func installTrackpadTouchProbe(on flutterView: NSView) {
    trackpadTouchProbeView?.removeFromSuperview()
    let probe = TrackpadTouchProbeView(frame: flutterView.bounds)
    probe.autoresizingMask = [.width, .height]
    probe.onTouchCountChanged = { [weak self] count in
      guard let self = self, count != self.lastTrackpadTouchCount else { return }
      self.lastTrackpadTouchCount = count
      self.trackpadTouchesChannel?.invokeMethod("touchCountChanged", arguments: count)
    }
    flutterView.addSubview(probe, positioned: .below, relativeTo: dropSurfaceView)
    trackpadTouchProbeView = probe
  }

  private func bindFinderDropChannelIfNeeded(flutterViewController: FlutterViewController) {
    if finderDropChannel != nil {
      return
    }
    let channel = FlutterMethodChannel(
      name: finderDropChannelName,
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      if call.method == "getPendingFinderDrops" {
        result(self.pendingFinderDropPayloads)
        self.pendingFinderDropPayloads.removeAll()
        return
      }
      result(FlutterMethodNotImplemented)
    }
    finderDropChannel = channel
  }

  private func buildFinderDragPayload(
    items: [[String: Any]],
    sender: NSDraggingInfo
  ) -> [String: Any]? {
    if items.isEmpty {
      return nil
    }
    var payload: [String: Any] = [
      "source": "finder",
      "items": items
    ]
    if let location = flutterLocation(from: sender) {
      payload["location"] = location
    }
    return payload
  }

  private func flutterLocation(from sender: NSDraggingInfo) -> [String: Double]? {
    guard let view = flutterViewController?.view else {
      return nil
    }
    let locationInView = view.convert(sender.draggingLocation, from: nil)
    // Flutter's macOS view is flipped on current embeddings, while AppKit's
    // traditional views are not. Convert only when necessary so Finder drops
    // retain the cursor's actual row instead of vertically mirroring it.
    let flutterY = view.isFlipped
      ? locationInView.y
      : view.bounds.height - locationInView.y
    return [
      "x": Double(locationInView.x),
      "y": Double(flutterY)
    ]
  }

  private func buildFinderDropItems(from pasteboard: NSPasteboard) -> [[String: Any]]? {
    let options: [NSPasteboard.ReadingOptionKey: Any] = [
      .urlReadingFileURLsOnly: true
    ]
    guard let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] else {
      return nil
    }

    return urls.compactMap { url in
      if url.isFileURL {
        _ = url.startAccessingSecurityScopedResource()
      }
      let resolved = url.standardizedFileURL
      let path = resolved.path.trimmingCharacters(in: .whitespacesAndNewlines)
      if path.isEmpty {
        return nil
      }

      var isDirectory: ObjCBool = false
      let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
      // During drag, some providers briefly omit filesystem presence; still
      // accept known audio / project extensions so the cursor stays as copy.
      let ext = resolved.pathExtension.lowercased()
      let looksLikeMixroom = path.lowercased().hasSuffix(".mixroom")
      let looksLikeAudio = supportedAudioExtensions.contains(ext)
      if !exists && !looksLikeMixroom && !looksLikeAudio && !isDirectory.boolValue {
        return nil
      }

      let kind: String
      if looksLikeMixroom {
        kind = "mixroom"
      } else if exists && isDirectory.boolValue {
        kind = "folder"
      } else if looksLikeAudio {
        kind = "audio"
      } else {
        return nil
      }

      return [
        "path": path,
        "kind": kind,
        "isDirectory": exists && isDirectory.boolValue
      ]
    }
  }

  private func deliverFinderDropPayload(_ payload: [String: Any]) {
    if let finderDropChannel = finderDropChannel {
      finderDropChannel.invokeMethod("deliverFinderDrop", arguments: payload)
    } else {
      pendingFinderDropPayloads.append(payload)
    }
  }

  private func invokeFinderMethod(_ method: String, arguments: [String: Any]) {
    finderDropChannel?.invokeMethod(method, arguments: arguments)
  }

  private func bindDisplayRecoveryChannel(flutterViewController: FlutterViewController) {
    if displayRecoveryChannel != nil {
      return
    }
    displayRecoveryChannel = FlutterMethodChannel(
      name: displayRecoveryChannelName,
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
  }

  private func startDisplayRecoveryObservers() {
    let center = NotificationCenter.default
    center.removeObserver(
      self,
      name: NSApplication.didChangeScreenParametersNotification,
      object: nil
    )
    center.removeObserver(
      self,
      name: NSWindow.didChangeScreenNotification,
      object: self
    )
    center.removeObserver(
      self,
      name: NSWindow.didChangeBackingPropertiesNotification,
      object: self
    )
    center.addObserver(
      self,
      selector: #selector(handleDisplayConfigurationChanged(_:)),
      name: NSApplication.didChangeScreenParametersNotification,
      object: nil
    )
    center.addObserver(
      self,
      selector: #selector(handleDisplayConfigurationChanged(_:)),
      name: NSWindow.didChangeScreenNotification,
      object: self
    )
    center.addObserver(
      self,
      selector: #selector(handleDisplayConfigurationChanged(_:)),
      name: NSWindow.didChangeBackingPropertiesNotification,
      object: self
    )
  }

  @objc private func handleDisplayConfigurationChanged(_ notification: Notification) {
    if isApplyingDisplayRecovery {
      return
    }
    scheduleDisplayRecovery()
  }

  /// Wait until AppKit has finished moving the window, then paint again.
  /// Unplugging a display can deliver `didChangeScreen` while `window.screen`
  /// is still nil. Flutter unregisters its display link in that moment and
  /// does not present another frame until a later screen notification arrives
  /// with a real screen. The view controller created in `awakeFromNib` stays
  /// in place; this path never builds a new FlutterEngine.
  private func scheduleDisplayRecovery(after delay: TimeInterval = 0.08, resetAttempts: Bool = true) {
    if resetAttempts {
      displayRecoveryAttempts = 0
    }
    displayRecoveryGeneration += 1
    let generation = displayRecoveryGeneration
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
      guard let self = self, generation == self.displayRecoveryGeneration else { return }
      self.recoverFromDisplayChange()
    }
  }

  private func recoverFromDisplayChange() {
    if NSScreen.screens.isEmpty {
      displayLinkNeedsRebind = true
      retryDisplayRecoveryOrGiveUp(reason: "no screens")
      return
    }

    let offscreen = !frameIntersectsVisibleScreen(frame)
    // Fullscreen on the display that left can keep styleMask.fullScreen after
    // the screen is already gone. clamp cannot move the window in that state,
    // so do not rebind or log success until AppKit has actually left fullscreen.
    if offscreen && styleMask.contains(.fullScreen) && !isMiniaturized {
      displayLinkNeedsRebind = true
      if !didExitFullScreenForDisplayRecovery {
        didExitFullScreenForDisplayRecovery = true
        isApplyingDisplayRecovery = true
        toggleFullScreen(nil)
        isApplyingDisplayRecovery = false
      }
      retryDisplayRecoveryOrGiveUp(reason: "fullscreen window is offscreen")
      return
    }

    if offscreen {
      isApplyingDisplayRecovery = true
      clampOntoVisibleScreenIfNeeded()
      isApplyingDisplayRecovery = false
    }

    // Do not tell Flutter the screen changed until AppKit has attached this
    // window to a live display. A notification while `screen` is nil makes
    // Flutter drop the display link and keep the last blank frame.
    if screen == nil {
      displayLinkNeedsRebind = true
      retryDisplayRecoveryOrGiveUp(reason: "window.screen is nil")
      return
    }

    let topology = currentDisplayTopology()
    if lastDisplayTopology == topology && !offscreen && !displayLinkNeedsRebind {
      displayRecoveryAttempts = 0
      return
    }

    isApplyingDisplayRecovery = true
    defer { isApplyingDisplayRecovery = false }

    rebindFlutterDisplayLink()
    refreshFlutterSurface()
    JuceAudioEnginePluginSwift.repositionOffscreenHostedPluginWindows()
    requestDesktopDisplayRecoveryFrame()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
      self?.requestDesktopDisplayRecoveryFrame()
    }
    lastDisplayTopology = currentDisplayTopology()
    displayLinkNeedsRebind = false
    didExitFullScreenForDisplayRecovery = false
    displayRecoveryAttempts = 0
    NSLog("Mixroom display recovery: rebound Flutter surface")
  }

  private func retryDisplayRecoveryOrGiveUp(reason: String) {
    if displayRecoveryAttempts < 12 {
      displayRecoveryAttempts += 1
      scheduleDisplayRecovery(after: 0.1, resetAttempts: false)
      return
    }
    // Allow the next display change to try leaving fullscreen again.
    didExitFullScreenForDisplayRecovery = false
    NSLog("Mixroom display recovery: gave up (\(reason))")
  }

  private func currentDisplayTopology() -> DisplayTopology {
    let screens = NSScreen.screens
    return DisplayTopology(
      displayIDs: screens.map { displayID(for: $0) },
      frames: screens.map { $0.frame },
      backingScale: backingScaleFactor,
      windowOnScreen: frameIntersectsVisibleScreen(frame)
    )
  }

  private func displayID(for screen: NSScreen) -> CGDirectDisplayID {
    let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
    return number?.uint32Value ?? 0
  }

  private func frameIntersectsVisibleScreen(_ rect: NSRect) -> Bool {
    for screen in NSScreen.screens {
      let intersection = rect.intersection(screen.visibleFrame)
      if !intersection.isNull && intersection.width > 1 && intersection.height > 1 {
        return true
      }
    }
    return false
  }

  private func clampOntoVisibleScreenIfNeeded() {
    if styleMask.contains(.fullScreen) || isMiniaturized {
      return
    }
    if frameIntersectsVisibleScreen(frame) {
      return
    }
    guard let target = NSScreen.main ?? NSScreen.screens.first else { return }
    let visible = target.visibleFrame
    guard visible.width > 1, visible.height > 1 else { return }

    var next = frame
    if next.width > visible.width {
      next.size.width = visible.width
    }
    if next.height > visible.height {
      next.size.height = visible.height
    }
    let minimumWidth = min(minSize.width, visible.width)
    let minimumHeight = min(minSize.height, visible.height)
    next.size.width = min(max(next.size.width, minimumWidth), visible.width)
    next.size.height = min(max(next.size.height, minimumHeight), visible.height)
    next.origin.x = visible.midX - next.width / 2
    next.origin.y = visible.midY - next.height / 2
    if next.origin.x < visible.minX {
      next.origin.x = visible.minX
    }
    if next.origin.y < visible.minY {
      next.origin.y = visible.minY
    }
    setFrame(next, display: true)
  }

  private func rebindFlutterDisplayLink() {
    guard screen != nil else { return }
    NotificationCenter.default.post(
      name: NSWindow.didChangeScreenNotification,
      object: self
    )
  }

  private func refreshFlutterSurface() {
    guard let root = contentViewController?.view else { return }
    root.needsLayout = true
    root.layoutSubtreeIfNeeded()
    guard let flutterView = flutterMetalView(in: root) else { return }
    flutterView.viewDidChangeBackingProperties()
    flutterView.needsLayout = true
    flutterView.needsDisplay = true
    flutterView.layer?.setNeedsDisplay()
  }

  private func flutterMetalView(in view: NSView) -> NSView? {
    let name = view.className
    if name == "FlutterView" || name.hasSuffix(".FlutterView") {
      return view
    }
    for subview in view.subviews {
      if let match = flutterMetalView(in: subview) {
        return match
      }
    }
    return nil
  }

  private func requestDesktopDisplayRecoveryFrame() {
    displayRecoveryChannel?.invokeMethod("requestFrame", arguments: nil)
  }
}
