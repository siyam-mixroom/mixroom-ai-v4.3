import Flutter
import UIKit

final class EdgeDeferringFlutterViewController: FlutterViewController {
  // The engine can send the DAW request before its scene/controller appears.
  // Keep the requested policy independently of any controller's lifetime.
  static var defersSystemEdges = false

  override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
    UIDevice.current.userInterfaceIdiom == .pad ? .landscape : .portrait
  }

  override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation {
    UIDevice.current.userInterfaceIdiom == .pad ? .landscapeRight : .portrait
  }

  func refreshSystemGestureDeferral() {
    setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
    setNeedsUpdateOfHomeIndicatorAutoHidden()
  }

  override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge {
    Self.defersSystemEdges ? .all : []
  }

  override var prefersHomeIndicatorAutoHidden: Bool {
    Self.defersSystemEdges
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    refreshSystemGestureDeferral()
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    refreshSystemGestureDeferral()
  }

  #if DEBUG
  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    // UITouch timestamps mark physical contact. This measures time UIKit held
    // the touch before delivery, separately from Dart's hold timer and motion.
    if let firstTouch = touches.min(by: { $0.timestamp < $1.timestamp }) {
      let latencyMs = (ProcessInfo.processInfo.systemUptime - firstTouch.timestamp) * 1000
      if latencyMs > 50 {
        NSLog(
          "mixroom: native touch delivery delayed %.0fms; DAW edge priority=%@",
          latencyMs,
          Self.defersSystemEdges ? "enabled" : "disabled"
        )
      }
    }
    super.touchesBegan(touches, with: event)
  }
  #endif
}
