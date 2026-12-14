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
        manager.applySettings(target: target, config: .default)
        XCTAssertEqual(BeaconPresenceManager(defaults: defaults, startScanning: false).target, target)

        manager.applySettings(target: nil, config: .default)
        XCTAssertNil(BeaconPresenceManager(defaults: defaults, startScanning: false).target)
    }

    func testSignalSettingsPersistAndSurviveRemovingTheBeacon() throws {
        let suite = "ClipTimer.BeaconSettingsTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let manager = BeaconPresenceManager(defaults: defaults, startScanning: false)
        let target = try XCTUnwrap(BeaconPresenceManager.BeaconKey(uuid: UUID().uuidString, major: "1", minor: "2"))
        let config = BeaconPresenceManager.Config(
            minValidRssiThreshold: -83, weakSeconds: 35, weakPrimeSeconds: 18, awayTimeout: 120, emaAlpha: 0.25
        )
        XCTAssertEqual(manager.config, .default)
        manager.applySettings(target: target, config: config)
        let reopened = BeaconPresenceManager(defaults: defaults, startScanning: false)
        XCTAssertEqual(reopened.config, config)
        XCTAssertEqual(reopened.target, target)

        reopened.applySettings(target: nil, config: reopened.config)
        let disabled = BeaconPresenceManager(defaults: defaults, startScanning: false)
        XCTAssertNil(disabled.target)
        XCTAssertEqual(disabled.config, config)
    }

    func testInvalidSignalSettingsAreRejectedInMemoryAndOnLoad() throws {
        let suite = "ClipTimer.BeaconSettingsTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let invalid = [
            BeaconPresenceManager.Config(minValidRssiThreshold: -121, weakSeconds: 30, weakPrimeSeconds: 20,
                                         awayTimeout: 90, emaAlpha: 0.3),
            .init(minValidRssiThreshold: -78, weakSeconds: 0, weakPrimeSeconds: 20, awayTimeout: 90, emaAlpha: 0.3),
            .init(minValidRssiThreshold: -78, weakSeconds: 30, weakPrimeSeconds: 20, awayTimeout: 90, emaAlpha: 1.1),
        ]
        let manager = BeaconPresenceManager(defaults: defaults, startScanning: false)
        for config in invalid {
            XCTAssertFalse(config.isValid)
            manager.applySettings(target: nil, config: config)
            XCTAssertEqual(manager.config, .default)
            defaults.set(try JSONEncoder().encode(config), forKey: "beacon.config")
            XCTAssertEqual(BeaconPresenceManager(defaults: defaults, startScanning: false).config, .default)
        }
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
