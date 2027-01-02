import Flutter
import XCTest
@testable import Runner

final class RunnerTests: XCTestCase {
  private func invoke(_ vault: SessionVault, _ method: String, _ value: Any? = nil) -> Any? {
    var replies: [Any?] = []
    vault.handle(FlutterMethodCall(methodName: method, arguments: value)) { replies.append($0) }
    XCTAssertEqual(replies.count, 1)
    return replies.first ?? nil
  }

  func testKeychainChannelContract() {
    let prefix = "top.syncwe.xingchen.test.\(UUID().uuidString)"
    let session = SessionVault(service: prefix + ".session")
    let bili = SessionVault(service: prefix + ".bili")
    defer {
      XCTAssertNil(invoke(session, "clear"))
      XCTAssertNil(invoke(bili, "clear"))
    }
    XCTAssertNil(invoke(session, "read"))
    XCTAssertNil(invoke(session, "write", "一"))
    XCTAssertNil(invoke(bili, "write", "二"))
    XCTAssertNil(invoke(session, "write", "三"))
    XCTAssertEqual(invoke(session, "read") as? String, "三")
    XCTAssertEqual((invoke(session, "write", 123) as? FlutterError)?.code, "SESSION_STORAGE")
    XCTAssertNil(invoke(session, "clear"))
    XCTAssertNil(invoke(session, "read"))
    XCTAssertEqual(invoke(bili, "read") as? String, "二")
  }
}
