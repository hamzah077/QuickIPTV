import SwiftUI

/// Bell toggle for an upcoming programme: notification two minutes before it starts (same as Android).
struct ReminderButton: View {
    let channel: Channel
    let program: EpgItem
    var compact = true
    @State private var denied = false
    @Environment(\.openURL) private var openURL
    private let reminders = LiveReminders.shared

    var body: some View {
        let on = reminders.has(channel, program)
        Button {
            Task { if await reminders.toggle(channel, program) == nil { denied = true } }
        } label: {
            if compact {
                Image(systemName: on ? "bell.fill" : "bell")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(on ? Palette.brand : .secondary)
                    .frame(width: 44, height: 44)
                    .contentTransition(.symbolEffect(.replace))
            } else {
                Label(on ? LocalizedStringKey("Reminder Set") : LocalizedStringKey("Remind Me"), systemImage: on ? "bell.fill" : "bell")
                    .frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.success, trigger: on)
        .accessibilityLabel(on ? Text("Reminder Set") : Text("Remind Me"))
        .alert("Notifications Are Off", isPresented: $denied) {
            Button("Open Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Turn on notifications for URROX in Settings to get reminders.")
        }
    }
}
