import HarnessKit
import SwiftUI

/// One computer's entry: its name, where its service answers and the service's token.
struct ComputerForm: View {
    var computers: Computers
    @State private var computer: Computer
    @State private var port: String

    init(computers: Computers, computer: Computer) {
        self.computers = computers
        _computer = State(initialValue: computer)
        _port = State(initialValue: String(computer.port))
    }

    private var known: Bool { computers.computer(computer.id) != nil }

    private var complete: Bool {
        !computer.host.trimmingCharacters(in: .whitespaces).isEmpty && !computer.token.isEmpty
            && (1...65535).contains(Int(port) ?? 0)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Name") {
                        TextField("Name", text: $computer.name).multilineTextAlignment(.trailing)
                    }
                }
                Section {
                    LabeledContent("Address") {
                        TextField("Address", text: $computer.host)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Port") {
                        TextField("Port", text: $port).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    }
                    Toggle("Encrypted with TLS", isOn: $computer.secure)
                } header: {
                    Text("Where its service answers")
                } footer: {
                    Text("A name or an IP address this iPhone reaches the computer at, or a whole address such as wss://name.example. The service listens on its own computer only, so this is the address of the route to it.")
                }
                Section {
                    LabeledContent("Token") {
                        // As a one-time code, or iOS takes the form for a sign-in and asks to
                        // save the token as a password.
                        SecureField("Token", text: $computer.token)
                            .textContentType(.oneTimeCode)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .multilineTextAlignment(.trailing)
                    }
                    PasteButton(payloadType: String.self) { texts in
                        Task { @MainActor in
                            computer.token = texts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        }
                    }
                } footer: {
                    Text("The line in the file named token, in the service's data folder on that computer.")
                }
                if known {
                    Section {
                        Button("Remove This Computer", role: .destructive) {
                            computers.remove(computer.id)
                            computers.sheet = nil
                        }
                    }
                }
            }
            .navigationTitle(known ? "Computer" : "Add a Computer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { computers.sheet = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!complete)
                }
            }
        }
    }

    private func save() {
        var saved = computer
        saved.port = Int(port) ?? Computer.defaultPort
        saved.take(address: computer.host)
        saved.name = saved.name.trimmingCharacters(in: .whitespaces)
        if saved.name.isEmpty { saved.name = saved.host }
        computers.save(saved)
        computers.sheet = nil
    }
}
