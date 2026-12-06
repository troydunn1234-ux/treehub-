// Settings → Oura. Paste the Oura app's Client ID and Secret once, then sign in.
// The keys stay in this iPhone's Keychain.

import SwiftUI

struct OuraConnectView: View {
    @State private var clientID = ""
    @State private var clientSecret = ""
    @State private var connected = OuraAuth.shared.isConnected
    @State private var hasKeys = OuraAuth.shared.credentials != nil
    @State private var busy = false
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTag("Oura")
            HStack(spacing: 10) {
                Image(systemName: connected ? "checkmark.circle.fill" : "circle.dashed")
                    .foregroundStyle(connected ? Lab.accent : Lab.dim)
                Text(connected ? "Connected" : (hasKeys ? "Keys saved. Not signed in yet." : "Not connected"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
            }

            if !hasKeys {
                TextField("Client ID", text: $clientID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                SecureField("Client secret", text: $clientSecret)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                Button("Save keys") { saveKeys() }
                    .disabled(clientID.trimmingCharacters(in: .whitespaces).isEmpty
                              || clientSecret.trimmingCharacters(in: .whitespaces).isEmpty)
            } else if !connected {
                Button { Task { await signIn() } } label: {
                    Label(busy ? "Signing in…" : "Sign in with Oura", systemImage: "link")
                }
                .disabled(busy)
                Button("Forget keys", role: .destructive) { forgetKeys() }
                    .font(.footnote)
            } else {
                Button("Disconnect Oura", role: .destructive) { disconnect() }
            }

            if !message.isEmpty {
                Text(message).font(.footnote).foregroundStyle(Lab.dim).fixedSize(horizontal: false, vertical: true)
            }
            Text("Readiness, sleep score, HRV and resting heart rate come from your Oura ring. The keys stay on this iPhone.")
                .font(.footnote).foregroundStyle(Lab.dim)
        }
    }

    private func saveKeys() {
        OuraAuth.shared.pastedClientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        OuraAuth.shared.pastedClientSecret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        clientSecret = ""
        hasKeys = OuraAuth.shared.credentials != nil
        message = hasKeys ? "Keys saved. Now sign in with Oura." : "Those keys didn't save. Try again."
    }

    private func signIn() async {
        busy = true
        defer { busy = false }
        do {
            try await OuraAuth.shared.connect()
            connected = true
            message = "Connected to Oura."
            await OuraStore.shared.refresh()
        } catch {
            message = error.localizedDescription
        }
    }

    private func disconnect() {
        OuraAuth.shared.disconnect()
        OuraStore.shared.clear()
        connected = false
        message = "Disconnected. Your keys are still saved."
    }

    private func forgetKeys() {
        OuraAuth.shared.disconnect()
        OuraAuth.shared.pastedClientID = nil
        OuraAuth.shared.pastedClientSecret = nil
        hasKeys = false
        connected = false
        message = "Keys removed from this iPhone."
    }
}
