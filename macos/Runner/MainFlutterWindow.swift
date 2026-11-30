import Cocoa
import FlutterMacOS
import QuartzCore
import AVFoundation
import juce_audio_engine

/// Optional system TTS for the DAW companion. No audio-engine routing or
/// recording session is changed. A pending Flutter call completes on finish,
/// replacement, cancellation or an unavailable voice.
// Flutter delivers method calls on the main thread. Delegate callbacks hop to
// main before accessing state, so this legacy Objective-C delegate is confined
// to that thread even though the protocol is declared Sendable by the SDK.
private final class MixroomPetSpeechBridge: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
  private let channel: FlutterMethodChannel
  private let synthesizer = AVSpeechSynthesizer()
  private var utterance: AVSpeechUtterance?
  private var pendingResult: FlutterResult?
  private var startWatchdog: DispatchWorkItem?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "mixroom/daw_pet_speech", binaryMessenger: messenger)
    super.init()
    synthesizer.delegate = self
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(false); return }
      switch call.method {
      case "speak":
        self.stop()
        guard let args = call.arguments as? [String: Any],
              let text = args["text"] as? String,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !AVSpeechSynthesisVoice.speechVoices().isEmpty else {
          result(false)
          return
        }
        let speech = AVSpeechUtterance(string: text)
        if let language = args["language"] as? String {
          speech.voice = AVSpeechSynthesisVoice(language: language)
        }
        speech.rate = AVSpeechUtteranceDefaultSpeechRate
        self.utterance = speech
        self.pendingResult = result
        let watchdog = DispatchWorkItem { [weak self, weak speech] in
          guard let self = self, let speech = speech,
                self.utterance === speech else { return }
          self.stop()
        }
        self.startWatchdog = watchdog
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: watchdog)
        self.synthesizer.speak(speech)
      case "stop":
        self.stop()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func finish(_ speech: AVSpeechUtterance, success: Bool) {
    guard utterance === speech else { return }
    startWatchdog?.cancel()
    startWatchdog = nil
    utterance = nil
    let result = pendingResult
    pendingResult = nil
    result?(success)
  }

  func stop() {
    startWatchdog?.cancel()
    startWatchdog = nil
    let result = pendingResult
    pendingResult = nil
    utterance = nil
    synthesizer.stopSpeaking(at: .immediate)
    result?(false)
  }

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                        didStart speech: AVSpeechUtterance) {
    DispatchQueue.main.async { [weak self] in
      guard self?.utterance === speech else { return }
      self?.startWatchdog?.cancel()
      self?.startWatchdog = nil
    }
  }

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                        didFinish speech: AVSpeechUtterance) {
    DispatchQueue.main.async { [weak self] in self?.finish(speech, success: true) }
  }

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                        didCancel speech: AVSpeechUtterance) {
    DispatchQueue.main.async { [weak self] in self?.finish(speech, success: false) }
  }

  deinit {
    startWatchdog?.cancel()
    synthesizer.stopSpeaking(at: .immediate)
    channel.setMethodCallHandler(nil)
  }
}

/// Flutter supplies top-left logical bounds for its toolbar hit targets.
struct MixroomTitleBarDragPolicy {
  static func allowsDrag(at point: NSPoint, height: CGFloat,
                         exclusions: [NSRect]) -> Bool {
    point.y >= 0 && point.y <= height &&
      !exclusions.contains { $0.insetBy(dx: -2, dy: -2).contains(point) }
  }
}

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

private final class MixroomFlutterViewController: FlutterViewController {
  override func viewDidLayout() {
    super.viewDidLayout()
    (view.window as? MainFlutterWindow)?.scheduleEditorWindowControlsLayout()
  }
}

