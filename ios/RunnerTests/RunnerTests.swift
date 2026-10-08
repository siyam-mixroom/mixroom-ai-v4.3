import Flutter
import UIKit
import XCTest
@testable import Runner

@MainActor
class RunnerTests: XCTestCase {

  private func flutterController() throws -> EdgeDeferringFlutterViewController {
    let controller = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
      .compactMap { $0.rootViewController as? EdgeDeferringFlutterViewController }
      .first
    return try XCTUnwrap(controller, "The storyboard must use the edge-deferring controller")
  }

  func testImplicitEngineRegistersAppChannels() throws {
    let controller = try flutterController()
    XCTAssertTrue(controller.engine.hasPlugin("mixroom_app_delegate_channels"),
                  "App channels must be registered during implicit engine startup")
  }

  func testEditorGesturePriorityCanBeEnabledAndRestored() throws {
    let controller = try flutterController()
    let original = EdgeDeferringFlutterViewController.defersSystemEdges
    defer {
      EdgeDeferringFlutterViewController.defersSystemEdges = original
      controller.refreshSystemGestureDeferral()
    }

    for _ in 0..<3 {
      EdgeDeferringFlutterViewController.defersSystemEdges = true
      controller.refreshSystemGestureDeferral()
      XCTAssertEqual(controller.preferredScreenEdgesDeferringSystemGestures, .all)
      XCTAssertTrue(controller.prefersHomeIndicatorAutoHidden)

      EdgeDeferringFlutterViewController.defersSystemEdges = false
      controller.refreshSystemGestureDeferral()
      XCTAssertEqual(controller.preferredScreenEdgesDeferringSystemGestures, [])
      XCTAssertFalse(controller.prefersHomeIndicatorAutoHidden)
    }
  }

}
