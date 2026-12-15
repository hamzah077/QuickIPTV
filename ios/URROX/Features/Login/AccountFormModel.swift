import SwiftUI
import Observation

/// Sign-in / edit-account logic (server short codes, multi-address failover, pasted subscription links,
/// restoring a backup from the login screen). Kept out of the view so the screen only renders state.
@MainActor @Observable
final class AccountFormModel {
    var name = ""
    var username = ""
    var password = ""
    var server = ""
    private(set) var busy = false
    var error: String?
    /// Backup picked on the login screen, waiting for the user to confirm.
    var picked: HistoryBackup?
    @ObservationIgnored private var pendingBackup: HistoryBackup?
    let editing: Account?

    init(editing: Account? = nil) {
        self.editing = editing
        if let a = editing {
            name = a.name; username = a.username; password = a.password
            server = ([a.server] + (a.alts ?? [])).first ?? a.server
        }
    }

    var canSubmit: Bool { !busy && !username.trimmed.isEmpty && !password.isEmpty && !server.trimmed.isEmpty }

    /// Accepts a full subscription link (get.php?username=…&password=…) pasted into the server field.
    private func splitLink() {
        guard let c = URLComponents(string: server.trimmed), let q = c.queryItems,
              let u = q.first(where: { $0.name == "username" })?.value,
              let p = q.first(where: { $0.name == "password" })?.value else { return }
        username = u; password = p
        server = "\(c.scheme ?? "http")://\(c.host ?? "")" + (c.port.map { ":\($0)" } ?? "")
    }

    /// Returns true when the account was saved (caller dismisses an edit sheet).
    @discardableResult
    func submit(model: AppModel) async -> Bool {
        splitLink()
        guard !username.trimmed.isEmpty, !password.isEmpty, !server.trimmed.isEmpty else {
            error = String(localized: "Fill in all fields."); return false
        }
        let list = ServerCodes.resolve(server.trimmed)
        guard let first = list.first else {
            error = String(localized: "Unknown code. Enter a server address or a valid code."); return false
        }
        busy = true; error = nil
        defer { busy = false }
        let a = Account(id: editing?.id ?? UUID().uuidString,
                        name: name.trimmed.isEmpty ? username.trimmed : name.trimmed,
                        server: first, username: username.trimmed, password: password,
                        alts: list.count > 1 ? Array(list.dropFirst()) : nil)
        do {
            if editing != nil { try await model.updateAccount(a) } else { try await model.addAccount(a) }
            if let b = pendingBackup { _ = model.applyBackup(b); pendingBackup = nil }
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func importBackup(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        guard let d = AppModel.readPicked(url), let b = AppModel.readHistoryBackup(d) else {
            error = String(localized: "This file isn't a URROX backup."); return
        }
        error = nil
        picked = b
    }

    /// Fills the form from the confirmed backup; signs in right away when it contains the password.
    func usePicked(model: AppModel) async -> Bool {
        guard let b = picked else { return false }
        picked = nil
        pendingBackup = b
        if let u = b.username { username = u }
        if let s = b.server { server = s }
        if !b.account.isEmpty { name = b.account }
        if let p = b.password, !p.isEmpty { password = p; return await submit(model: model) }
        return false
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