class MainFlutterWindow: NSWindow {
  private var petSpeechBridge: MixroomPetSpeechBridge?
  private var editorWindowControlsChannel: FlutterMethodChannel?
  private var editorControlsCenterFromTop: CGFloat?
  private var editorControlsLeftInset: CGFloat = 12
  private var editorControlsVertical = false
  private var originalWindowButtonFrames: [(NSButton, NSRect)] = []
  private var originalTitlebarHeights: [(NSView, CGFloat)] = []
  private var windowControlsObservers: [NSObjectProtocol] = []
  private var layingOutWindowControls = false
  private var windowControlsLayoutScheduled = false
  private var enteringFullScreen = false
  private let finderDropChannelName = "mixroom/finder_drop"
  private let trackpadTouchesChannelName = "mixroom/trackpad_touches"
  private let titleBarDragRegionHeight: CGFloat = 34
  private var titleBarDragExclusions: [NSRect] = []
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
    let flutterViewController = MixroomFlutterViewController()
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
    // Automatic AppKit titlebar dragging is decided before sendEvent reaches
    // Flutter. Keep it disabled and explicitly start drags only in empty space.
    self.isMovable = false
    self.isMovableByWindowBackground = false
    self.styleMask.insert(.fullSizeContentView)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
    petSpeechBridge = MixroomPetSpeechBridge(
      messenger: flutterViewController.engine.binaryMessenger
    )
    bindEditorWindowControls(flutterViewController: flutterViewController)
    bindFinderDropChannelIfNeeded(flutterViewController: flutterViewController)
    bindTrackpadTouchesChannelIfNeeded(flutterViewController: flutterViewController)
    installFinderDropSurface(on: flutterViewController.view)
    installTrackpadTouchProbe(on: flutterViewController.view)
    bindDisplayRecoveryChannel(flutterViewController: flutterViewController)
    lastDisplayTopology = currentDisplayTopology()
    startDisplayRecoveryObservers()
  }

  private func bindEditorWindowControls(flutterViewController: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "mixroom/editor_window_controls",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterMethodNotImplemented)
        return
      }
      if call.method == "dragExclusions" {
        self.titleBarDragExclusions = (call.arguments as? [[String: NSNumber]] ?? [])
          .compactMap { item in
            guard let x = item["x"], let y = item["y"],
                  let width = item["width"], let height = item["height"],
                  [x, y, width, height].allSatisfy({ $0.doubleValue.isFinite }),
                  width.doubleValue > 0, height.doubleValue > 0 else { return nil }
            return NSRect(x: x.doubleValue, y: y.doubleValue,
                          width: width.doubleValue, height: height.doubleValue)
          }
        result(nil)
        return
      }
      guard call.method == "position" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let arguments = call.arguments as? [String: Any]
      let wasInEditor = self.editorControlsCenterFromTop != nil
      let wasVertical = self.editorControlsVertical
      self.editorControlsCenterFromTop = (arguments?["centerFromTop"] as? NSNumber)
        .map { CGFloat($0.doubleValue) }
      self.editorControlsLeftInset = CGFloat(
        (arguments?["leftInset"] as? NSNumber)?.doubleValue ?? 12
      )
      self.editorControlsVertical = arguments?["vertical"] as? Bool ?? false
      self.layoutEditorWindowControls()
      let isInEditor = self.editorControlsCenterFromTop != nil
      if wasInEditor != isInEditor ||
          (isInEditor && wasVertical != self.editorControlsVertical) {
        self.softenWindowControlsTransition(
          reduceMotion: arguments?["reduceMotion"] as? Bool ?? false
        )
      }
      result(self.enteringFullScreen || self.styleMask.contains(.fullScreen))
    }
    editorWindowControlsChannel = channel
    let center = NotificationCenter.default
    for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification,
                 NSWindow.didBecomeKeyNotification,
                 NSWindow.didEnterFullScreenNotification,
                 NSWindow.didExitFullScreenNotification] {
      windowControlsObservers.append(center.addObserver(
        forName: name, object: self, queue: .main
      ) { [weak self] notification in
        if notification.name == NSWindow.didExitFullScreenNotification {
          self?.enteringFullScreen = false
          self?.editorWindowControlsChannel?.invokeMethod("fullscreenChanged", arguments: false)
        } else if notification.name == NSWindow.didEnterFullScreenNotification {
          self?.editorWindowControlsChannel?.invokeMethod("fullscreenChanged", arguments: true)
        }
        self?.layoutEditorWindowControls()
        self?.scheduleEditorWindowControlsLayout()
      })
    }
    windowControlsObservers.append(center.addObserver(
      forName: NSWindow.willEnterFullScreenNotification, object: self, queue: .main
    ) { [weak self] _ in
      self?.enteringFullScreen = true
      self?.restoreWindowControls()
      self?.editorWindowControlsChannel?.invokeMethod("fullscreenChanged", arguments: true)
    })
    // AppKit can relayout titlebar buttons after resize/fullscreen notifications.
    // Observe that layout, then restore our position once it has settled. This
    // is event-driven; there is no timer or per-frame polling.
    for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
      guard let button = standardWindowButton(type) else { continue }
      button.postsFrameChangedNotifications = true
      windowControlsObservers.append(center.addObserver(
        forName: NSView.frameDidChangeNotification, object: button, queue: .main
      ) { [weak self] _ in
        guard let self = self, !self.layingOutWindowControls else { return }
        self.scheduleEditorWindowControlsLayout()
      })
    }
  }

  /// Set the final frames immediately, then settle their opacity briefly.
  /// Do not slide native hit targets through Flutter controls or delay layout.
  /// Repeated resize/layout notifications never restart this transition.
  private func softenWindowControlsTransition(reduceMotion: Bool) {
    guard !enteringFullScreen, !styleMask.contains(.fullScreen) else { return }
    let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
      .compactMap { standardWindowButton($0) }
    let shouldAnimate = !reduceMotion &&
      !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    for button in buttons { button.alphaValue = shouldAnimate ? 0.65 : 1 }
    guard shouldAnimate else { return }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.10
      context.timingFunction = CAMediaTimingFunction(name: .easeOut)
      for button in buttons { button.animator().alphaValue = 1 }
    }
  }

  fileprivate func scheduleEditorWindowControlsLayout() {
    guard editorControlsCenterFromTop != nil, !enteringFullScreen,
          !styleMask.contains(.fullScreen), !windowControlsLayoutScheduled else { return }
    windowControlsLayoutScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.windowControlsLayoutScheduled = false
      self.layoutEditorWindowControls()
    }
  }

  /// Move the real AppKit controls, keeping their native size, spacing and actions.
  /// Expand only their transparent host's hit-test area; Flutter retains its
  /// edge-to-edge content and no separate titlebar row is introduced.
  fileprivate func layoutEditorWindowControls() {
    guard !layingOutWindowControls else { return }
    guard let centerFromTop = editorControlsCenterFromTop else {
      restoreWindowControls()
      return
    }
    guard !enteringFullScreen, !styleMask.contains(.fullScreen),
          let flutterView = flutterViewController?.view,
          let close = standardWindowButton(.closeButton),
          let minimize = standardWindowButton(.miniaturizeButton),
          let zoom = standardWindowButton(.zoomButton),
          let host = close.superview else { return }
    layingOutWindowControls = true
    defer { layingOutWindowControls = false }
    let buttons = [close, minimize, zoom]
    if originalWindowButtonFrames.isEmpty {
      originalWindowButtonFrames = buttons.map { ($0, $0.frame) }
    }
    // AppKit's transparent titlebar container would otherwise clip the buttons
    // and their hit targets at their old (22px) titlebar bounds.
    let nativePitch = originalWindowButtonFrames[1].1.minX - originalWindowButtonFrames[0].1.minX
    let verticalHalfSpan = editorControlsVertical ? nativePitch : 0
    let requiredHeight = centerFromTop + verticalHalfSpan + close.frame.height / 2 + 6
    for view in [host, host.superview].compactMap({ $0 }) {
      guard view !== flutterView, view.frame.height < requiredHeight else { continue }
      if !originalTitlebarHeights.contains(where: { $0.0 === view }) {
        originalTitlebarHeights.append((view, view.frame.height))
      }
      var frame = view.frame
      let top = frame.maxY
      frame.size.height = requiredHeight
      if !(view.superview?.isFlipped ?? false) { frame.origin.y = top - requiredHeight }
      view.frame = frame
    }
    let topInFlutter = flutterView.isFlipped ? centerFromTop : flutterView.bounds.height - centerFromTop
    let point = host.convert(NSPoint(x: editorControlsLeftInset, y: topInFlutter), from: flutterView)
    let originalCloseX = originalWindowButtonFrames[0].1.minX
    for (index, entry) in originalWindowButtonFrames.enumerated() {
      let (button, originalFrame) = entry
      var frame = button.frame
      if editorControlsVertical {
        // Keep the original native sizes and center-to-center spacing, with
        // Close above Minimize above Zoom. Convert each center so both flipped
        // and non-flipped AppKit titlebar hosts use the correct direction.
        let buttonCenterFromTop = centerFromTop + CGFloat(index - 1) * nativePitch
        let y = flutterView.isFlipped ? buttonCenterFromTop : flutterView.bounds.height - buttonCenterFromTop
        let verticalPoint = host.convert(NSPoint(x: editorControlsLeftInset, y: y), from: flutterView)
        frame.origin.x = verticalPoint.x
        frame.origin.y = verticalPoint.y - frame.height / 2
      } else {
        frame.origin.x = point.x + originalFrame.minX - originalCloseX
        frame.origin.y = point.y - frame.height / 2
      }
      if button.frame != frame { button.frame = frame }
    }
  }

  private func restoreWindowControls() {
    guard !layingOutWindowControls, !originalWindowButtonFrames.isEmpty else { return }
    layingOutWindowControls = true
    defer { layingOutWindowControls = false }
    for (view, height) in originalTitlebarHeights.reversed() {
      var frame = view.frame
      let top = frame.maxY
      frame.size.height = height
      if !(view.superview?.isFlipped ?? false) { frame.origin.y = top - height }
      view.frame = frame
    }
    for (button, frame) in originalWindowButtonFrames { button.frame = frame }
    originalTitlebarHeights.removeAll()
    originalWindowButtonFrames.removeAll()
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
    for observer in windowControlsObservers { NotificationCenter.default.removeObserver(observer) }
  }

  override func sendEvent(_ event: NSEvent) {
    if event.type == .leftMouseDown && isInTitleBarDragRegion(event.locationInWindow) {
      if event.clickCount == 2 {
        self.performZoom(nil)
      } else {
        // AppKit owns the drag session (screen edges, Spaces and release), but
        // it can only start here, never from a Flutter control or its drag.
        self.performDrag(with: event)
      }
      return
    }
    super.sendEvent(event)
  }

  private func isInTitleBarDragRegion(_ location: NSPoint) -> Bool {
    guard let flutterView = flutterViewController?.view else { return false }
    let point = flutterView.convert(location, from: nil)
    let topPoint = NSPoint(x: point.x, y: flutterView.isFlipped
      ? point.y : flutterView.bounds.height - point.y)
    // Native window buttons retain their own click/double-click behavior.
    for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
      if let button = standardWindowButton(type),
         button.convert(button.bounds, to: flutterView).contains(point) { return false }
    }
    return MixroomTitleBarDragPolicy.allowsDrag(
      at: topPoint, height: titleBarDragRegionHeight, exclusions: titleBarDragExclusions
    )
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
      let looksLikeMidi = ext == "mid" || ext == "midi"
      if !exists && !looksLikeMixroom && !looksLikeAudio && !looksLikeMidi && !isDirectory.boolValue {
        return nil
      }

      let kind: String
      if looksLikeMixroom {
        kind = "mixroom"
      } else if exists && isDirectory.boolValue {
        kind = "folder"
      } else if looksLikeAudio {
        kind = "audio"
      } else if looksLikeMidi {
        kind = "midi"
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
