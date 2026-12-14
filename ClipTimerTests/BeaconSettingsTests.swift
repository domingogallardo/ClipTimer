import XCTest
@testable import ClipTimer

final class BeaconSettingsTests: XCTestCase {
    func testBeaconStartsUnconfiguredAndPersistsOnlyLocalPreferences() throws {
        let suite = "ClipTimer.BeaconSettingsTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let manager = BeaconPresenceManager(defaults: defaults, startScanning: false)
        XCTAssertNil(manager.target)
        let target = try XCTUnwrap(BeaconPresenceManager.BeaconKey(uuid: UUID().uuidString, major: "1", minor: "2"))
        manager.setTarget(target)
        XCTAssertEqual(BeaconPresenceManager(defaults: defaults, startScanning: false).target, target)

        manager.setTarget(nil)
        XCTAssertNil(BeaconPresenceManager(defaults: defaults, startScanning: false).target)
    }

    func testBeaconIdentifierValidation() {
        let uuid = UUID()
        let valid = BeaconPresenceManager.BeaconKey(uuid: " \(uuid.uuidString.lowercased()) ", major: "0", minor: "65535")
        XCTAssertEqual(valid?.uuid, uuid)
        XCTAssertEqual(valid?.major, 0)
        XCTAssertEqual(valid?.minor, 65535)
        XCTAssertNil(BeaconPresenceManager.BeaconKey(uuid: "invalid", major: "0", minor: "1"))
        XCTAssertNil(BeaconPresenceManager.BeaconKey(uuid: uuid.uuidString, major: "-1", minor: "1"))
        XCTAssertNil(BeaconPresenceManager.BeaconKey(uuid: uuid.uuidString, major: "1", minor: "65536"))
    }
}
