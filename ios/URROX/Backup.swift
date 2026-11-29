import SwiftUI
import UniformTypeIdentifiers

// MARK: - الإعدادات ← النسخة الاحتياطية (سجل المشاهدة)
// تصدير: ملف بقائمة المشاركة ← تختار Drive (أو الملفات، أو أي مكان)
// استيراد: تختار الملف من Drive عن طريق تطبيق الملفات ← يندمج مع سجلك (ما ينحذف شي)

struct BackupView: View {
    @Environment(AppModel.self) private var model
    @State private var exportURL: URL?
    @State private var importing = false
    @State private var pending: HistoryBackup?
    @State private var message: String?

    var body: some View {
        List {
            SwiftUI.Section {
                LabeledContent("سجل المشاهدة", value: String(localized: "\(model.history.count) عنصر"))
            }
            SwiftUI.Section {
                if let u = exportURL {
                    ShareLink(item: u) {
                        Label("تصدير ملف النسخة…", systemImage: "square.and.arrow.up")
                    }
                } else {
                    Label("تصدير ملف النسخة…", systemImage: "square.and.arrow.up").foregroundStyle(Theme.muted)
                }
                Button { importing = true } label: {
                    Label("استيراد من ملف…", systemImage: "square.and.arrow.down")
                }
            } footer: {
                Text("التصدير يفتح قائمة المشاركة: اختر Drive عشان تنحفظ النسخة في قوقل درايف. والاستيراد تختار الملف من Drive داخل تطبيق الملفات، ويندمج مع سجلك الحالي بدون ما ينحذف شي.")
            }
        }
        .navigationTitle("النسخة الاحتياطية")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.history.count) { makeFile() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .data]) { result in
            guard case .success(let url) = result else { return }
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            guard let d = try? Data(contentsOf: url), let b = AppModel.readHistoryBackup(d) else {
                message = String(localized: "الملف هذا مو نسخة سجل مشاهدة من URROX")
                return
            }
            pending = b
        }
        .alert("استرجاع سجل المشاهدة؟", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            Button("استرجاع") {
                if let b = pending {
                    let n = model.mergeHistory(b.history)
                    message = n > 0 ? String(localized: "انضاف \(n) عنصر لسجلك") : String(localized: "سجلك فيه كل اللي بالنسخة")
                }
                pending = nil
            }
            Button("إلغاء", role: .cancel) { pending = nil }
        } message: {
            if let b = pending {
                Text("نسخة \(b.created.formatted(date: .abbreviated, time: .shortened)) · \(b.history.count) عنصر\nتندمج مع سجلك الحالي (ما ينحذف شي)")
            }
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("تم", role: .cancel) { message = nil }
        }
    }

    /// يجهّز ملف النسخة (اسمه فيه التاريخ) عشان زر المشاركة يكون جاهز
    private func makeFile() {
        guard let d = model.historyBackupData() else { exportURL = nil; return }
        let day = Date().formatted(.iso8601.year().month().day())
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("URROX-history-\(day).json")
        do { try d.write(to: u, options: .atomic); exportURL = u } catch { exportURL = nil }
    }
}
