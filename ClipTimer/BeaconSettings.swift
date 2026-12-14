import SwiftUI

struct BeaconSettings: View {
    @ObservedObject var manager: BeaconPresenceManager
    @State private var uuid = ""
    @State private var major = ""
    @State private var minor = ""
    @State private var threshold = ""
    @State private var weakDelay = ""
    @State private var weakBeforeTimeout = ""
    @State private var timeout = ""
    @State private var alpha = ""

    private var target: BeaconPresenceManager.BeaconKey? {
        .init(uuid: uuid, major: major, minor: minor)
    }

    private var hasIdentifierInput: Bool {
        [uuid, major, minor].contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private var isIdentifierValid: Bool {
        target != nil || (!hasIdentifierInput && manager.target == nil)
    }

    private var config: BeaconPresenceManager.Config? {
        guard let threshold = Int(threshold.trimmingCharacters(in: .whitespacesAndNewlines)),
              let weakDelay = decimal(weakDelay), let weakBeforeTimeout = decimal(weakBeforeTimeout),
              let timeout = decimal(timeout), let alpha = decimal(alpha) else { return nil }

        let config = BeaconPresenceManager.Config(
            minValidRssiThreshold: threshold,
            weakSeconds: weakDelay,
            weakPrimeSeconds: weakBeforeTimeout,
            awayTimeout: timeout,
            emaAlpha: alpha
        )
        return config.isValid ? config : nil
    }

    var body: some View {
        Form {
            Section("iBeacon identifier") {
                TextField("UUID", text: $uuid)
                TextField("Major", text: $major)
                TextField("Minor", text: $minor)
                if !isIdentifierValid {
                    Text("Enter a valid UUID and major and minor values from 0 to 65535.")
                        .foregroundStyle(.secondary)
                }
                if manager.target != nil {
                    Button("Remove beacon") {
                        manager.applySettings(target: nil, config: manager.config)
                        loadIdentifier()
                    }
                }
            }

            Section("Signal and detection") {
                TextField("RSSI threshold (dBm)", text: $threshold)
                TextField("Weak signal delay (s)", text: $weakDelay)
                TextField("Weak signal before timeout (s)", text: $weakBeforeTimeout)
                TextField("Signal timeout (s)", text: $timeout)
                TextField("RSSI smoothing (EMA α)", text: $alpha)
                if config == nil {
                    Text("Use an RSSI from −120 to −1, positive times, and an alpha greater than 0 and at most 1.")
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Button("Restore defaults") { loadConfig(.default) }
                Spacer()
                Button("Apply", action: apply)
                    .disabled(config == nil || !isIdentifierValid
                              || (target == manager.target && config == manager.config))
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 480)
        .onAppear {
            loadIdentifier()
            loadConfig(manager.config)
        }
        .onSubmit(apply)
    }

    private func apply() {
        guard let config, isIdentifierValid else { return }
        manager.applySettings(target: target, config: config)
        loadIdentifier()
        loadConfig(manager.config)
    }

    private func loadIdentifier() {
        uuid = manager.target?.uuid.uuidString ?? ""
        major = manager.target.map { String($0.major) } ?? ""
        minor = manager.target.map { String($0.minor) } ?? ""
    }

    private func loadConfig(_ config: BeaconPresenceManager.Config) {
        threshold = String(config.minValidRssiThreshold)
        weakDelay = decimalText(config.weakSeconds)
        weakBeforeTimeout = decimalText(config.weakPrimeSeconds)
        timeout = decimalText(config.awayTimeout)
        alpha = decimalText(config.emaAlpha)
    }

    private func decimalText(_ value: Double) -> String {
        let text = String(value)
        let number = text.hasSuffix(".0") ? String(text.dropLast(2)) : text
        return number.replacingOccurrences(of: ".", with: Locale.current.decimalSeparator ?? ".")
    }

    private func decimal(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "."))
    }
}
