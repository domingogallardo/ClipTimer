import SwiftUI

struct BeaconSettings: View {
    @ObservedObject var manager: BeaconPresenceManager
    @State private var uuid = ""
    @State private var major = ""
    @State private var minor = ""

    private var target: BeaconPresenceManager.BeaconKey? {
        .init(uuid: uuid, major: major, minor: minor)
    }

    var body: some View {
        Form {
            Section("iBeacon identifier") {
                TextField("UUID", text: $uuid)
                TextField("Major", text: $major)
                TextField("Minor", text: $minor)
                HStack {
                    Button("Apply", action: apply)
                        .disabled(target == nil || target == manager.target)
                    if manager.target != nil {
                        Button("Remove beacon") {
                            manager.setTarget(nil)
                            loadFields()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .onAppear(perform: loadFields)
        .onSubmit(apply)
    }

    private func apply() {
        guard let target else { return }
        manager.setTarget(target)
        loadFields()
    }

    private func loadFields() {
        uuid = manager.target?.uuid.uuidString ?? ""
        major = manager.target.map { String($0.major) } ?? ""
        minor = manager.target.map { String($0.minor) } ?? ""
    }
}
